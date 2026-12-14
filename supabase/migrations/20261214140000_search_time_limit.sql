-- Give searches more headroom: the website's role (anon) may run a query for up to 6 s (Supabase's
-- default is 3 s). Warm searches take 0.4–1.4 s, but the first one after a quiet spell took 2.1–2.7 s,
-- and one dropdown search hit the 3 s limit (2026-12-14). Free; nothing else changes.
-- Safe to re-run.
alter role anon set statement_timeout = '6s';
alter role authenticated set statement_timeout = '6s';
notify pgrst, 'reload config';   -- the API picks up the new limit straight away
