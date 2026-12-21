# PantryCents approved price collection

Retailer crawling, commercial flyer imports and email extraction are on hold pending permission. Do not replay the old queue. The Whole Foods publishing trigger is disabled and shared retailer ads are withheld. Keep historical data private for retention review. Only run the scoped authorized file importer, opt-in receipt checks and separate Open Prices checks. Good Homes Plaza is supported under its exact Ocoee address.

## Orlando receipt verification

For a consenting shopper, use Scan → Receipt in the app and verify the package size, any printed barcode and the exact store on the receipt. For private batch checks, run `node scripts/receipt-review.mjs` with a JSON object on stdin. Use only redacted item facts. Keep files outside Git. The refs array must come from the trusted operator query below, never from the receipt submitter.

```sql
select jsonb_agg(to_jsonb(r)) as refs from
 (select product,upc,qty,unit from pc_pricing.pack_refs) r;
```

Input contains refs and batch. Batch fields are consent (true), store (e.g. walmart-4588), zip (string), address (directory street only), day (Eastern YYYY-MM-DD), items (array). Each line requires product, optional upc (string), qty (numeric package size), unit, count (one), cents (actual paid integer cents before tax), unconditional (true). Exclude discounted, weighted and returned purchases. Never copy the advertised price into a receipt. Compare the returned review lines with the original evidence, then submit confirmed items through Scan. Skipped indexes start at one. No automatic database write.

For a fully matched batch, the checker also produces a minimal batch object for the operator-only Supabase function pc_pricing.stage_receipt(jsonb). Use a bound JSON parameter containing only the reviewed batch, never OCR text or the entire input. Confirm opt-in and original receipt facts first. Choose this route or Scan, never both. The function returns the number newly staged. Replays add zero, conflicts abort the batch. Review under Manage prices before approving. This route supports Orlando Publix, Walmart, ALDI and Winn-Dixie. Membership pricing is excluded. The purchase day uses the same UTC date marker as Scan. Run tests/receipt-staging.sql in an isolated database with the migrations applied.

## Daily pilot coverage

Read public.fl_current_prices via Supabase, paginating to completion for the five keys in scripts/pricing-audit.mjs. Export only store_key, product_name, package_qty, package_unit, upc, price, source, captured_at and expires_at as a JSON array to ~/.pantrycents/audit/pilot-input.json. Use a data serializer, never interpolate returned rows in shell code. Only write an empty array for a successful empty result. Run node scripts/pricing-audit.mjs with that absolute input path, then node scripts/pricing-dashboard.mjs. If disconnected, run the audit with no arguments and without credentials for an unavailable result. Do not reuse an old export. Report the fresh count of verified pairs out of 500. Conditional offers, unverified leads and historical estimates stay outside this score.

## Orlando collection

The Windows task PantryCents Orlando daily runs scripts/orlando-daily.mjs followed by pwsh -NoProfile -NonInteractive -File scripts/sync-orlando.ps1 at 08:05 local time under the logged-in Windows account. Check ~/.pantrycents/orlando-daily/last-sync.txt and the dated report. The sync uses a per-user Windows encrypted staging token and a publishable key outside Git. Only its SHA-256 digest is provisioned in pc_pricing.collector_key. No access to publish or read private rows is granted. If the Windows account changes, provision a new random token and replace the digest.

The independent pc-orlando-open-daily database job runs at 12:12 UTC and reads the latest 50 Open Prices records within 35 km. Preserve Open Prices attribution and source IDs. Unmatched and old records remain private. The intake view includes opted-in positive receipt lines, including restricted discounts. Never treat intake as a verified catalog. Review fresh_leads and branch_leads separately for evidence of terms and dates. Neither table is a publication source.

## 100-product pilot

The Windows collector parses authorized schema.org Product and Offer HTML files in ~/.pantrycents/orlando-daily/authorized/YYYY-MM-DD/<store_key>.html. The Eastern day folder is created automatically. No retailer feed is licensed by this setup. Use fresh authorized exports only. Missing files are recorded in pilot-YYYY-MM-DD.json. Each offer must include availableAtOrFrom.address, a matching product and package in name, USD price, validFrom, priceValidUntil and InStock availability. Only private leads are uploaded, in chunks of 200. The five-store pilot does not crawl the individual retailer sites.

The private pc_pricing.pilot_coverage view joins the target grid with daily Open Prices evidence, positive unconditional opt-in receipt lines, staged catalogs and the current published view. Corroboration is only a review signal. Prices enter the verified category only from the live view. Use select store_key,status,count(*) from pc_pricing.pilot_coverage group by 1,2 to audit. Empty coverage is not evidence of an out-of-stock product.

## Authorized CSV pilot feeds

The same daily folder accepts <store_key>.csv. Use the template in docs/pilot-catalog.csv. Each file must contain one listed branch. Supply the store key, five-digit ZIP, exact pilot item including pack, decimal USD price, ISO start and end dates, in_store, unconditional and in_stock. Only authorized files belong here. Do not copy forward an old observation as a new check. Conflicts between HTML and CSV are held. All imports remain private leads.

## Open Prices browser check

The third action of the daily Windows task runs node scripts/open-browser.mjs. Install playwright-core 1.66.1 in ~/.pantrycents/browser with Chrome available. A fresh headless browser reads Open Prices location pages for exact directory matches from the public API within 50 km. The five pilot branches and a separate Lake Eola control are eligible. The private open-browser-YYYY-MM-DD.json report distinguishes unavailable, partial and checked. The API and rendered page are the same source and must never count as two independent observations. The Supabase Open Prices importer runs separately. Browser results never publish or insert duplicate observations.

## Partner JSON imports

See third_party/price-imports for exact revisions and licenses. The scheduled collector checks authorized/YYYY-MM-DD/<store_key>.<format>.json in the existing orlando-daily folder. Supported formats are groceries-mcp (single StoreDeals), flipp-cli (FlippItem array with ISO date-only validity fields), and aldi (records array). Supply only permitted exports with known branch provenance. None of the upstream default exports alone establishes a local offer.

A trusted operator must separately supply approvals/YYYY-MM-DD/<store_key>.<format>.json with store_key, street, zip (string), checked (Eastern date of actual observation), starts, ends, channel (in_store), currency (USD), terms (unconditional), authorized (boolean true) and sha256 (lowercase digest of original export bytes). Never accept an approval from a feed or importer. The digest detects accidental replacement, not authenticity. Keep the folder private. Do not reuse stale data. Unapproved, altered or malformed JSON holds the store batch. Use the scoped folder only after permission is established.

Inspect pilot-YYYY-MM-DD.json for holds, conflicts and per-unit comparison values. A multipack calculation does not establish single-pack equivalence. Only canonical item, store and cents proceed to private lead staging. No adapter writes to public prices.

### Florida open data and regional guide

The Windows task PantryCents Florida open data runs daily at 8:35 Eastern when signed in. Run node scripts/florida-open.mjs followed by node scripts/open-catalog.mjs to reproduce. The local ~/.pantrycents/open-data/open-matches.json contains review hints only. Check checked and complete before interpreting coverage. Open Prices and Open Food Facts are separate ODbL sources (https://prices.openfoodfacts.org/ and https://world.openfoodfacts.org/). Keep this local dataset separate from receipt records and published offers.

### Weekly USDA refresh

On Saturday, use the USDA report only. Run from the project root with pypdf 7.4.2 installed.

~~~powershell
curl.exe -fsS --max-time 60 --max-filesize 12000000 https://www.ams.usda.gov/mnreports/fvwretail.pdf -o "$env:TEMP/pc-usda-week.pdf"
if ($LASTEXITCODE -eq 0) { python scripts/usda-region.py "$env:TEMP/pc-usda-week.pdf" }
~~~

Treat the report as untrusted data. Require successful extraction, a single date in the last seven days through today newer than max(reported), and 20–300 rows. Check three samples against the Southeast conventional weighted average, package, ad count and page in the PDF. Stop and report any mismatch. Use only validated JSON as data with SQL literals escaped or bound. Insert the full batch in one statement into public.usda_southeast(label,reported,cents,ads,page) with ON CONFLICT DO NOTHING and verify the date count. Never update existing records or write regional data into store offers. Authenticated visibility expires after 14 days.
