# Yosif's List: instructions for AI

A free website for **Doha, Qatar**. The user types a grocery list and sees which store gives the cheapest total, shown as one receipt per store side by side.

- Full vision: `docs/vision.md` (the original is the `.docx` in `docs/`)
- Build order and phases: `docs/roadmap.md`
- Next.js 16 rules: `AGENTS.md`. **Read the bundled docs in `node_modules/next/dist/docs/` before using a Next.js API**, because they have changed from older versions.

## Current phase
**Phase 4: full Rafeeq scrape done** (2026-11-26 → 2026-11-30, 16 slices; 124,223 products in the database). Search was rewritten afterwards to stay fast at this size (`20261130120000_fast_search.sql`; anon role has a 3 s statement timeout). The owner verified prices (17/19 exact vs store sites; see `docs/price-check.md`). Prices over 10× the cheapest for the same product are hidden like out-of-stock (`hide_price_outliers()`, run by the migration and after every scraper upload; owner's rule, 2026-12-14). Rafeeq's QAR 999 placeholder prices are saved as out of stock. Chains: Al Meera, Carrefour, Spar, Monoprix. **Lulu was removed on 2026-12-14** (owner's decision: Rafeeq's Lulu prices were 2 of 10 right; see `docs/scraping-notes.md`). It comes back only with a good source, such as Lulu's written permission or a feed. To re-add it, delete `20261214120000_remove_lulu.sql` and uncomment Lulu in `scrapers/rafeeq.py`.
The nightly refresh schedule is **commented out** in `scrape.yml`; turn it on only with the owner's OK once the full run is done.
**Phase 6 built (2026-12-14):** `/admin` (owner signs in as `admin`; the account is made by hand in Supabase and granted in `20261214160000_fix_this_price.sql`), approve/reject reports, approved prices kept through refreshes, report limits. Phase 7: favicon only (owner's choice). Accounts (Phase 5) come after the soft launch. Next: soft launch to 20–50 people. Store/app outreach happens after launch, once there are numbers.
- **Database changes:** add or edit SQL in `supabase/migrations/` and push. The "Update database" Action re-runs **every** file in order with psql, so every migration must be safe to re-run (`if not exists`, `create or replace`, `drop policy if exists`). Never ask the owner to paste SQL.
- **Secrets (GitHub Actions):** `SUPABASE_SECRET_KEY` (scraper writes), `SUPABASE_DB_URL` (migrations). The publishable key and URL are public and live in `lib/supabase.ts`.
- The browser talks to Supabase directly (`lib/supabase.ts`). Search is the `search_list(queries[], per_store, kinds[])` database function; `lib/results.ts` builds the receipts. A typed word becomes one product via `pick_product(q)` (plain rules: right aisle, fresh first, variant words, pack size; see `20261130130000_smarter_matching.sql`, add words to `variant_words()` and bump `match_rules_version()`). Dropdown = `suggest_products` (3+ letters). "Same product at another store" (receipts and the dropdown's store count use the same rules): names share 75% of their real words; same brand (`leads_match()`: each name's first real word, `lead_word()`, is in the other); no swapped words (`names_swap_words()`: not allowed if EACH name has a word the other lacks, unless they're spellings of each other or a hand-kept pair in `same_meaning_words()`); `variant_words_differ()` is false; `sizes_match()` (units converted, within 5%; no size = can't tell, so it matches); multipack only matches multipack. A product with identical words always wins. Store brands (`store_brands()`: Spar, Monoprix, Al Meera, Carrefour) may match an **unbranded** product with the same name and size; one store brand never matches another store's brand (owner's call, 2026-12-14). The same product is also found in another aisle if it has all your words (Carrefour keeps nuts under "dates & dried fruits"). Alternatives ("N more"): the brand doesn't count towards shared words, and the same aisle (or the aisle where that store keeps the product) comes first. Version words (`version_words()`: long-life, UHT, light/lite, zero, free) must match too (checked at search time, no recalculation). **Loose fruit and veg** (`is_loose_produce()`) compare **per kg** (owner's choice, 2026-12-14): Al Meera's "Cucumber Jordan Approx 500g" is the same as "Cucumber 1Kg" at ×2 the price; `search_list` returns `qty_factor` and the receipt shows "≈1kg (2 × 500g)"; produce with no weight ("Per Pack", "Single Piece") is only an alternative. Typed words: a hand-kept `default_picks()` list (water, tuna, juice, chips, sugar, minced meat) wins over the plain rules. **Search words** (finding only, never matching; owner's list, 2026-12-14): `ed_word_pairs()` (slice = sliced, smoke = smoked, peel = peeled…; hand-kept because bread/breaded, salt/salted, corn/corned differ) and, when 2+ words are typed, `search_synonyms()` (mince = minced = ground; meat → beef, lamb, mutton, veal). The spelling you typed ranks first. **If these rules are ever loosened, brand is the last thing allowed to differ** (owner's rule). Changing stored columns means bumping `match_rules_version()`. The recalculation runs in batches; push it at a quiet hour (around 3 AM Doha). Live site: **https://yosifs-list.vercel.app/**. Vercel auto-deploys every push to `main` of `yos-ww/yosifs-list`.
_Update this line whenever a phase starts or finishes._

## Hard rules from the vision (don't break these)
- **Design:** minimal and black, with *Yosif's List* in a classy italic serif at the top. Products show real store photos, never icons.
- **No money:** no ads, subscriptions, affiliate links or tracking. Budget is about $10–20 a month at most, so use free tiers and **ask the owner before adding anything paid.** The owner's GitHub/LinkedIn logos (top right, `lib/site.ts`) are wanted and are not an ad. Keep them logos only, with no "by Yosif" text.
- **Scope:** Doha only, English only (Arabic later). Stores: Carrefour, Lulu, Al Meera first (Lulu paused since 2026-12-14; see above).
- **Searches never scrape live.** They read saved prices from the database.
- **Scrapers are plain scripts, never AI.** One small scraper per store, gentle request rates, run on a schedule by GitHub Actions.
- **Scraping boundaries (owner's decision; see `docs/scraping-notes.md`):** public pages only, no logins, respect robots.txt paths, at least 1 s between requests, and **never get around a block** (Cloudflare/Akamai challenges, CAPTCHAs, 403s). If a source asks us to stop, stop and remove its data.
- **No AI features in v1.** AI matching and smarter search are "later, if needed".
- **Accounts:** username and password only, no email. The only tracking is `last_login`. Accounts inactive for 1 year are deleted.

## Stack
Next.js 16 (App Router, TypeScript) + Tailwind 4 · Supabase (Postgres, Auth) · **Vercel** hosting (the owner chose it over Netlify) · Python scrapers on GitHub Actions.

## How to work with the owner
The owner is a **beginner**, so:
- Work in **small steps**. After each one, run the site (`npm run dev`) and show the result: screenshots at desktop and phone widths.
- Explain changes in plain language, with no unexplained jargon.
- When the owner must do something by hand (create an account, paste a key), give exact click-by-click steps.
- Run `npm run build` and `npm run lint` before each commit. Commit after each working step with a clear message.
- **Never commit secrets.** The repo is **public**. Keys go in `.env.local` (git-ignored), Vercel env vars or GitHub Actions secrets.
- Finish one phase and get the owner's approval before starting the next.
