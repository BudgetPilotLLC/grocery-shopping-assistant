# PantryCents | Orlando grocery pricing plan

**Planning baseline · December 18, 2026**
**Decision to test** — Can a shopper in west Orlando compare a complete shopping list at two nearby stores using recently verified, comparable prices?

Start with receipts and retailer-authorized data. Use advertisements to discover offers and identify missing prices. Expand only after we can show what a basket costs and where the evidence came from. Keep Supabase Free as the production backend. No home server, paid data contracts, new loyalty accounts or shelf-label scanner.

## What we have

- The [Florida pilot](docs/florida-prices.md) lists 59 Orlando locations across five chains. These are directory entries. Measure current verified prices separately.
- iPhone receipt and barcode capture, opt-in price contributions and private admin review already exist. Keep them. Add digital receipt imports to the same review flow.
- The [ad procedure](docs/weekly-ads.md) and [queue](scripts/ad-queue.mjs) cover weekly and multiweek offers. The Thursday 10 a.m. device job depends on the computer, mailbox access and Supabase connectivity. The Gmail label is a routing rule. A successful run from an actual message through to private review still needs verification.
- The [basket service](docs/basket-compare.md) currently compares prices supplied by the app. It already distinguishes partial totals. The server needs to resolve verified offers before making a verified price claim.
- The roadmap is internal. Keep it outside the public website. All timelines, sample sizes and thresholds below are planning targets. Retailer approvals have no assumed delivery dates.

## First test market

Use Walmart 4588 and ALDI on N John Young Parkway in 32808, plus Walmart 4425 in 32818. Verify current addresses and store operations first. Track Sam’s Club 6218 separately until membership eligibility and pack comparisons are supported. Add a nearby Publix and Winn-Dixie after address verification and a usable source for each.

Start with 50 frequently purchased items across dairy, eggs, bread, dry goods, frozen foods, beverages and household staples. Choose ordinary fixed-size packages. Include branded UPCs and separate store-brand alternatives. Define ten five-item test baskets before collecting prices. Three stores × 50 items gives 150 target pairs. Show which pairs are unstocked, unknown or stale, without silently shrinking the denominator.

## Delivery sequence

| Target | Deliverable | Evidence required before moving on |
| --- | --- | --- |
| Days 1–3 | Baseline and source permissions | Reconcile the live store directory, inventory current prices and source permissions, record the 150 pairs, and test a clean database migration and rollback. |
| Week 1 | Shared collector and ad intake | Replay the same batch twice without duplicates. Verify one permitted circular from source through private review. Simulate a missed Thursday, disconnected Supabase, source changes and an expired ad. |
| Week 2 | Digital receipt import | Import photos, screenshots and PDFs through the iOS share sheet. Review 30 consented or synthetic receipts across at least three formats. Verify nothing leaves the phone before opt-in. |
| Week 3 | Product matching and price validation | Test at least 100 labeled product pairs, including deceptive sizes and store brands. Require zero incorrect automatic matches in that set. Route uncertain pairs to review. |
| Week 4 | Admin coverage and basket integration | Validate two-device sync, admin-only access, expiry and complete versus incomplete totals. Independently recalculate all ten baskets in integer cents. |
| Weeks 5–6 | Private TestFlight trial | Observe two weekly refresh cycles. Compare predicted totals to actual qualifying purchase prices, record time spent reviewing and decide whether to expand. |
| Weeks 7–12, conditional | Merchant feeds and wider coverage | Add a merchant CSV or authorized POS integration. Expand to 10 stores × 100 items, then toward 50 × 500 and up to ten retailers only as quality and capacity allow. |

Run partnership work concurrently from day one. If approvals are delayed, continue with eligible receipt data and simulated connector tests. Never insert demo prices into live comparisons.

## How collection works

1. **Register each source.** Record operator, contact, permission evidence, allowed uses, geography, channel, frequency, retention and display rules. Default to disabled for commercial import until verified. Track discovery, private review, public display and history permissions separately. Stop a connector if terms change, permission expires or the source rejects access.
2. **Build one interface for authorized sources.** Start with small merchant CSV files and the existing ad queue. Add retailer-specific adapters for approved APIs, files and authorized catalog pages. Keep credentials on the server. Use bounded batches, timeouts, backoff, per-source limits and a last-success checkpoint. Record counts, missing fields and errors without storing raw customer data. Fail closed if a page format changes.
3. **Process weekly and monthly ads.** Search only the PantryCents Ads label and ads@edgebusinessventures.com. Use promotional messages as pointers. Independently verify a permitted source, exact validity dates, market, price, unit, quantity, membership and exclusions. Never follow tracking links, ingest account messages or publish regional leads. Check long-running campaigns every Thursday and summarize gaps on the first Thursday of each month. Monitor short promotions separately when a permitted feed supports them.
4. **Handle digital receipts.** Prefer on-device OCR and a preview showing detected store, date, items and quantities. Exclude payment and loyalty identifiers, customer names, addresses, barcodes carrying transaction IDs and order numbers. Ask for confirmation on ambiguous lines, refunds, deposits, weighed goods and coupon allocations. A short receipt description alone cannot establish a UPC. Allow corrections and explicit sharing per item. Keep raw documents local. For emailed receipts, start with sharing a PDF or screenshot from Mail. Defer forwarding to a separate consented address until deletion, abuse controls and privacy disclosures are tested. Never forward user receipts to the ads alias.
5. **Normalize and match.** Store GTIN as text with check-digit validation, retailer SKU scoped to retailer, brand, variant, pack count, net contents and units. Use retailer-provided mappings or verified exact identifiers with compatible packaging. Make fuzzy and private-label matches suggestions only. Convert like units, never mass to volume without a valid basis. Calculate whole packs needed for the requested quantity. Show substitutions separately and require shopper acceptance.
6. **Store and expire.** Keep exact branch, channel, source, market, observed time, start and end, purchase conditions, USD cents and review status. Use an idempotency key per source record. Preserve independent evidence across sources. Track last verified time separately from price changes. Never extend freshness on a retry. Retain changes only as permitted. Keep the current seven-day maximum for store observations and expire earlier at the offer deadline. Use Eastern local dates for circulars. Keep long-running ad leads separate from store observations.
7. **Serve comparisons.** Resolve approved offers server-side by store, product, channel and time. Preserve the existing estimate mode and mark it clearly. Do not mix pickup, delivery, online and in-store prices. Show a missing-item count, no cheapest-store claim for partial baskets and no split savings without a complete eligible baseline. Show taxes, fees and travel exclusions. Exclude membership-only stores from ordinary comparisons until the user explicitly selects membership and the rules are implemented.

### Evidence and display rules

| State | What a shopper sees |
| --- | --- |
| Verified | Approved exact store, product, package, channel, date and unconditional price with source and last checked date. Eligible for totals. |
| Advertised | Private admin lead while permission or branch applicability is uncertain. A public promotion requires explicit rights and validated offer logic. |
| Conditional | Member pricing, minimum quantities, BOGOs and clipped coupons stay outside default totals. Personalized discounts never enter shared prices. |
| Estimated | Separate estimate, labeled with assumptions. Never count it as a verified match. |
| Stale, conflicting or unknown | Omit from live totals and flag for review. Never substitute zero or silently carry an old price forward. |

## Partnership and data acquisition track

| Source | Next move | Limit |
| --- | --- | --- |
| Walmart, Sam’s Club | Check pending support and Rakuten responses. Request sample rows for local store IDs, UPC, fulfillment channel and display rights. Review free newsletters. | Affiliate approval alone does not establish local price access. |
| Publix, ALDI, Winn-Dixie | Track existing licensing requests and check for delivery failures. Request a small approved feed or weekly file. Use ALDI alerts for discovery. | No commercial use of personal loyalty programs. Preserve private offers outside shared data. |
| Flipp | Request a sample and smallest Orlando quote if the original inquiry receives no usable terms. | Require structured product fields and written comparison rights before integration. |
| Amazon, Amazon Fresh and Whole Foods | Check the Associates support reply, reconcile the tracking tag and retest product search. Separately assess [Fresh weekly deals](https://www.amazon.com/fmc/deals?almBrandId=QW1hem9uIEZyZXNo), [Whole Foods monthly newsletter](https://www.wholefoodsmarket.com/newsletter) and [store-specific weekly sales](https://www.wholefoodsmarket.com/sales-flyer). | Keep online offers separate from physical locations. Confirm mobile, comparison, caching and tracking rules before use. |
| Kroger and open data | Use eligible Kroger locations for connector tests. Check Open Prices for new Orlando observations and Open Food Facts for product metadata. | Confirm license obligations. No stale observations in live totals. |
| Local grocers | Verify nearby locations for Bravo, Sedano’s, Key Food, Presidente, Save A Lot and Freshfields Farm. Prioritize two willing stores. Offer a small pilot with a weekly export. | Obtain merchant permission and avoid customer-level sales records. |
| Additional chains | Approach Sprouts, The Fresh Market, Target and Costco after proving the first market. | Verify local pack sizes, membership and comparison terms separately. |
| POS and coupons | Start with CSV, then assess read-only Square catalog access with merchant consent. Explore Ibotta, Fetch, Coupons.com and Shopmium for partner programs. | Treat rebates as separate optional savings. Do not subtract them from checkout totals. |

For merchant outreach request store ID, UPC or SKU, item name, brand, pack quantity and unit, regular and promotional cents, validity dates, conditions and channel. Ask about attribution, permitted retention, update frequency and revocation. Review outstanding replies weekly. Get approval before new outbound messages, agreements, subscriptions or costs.

## Operating dashboard and launch decision

Extend Scan → Manage prices. Show a store-by-category coverage grid, last successful collection per source, stale counts, oldest pending review, conflicts, unmatched receipt lines, rejected imports and reasons. Prioritize commonly requested missing items. Keep audit decisions private and test that ordinary users cannot read or modify them.

**Suggested expansion gates for two consecutive weekly checks**

- At least 120 of 150 target pairs have current verified prices. At least 8 of 10 fixed baskets are fully comparable at two stores.
- At least 95% of 50 independently checked eligible lines agree within one cent. Count and investigate all misses. No wrong-store, expired or ineligible offers in test totals.
- No personal data in shared rows, logs or exports. Verify opt-out, account deletion behavior, permission revocation and non-admin denial before inviting more testers.
- Track review minutes per week and avoid scaling if the backlog exceeds seven days. If a gate fails, narrow the launch area or improve the weak source, never weaken verification.

**Budget** — Target zero incremental subscriptions. Check actual Supabase database size, egress, function usage and storage weekly. Measure bytes per row including indexes on a sample. At 25,000 pairs, weekly refreshes imply 1.3 million checks per year before deduplication. Store current state and permitted changes, not every poll. Set internal warnings at 70% of each free quota and pause discretionary imports at 85%. No automatic upgrade. Keep shopping lists and account sync ahead of background imports.

**First implementation ticket** — Produce a read-only baseline report for the three pilot stores. Include a versioned 50-item list, source eligibility, fresh matches, missing pairs and a 10-basket fixture. Repeat the same report after each weekly collection. The first report should explicitly say when live data is unavailable.

## December 18 baseline and repeatable audit

The production Supabase Table Editor showed 0 records in public.fl_current_prices on December 18, 2026. The local empty array represents this manual count. It was not a programmatic export. Coverage was 0/150 and 0/10 baskets, accuracy unknown. Historical and queued records were outside this count.

Run `node scripts/pricing-audit.mjs --live` with PANTRYCENTS_SUPABASE_ANON_KEY and a signed-in user's short-lived PANTRYCENTS_USER_JWT provided securely via environment, or replace --live with a trusted JSON array export of that view. Optionally append the path to a reviewed JSON object mapping exact basket item names to one approved UPC-A string each. Leave unmapped products for review. No automatic brand substitutions. The report in ~/.pantrycents/audit records coverage only. Missing means no qualifying match, never an inventory assertion. The view already excludes expired rows. Accuracy still requires independent receipt checks.
