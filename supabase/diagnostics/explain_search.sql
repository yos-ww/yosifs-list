-- Read-only plan for the 15-product receipts search (temporary).
\timing on
set search_path = public, extensions;
select count(*) from search_list(array['warm up'], 5);
explain (analyze, buffers, costs off)
  with q as materialized (
    select
      qq.idx::int as idx,
      lower(trim(qq.q)) as q,
      public.name_words(qq.q) as qwords,
      public.is_multipack(qq.q) as qmulti,
      nullif(lower(trim(coalesce((array['long life milk','chicken poultry','fresh vegetables','fresh fruits','fresh vegetables','rice','eggs','sugar sweeteners','cooking oil','tea','butter','yoghurts labneh','fresh vegetables','fresh fruits','fresh fruits'])[qq.idx], ''))), '') as kind
    from unnest(array['Baladna Long Life Milk Full Fat 1L','Mazzraty Fresh Whole Chicken 900g','Potato 1kg','Banana 1Kg','Onion Brown 1kg','Lotus Jasmine Rice 5kg','Al Bayyad Fresh Eggs 15 pcs','Sis Raw Sugar 1Kg','Orima Sunflower Oil 1.8L','Lipton Yellow Label Tea 900g','President Butter Unsalted 400g','Awafi Yoghurt Full Fat 2kg','Carrot 1kg','Apple Royal Gala 1Kg','Tomato Roma 1kg']) with ordinality as qq (q, idx)
    where length(trim(qq.q)) > 0
  ),
  q2 as materialized (
    select
      q.*,
      -- aisle words without generic ones ("fresh vegetables" → {vegetable})
      array(select w from unnest(public.name_words(coalesce(q.kind, ''))) w
            where w not in ('fresh', 'food', 'other', 'and', 'product', 'item', 'general')) as kind_words,
      -- name words that aren't sizes ("potato 1kg" → {potato}); alternatives must share one
      array(select w from unnest(q.qwords) w where w !~ '\d') as key_words,
      case when q.kind is null then 0.5 else 0.75 end as main_min
    from q
    where cardinality(q.qwords) > 0
  )
  select
    q2.idx, s.store_id, s.id, s.name, s.size, s.category,
    s.price_qar, s.image_url, s.source_url, s.score, s.rn::int, s.is_main
  from q2
  cross join lateral (
    select p.id, p.store_id, p.name, p.size, p.category, p.price_qar, p.image_url, p.source_url,
      sc.score, sc.is_main,
      row_number() over (
        partition by p.store_id order by sc.is_main desc, sc.score desc, p.price_qar asc, p.id
      ) as rn
    from (
      select c.id from public.products c
       where q2.q <% c.name                                        -- trigram index (name)
      union
      select c.id from public.products c
       where cardinality(q2.kind_words) > 0
         and c.aisle_words && q2.kind_words                        -- GIN index (aisle words)
         and c.words && q2.key_words                               -- GIN index (shares a real word)
    ) cand
    join public.products p on p.id = cand.id
    cross join lateral (
      select
        (select count(*) from unnest(q2.qwords) w where w = any(p.words))::real
          / cardinality(q2.qwords) as in_name,
        (select count(*) from unnest(q2.qwords) w where w = any(p.aisle_words))::real
          / cardinality(q2.qwords) as in_category,
        case when cardinality(q2.kind_words) > 0 then
          (select count(*) from unnest(q2.kind_words) w where w = any(p.aisle_words))::real
            / cardinality(q2.kind_words)
        else 0 end as in_kind,
        word_similarity(q2.q, p.name) as fuzzy,
        -- variant words in this product's NAME that aren't in yours (e.g. 'sweet' in "Sweet Potato")
        least(3, (select count(*) from unnest(coalesce(p.variants, '{}')) v
                   where v = any(p.words) and not v = any(q2.qwords)))::real as extra_vars,
        (q2.kind is not null                                       -- only checked for picked products
         and public.is_multipack(p.name || ' ' || coalesce(p.size, '')) <> q2.qmulti) as multi_diff
    ) m
    cross join lateral (
      select
        (m.in_name >= q2.main_min
         and (q2.kind is null or (m.extra_vars = 0 and not m.multi_diff))) as is_main,
        (case when m.in_name >= q2.main_min
                   and (q2.kind is null or (m.extra_vars = 0 and not m.multi_diff))
              then m.in_name + 0.4 * m.in_category + 0.2 * m.fuzzy - 0.6 * m.extra_vars
              else 0.5 * m.fuzzy - 0.1 * m.extra_vars   -- alternatives: most similar first
         end)::real as score
    ) sc
    where p.in_stock
      and (m.in_name >= q2.main_min or m.in_kind >= 0.5)
  ) s
  where s.rn <= 5
  order by q2.idx, s.store_id, s.rn;
