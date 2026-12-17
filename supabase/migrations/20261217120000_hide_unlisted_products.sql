-- Hide products Rafeeq no longer lists (owner's decision, 2026-12-17).
-- The second full refresh (2026-12-14 → 2026-12-17) re-priced every product except 45; those still
-- carry their November price. The owner checked 4: all still sold in the store, and the 2 prices that
-- could be compared had changed (UFC Coconut Water 1L 10.75 → 10.00, Philadelphia Cream 180g
-- 11.00 → 10.50). We can't refresh them, so hide them like out-of-stock products (32 were visible).
-- If Rafeeq lists one again, the next refresh uploads it with a new price and marks it in stock.
-- Prices approved on /admin are left alone.
-- Safe to re-run: it only touches rows from before the refresh that are still marked in stock.
update public.products
   set in_stock = false
 where source = 'rafeeq'
   and scraped_at < '2026-12-14 15:00:00+00'
   and price_fixed_at is null
   and in_stock;
