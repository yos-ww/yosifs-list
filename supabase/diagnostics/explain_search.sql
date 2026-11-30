-- Read-only timings for search functions (run by the temporary "Diagnose database" Action).
\timing on
set search_path = public, extensions;
\echo '== rows matching the dropdown pre-filter for short inputs =='
select count(*) as mi_hits from products where in_stock and ('mi' <% name or name ilike '%mi%');
select count(*) as mil_hits from products where in_stock and ('mil' <% name or name ilike '%mil%');
select count(*) as mi_word_start from products where in_stock and name ~* '\mmi';
\echo '== timings (anon has a 3 s limit) =='
select count(*) as suggest_mi from suggest_products('mi', 12);
select count(*) as suggest_mil from suggest_products('mil', 12);
select count(*) as suggest_milk from suggest_products('milk', 12);
select count(*) as suggest_ch from suggest_products('ch', 12);
select count(*) as suggest_po from suggest_products('po', 12);
select count(*) as pick_milk from pick_product('milk');
select count(*) as pick_chicken from pick_product('chicken');
select count(*) as list10 from search_list(array['milk','eggs','rice','bread','chicken','tomatoes','olive oil','sugar','tea','water'], 5);
\echo '== plan: name ~* word-start regex =='
explain analyze select count(*) from products where in_stock and name ~* '\mmi';
