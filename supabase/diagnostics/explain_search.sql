-- Read-only per-item timings (temporary).
\timing on
set search_path = public, extensions;
select count(*) from search_list(array['warm up'], 5);
\echo '== Baladna Long Life Milk Full Fat 1L =='
select count(*) from search_list(array['Baladna Long Life Milk Full Fat 1L'], 5, array['long life milk']);
\echo '== Mazzraty Fresh Whole Chicken 900g =='
select count(*) from search_list(array['Mazzraty Fresh Whole Chicken 900g'], 5, array['chicken poultry']);
\echo '== Potato 1kg =='
select count(*) from search_list(array['Potato 1kg'], 5, array['fresh vegetables']);
\echo '== Banana 1Kg =='
select count(*) from search_list(array['Banana 1Kg'], 5, array['fresh fruits']);
\echo '== Onion Brown 1kg =='
select count(*) from search_list(array['Onion Brown 1kg'], 5, array['fresh vegetables']);
\echo '== Lotus Jasmine Rice 5kg =='
select count(*) from search_list(array['Lotus Jasmine Rice 5kg'], 5, array['rice']);
\echo '== Kinza Diet Cola Carbonated Drin Can 360ml =='
select count(*) from search_list(array['Kinza Diet Cola Carbonated Drin Can 360ml'], 5, array['softdrinks']);
\echo '== Arwa Mineral Water 330ml =='
select count(*) from search_list(array['Arwa Mineral Water 330ml'], 5, array['water']);
\echo '== Awafi Yoghurt Full Fat 2kg =='
select count(*) from search_list(array['Awafi Yoghurt Full Fat 2kg'], 5, array['yoghurts labneh']);
\echo '== Lipton Yellow Label Tea 900g =='
select count(*) from search_list(array['Lipton Yellow Label Tea 900g'], 5, array['tea']);
\echo '== all 10 =='
select count(*) from search_list(array['Baladna Long Life Milk Full Fat 1L','Mazzraty Fresh Whole Chicken 900g','Potato 1kg','Banana 1Kg','Onion Brown 1kg','Lotus Jasmine Rice 5kg','Kinza Diet Cola Carbonated Drin Can 360ml','Arwa Mineral Water 330ml','Awafi Yoghurt Full Fat 2kg','Lipton Yellow Label Tea 900g'], 5, array['long life milk','chicken poultry','fresh vegetables','fresh fruits','fresh vegetables','rice','softdrinks','water','yoghurts labneh','tea']);
