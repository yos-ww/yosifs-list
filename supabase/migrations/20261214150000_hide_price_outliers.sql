-- Hide prices that are clearly wrong: more than 10× the cheapest in-stock price for the same product
-- (same match_key, with a size). Owner's choice, 2026-12-14. Examples: Al Meera "California Garden
-- Light Tuna 185g" at QAR 297 (others 6.25–8.00); Al Meera listing a carton price under a single
-- item's name ("Yupi Jelly 17.5g" at 28.50 next to the same at 1.25).
-- Hidden like out-of-stock items (never shown). The scraper calls this after every upload, so a
-- refresh doesn't bring them back. Safe to re-run.

create or replace function public.hide_price_outliers()
returns integer
language sql
security invoker
set search_path = public
as $$
  with hidden as (
    update public.products p
    set in_stock = false
    where p.in_stock
      and p.match_key ~ '\d'                                             -- has a size, so the same item
      and p.price_qar > 10 * (
        select min(c.price_qar) from public.products c
        where c.match_key = p.match_key and c.in_stock and c.id <> p.id and c.price_qar > 0)
    returning 1
  )
  select count(*)::int from hidden
$$;

revoke execute on function public.hide_price_outliers() from public, anon, authenticated;
grant execute on function public.hide_price_outliers() to service_role;

select public.hide_price_outliers() as prices_hidden;
