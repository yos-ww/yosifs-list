-- Smarter matching for plain words like "milk", "potato" or "chicken" (plain rules, no AI).
--
-- With 124k products, dozens tie for a word like "milk" and the cheapest used to win, which is
-- always a tiny or flavoured pack (Ayran 180ml, banana gum, frozen fries). Now a "plainness" score
-- decides, from four simple rules:
--   1. Right aisle:       the aisle is named after the word (+1), e.g. "fresh milk", "rice", "eggs".
--   2. Fresh first:       fruit & veg, fresh meat/poultry, dairy & eggs, bakery (+0.8).
--   3. Plain, not a variant: -0.6 for each "variant" word you didn't type (chocolate, juice, chips,
--                         necks, frozen, powder…). The list is variant_words() below; add to it freely.
--   4. Normal pack:       multipacks (-0.5) and tiny packs under 250 ml/g (-0.4) go down.
-- Plus: products sold under the same name at more stores rank higher (+0.15 per store).
--
-- Speed: everything that doesn't depend on what was typed is worked out ONCE per product and stored
-- in four columns (words, aisle_words, variants, plain_base), filled in by a trigger whenever the
-- scraper writes a product. Each search then only does quick comparisons.
-- ⚠ If you change name_words / variant_words / product_variants / product_plain_base, bump the number
--   in match_rules_version(): the next migration run recalculates every product.
--
-- Used by pick_product() (the product a typed word turns into on the list) and by the dropdown.
-- The dropdown shows each product once (stores' differently worded names share a "match key") and
-- its "N stores" counts stores with the same product, like the receipts, so the two numbers agree.
-- "Same product at another store": see the receipts section of search_list below (brand must match,
-- no swapped words, no one-sided variant word, same size, multipack only with multipack).
-- Safe to re-run (the migrate workflow re-runs every file).

-- Spelling distance (levenshtein), for words that are just spellings of each other (yoghurt/yogurt).
create extension if not exists fuzzystrmatch with schema extensions;

-- An earlier draft of this file computed everything per search (too slow); remove it.
drop function if exists public.plain_score(text[], boolean, text, text, text);

-- Words of a name, lowercased, plurals folded the same way as word_patterns(): eggs→egg, tomatoes→tomato.
create or replace function public.name_words(t text)
returns text[]
language sql
immutable
as $$
  select coalesce(array_agg(distinct f.w), '{}')
  from (
    select regexp_replace(regexp_replace(btrim(w, '.'), 'oes$', 'o'), 's$', '') as w
    from unnest(regexp_split_to_array(
      -- "360 ml" → "360ml", "1.1 kg" → "1.1kg", so sizes compare the same however they're written
      regexp_replace(lower(coalesce(t, '')),
        '(\d)\s+(ml|ltrs?|litres?|liters?|l|kg|gms?|gr|g)\M', '\1\2', 'g'),
      '[^a-z0-9.]+')) as w
  ) f
  where length(f.w) > 1 or f.w ~ '\d'
$$;

-- ── Search words (owner's list, 2026-12-14) ──────────────────────────────────────────────────────
-- Only for finding products from what you type (dropdown and typed words), never for deciding that
-- two products are the same. Words in folded form (no plural s). Query-time only: no recalculation.

-- Words that mean the same. Used only when you type more than one word: "minced meat" finds
-- "Americana Minced Beef", but plain "meat" or "ground" stay as typed (ground coffee).
create or replace function public.search_synonyms()
returns table (word text, also text[])
language sql
immutable
as $$
  values ('mince', array['ground']), ('minced', array['ground']),
         ('ground', array['mince', 'minced']),
         ('meat', array['beef', 'lamb', 'mutton', 'veal'])
$$;

-- The same word with or without "-ed" (slice = sliced, smoke = smoked, peel = peeled). Hand-kept on
-- purpose: a general "-ed" rule would be wrong for bread/breaded, corn/corned, ice/iced, salt/salted,
-- can/canned, butter/buttered. The spelling you typed still comes first.
create or replace function public.ed_word_pairs()
returns table (base text, ed text)
language sql
immutable
as $$
  values ('slice', 'sliced'), ('smoke', 'smoked'), ('peel', 'peeled'), ('mince', 'minced'),
         ('roast', 'roasted'), ('grill', 'grilled'), ('chop', 'chopped'), ('crush', 'crushed'),
         ('grate', 'grated'), ('shred', 'shredded'), ('dice', 'diced'), ('mash', 'mashed'),
         ('steam', 'steamed'), ('toast', 'toasted'), ('whip', 'whipped'), ('stuff', 'stuffed'),
         ('season', 'seasoned'), ('marinate', 'marinated'), ('mix', 'mixed'), ('flavor', 'flavored'),
         ('flavour', 'flavoured'), ('dry', 'dried'), ('fry', 'fried'), ('bake', 'baked'),
         ('cook', 'cooked'), ('pickle', 'pickled'), ('concentrate', 'concentrated'),
         ('blend', 'blended'), ('fill', 'filled'), ('glaze', 'glazed')
$$;

-- A typed (folded) word and the words that count as it: 'sliced' → {slice, sliced}.
-- with_synonyms: also same-meaning words; with_ed: also the "-ed" form.
create or replace function public.word_forms(w text, with_synonyms boolean, with_ed boolean)
returns text[]
language sql
immutable
as $$
  select array(
    select distinct x from (
      select w as x
      union all select unnest(s.also) from public.search_synonyms() s where with_synonyms and s.word = w
      union all select p.ed from public.ed_word_pairs() p where with_ed and p.base = w
      union all select p.base from public.ed_word_pairs() p where with_ed and p.ed = w
    ) f
    order by x)
$$;

-- Every other way of reading the typed (folded) words: "minced meat" → {mince, beef},
-- {ground, lamb}… (at most 40; not the words as typed).
create or replace function public.word_form_combos(tw text[])
returns setof text[]
language sql
immutable
as $$
  with recursive r (i, ws) as (
    select 0, '{}'::text[]
    union all
    select r.i + 1, r.ws || f
    from r, unnest(public.word_forms(tw[r.i + 1], cardinality(tw) > 1, true)) f
    where r.i < cardinality(tw)
  )
  select ws from r
  where r.i = cardinality(tw) and cardinality(tw) between 1 and 6 and ws <> tw
  limit 40
$$;

-- Like word_patterns(), but a word also matches its other forms: "minced meat" →
-- ['\m(ground|mince|minced)(s|es)?\M', '\m(beef|lamb|meat|mutton|veal)(s|es)?\M'].
-- With prefix_last the last word, and its other forms, only have to start a word ("minced mea").
create or replace function public.form_patterns(q text, prefix_last boolean, with_ed boolean)
returns text[]
language sql
immutable
set search_path = public
as $$
  select coalesce(array_agg(
           '\m('
           || (select string_agg(regexp_replace(f, '([.^$*+?()\[\]{}|\\])', '\\\1', 'g'), '|')
               from unnest(public.word_forms(words.f, words.n > 1, with_ed)) f)
           || ')'
           || case when prefix_last and words.ord = words.n then '' else '(s|es)?\M' end
           order by words.ord), '{}')
  from (
    select regexp_replace(regexp_replace(t.w, 'oes$', 'o'), 's$', '') as f, t.ord, count(*) over () as n
    from unnest(regexp_split_to_array(lower(trim(q)), '\s+')) with ordinality as t (w, ord)
    where length(t.w) > 0
  ) as words;
$$;

-- Filler words that stores add or leave out ("Kinza Diet Cola Carbonated Drin Can 360ml" vs
-- "Kinza Diet Cola 360ml"). Ignored when deciding whether two names are the same product.
create or replace function public.noise_words()
returns text[]
language sql
immutable
as $$
  select array[
    'approx', 'approximately', 'carbonated', 'carb', 'carb.drnk', 'drink', 'drin', 'drnk', 'csd',
    'can', 'tin', 'bottle', 'jar', 'pack', 'bag', 'pc', 'pcs', 'piece', 'x', 'per', 'with', 'and',
    'the', 'of', 'in', 'ml', 'kg', 'gm', 'gr', 'ltr', 'litre', 'liter', 'fresh',
    'soft'                                       -- "soft drink" (owner's choice, 2026-12-14)
  ]
$$;

-- Where a product was grown or made. NOT filler: "Potato Egypt" and "Potato KSA" are different
-- products (people may want a particular origin). But alternatives ("N more") don't use these words
-- to find similar products, so Egyptian onions aren't offered for Egyptian potatoes.
create or replace function public.origin_words()
returns text[]
language sql
immutable
as $$
  select array[
    'import', 'imported', 'local', 'egypt', 'jordan', 'lebanon', 'syria', 'iran', 'india', 'pakistan',
    'ksa', 'saudi', 'oman', 'qatar', 'uae', 'kuwait', 'bahrain', 'turkey', 'china', 'kenya',
    'ethiopia', 'ecuador', 'colombia', 'philippine', 'vietnam', 'thailand', 'sri', 'lanka',
    'australia', 'zealand', 'usa', 'uk', 'holland', 'netherland', 'spain', 'italy', 'france',
    'greece', 'morocco', 'tunisia', 'chile', 'peru', 'brazil', 'argentina', 'mexico', 'yemen',
    'south', 'africa', 'new', 'zimbabwe', 'azerbaijan', 'serbia', 'ukraine', 'georgia', 'uzbekistan',
    'armenia', 'poland', 'portugal', 'belgium', 'germany', 'japan', 'korea', 'indonesia', 'malaysia'
  ]
$$;

-- A size word like '360ml' or '1.2kg'.
create or replace function public.is_size_word(w text)
returns boolean
language sql
immutable
as $$ select w ~ '^\d+(\.\d+)?(ml|ltrs?|litres?|liters?|l|kg|gms?|gr|g)$' $$;

-- A product's "match key": its real words, sorted, without filler, with pack sizes written one way
-- ("360mlx24" → '360ml' + '24'; "30x250ml" → '30' + '250ml'). The same product named differently by
-- different stores gets the same key, e.g. "Kinza Diet Cola Carbonated Drin Can 360ml" (Carrefour),
-- "Kinza Diet Cola Can 360Ml" (Al Meera) and "Kinza Diet Cola 360ml" (Spar) → '360ml cola diet kinza'.
-- Used to show each product once in the dropdown.
create or replace function public.match_key_words(words text[])
returns text[]
language sql
immutable
as $$
  select coalesce(array_agg(distinct t order by t), '{}')
  from unnest(coalesce(words, '{}')) as w
  cross join lateral unnest(case
    when w ~ '^\d+(\.\d+)?(ml|ltr|l|kg|gms?|gr|g)x\d+(pc|piece)?$'           -- "250mlx30pieces" too
      then array[regexp_replace(w, 'x\d+(pc|piece)?$', ''), regexp_replace(w, '^.*x(\d+).*$', '\1')]
    when w ~ '^\d+x\d+(\.\d+)?(ml|ltr|l|kg|gms?|gr|g)$'
      then array[regexp_replace(w, 'x.*$', ''), regexp_replace(w, '^\d+x', '')]
    when w ~ '^\d+(pc|piece)$'                                                 -- "30pcs", "6 pieces" → '30', '6'
      then array[regexp_replace(w, '(pc|piece)$', '')]
    else array[w] end) as t
  where not t = any(public.noise_words())
$$;

-- "Variant" words: if a product's name or aisle has one of these and you didn't type it, it's
-- probably not the plain thing you meant. Written in folded form (no plural s), e.g. 'chip', 'frie'.
create or replace function public.variant_words()
returns text[]
language sql
immutable
as $$
  select array[
    -- drinks and snacks made from the thing
    'juice', 'drink', 'nectar', 'smoothie', 'milkshake', 'soda', 'lassi', 'creamer',
    'chip', 'crisp', 'snack', 'frie', 'ring', 'bite', 'pop', 'popcorn', 'wedge', 'puff', 'cracker',
    'biscuit', 'cookie', 'wafer', 'cake', 'chocolate', 'candy', 'gum', 'sweet', 'jelly', 'jam',
    'spread', 'syrup', 'cereal',
    -- flavours
    'flavour', 'flavor', 'flavoured', 'flavored', 'strawberry', 'banana', 'vanilla', 'mango',
    'cardamom', 'saffron',
    -- processed or prepared
    'sauce', 'paste', 'puree', 'ketchup', 'soup', 'noodle', 'stock', 'seasoning', 'spice', 'powder',
    'powdered', 'essence', 'vinegar', 'canned', 'frozen', 'dried', 'pickled', 'peeled', 'chopped',
    'evaporated', 'condensed', 'ready', 'meal',
    -- chicken parts and products
    'neck', 'feet', 'wing', 'liver', 'gizzard', 'heart', 'thigh', 'breast', 'drumstick', 'fillet',
    'mince', 'minced', 'nugget', 'strip', 'burger', 'sausage', 'frank', 'marinated',
    -- special versions
    'baby', 'kid', 'mini', 'diet', 'protein', 'gluten', 'lactose', 'plant', 'alternative', 'almond',
    'soy', 'soya', 'oat', 'coconut', 'cherry', 'seafood', 'tuna', 'sardine', 'pea',
    -- added after the first before/after check (water → sparkling, tea → iced tea, butter → margarine…)
    'sparkling', 'ice', 'margarine', 'beef', 'shredded', 'pizza', 'self', 'corn',
    -- added after the receipts check (Monoprix "Potato Rissolee Diced")
    'diced', 'sliced', 'cube', 'mash', 'mashed', 'hash', 'rissolee'
  ]
$$;

-- Variant words found in a product's name or aisle, plus its department if that's
-- frozen / snacks / sweets / baby / canned / diet (e.g. "frozen food / poultry" → 'frozen').
create or replace function public.product_variants(pname text, pcategory text)
returns text[]
language sql
immutable
as $$
  -- Work out the words once (x), then check each variant word against them.
  select coalesce(array_agg(distinct v), '{}')
  from (
    select
      public.name_words(pname) || public.name_words(split_part(coalesce(pcategory, ''), ' / ', 2)) as w,
      public.name_words(split_part(coalesce(pcategory, ''), ' / ', 1)) as dept
    offset 0                                   -- keeps x as one step (not re-done per variant word)
  ) x
  cross join unnest(public.variant_words()) as v
  where v = any(x.w)
     or (v in ('frozen', 'snack', 'candy', 'chocolate', 'baby', 'canned', 'diet', 'protein')
         and v = any(x.dept))
$$;

-- The part of the score that doesn't depend on what was typed: fresh departments up,
-- multipacks and tiny packs down (rules 2 and 4).
create or replace function public.product_plain_base(pname text, pcategory text, psize text)
returns real
language sql
immutable
as $$
  with x as (
    select
      lower(split_part(coalesce(pcategory, ''), ' / ', 1)) as top,
      lower(coalesce(pname, '') || ' ' || coalesce(psize, '')) as txt
  ),
  sz as (
    select regexp_match(x.txt, '(\d+(?:\.\d+)?)\s*(ml|ltrs?|litres?|liters?|l|kg|gms?|g)\M') as m from x
  )
  select (
      case when x.top ~ '^(fruits|fresh|poultry|dairy|bakery|vegetables)' then 0.8 else 0 end
    - case when x.txt ~ '(\d\s*(ml|ltr|l|kg|gm|g)?\s*x\s*\d|x\s*\d+\s*(''s|pcs|pieces)?\s*$|pack of|(ml|g|l)\s+\d+\s*(pcs|pieces|''s))'
           then 0.5 else 0 end
    - case when sz.m is not null
            and sz.m[1]::numeric * case when sz.m[2] ~ '^(l|kg)' then 1000 else 1 end < 250
           then 0.4 else 0 end
  )::real
  from x, sz
$$;

-- Bump this whenever the rules above change, so stored values are recalculated.
create or replace function public.match_rules_version()
returns int
language sql
immutable
as $$ select 8 $$;

-- Stored once per product. A trigger fills them in whenever the scraper writes a product, and the
-- update below recalculates rows made with older rules (only runs after a version bump do real work).
alter table public.products
  add column if not exists match_version int,
  add column if not exists words       text[],
  add column if not exists aisle_words text[],
  add column if not exists variants    text[],
  add column if not exists plain_base  real,
  add column if not exists dept_words  text[],
  add column if not exists match_key   text,
  add column if not exists lead_word   text;

create or replace function public.products_fill_match_columns()
returns trigger
language plpgsql
as $$
begin
  new.words       := public.name_words(new.name);
  new.aisle_words := public.name_words(split_part(coalesce(new.category, ''), ' / ', 2));
  new.variants    := public.product_variants(new.name, new.category);
  new.plain_base  := public.product_plain_base(new.name, new.category, new.size);
  new.dept_words  := public.name_words(split_part(coalesce(new.category, ''), ' / ', 1));
  new.match_key   := array_to_string(public.match_key_words(new.words), ' ');
  new.lead_word   := public.lead_word(new.name);
  new.match_version := public.match_rules_version();
  return new;
end;
$$;

drop trigger if exists products_fill_match_columns on public.products;
create trigger products_fill_match_columns
  before insert or update of name, category, size on public.products
  for each row execute function public.products_fill_match_columns();

-- (The recalculation of stored values runs at the END of this file, after every function is
-- defined, so the site never runs on old function versions while it works.)

-- The full plainness score for one product, given the typed words (name_words of what was typed).
-- With prefix_last, the last typed word may be unfinished ("mil") and matches words starting with it.
create or replace function public.plain_score(
  typed       text[],
  prefix_last boolean,
  aisle_words text[],
  variants    text[],
  plain_base  real
)
returns real
language sql
immutable
as $$
  select (
    -- 1. right aisle
    case when exists (
      select 1 from unnest(aisle_words) k, unnest(typed) with ordinality as t (tw, ord)
      where k = t.tw or (prefix_last and t.ord = cardinality(typed) and k like t.tw || '%'))
    then 1.0 else 0 end
    -- 2 + 4. fresh department, pack size (stored)
    + coalesce(plain_base, 0)
    -- 3. variants you didn't type
    - 0.6 * least(3, (select count(*) from unnest(variants) v
                       where not exists (select 1 from unnest(typed) t where v like t || '%')))
  )::real
$$;

-- Hand-kept default products for a few everyday words where the plain rules pick something odd
-- (owner can edit; 2026-12-14). Typing exactly these words (any order, singular or plural) picks this product, as
-- long as some store has it in stock. Word in folded form (no plural s): 'chip' covers "chips".
-- Pick products sold at most stores, so the comparison is useful.
create or replace function public.default_picks()
returns table (word text, product text)
language sql
immutable
as $$
  values
    ('water', 'Rayyan Natural Water 1.5L x 6'),          -- not Voss Artesian 500ml
    ('tuna',  'Al Alali Fancy Meat Tuna In Water 170G'),  -- canned tuna, not fresh mackerel
    ('juice', 'Baladna Long Life Juice Orange 1L'),      -- not freshly squeezed watermelon juice
    ('chip',  'Master Chips Salt 45G'),                  -- crisps, not chocolate-chip rolls
    ('sugar', 'Zain Fine White Sugar 2Kg'),              -- plain white sugar, not brown
    ('minced meat', 'Americana Minced Beef 400G'),       -- beef mince at 3 stores, not borek rolls
    ('mince meat',  'Americana Minced Beef 400G'),
    ('ground meat', 'Americana Minced Beef 400G')
$$;

-- The product a typed word turns into on the list, e.g. "milk" → "Baladna Long Life Milk Full Fat 1L".
-- Every typed word must be in the name (as a whole word). Returns the best few, best first.
create or replace function public.pick_product(q text, max_results int default 1)
returns table (
  name        text,
  size        text,
  image_url   text,
  kind        text,     -- the aisle, e.g. 'fresh milk' (the results use it to find alternatives)
  min_price   numeric,
  store_count int,
  score       real
)
language sql
stable
security invoker
set search_path = public, extensions
as $$
  with input as materialized (
    select lower(trim(q)) as typed, public.word_patterns(q, false) as pats, public.name_words(q) as tw,
           -- your words plus their other forms (so "beef" in "minced meat" isn't an untyped variant);
           -- the typed words stay last, as plain_score's prefix check looks at the last word
           array(select distinct f from unnest(public.name_words(q)) w,
                   unnest(public.word_forms(w, cardinality(public.name_words(q)) > 1, true)) f
                 where not f = any(public.name_words(q))) || public.name_words(q) as ext_tw,
           public.form_patterns(q, false, false) as exact_pats
  ),
  -- products with all the typed words, or another form of them (sliced → slice, minced meat → beef mince)
  cands as materialized (
    select p.id from public.products p, input
    where p.in_stock and cardinality(input.pats) > 0
      and input.typed <% p.name                                          -- trigram index
      and p.words @> input.tw                                            -- every typed word (quick)
    union
    select c.id from input, public.word_form_combos(input.tw) f, public.products c
    where c.in_stock and c.words @> f
  ),
  -- a hand-kept default for exactly this word (see default_picks), as a match key
  hint as materialized (
    select array_to_string(public.match_key_words(public.name_words(d.product)), ' ') as mk
    from public.default_picks() d, input
    where input.tw = public.name_words(d.word)
  ),
  hits as materialized (
    select
      p.name, p.size, p.image_url, p.price_qar, p.store_id,
      coalesce(p.match_key = any(array(select mk from hint)), false) as is_default,
      split_part(coalesce(p.category, ''), ' / ', 2) as kind,
      lower(regexp_replace(p.name, '\s+', ' ', 'g')) as norm,
      public.plain_score(input.ext_tw, false, p.aisle_words, p.variants, p.plain_base)
        -- the spelling you typed comes first (sliced cheese before cheese slices)
        + case when (select bool_and(p.name ~* pat) from unnest(input.exact_pats) pat) then 1 else 0 end
        as plain
    from cands join public.products p using (id), input
  ),
  grouped as (
    select
      min(h.name) as name, min(h.size) as size, max(h.image_url) as image_url,
      mode() within group (order by h.kind) as kind,
      min(h.price_qar) as min_price, count(distinct h.store_id)::int as stores,
      max(h.plain) as plain, bool_or(h.is_default) as is_default
    from hits h
    group by h.norm
  )
  select g.name, g.size, g.image_url, g.kind, g.min_price, g.stores,
         (g.plain + 0.15 * least(g.stores, 5))::real as score
  from grouped g
  where g.image_url is not null                                          -- real photos only
  order by g.is_default desc, score desc, g.stores desc, g.min_price asc, g.name
  limit least(greatest(max_results, 1), 20);
$$;

grant execute on function public.pick_product(text, int) to anon, authenticated;

-- A multipack ("1L x 4", "1.5L×6", "200ml x 24", "pack of 6", "400g x 2", "250ml 30 Pcs").
-- The unit must follow a number, so "Arabic Bread Small 10's" isn't read as "...l 10's".
create or replace function public.is_multipack(t text)
returns boolean
language sql
immutable
as $$
  select replace(lower(coalesce(t, '')), '×', 'x')
         ~ '(\d\s*(ml|ltr|l|kg|gm|g)?\s*x\s*\d|x\s*\d+\s*(''s|pcs|pieces)?\s*$|pack of|\d\s*(ml|g|l)\s+\d+\s*(pcs|pieces|''s))'
$$;

-- Two names differ in a "variant" word: one says diet / sweet / frozen… and the other doesn't.
-- Takes match keys (filler already removed), so "drink" in "Kinza Cola Soft Drink" doesn't count.
-- The dropdown's store count and the receipts both use this, so they agree.
-- Version words, checked here only (not stored, so adding one needs no recalculation): regular vs
-- light / zero / sugar-free (Coke Light ≠ Coca-Cola). 'lite' counts as 'light'.
-- UHT and long-life don't count (owner, 2026-12-17): "Ufc Refresh UHT Coconut Water 1L" is the same
-- drink as "Ufc Refresh Coconut Water 1L", and UHT / long-life / plain milk of one brand and size compare.
create or replace function public.version_words()
returns text[]
language sql
immutable
as $$ select array['light', 'zero', 'free'] $$;

create or replace function public.variant_words_differ(a text[], b text[])
returns boolean
language sql
immutable
as $$
  select exists (
    select 1 from unnest(public.variant_words() || public.version_words()) v
    where (v = any(coalesce(a, '{}')) or (v = 'light' and 'lite' = any(coalesce(a, '{}'))))
       <> (v = any(coalesce(b, '{}')) or (v = 'light' and 'lite' = any(coalesce(b, '{}'))))
  )
$$;

-- Same size? Takes match keys. Sizes are converted first ('1l', '1000ml' and '1litre' are all
-- 1000 ml; '1kg' = '1000g'), and sizes within 5% of each other count as the same (1.75L and 1.8L of
-- the same milk). Volume never matches weight. If a name has no size, we can't tell, so it matches
-- ("Apple Pink Lady" sold loose vs "Apple Pink Lady 1Kg"; "Lipton 100 Pcs" vs "Lipton 100 Sachets, 200g").
create or replace function public.sizes_match(a text[], b text[])
returns boolean
language sql
immutable
as $$
  with s as (
    select side,
           case when unit ~ '^(kg|g|gm|gr)' then 'g' else 'ml' end as fam,
           num * case when unit ~ '^(kg|l)' then 1000 else 1 end as amt  -- l, ltr, litre, liter, kg
    from (
      select side, substring(w from '^\d+(?:\.\d+)?')::numeric as num, substring(w from '[a-z]+$') as unit
      from (select 'a' as side, unnest(coalesce(a, '{}')) as w
            union all
            select 'b', unnest(coalesce(b, '{}'))) x
      where public.is_size_word(w)
    ) y
    where num > 0
  )
  select case
    when not exists (select 1 from s where side = 'a') or not exists (select 1 from s where side = 'b') then true
    else exists (select 1 from s sa join s sb on sa.side = 'a' and sb.side = 'b' and sa.fam = sb.fam
                 where abs(sa.amt - sb.amt) <= 0.05 * greatest(sa.amt, sb.amt))
  end
$$;

-- Loose fruit and veg (sold by weight): compared per kg, so Al Meera's "Cucumber Jordan Approx 500g"
-- is the same product as "Cucumber 1Kg" at twice its price. Only these aisles (not dates & dried
-- fruits, cut fruit or herbs). Owner's choice, 2026-12-14.
create or replace function public.is_loose_produce(category text)
returns boolean
language sql
immutable
as $$
  select lower(coalesce(category, '')) ~ '^fruits vegetables / (fresh fruits|fresh vegetables|fruits|vegetables|organic vegetables)$'
$$;

-- A weight in grams from a match key ('500g' → 500, '1kg' → 1000), or null if it has none.
create or replace function public.weight_grams(k text[])
returns numeric
language sql
immutable
as $$
  select substring(w from '^\d+(?:\.\d+)?')::numeric * case when w ~ 'kg$' then 1000 else 1 end
  from unnest(coalesce(k, '{}')) w
  where w ~ '^\d+(\.\d+)?(kg|gms?|gr|g)$' and substring(w from '^\d+(?:\.\d+)?')::numeric > 0
  limit 1
$$;

-- A name's lead word: its first real word, which is usually the brand ("Kinza", "Almarai", "Coca").
-- Skips filler, plain numbers, sizes and counts ("250ml", "30pcs"), and "al"/"el" ("Al Maha" → 'maha').
-- Words starting with a digit are skipped; brands with a digit inside still count ("C2"). Stored per product.
create or replace function public.lead_word(pname text)
returns text
language sql
immutable
as $$
  select y.w
  from (
    select regexp_replace(regexp_replace(btrim(x.t, '.'), 'oes$', 'o'), 's$', '') as w, x.i
    from unnest(regexp_split_to_array(lower(coalesce(pname, '')), '[^a-z0-9.]+')) with ordinality as x (t, i)
  ) y
  where length(y.w) > 1 and y.w ~ '[a-z]'
    and y.w !~ '^\d'                      -- sizes, counts, "100x1.5g"
    and not y.w = any(public.noise_words()) and y.w not in ('al', 'el')
  order by y.i
  limit 1
$$;

-- Hand-kept word pairs that mean the same product, so borderline real matches aren't lost.
-- Add a row per pair (folded form: no plural s). Order within a pair doesn't matter.
create or replace function public.same_meaning_words()
returns table (a text, b text)
language sql
immutable
as $$
  values
    ('natural', 'mineral')     -- Rayyan "Natural Water" = Rayyan "Mineral Water"
$$;

-- Two words count as the same: equal, a hand-kept pair, or just a spelling difference
-- (5+ letters, 1 letter apart; 7+ letters, 2 apart): yoghurt/yogurt, labaneh/labneh, cornflake/cornflaxe.
create or replace function public.words_equivalent(x text, y text)
returns boolean
language sql
immutable
as $$
  select x = y
      or exists (select 1 from public.same_meaning_words() p
                 where (p.a = x and p.b = y) or (p.a = y and p.b = x))
      or (x !~ '\d' and y !~ '\d' and least(length(x), length(y)) >= 5
          and extensions.levenshtein(x, y)
              <= case when least(length(x), length(y)) >= 7 then 2 else 1 end)
$$;

-- Swapped words: EACH name has a word the other lacks (after spellings and hand-kept pairs), e.g.
-- "KDD Orange Juice" vs "Alrabie Orange Juice", "Chipotle Mayonnaise" vs "Lemon Mayonnaise".
-- Then they aren't the same product. A word on one side only is fine ("Kinza Cola" vs
-- "Kinza Cola Premium"). Sizes are left to sizes_match(); pack counts do count ('6' vs '30').
-- Takes match keys (filler already removed).
create or replace function public.names_swap_words(a text[], b text[])
returns boolean
language sql
immutable
as $$
  with ua as (select w from unnest(coalesce(a, '{}')) w where not w = any(coalesce(b, '{}')) and not public.is_size_word(w)),
       ub as (select w from unnest(coalesce(b, '{}')) w where not w = any(coalesce(a, '{}')) and not public.is_size_word(w))
  select exists (select 1 from ua where not exists (select 1 from ub where public.words_equivalent(ua.w, ub.w)))
     and exists (select 1 from ub where not exists (select 1 from ua where public.words_equivalent(ua.w, ub.w)))
$$;

-- Store brands: a store's own label ("Spar Fresh Baguette White 300g", "Monoprix Green Beans 1Kg",
-- "Al Meera Fresh Chicken Wings 500g"). Only that store sells it, so it may match an UNBRANDED product
-- with the same name and size at another store (owner's decision, 2026-12-14). Lead-word form
-- ("Al Meera" → 'meera'). One store's brand does NOT match another store's brand (not yet).
create or replace function public.store_brands()
returns text[]
language sql
immutable
as $$ select array['spar', 'carrefour', 'monoprix', 'meera', 'almeera'] $$;

-- A match key without its store brand, for comparing names ("Spar Fresh Baguette White 300g" is
-- compared as {baguette, white, 300g}). Other brands stay: they must match.
create or replace function public.without_store_brand(lead text, k text[])
returns text[]
language sql
immutable
as $$
  select case when lead = any(public.store_brands()) then array_remove(k, lead) else k end
$$;

-- Brand must match: each name's lead word (see lead_word) must be in the other name (spellings and
-- hand-kept pairs allowed). If "same product" is ever loosened, the brand should be the LAST thing
-- allowed to differ. Takes lead words and match keys.
-- Store brands: a store-brand name matches an unbranded name, i.e. one whose first real word is one of
-- the store-brand name's product words ("Baguette White 300G" for "Spar Fresh Baguette White 300g").
-- Two store brands only match if it's the same store brand.
create or replace function public.leads_match(lead_a text, a text[], lead_b text, b text[])
returns boolean
language sql
immutable
as $$
  select case
    when lead_a = any(public.store_brands()) and lead_b = any(public.store_brands()) then lead_a = lead_b
    when lead_a = any(public.store_brands())
      then lead_b is null or exists (select 1 from unnest(coalesce(a, '{}')) w where public.words_equivalent(lead_b, w))
    when lead_b = any(public.store_brands())
      then lead_a is null or exists (select 1 from unnest(coalesce(b, '{}')) w where public.words_equivalent(lead_a, w))
    else (lead_a is null or exists (select 1 from unnest(coalesce(b, '{}')) w where public.words_equivalent(lead_a, w)))
     and (lead_b is null or exists (select 1 from unnest(coalesce(a, '{}')) w where public.words_equivalent(lead_b, w)))
  end
$$;

-- Dropdown suggestions: same columns as before, now ranked by the plainness score, and store_count
-- counts stores with near-identical names (75% of words), like the receipts do.
drop function if exists public.suggest_products(text, int);
create or replace function public.suggest_products(q text, max_results int default 6)
returns table (
  name        text,
  size        text,
  image_url   text,
  min_price   numeric,
  max_price   numeric,
  store_count int,
  score       real,
  kind        text
)
language sql
stable
security invoker
set search_path = public, extensions
as $$
  with input as materialized (
    select public.form_patterns(q, true, true) as pats, lower(trim(q)) as typed, public.name_words(q) as tw,
           -- your words plus their other forms (so "beef" in "minced meat" isn't an untyped variant);
           -- the typed words stay last, as plain_score's prefix check looks at the last word
           array(select distinct f from unnest(public.name_words(q)) w,
                   unnest(public.word_forms(w, cardinality(public.name_words(q)) > 1, true)) f
                 where not f = any(public.name_words(q))) || public.name_words(q) as ext_tw,
           public.form_patterns(q, true, false) as exact_pats
  ),
  -- names like what you typed, or with another form of the words (sliced → slice, minced meat → beef mince)
  cands as materialized (
    select pr.id from public.products pr, input
    where pr.in_stock
      and length(input.typed) >= 3                                            -- 2 letters match ~10k products
      and (input.typed <% pr.name or pr.name ilike '%' || input.typed || '%')  -- trigram index
    union
    select c.id from input, public.word_form_combos(input.tw) f, public.products c
    where length(input.typed) >= 3 and c.in_stock and c.words @> f
  ),
  hits as materialized (
    select
      pr.name as pname, pr.size as psize, pr.image_url as pimage,
      pr.price_qar as pprice, pr.store_id as pstore, pr.words as nw, pr.lead_word as plead,
      split_part(coalesce(pr.category, ''), ' / ', 2) as pkind,
      -- same product, differently named by each store → same key (one dropdown row)
      coalesce(nullif(pr.match_key, ''), lower(regexp_replace(pr.name, '\s+', ' ', 'g'))) as norm,
      public.without_store_brand(pr.lead_word, string_to_array(coalesce(pr.match_key, ''), ' ')) as mk,
      (select count(*) from unnest(input.pats) pat where pr.name ~* pat)::real
        / greatest(cardinality(input.pats), 1) as in_name,
      -- the spelling you typed comes first (sliced cheese before cheese slices)
      (select count(*) from unnest(input.exact_pats) pat where pr.name ~* pat)::real
        / greatest(cardinality(input.exact_pats), 1) as exact,
      public.plain_score(input.ext_tw, true, pr.aisle_words, pr.variants, pr.plain_base) as plain
    from cands join public.products pr using (id)
    cross join input
  ),
  grouped as (
    select
      -- the shortest, clearest of the stores' names ("Kinza Diet Cola 360ml")
      h.norm, (array_agg(h.pname order by length(h.pname), h.pname))[1] as name,
      (array_agg(h.psize order by length(h.pname), h.pname))[1] as size,
      (array_agg(h.pimage order by (h.pimage is null), length(h.pname), h.pname))[1] as image_url,
      min(h.mk) as mk,                                     -- (without a store brand)
      min(h.pprice) as min_price, max(h.pprice) as max_price,
      count(distinct h.pstore)::int as exact_stores,
      mode() within group (order by h.pkind) as kind,
      max(h.in_name) as in_name, max(h.exact) as exact, max(h.plain) as plain
    from hits h
    where h.in_name >= 0.5                                                -- half the words
    group by h.norm
  ),
  top as materialized (
    select g.*, (2 * g.in_name + g.exact + g.plain + 0.15 * least(g.exact_stores, 5))::real as score,
           -- first word, or for a store brand the first product word ("Spar Fresh Baguette" → baguette)
           coalesce(
             case when public.lead_word(g.name) = any(public.store_brands())
                  then public.lead_word(regexp_replace(lower(g.name), '^\W*(al\s+)?' || public.lead_word(g.name) || '\M', '')) end,
             (public.name_words(split_part(lower(btrim(g.name)), ' ', 1)))[1]) as first_word,
           public.lead_word(g.name) as lead
    from grouped g
    order by score desc, g.exact_stores desc, g.min_price asc, g.name
    limit least(greatest(max_results, 1), 20)
  )
  select
    t.name, t.size, t.image_url, t.min_price, t.max_price,
    -- Stores with the same product, by the receipts' rules: keys sharing 75% of their words both
    -- ways, same brand, no swapped words, no variant word on one side only (diet, sweet…), same size
    -- (within 5%), and multipack only matches multipack. (Only names sharing its first word are
    -- checked, to stay quick. The quick word tests run first; the slower brand / swapped-word checks
    -- run only on the few names left, or "baladna" takes over 3 s and the dropdown shows nothing.)
    greatest(t.exact_stores, (
      select count(distinct c.pstore)::int
      from (
        -- quick tests first: shares the first word and 75% of the words (both ways)
        select h.pstore, h.pname, h.psize, h.plead, h.mk
        from hits h
        where (t.first_word is null or h.nw @> array[t.first_word])
          and cardinality(t.mk) > 0
          and 2.0 * (select count(*) from unnest(t.mk) w where w = any(h.mk))
              >= 0.75 * (cardinality(t.mk) + cardinality(h.mk))
        offset 0                    -- keeps the slower checks below from running on every name
      ) c
      where public.leads_match(t.lead, t.mk, c.plead, c.mk)
        and not public.names_swap_words(t.mk, c.mk)
        and not public.variant_words_differ(t.mk, c.mk)
        and public.sizes_match(t.mk, c.mk)
        and public.is_multipack(c.pname || ' ' || coalesce(c.psize, ''))
            = public.is_multipack(t.name || ' ' || coalesce(t.size, ''))
    )) as store_count,
    t.score, t.kind
  from top t
  order by t.score desc, t.exact_stores desc, t.min_price asc, t.name;
$$;

grant execute on function public.suggest_products(text, int) to anon, authenticated;

-- ── Receipts: stricter "same product" at other stores ───────────────────────────────────────────

-- search_list, current definition. Compared with 20261130120000_fast_search.sql:
--   • A product at another store only counts as "the same product" if neither name has a variant
--     word the other lacks (diet, sweet, bites, chocolate…; filler like "drink" ignored) and it isn't
--     a multipack when yours isn't (or the other way round). The dropdown's store count uses the
--     same rules. Such look-alikes become alternatives ("N more") instead. For typed words, extra
--     variant words lower the score.
--   • Faster: words are compared using the stored word lists (no text patterns per product), and
--     same-aisle alternatives are found with an index on the aisle words. Generic aisle words like
--     "fresh" are ignored, so potatoes don't pull in fresh milk. Candidates come from the word-list
--     index: the same product has all of your real (non-size) words or all but one; alternatives are
--     in the same aisle or department and share two of your real words (one if you only have one or
--     two). Filler words (carbonated, can, approx…: noise_words()) are ignored when comparing names,
--     and the same size is preferred.
--   • Out-of-stock products are never returned, as matches or as alternatives (owner's rule,
--     2026-12-14). They were shown with a note from 1 Dec because Rafeeq's Lulu stock flags were
--     often wrong; Lulu has been removed.
create index if not exists products_aisle_words_idx on public.products using gin (aisle_words);
create index if not exists products_words_idx on public.products using gin (words);
create index if not exists products_dept_words_idx on public.products using gin (dept_words);
create index if not exists products_lower_name_idx on public.products (lower(name));
create index if not exists products_match_key_idx on public.products (match_key);   -- each store's own aisle

-- The columns change (in_stock added), so drop the old version first.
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
  is_main    boolean,
  in_stock   boolean,  -- always true now (out-of-stock products are left out); kept so the columns don't change
  qty_factor real      -- loose produce priced per kg: how many of this product make your amount (500g for 1kg → 2)
)
language sql
stable
security invoker
set search_path = public, extensions
as $$
  with q as materialized (
    select
      qq.idx::int as idx,
      lower(trim(qq.q)) as q,
      public.name_words(qq.q) as qwords,
      public.is_multipack(qq.q) as qmulti,
      public.lead_word(qq.q) as lead,      -- brand of what you picked
      nullif(lower(trim(coalesce(kinds[qq.idx], ''))), '') as kind
    from unnest(queries[1:50]) with ordinality as qq (q, idx)
    where length(trim(qq.q)) > 0
  ),
  q1 as materialized (
    select
      q.*,
      -- real words: no filler, pack sizes split the same way as products' match keys
      -- ("Kinza Diet Cola Carbonated Drin Can 360mlx24" → {24, 360ml, cola, diet, kinza})
      public.match_key_words(q.qwords) as real_words,
      -- aisle words without generic ones ("fresh vegetables" → {vegetable})
      array(select w from unnest(public.name_words(coalesce(q.kind, ''))) w
            where w not in ('fresh', 'food', 'other', 'and', 'product', 'item', 'general')) as kind_words,
      -- department of the picked product (e.g. {beverage}), for alternatives across differently named aisles
      case when q.kind is not null then
        (select array(select w from unnest(p.dept_words) w
                      where w not in ('fresh', 'food', 'other', 'and', 'product', 'item', 'general'))
           from public.products p where lower(p.name) = lower(trim(q.q)) limit 1)
      end as dept,
      case when q.kind is null then 0.5 else 0.75 end as main_min
    from q
    where cardinality(q.qwords) > 0
  ),
  q2 as materialized (
    select
      q1.*,
      -- real words that aren't sizes ("potato egypt 500g" → {potato, egypt})
      array(select w from unnest(q1.real_words) w where w !~ '\d') as key_words,
      -- origin you picked, if any ("potato egypt" → {egypt}); the same product must have it too
      array(select w from unnest(q1.real_words) w where w = any(public.origin_words())) as origin,
      -- the same without origin words, for finding alternatives ("potato egypt" → {potato})
      coalesce(nullif(array(select w from unnest(q1.real_words) w
                            where w !~ '\d' and not w = any(public.origin_words())), '{}'),
               array(select w from unnest(q1.real_words) w where w !~ '\d')) as alt_words,
      (select w from unnest(q1.real_words) w where public.is_size_word(w) limit 1) as qsize
    from q1
    where cardinality(q1.real_words) > 0
  ),
  q3 as materialized (
    select
      q2.*,
      -- your words without a store brand, for comparing names ("Spar Fresh Baguette White 300g" →
      -- {baguette, white, 300g}; see without_store_brand)
      public.without_store_brand(q2.lead, q2.real_words) as cmp_words,
      array(select w from unnest(public.without_store_brand(q2.lead, q2.real_words)) w where w !~ '\d') as cmp_key_words,
      -- alternatives are other brands, so the brand doesn't count towards the shared words:
      -- "Spar Fresh Baguette White" → {baguette, white}, so Carrefour's "French Baguette" qualifies
      -- (only matters with three words: two then means "share one"; with four or more, the pairs
      -- without the brand are already among the pairs below)
      case when q2.lead = any(q2.alt_words) and cardinality(q2.alt_words) = 3
           then array_remove(q2.alt_words, q2.lead) else '{}' end as alt_nobrand,
      -- each store's own aisle for this product ('carrefour:date' …): the aisle where that store keeps
      -- a product with exactly your words. Carrefour keeps nuts under "dates & dried fruits", so its
      -- alternatives for Bayara almonds come from there, not from chocolates.   (index on match_key)
      array(select distinct c.store_id || ':' || w
              from public.products c, unnest(c.aisle_words) w
             where q2.kind is not null and c.in_stock
               and c.match_key = array_to_string(q2.real_words, ' ')
               and w not in ('fresh', 'food', 'other', 'and', 'product', 'item', 'general')) as home_aisles,
      -- …and those aisle words, where they aren't your aisle's anyway (usually none)
      array(select distinct c.w
              from public.products c0, unnest(c0.aisle_words) c (w)
             where q2.kind is not null and c0.in_stock
               and c0.match_key = array_to_string(q2.real_words, ' ')
               and c.w not in ('fresh', 'food', 'other', 'and', 'product', 'item', 'general')
               and not c.w = any(q2.kind_words)) as home_words,
      -- loose fruit and veg (see is_loose_produce): your weight in grams, and your words without
      -- sizes, counts or countries ("Cucumber 1Kg" → {cucumber})
      coalesce(q2.kind ~ '^(fresh fruits|fresh vegetables|fruits|vegetables|organic vegetables)$', false) as produce,
      public.weight_grams(q2.real_words) as qgrams,
      array(select w from unnest(public.without_store_brand(q2.lead, q2.real_words)) w
             where w !~ '^\d' and not w = any(public.origin_words())) as prod_words
    from q2
  )
  select
    q2.idx, s.store_id, s.id, s.name, s.size, s.category,
    s.price_qar, s.image_url, s.source_url, s.score, s.rn::int, s.is_main, s.in_stock, s.qty_factor::real
  from q3 as q2
  cross join lateral (
    select p.id, p.store_id, p.name, p.size, p.category, p.price_qar, p.image_url, p.source_url,
      p.in_stock, sc.score, sc.is_main, m.qty_factor,
      row_number() over (
        partition by p.store_id
        order by sc.is_main desc, sc.score desc, p.price_qar * m.qty_factor asc, p.id     -- produce: per kg
      ) as rn
    from (
      -- Same product: has all of your real (non-size) words, or all but one.     (GIN index on words)
      -- For picked products, only look in the same aisle or department (potato crisps are in snacks).
      select c.id from public.products c, unnest(q2.key_words) as skip_w
       where c.words @> (case when cardinality(q2.key_words) > 1
                              then array_remove(q2.key_words, skip_w) else q2.key_words end)
         and (q2.kind is null
              or c.aisle_words && q2.kind_words
              or coalesce(c.dept_words && q2.dept, false)
              or (q2.dept is null and cardinality(q2.kind_words) = 0))
      union
      -- Same product shelved somewhere else (Carrefour keeps "Bayara Almonds Jumbo 300g" under dates &
      -- dried fruits, the others under nuts): has ALL of your real words (store brand aside), in any
      -- aisle. Picked products with two words or more only, to stay quick.    (GIN index on words)
      select c.id from public.products c
       where q2.kind is not null and cardinality(q2.cmp_key_words) > 1
         and c.words @> q2.cmp_key_words
      union
      -- Alternatives: same aisle or department, sharing two of your real words (one if you have
      -- only one or two). Origin words don't count: "Potato Egypt" → other potatoes, not Egyptian onions.
      select c.id
        from unnest(q2.alt_words) with ordinality as k1 (w, i)
        cross join unnest(q2.alt_words) with ordinality as k2 (w, i)
        join public.products c
          on (c.aisle_words && q2.kind_words or c.dept_words && q2.dept)   -- GIN indexes
         and c.words @> (case when cardinality(q2.alt_words) <= 2 then array[k1.w]
                              else array[k1.w, k2.w] end)                  -- GIN index (words)
       where q2.kind is not null
         and (k1.i < k2.i or (cardinality(q2.alt_words) <= 2 and k1.i = k2.i))
      union
      -- …the brand doesn't count (alternatives are other brands): "Spar Fresh Baguette White" shares
      -- one of {baguette, white}, so Carrefour's "French Baguette" qualifies. Three-word names only.
      select c.id
        from unnest(q2.alt_nobrand) as k (w)
        join public.products c
          on (c.aisle_words && q2.kind_words or c.dept_words && q2.dept or c.aisle_words && q2.home_words)
         and c.words @> array[k.w]
       where q2.kind is not null
      union
      -- …and the aisle where a store keeps this product, if it isn't yours (Carrefour: nuts under
      -- "dates & dried fruits"). Same shared-word rule.
      select c.id
        from unnest(q2.alt_words) with ordinality as k1 (w, i)
        cross join unnest(q2.alt_words) with ordinality as k2 (w, i)
        join public.products c
          on c.aisle_words && q2.home_words
         and c.words @> (case when cardinality(q2.alt_words) <= 2 then array[k1.w]
                              else array[k1.w, k2.w] end)
       where q2.kind is not null and cardinality(q2.home_words) > 0
         and (k1.i < k2.i or (cardinality(q2.alt_words) <= 2 and k1.i = k2.i))
      union
      -- Names that are only sizes/numbers: fall back to the fuzzy name match.     (trigram index)
      select c.id from public.products c
       where cardinality(q2.key_words) = 0 and q2.q <% c.name
    ) cand
    join public.products p on p.id = cand.id
    cross join lateral (select string_to_array(coalesce(p.match_key, ''), ' ') as mk,
                               public.without_store_brand(p.lead_word, string_to_array(coalesce(p.match_key, ''), ' ')) as cmp) pk
    cross join lateral (
      -- loose produce on both sides: this product's weight ("Onion Red Kg" / "per kg" = 1000 g) and
      -- its words without sizes, counts or countries
      select q2.produce and public.is_loose_produce(p.category) as both,
             coalesce(public.weight_grams(pk.mk), case when lower(p.name) ~ '\m(per\s*)?kg\M' then 1000 end) as grams,
             array(select w from unnest(pk.cmp) w where w !~ '^\d' and not w = any(public.origin_words())) as words
    ) pr
    cross join lateral (
      select
        -- share of your real words found in this product's match key (its real words)
        (select count(*) from unnest(q2.real_words) w where w = any(pk.mk))::real
          / cardinality(q2.real_words) as in_name,
        -- how much the two names share, counted both ways (Dice): "Potato Sticks 500g" adds words
        -- that "Potato 500g" doesn't have, so it isn't the same product
        -- (store brands left out: "Spar Fresh Baguette White 300g" vs "Baguette White 300G")
        2.0 * (select count(*) from unnest(q2.cmp_words) w where w = any(pk.cmp))::real
          / (greatest(1, cardinality(q2.cmp_words)) + greatest(1, cardinality(pk.cmp))) as shared,
        (select count(*) from unnest(q2.real_words) w where w = any(p.aisle_words))::real
          / cardinality(q2.real_words) as in_category,
        case when cardinality(q2.kind_words) > 0 then
          (select count(*) from unnest(q2.kind_words) w where w = any(p.aisle_words))::real
            / cardinality(q2.kind_words)
        else 0 end as in_kind,
        coalesce(p.dept_words && q2.dept, false) as in_dept,
        -- in the aisle where this store keeps a product with exactly your words
        exists (select 1 from unnest(p.aisle_words) w where p.store_id || ':' || w = any(q2.home_aisles)) as in_home,
        coalesce(q2.qsize = any(pk.mk), false)
          or (pr.both and q2.qgrams is not null and pr.grams is not null) as same_size,   -- produce: any weight
        case when pr.both and q2.qgrams > 0 and pr.grams > 0 then q2.qgrams / pr.grams else 1 end as qty_factor,
        2.0 * (select count(*) from unnest(q2.prod_words) w where w = any(pr.words))::real
          / (greatest(1, cardinality(q2.prod_words)) + greatest(1, cardinality(pr.words))) as shared_produce,
        word_similarity(q2.q, p.name) as fuzzy,
        -- variant words in this product's NAME that aren't in yours (e.g. 'sweet' in "Sweet Potato")
        least(3, (select count(*) from unnest(coalesce(p.variants, '{}')) v
                   where v = any(p.words) and not v = any(q2.qwords)))::real as extra_vars,
        (q2.kind is not null                                       -- only checked for picked products
         and public.is_multipack(p.name || ' ' || coalesce(p.size, '')) <> q2.qmulti) as multi_diff,
        -- fresh vs frozen (frozen = in a frozen department or "frozen" in the name)
        (q2.kind is not null
         and ('frozen' = any(coalesce(p.variants, '{}')))
             <> ('frozen' = any(coalesce(q2.dept, '{}') || q2.qwords))) as frozen_diff
    ) m
    cross join lateral (
      -- Same product? Typed words: at least half of them in the name. Picked products: the names
      -- share 75% of their real words (both ways), no variant word on one side only (filler like
      -- "drink" doesn't count), the same size (within 5%, units converted; other sizes become
      -- alternatives), the same brand, no swapped words, and same multipack-ness.
      select case when q2.kind is null then m.in_name >= q2.main_min
                  -- loose produce: same words (sizes and countries aside) and a known weight, any amount
                  when pr.both and q2.qgrams is not null
                  then m.shared_produce >= 0.75 and pr.grams is not null
                       and not public.variant_words_differ(q2.real_words, pk.mk)
                       and public.leads_match(q2.lead, q2.cmp_words, p.lead_word, pk.cmp)
                       and not public.names_swap_words(q2.prod_words, pr.words)
                       and not m.frozen_diff
                       and p.words @> q2.origin
                  else m.shared >= 0.75 and not public.variant_words_differ(q2.real_words, pk.mk)
                       and public.sizes_match(q2.real_words, pk.mk)
                       and public.leads_match(q2.lead, q2.cmp_words, p.lead_word, pk.cmp)
                       and not public.names_swap_words(q2.cmp_words, pk.cmp)
                       and not m.multi_diff
                       and not m.frozen_diff
                       and p.words @> q2.origin end as ok          -- picked Egypt → must say Egypt
    ) mm
    cross join lateral (
      select
        mm.ok as is_main,
        (case when mm.ok
              then m.in_name + 0.4 * m.in_category + 0.2 * m.fuzzy - 0.6 * m.extra_vars
                   + case when m.same_size then 0.3 else 0 end      -- same size preferred
                   + case when pk.mk = q2.real_words then 0.5 else 0 end  -- identical words: always the best match
              else 0.5 * m.fuzzy - 0.1 * m.extra_vars + 0.2 * m.in_kind
                   + case when m.in_kind >= 0.5 or m.in_home then 0.6            -- same aisle first (nuts, not chocolates)
                          when m.in_kind > 0 then 0.3 else 0 end                  -- then a related aisle (Monoprix "UHT milk" for "long life milk")
                   - case when m.frozen_diff then 0.3 else 0 end
                   + case when m.same_size then 0.1 else 0 end      -- alternatives: most similar first
         end)::real as score
    ) sc
    -- Out-of-stock products are never shown, as matches or as alternatives.
    -- Alternatives must also share a product word (not just a country): no Egyptian onions for
    -- Egyptian potatoes.
    where p.in_stock
      and (mm.ok or ((m.in_kind > 0 or m.in_dept or m.in_home)          -- an aisle sharing a word with yours counts
                     and (q2.kind is null or p.words && q2.alt_words)))
  ) s
  where s.rn <= least(greatest(per_store, 1), 10)
  order by q2.idx, s.store_id, s.rn;
$$;

grant execute on function public.search_list(text[], int, text[]) to anon, authenticated;

-- ── Recalculate stored values for rows made with older rules ──────────────────────────────────
-- Fill rows made with older rules, gently: 2,000 products at a time with a short pause between
-- batches, so searches keep working while it runs (~94k products take a few minutes). Only batches
-- that still have old rows are run, so this does nothing (and takes no time) once everything is current.
-- Each generated statement runs on its own (psql \gexec), so each batch is saved as it finishes.
set statement_timeout = 0;
select format(
         'update public.products set
            words = public.name_words(name),
            aisle_words = public.name_words(split_part(coalesce(category, %1$L), %2$L, 2)),
            variants = public.product_variants(name, category),
            plain_base = public.product_plain_base(name, category, size),
            dept_words = public.name_words(split_part(coalesce(category, %1$L), %2$L, 1)),
            match_key = array_to_string(public.match_key_words(public.name_words(name)), %3$L),
            lead_word = public.lead_word(name),
            match_version = public.match_rules_version()
          where id >= %4$s and id < %5$s
            and match_version is distinct from public.match_rules_version()',
         '', ' / ', ' ', lo, lo + 2000),
       'select pg_sleep(0.5)'
from generate_series((select coalesce(min(id), 0) from public.products),
                     (select coalesce(max(id), 0) from public.products), 2000) as lo
where exists (select 1 from public.products
              where id >= lo and id < lo + 2000
                and match_version is distinct from public.match_rules_version())
\gexec
-- Tidy up after rewriting rows (quick when there's nothing to do) and refresh the planner's statistics.
vacuum (analyze) public.products;
reset statement_timeout;
