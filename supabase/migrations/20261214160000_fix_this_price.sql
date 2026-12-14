-- Phase 6: "Fix this price". Shoppers' reports (20261126180000_reports.sql) are approved or rejected
-- by the owner on /admin; approved fixes show on the receipts. Safe to re-run.

-- ── Who is the owner ─────────────────────────────────────────────────────────────────────────────
-- The owner signs in on /admin with username "admin" (the site turns it into this made-up email;
-- no mail is ever sent to it). The account is created by hand in Supabase (Authentication → Users →
-- Add user, "Auto Confirm User" ticked), so only a confirmed account counts. Nobody can read this
-- table through the public API.
create table if not exists public.admins (
  user_id uuid primary key references auth.users (id) on delete cascade
);
alter table public.admins enable row level security;

insert into public.admins (user_id)
select u.id from auth.users u
where u.email = 'admin@users.yosifs-list.vercel.app' and u.email_confirmed_at is not null
on conflict do nothing;

create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$ select exists (select 1 from public.admins a where a.user_id = auth.uid()) $$;

-- ── Fixes stored on the product ──────────────────────────────────────────────────────────────────
--   price_fixed_at    when a shopper's price fix was approved (receipts show "price fixed by a shopper")
--   price_before_fix  the price the source showed; while the source still shows it, the fix is kept
--   missing_reported_at  when "not in the store" was approved; hidden for 14 days even if the
--                        source still says in stock
alter table public.products add column if not exists price_fixed_at timestamptz;
alter table public.products add column if not exists price_before_fix numeric(10, 2);
alter table public.products add column if not exists missing_reported_at timestamptz;

-- A price refresh doesn't undo an approved fix: if the scraper brings back the same wrong price,
-- the fixed price stays; if the store's price really changed, the new price wins and the fix ends.
create or replace function public.keep_shopper_fixes()
returns trigger
language plpgsql
as $$
begin
  if old.price_fixed_at is not null
     and new.price_fixed_at is not distinct from old.price_fixed_at       -- not a new fix itself
     and new.price_qar is distinct from old.price_qar then
    if new.price_qar = old.price_before_fix then
      new.price_qar := old.price_qar;                                     -- source still wrong
    else
      new.price_fixed_at := null;                                         -- source changed: trust it
      new.price_before_fix := null;
    end if;
  end if;
  if old.missing_reported_at > now() - interval '14 days'
     and new.missing_reported_at is not distinct from old.missing_reported_at
     and new.in_stock then
    new.in_stock := false;
  end if;
  return new;
end $$;

drop trigger if exists products_keep_shopper_fixes on public.products;
create trigger products_keep_shopper_fixes
  before update on public.products
  for each row execute function public.keep_shopper_fixes();

-- ── Report limits (no tracking: nothing about the sender is stored) ──────────────────────────────
-- At most 5 reports an hour about the same product (or the same list item), and 60 an hour overall.
create or replace function public.limit_reports()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if (select count(*) from public.reports r where r.created_at > now() - interval '1 hour') >= 60 then
    raise exception 'Too many reports right now. Please try again in an hour.' using errcode = 'P0001';
  end if;
  if (select count(*) from public.reports r
      where r.created_at > now() - interval '1 hour'
        and (r.product_id = new.product_id
             or (new.product_id is null and r.product_id is null
                 and r.store_id is not distinct from new.store_id and r.item_text = new.item_text))) >= 5 then
    raise exception 'This item has already been reported several times. Thank you!' using errcode = 'P0001';
  end if;
  return new;
end $$;

drop trigger if exists reports_limit on public.reports;
create trigger reports_limit
  before insert on public.reports
  for each row execute function public.limit_reports();

-- ── /admin: list and decide ──────────────────────────────────────────────────────────────────────
drop function if exists public.admin_reports(boolean);
create or replace function public.admin_reports(only_new boolean default true)
returns table (
  id bigint, created_at timestamptz, status text, problem text,
  store_id text, store_name text, item_text text, product_id bigint, product_name text,
  image_url text, source_url text, shown_price numeric, current_price numeric,
  correct_price numeric, note text, in_stock boolean, price_fixed_at timestamptz
)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not public.is_admin() then
    raise exception 'Only the owner can see reports.' using errcode = '42501';
  end if;
  return query
    select r.id, r.created_at, r.status, r.problem,
           r.store_id, s.name, r.item_text, r.product_id, coalesce(p.name, r.product_name),
           p.image_url, p.source_url, r.shown_price, p.price_qar,
           r.correct_price, r.note, p.in_stock, p.price_fixed_at
    from public.reports r
    left join public.products p on p.id = r.product_id
    left join public.stores s on s.id = r.store_id
    where (r.status = 'new') = only_new
    order by r.created_at desc
    limit 200;
end $$;

-- decision: 'approve' or 'reject'. Approving "wrong price" sets the product's price (new_price, or
-- the price the shopper gave); approving "not in the store" hides the product for 14 days. Other
-- problems are just marked approved (fix them by hand).
create or replace function public.admin_decide_report(report_id bigint, decision text, new_price numeric default null)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.reports;
  price numeric;
begin
  if not public.is_admin() then
    raise exception 'Only the owner can decide reports.' using errcode = '42501';
  end if;
  select * into r from public.reports where id = report_id for update;
  if not found then raise exception 'Report % not found.', report_id; end if;

  if decision = 'reject' then
    update public.reports set status = 'rejected' where id = report_id;
    return 'Rejected.';
  elsif decision <> 'approve' then
    raise exception 'Unknown decision %.', decision;
  end if;

  if r.problem = 'wrong_price' and r.product_id is not null then
    price := coalesce(new_price, r.correct_price);
    if price is null or price <= 0 or price >= 10000 then
      raise exception 'Enter the correct price first.';
    end if;
    update public.products p
    set price_before_fix = case when p.price_fixed_at is null then p.price_qar else p.price_before_fix end,
        price_qar = price,
        price_fixed_at = now()
    where p.id = r.product_id;
    update public.reports set status = 'done' where id = report_id;
    return 'Price set to QAR ' || to_char(price, 'FM9990.00') || '.';
  elsif r.problem = 'not_available' and r.product_id is not null then
    update public.products set in_stock = false, missing_reported_at = now() where id = r.product_id;
    update public.reports set status = 'done' where id = report_id;
    return 'Hidden for 14 days.';
  else
    update public.reports set status = 'approved' where id = report_id;
    return 'Marked approved (nothing changed automatically).';
  end if;
end $$;

revoke execute on function public.admin_reports(boolean) from public, anon;
revoke execute on function public.admin_decide_report(bigint, text, numeric) from public, anon;
revoke execute on function public.is_admin() from public, anon;
grant execute on function public.admin_reports(boolean) to authenticated;
grant execute on function public.admin_decide_report(bigint, text, numeric) to authenticated;
grant execute on function public.is_admin() to authenticated;
