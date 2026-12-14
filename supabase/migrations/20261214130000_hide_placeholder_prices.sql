-- Rafeeq shows "QAR 999" (still marked in stock) when it has no real price, e.g. Carrefour's
-- "Ghada Sunflower Oil 1.8L". 117 products had it on 2026-12-14 (115 Carrefour, 2 Monoprix).
-- Mark them out of stock so they're hidden, like every out-of-stock product (owner's rule).
-- The scraper now does the same on every run (scrapers/rafeeq.py, PLACEHOLDER_PRICE).
-- Safe to re-run: it only touches rows still marked in stock.
update public.products
   set in_stock = false
 where source = 'rafeeq'
   and price_qar = 999
   and in_stock;
