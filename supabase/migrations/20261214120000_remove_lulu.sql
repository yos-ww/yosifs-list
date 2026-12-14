-- Owner's decision (2026-12-14): take Lulu off the site for now.
-- Why: Rafeeq's Lulu prices are mostly out of date (owner's check against Lulu's own site:
-- 2 of 10 right, see docs/price-check.md), and there is no allowed fresher source
-- (Lulu's site blocks scripts; its terms need written permission; see docs/scraping-notes.md).
-- Removes the Lulu store and its products (cascade). Old reports about Lulu keep their text
-- but lose the store link (on delete set null).
-- This file re-runs on every migration, so delete it before ever adding Lulu back.
delete from public.stores where id = 'lulu';
