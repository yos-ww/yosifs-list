-- Read-only timings (temporary "Diagnose database" Action).
\timing on
set search_path = public, extensions;
discard all;
\echo '== 6 picked products, first call in a fresh session, then repeats =='
select count(*) from search_list(array['Baladna Long Life Milk Full Fat 1L','Mazzraty Fresh Whole Chicken 900g','Potato 1kg','Banana 1Kg','Onion Brown 1kg','Lotus Jasmine Rice 5kg'], 5, array['long life milk','chicken poultry','fresh vegetables','fresh fruits','fresh vegetables','rice']);
select count(*) from search_list(array['Baladna Long Life Milk Full Fat 1L','Mazzraty Fresh Whole Chicken 900g','Potato 1kg','Banana 1Kg','Onion Brown 1kg','Lotus Jasmine Rice 5kg'], 5, array['long life milk','chicken poultry','fresh vegetables','fresh fruits','fresh vegetables','rice']);
\echo '== 15 picked products =='
select count(*) from search_list(array['Baladna Long Life Milk Full Fat 1L','Mazzraty Fresh Whole Chicken 900g','Potato 1kg','Banana 1Kg','Onion Brown 1kg','Lotus Jasmine Rice 5kg','Al Bayyad Fresh Eggs 15 pcs','Sis Raw Sugar 1Kg','Orima Sunflower Oil 1.8L','Lipton Yellow Label Tea 900g','President Butter Unsalted 400g','Awafi Yoghurt Full Fat 2kg','Carrot 1kg','Apple Royal Gala 1Kg','Tomato Roma 1kg'], 5, array['long life milk','chicken poultry','fresh vegetables','fresh fruits','fresh vegetables','rice','eggs','sugar sweeteners','cooking oil','tea','butter','yoghurts labneh','fresh vegetables','fresh fruits','fresh fruits']);
\echo '== 10 typed words =='
select count(*) from search_list(array['milk','eggs','rice','bread','chicken','tomatoes','olive oil','sugar','tea','water'], 5);
