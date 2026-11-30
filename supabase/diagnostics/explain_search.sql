-- Read-only diagnostics for search speed (run by the "Diagnose database" Action).
\timing on
set search_path = public, extensions;

\echo '== settings =='
select word_similarity('a', 'a') as load_trgm, current_setting('pg_trgm.word_similarity_threshold', true) as word_threshold;
select rolname, rolconfig from pg_roles where rolname in ('anon', 'authenticated', 'authenticator');

\echo '== indexes on products =='
select indexname, indexdef from pg_indexes where tablename = 'products';

\echo '== table stats =='
select relname, n_live_tup, last_analyze, last_autoanalyze from pg_stat_user_tables where relname = 'products';

\echo '== how many products each pre-filter lets through =='
select count(*) as milk_name_candidates from products where 'milk' <% name;
select count(*) as milk_ilike from products where name ilike '%milk%';

\echo '== plan: name pre-filter alone =='
explain (analyze, buffers) select id from products where 'milk' <% name;

\echo '== plan: full search_list body for typed "milk" =='
explain (analyze, buffers)
  with q as (
    select qq.idx::int as idx, lower(trim(qq.q)) as q,
      public.word_patterns(qq.q, false) as pats,
      null::text as kind
    from unnest(array['milk']) with ordinality as qq (q, idx)
  ),
  q2 as (select q.*, '{}'::text[] as kind_pats, null::text as kind_key, 0.5 as main_min from q)
  select q2.idx, s.id
  from q2
  cross join lateral (
    select p.id, row_number() over (partition by p.store_id order by p.price_qar) as rn
    from (
      select c.id from products c where q2.q <% c.name
      union
      select c.id from products c where q2.kind_key is not null and c.category ilike '%' || q2.kind_key || '%'
    ) cand
    join products p on p.id = cand.id
    cross join lateral (
      select (select count(*) from unnest(q2.pats) pat where p.name ~* pat)::real
        / greatest(cardinality(q2.pats), 1) as in_name,
        word_similarity(q2.q, p.name) as fuzzy
    ) m
    where p.in_stock and m.in_name >= 0.5
  ) s
  where s.rn <= 1;

\echo '== timing of the real function =='
select count(*) from search_list(array['milk'], 1);
select count(*) from search_list(array['milk','eggs','rice','bread','chicken','tomatoes','olive oil','sugar','tea','water'], 5);
