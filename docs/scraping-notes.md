# Scraping notes

What each source's **robots.txt** and **terms of use** say about automated access, checked on **2026-11-26**. Re-check before building each scraper, because sites change these.

**Owner's decision (2026-11-26):** go ahead and scrape public prices for this free, non-commercial tool, **including the delivery apps whose terms forbid it** (the owner accepts the terms-of-use risk). **Stop immediately for any source that asks us to.**
**Fixed rules for every scraper:** public pages only (no logins); gentle pacing (at least 1 s between requests, weekly runs); respect robots.txt paths; **never get around a block** (Cloudflare/Akamai challenges, CAPTCHAs, 403s). A block is treated as a "no".

## Summary

| Source | robots.txt (for general bots) | Terms on scraping | Simple-script access today | Notes |
|---|---|---|---|---|
| **Lulu** (gcc.luluhypermarket.com/en-qa) | Allowed, except `/search/`, `/api/`, cart, account, login, compare. `Crawl-delay: 1` | **Unknown** (terms page returns 403 to scripts) | robots.txt OK; terms page 403 | Qatar sitemap: `/en-qa/sitemap.xml`. Don't use `/api/` or `/search/`. |
| **Al Meera** (almeera.online → almeera.com.qa) | No robots.txt (404), so no stated rules | **Unknown** (JavaScript-only site, terms not found) | Homepage loads (JS shell) | Data likely comes from a JSON API the app calls; check it in Phase 4. |
| **Carrefour** (carrefourqatar.com/mafqat) | Couldn't read (Akamai returns a blank page) | **Unknown** (site timed out / blank) | **Blocked** (Akamai bot protection) | Per our rules, can't be scraped by a simple script. Look for another source or ask permission. |
| **Talabat** (talabat.com/qatar) | Couldn't read (Cloudflare "you have been blocked") | **Unknown** (terms page 403) | **Blocked** (Cloudflare) | Lists Al Meera and other hypermarkets, but out of reach under our rules. |
| **Snoonu** (snoonu.com) | Allowed (`Allow: /`); blocks AI crawlers only | **Explicitly prohibited** without written permission | OK | §5.4(k): no "robot, spider, web crawler… to scrape, copy, or monitor"; §5.4(m): no "systematic retrieval of data". Qatar law (§23). |
| **Rafeeq** (gorafeeq.com) | Allowed except `/api/`, basket, checkout, login, profile; blocks AI crawlers | **Explicitly prohibited** | OK | §V.8(ii): no "page-scrape, robot, spider or other automatic device… to access, acquire, copy or monitor". Has large public grocery sitemaps (`/sitemaps/grocery/…`). |
| **Keeta** (keeta.com) | Allowed (`Allow: /`) | **Explicitly prohibited** on keeta.com | OK | But keeta.com's terms are a US documentation site (Wyoming law); no Qatar-specific terms found. |

## Access check, 2026-11-26 (plain requests from the owner's Mac in Doha)
- **Lulu's own site is fully blocked too.** Its homepage, sitemap and terms all return Cloudflare's "Sorry, you have been blocked" (403). Only robots.txt loaded. That means **all three chains' own sites (Carrefour, Lulu, Talabat) block scripts.** Off-limits under our rules.
- **Al Meera's own site** (almeera.com.qa) is a JavaScript app; its data comes from an API we haven't looked at yet.
- **Rafeeq is the best source found so far:**
  - Public grocery page (`/en/home/grocery`) lists **Al Meera** (`al-meera-21327`), **Carrefour** (`carrefour-30689`), **Lulu Hypermarket** (`lulu-hypermarket-25809`), **Spar** (`spar-19881`), Ansar Gallery, City Hypermarket and more. Chains have several branch IDs (e.g. `lulu-hypermarket-24037` in the sitemap).
  - 23 public grocery sitemaps (`/sitemaps/grocery/sitemap_N.xml.gz`, ~25 MB each) list URLs as `/grocery/<store>/<category>/<subcategory>/<product>-<sku>`. Seen: Lulu ~4,400 URLs (sitemap_23), Monoprix ~80,000 (sitemap_18).
  - **Each product page has schema.org `Product` JSON-LD** with name, image, `offers.price` (QAR), availability and SKU. That's clean, structured data, so no layout scraping is needed.
  - Store pages load products through `/api/`, which robots.txt disallows, so **don't use the API**. Use sitemap → product pages only.
  - Cost: ~1 request per product. At 1 req/s, ~4,000 products ≈ 70 min per store per week, which fits GitHub Actions' 6-hour job limit.
- **Snoonu** has public product sitemaps (`/marketplace-products-N.xml`, 50,000 URLs each). Still to check: which stores they belong to, and whether product pages include prices.
- **Caveat:** prices on delivery apps can be higher than shelf prices. Show "Prices from Rafeeq" style labels, and compare against a few real receipts.

## More sources checked, 2026-11-26 (quick look, a few pages each)
- **Store websites directly:** Carrefour and Lulu block scripts (Akamai/Cloudflare), so they're off-limits. **Spar**'s old shop (sparqatar.shop) no longer resolves; Spar Qatar looks app-only. **Al Meera**'s site (robots: "allow all") loads prices from an internal data service (`api.ecom.almeera.com.qa`) that needs a vendor ID from the site's code. Using it without permission was **stopped by the safety check** as possible unauthorized access; we treat it as needing Al Meera's permission.
- **Snoonu:** product pages are public and have JSON-LD with **price and seller** (one seller per product page). Most sellers seen were small supermarkets with higher prices (e.g. Nescafé Classic 95g at 21.50 vs 15.50 at Carrefour), but **Carrefour does sell on Snoonu** (seller "Carrefour"). The sitemaps have no store info, so finding chain listings means visiting ~50k product pages. Possible second source later; not a quick win.
- **Keeta:** keeta.com is a different company (payments tech). The delivery app's site, keeta-global.com, lists **only restaurants** for Qatar (no groceries). Not usable.
- **Clean options:** ask stores for permission or a data feed (Al Meera most promising), and crowdsourced corrections on our site.

## Lulu: terms and access, re-checked 2026-12-01
- **Access:** Lulu's Qatar homepage, `/en-qa/sitemap.xml` and terms page still return Cloudflare's "Sorry, you have been blocked" (403) to scripts. robots.txt (gcc.luluhypermarket.com) allows product pages for `User-Agent: *` with `Crawl-delay: 1`, but the firewall blocks scripts anyway. **Any crawler that gets through (headless/real browser, rotating IPs, challenge solving) would be getting around a block.** Off-limits under our rules, and the clearest case of access "without right" under Qatar's Cybercrime Law No. 14 of 2014 (Art. 3: "whoever intentionally accesses without right, by any method…"; up to 3 years and/or QAR 500,000).
- **Terms (owner pasted the Qatar T&Cs, 2026-12-01):**
  - **4.1:** site content is "protected by copyright, trademarks, database and other intellectual property rights". You may view it and store it on disk "(but not any server or other storage device connected to a network)" for "your own personal, non-commercial use". You "may not otherwise reproduce, modify, copy or distribute or use for commercial purposes any of the materials or content … without written permission from luluhypermarket.com."
  - **5:** don't infringe their "database" rights; don't "circumvent any technical measures we use to provide the services".
  - No explicit robots/scraping clause; no governing-law clause in the text.
- **What it means:** copying Lulu website prices into our database and publishing them (even by hand, via a browser helper) breaches 4.1 without **written permission**. Prices are "mere data" under Qatar copyright law (Law 7/2002 Art. 4(3)), so the risk is contractual, not criminal, but it's still a clear no from Lulu. **In-store shelf prices are not website content**, so visitor corrections ("Fix this price") and in-store checks are fine.
- **Plan:** (1) ask Lulu for written permission or a feed (4.1 names this route; contact: customerservice@luluhypermarket.com); (2) label Lulu's receipt meanwhile; (3) Phase 6 in-store corrections. Rafeeq's Lulu data is stale (owner check: 2 of 10 right, see `docs/price-check.md`).
- **Decision (2026-12-14): Lulu removed from the site.** Labelling wasn't enough: a price that's right 2 times in 10 could crown Lulu "cheapest" by mistake. The Lulu store and its products were deleted (`supabase/migrations/20261214120000_remove_lulu.sql`), and Lulu is commented out of the scraper's chain list. **Lulu comes back only with a good source:** Lulu's written permission or a feed (step 1 above), or enough in-store prices from Phase 6. To re-add it, delete that migration file and uncomment Lulu in `scrapers/rafeeq.py`.
- **Is Rafeeq still updating? (checked 2026-12-14):** yes. 30 popular products sold at all 4 chains (124 listings) were re-read: 13 prices had changed since 26–29 Nov (Al Meera and Spar most; Carrefour 3; Monoprix 0). Details in `docs/price-check.md` round 3. The "July" date people see is the sitemap date below, not the prices.
- **Lighter scraping (2026-12-14):** the scraper asks for compressed pages (`Accept-Encoding: gzip`): about 35 KB per page instead of 194 KB. Same data. We don't disguise the scraper (no browser imitation, no rotating IPs or proxies): staying identifiable lets a source tell us to stop. Rafeeq sends no ETag or Last-Modified, so "only fetch what changed" isn't possible.
- **Side note (checked 2026-12-14):** all 23 of Rafeeq's grocery sitemaps, for every store, were last changed on 29 Jul 2026, so the sitemap date says nothing about one chain. Prices come from the product pages, which are built fresh on each visit. The evidence against Lulu is the owner's price check, not the sitemap date. Products added to any store after 29 Jul aren't in the sitemaps, so we can't see them.
- Not legal advice. A Qatar-qualified lawyer is the way to be certain if the project ever becomes commercial.

## What this means for Phase 4
1. **Main source: Rafeeq** (sitemap → product page JSON-LD) for Al Meera, Carrefour, Spar and Monoprix, all from one scraper. (Lulu was removed 2026-12-14; see above.)
2. **Check next:** Al Meera's own app API, and whether Snoonu's product pages include prices and which stores they cover. These are backups and cross-checks.
3. Rafeeq's and Snoonu's terms forbid scraping; the owner has accepted that risk. Asking them for written permission is still a good idea, since both say "unless … permission in writing".
4. Prices on delivery apps can differ from in-store prices. Label the source.

## Permission requests (to do)
A short, friendly email to each source: free, no ads, non-commercial, weekly gentle updates, links back to them, happy to stop on request. Track replies here.

| Source | Contact | Sent | Reply |
|---|---|---|---|
| Carrefour Qatar | carrefourqatar@mafcarrefour.com (help-center contact) | | |
| Snoonu | customer.support@snoonu.com (App Store listing) | | |
| Rafeeq | via gorafeeq.com | | |
| Lulu, Al Meera, Talabat, Keeta | to find | | |

## Deferred: before the next full scrape
The Dec 2026 refresh used a quick fix: the scraper's login gets up to 2 minutes for the step that hides wrong prices (10× the cheapest for the same product). That's enough for one-off refreshes. Before scraping regularly, do these, in this order:

1. Investigate the 10× prices. List every hidden price and check it against its Rafeeq page. Suspected cause: cartons listed under a single item's name (e.g. Al Meera California Garden Light Tuna 185g at QAR 297 ≈ 48 cans). Keep cartons hidden; don't guess per-item prices. Only check Al Meera's own site by hand unless its terms allow scripts.
2. Add a "price flagged as wrong" flag the scraper can't overwrite. Today, marking a product in stock unhides flagged prices. The flag lifts only when the store's price changes, and the new price is checked again.
3. Check only products saved in each slice (plus their matched products), not all 124k. Keep the full check in the database update job as a backstop.

Also still open: the anonymous no-results search log, and a keep-warm ping for the ~3 s first search.
