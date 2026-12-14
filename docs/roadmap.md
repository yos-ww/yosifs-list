# Roadmap

Build order for Yosif's List. Each phase ends with something the owner can see and approve before the next one starts.

**Stack:** Next.js (TypeScript) + Tailwind · Supabase (Postgres + Auth) · Vercel hosting · Python scrapers on GitHub Actions. Free tiers only.

| # | Phase | Done when |
|---|-------|-----------|
| 0 | **Setup**: git, Next.js scaffold, public GitHub repo, Vercel deploy | A black page saying *Yosif's List* is live on a `*.vercel.app` URL ✅ [yosifs-list.vercel.app](https://yosifs-list.vercel.app/) |
| 1 | **List builder UI** (mock data): italic title, Enter adds an item with an animation, columns of 12, photo + name + ✕, `localStorage` autosave, optional `2x milk` quantities | The owner can build, remove and refresh a list on desktop and phone ✅ |
| 2 | **Results receipts UI** (mock data): one receipt per store, sorted cheapest first, cheapest highlighted, "not found" rows, alternatives arrow, swipe on phones, disclaimer footer | The full list-to-results journey works with fake data ✅ |
| 3 | **Database + search**: Supabase schema, fuzzy search, seed data. The browser calls the `search_list` database function directly (no `/api/search` route) | "milk", "eggs" and "rice" return sensible matches from the DB ✅ |
| 4 | **Scrapers**: the store sites block scripts, so one scraper reads **Rafeeq** for four chains (Al Meera, Carrefour, Spar, Monoprix). **Lulu was removed on 2026-12-14** because Rafeeq's Lulu prices were mostly out of date; it comes back only with Lulu's permission or a feed. See `docs/scraping-notes.md`. Nightly GitHub Action scrapes one of 16 slices, plus a product-count health check | Full load done ✅ (124k products, 30 Nov). Second full refresh (4 chains) started 14 Dec, about 2.7 days. Nightly schedule stays off for now (owner: the site is a LinkedIn showcase; refresh by hand). Still to do: health check, hide products Rafeeq no longer lists (owner to decide), and a Monoprix check (no price changes seen on Rafeeq, 14 Dec) |
| 5 | **Accounts + saved lists** (owner, 2026-12-14: after the soft launch): username/password (hidden made-up email in Supabase Auth), past lists, `last_login`, yearly inactive cleanup | Sign up, save, log out and in, and reload an old list all work |
| 6 | **"Fix this price"**: correction form, owner approval on `/admin`, rate limiting | A correction can be submitted, approved and shown. *Built 2026-12-14:* reports save to `reports`; the owner approves them on `/admin` (username `admin`); approved prices show on receipts with "✓ fixed by a shopper" and survive a refresh while the source still shows the old price; "not in store" hides the product for 14 days; limits of 5 reports an hour per product and 60 overall (nothing about the sender is stored). Tested live 14 Dec (report → approve → receipt shows the fix) ✅ |
| 7 | **Launch polish**: phone testing, loading/empty/error states, favicon, optional domain, "How it works" page | Ready to share. *Done:* favicon (italic "Y"). The owner chose to skip the rest before the soft launch |
| — | **After launch (once there are real visitor numbers)**: email the chains (Al Meera first) for permission or a data feed; offer **Snoonu Mart** and **Talabat Mart** a place in the comparison (as neutral extra stores, never promoted) in exchange for permission to use their data | Owner sends the emails; Claude drafts them |
| — | **Later**: more stores, AI product matching, AI scraper repair, smarter search, Arabic | Only if needed |

## Layout
```
app/page.tsx              list builder
app/results/page.tsx      receipts
app/components/           ListBuilder, Receipts, ReportDialog, ...
lib/                      Supabase calls, list storage, receipt building
supabase/migrations/      SQL schema and search functions (all safe to re-run)
scrapers/rafeeq.py        the one scraper (all chains, via Rafeeq)
.github/workflows/        scrape.yml, migrate.yml (cleanup-inactive.yml comes in Phase 5)
docs/                     vision, roadmap, scraping notes, price check
```
