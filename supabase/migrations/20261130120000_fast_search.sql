-- Faster list search (same results as 20261126170000, just quick on 100k+ products).
--
-- Three fixes:
--   1. For TYPED items (no aisle), the aisle word used to come out as '' instead of null, and
--      "category ilike '%%'" matched EVERY product. Every search then checked all products one by
--      one and timed out once the full scrape filled the database. Now an empty aisle is null.
--   2. "name matches OR aisle matches" is split into two separate lookups (combined with UNION),
--      so each one can use its own trigram index instead of scanning the whole table.
--   3. "materialized" makes the database work out each item's word patterns once, instead of
--      re-doing it for every one of the thousands of candidate products.
--
-- search_list here is superseded by the end of 20261130130000_smarter_matching.sql (stricter matches).

-- Later files change search_list's columns, so drop it first (create or replace can't change them).
drop function if exists public.search_list(text[], int, text[]);

create or replace function public.search_list(
  queries   text[],
  per_store int    default 4,
  kinds     text[] default null
)
returns table (
  query_idx  int,
  store_id   text,
  product_id bigint,
  name       text,
  size       text,
  category   text,
  price_qar  numeric,
  image_url  text,
  source_url text,
  score      real,
  rank       int,
  is_main    boolean   -- true = a real match for the item; false = an alternative of the same kind
)
language sql
stable
security invoker
set search_path = public, extensions
as $$
  with q as materialized (   -- Fix 3: work out each item's word patterns ONCE, not once per product
    select
      qq.idx::int as idx,
      lower(trim(qq.q)) as q,
      public.word_patterns(qq.q, false) as pats,
      nullif(lower(trim(coalesce(kinds[qq.idx], ''))), '') as kind
    from unnest(queries[1:50]) with ordinality as qq (q, idx)
    where length(trim(qq.q)) > 0
  ),
  q2 as materialized (
    select
      q.*,
      public.word_patterns(coalesce(q.kind, ''), false) as kind_pats,
      -- Longest word of the aisle (e.g. 'rice'); null for typed items.  (Fix 1: skip empty words.)
      (select w from unnest(regexp_split_to_array(coalesce(q.kind, ''), '\s+')) as w
       where length(w) > 0
       order by length(w) desc limit 1) as kind_key,
      -- A picked product needs a near-identical name (75% of its words) to count as "the same product".
      case when q.kind is null then 0.5 else 0.75 end as main_min
    from q
  )
  select
    q2.idx, s.store_id, s.id, s.name, s.size, s.category,
    s.price_qar, s.image_url, s.source_url, s.score, s.rn::int, s.is_main
  from q2
  cross join lateral (
    select p.*, sc.score, sc.is_main,
      row_number() over (
        partition by p.store_id order by sc.is_main desc, sc.score desc, p.price_qar asc, p.id
      ) as rn
    from (
      -- Fix 2: two index-friendly lookups instead of one "or".
      select c.id from public.products c
       where q2.q <% c.name                                        -- trigram index (name)
      union
      select c.id from public.products c
       where q2.kind_key is not null
         and c.category ilike '%' || q2.kind_key || '%'            -- trigram index (category)
    ) cand
    join public.products p on p.id = cand.id
    cross join lateral (
      select
        (select count(*) from unnest(q2.pats) pat where p.name ~* pat)::real
          / greatest(cardinality(q2.pats), 1) as in_name,
        (select count(*) from unnest(q2.pats) pat where coalesce(p.category, '') ~* pat)::real
          / greatest(cardinality(q2.pats), 1) as in_category,
        case when cardinality(q2.kind_pats) > 0 then
          (select count(*) from unnest(q2.kind_pats) pat
            where split_part(coalesce(p.category, ''), ' / ', 2) ~* pat)::real
            / cardinality(q2.kind_pats)
        else 0 end as in_kind,
        word_similarity(q2.q, p.name) as fuzzy
    ) m
    cross join lateral (
      select
        (m.in_name >= q2.main_min) as is_main,
        (case when m.in_name >= q2.main_min
              then m.in_name + 0.4 * m.in_category + 0.2 * m.fuzzy
              else 0.5 * m.fuzzy                 -- alternatives: most similar to the picked product first
         end)::real as score
    ) sc
    where p.in_stock
      and (m.in_name >= q2.main_min or m.in_kind >= 0.5)
  ) s
  where s.rn <= least(greatest(per_store, 1), 10)
  order by q2.idx, s.store_id, s.rn;
$$;

grant execute on function public.search_list(text[], int, text[]) to anon, authenticated;
