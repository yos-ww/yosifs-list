-- Give the scraper's login (service_role) up to 2 minutes per query. After every upload the scraper
-- runs hide_price_outliers(), which checks all ~124k products and took longer than Supabase's default
-- limit (about 8 s): every slice of the 2026-12-14 refresh failed there, and the refresh un-hid the
-- wrong prices (e.g. Al Meera's QAR 297 tuna). Only the scraper uses this login; shoppers' searches
-- (anon, authenticated) keep their 6 s limit. Free; nothing else changes.
-- Safe to re-run.
alter role service_role set statement_timeout = '120s';
notify pgrst, 'reload config';   -- the API picks up the new limit straight away
