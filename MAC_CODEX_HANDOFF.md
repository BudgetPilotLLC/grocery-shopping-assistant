# PantryCents Mac Codex Handoff

This file is for starting a fresh Codex session on a Mac with enough context to continue building PantryCents without needing the original conversation.

## Project Snapshot

- App name: `PantryCents`
- GitHub account: `BudgetPilotLLC`
- Main repo: `https://github.com/BudgetPilotLLC/grocery-shopping-assistant`
- Public project site: `https://budgetpilotllc.github.io/grocery-shopping-assistant/`
- Root GitHub Pages site: `https://budgetpilotllc.github.io/`
- Local Windows source path used by the first Codex instance: `Grocery Shopping Assistant`
- Budgeting app name reserved for the separate product: `FlowMint`

PantryCents is a grocery shopping assistant. It reads a grocery list, matches items to a product catalog, compares store baskets, and shows price-per-serving estimates. It is currently a local prototype with static/sample data and a public affiliate/approval site.

## Current Architecture

```text
app/
  amazon_creators.py Server-only Amazon Creators API OAuth/SearchItems adapter.
  parser.py       Parses grocery list text into structured items.
  pricing.py      Matches grocery items to catalog offers and computes basket totals.
  product_search.py Catalog-backed generic/specific product search API helpers.
  product_search_cache.py Bounded memory and optional service-only Supabase search cache.
  security.py     Production config validation, Supabase token verification, rate limiting, and request-boundary helpers.
  usda_food_data.py Server-only USDA FoodData Central branded-food discovery adapter.
  server.py       Python stdlib HTTP server and JSON API.
web/
  index.html      Account-gated browser app with public information links.
  app.js          Supabase auth, cloud checklist, and comparison logic.
  styles.css      Browser app styling.
  info.css        Shared styling for public browser information pages.
  about.html, privacy.html, support.html, terms.html
data/
  grocery-list.txt Sample grocery list.
  catalog.csv      Sample/manual catalog, not live pricing.
docs/
  index.html      GitHub Pages marketing/affiliate approval page.
  recommendations.html Starter affiliate recommendation page.
  about.html, privacy.html, support.html, terms.html Public information pages.
  backend-auth-roadmap.md Supabase, auth, product search, and secure data roadmap.
  credential-checklist.md Supabase/auth/store API credentials needed from the user.
  store-api-integrations.md Live store/provider REST API integration notes.
  security.md     Implemented security baseline and remaining launch checks.
  cloudflare-deployment.md Historical tunnel proposal (superseded).
  *.md            Provider, Docker, OneDrive, Apple Shortcuts notes.
supabase/
  migrations/     Applied PantryCents Supabase migrations.
  README.md       PantryCents Supabase project notes.
tests/
  test_parser.py
  test_pricing.py
```

The project intentionally has no Python package dependencies right now. It uses only the Python standard library.

The iOS app has an on-device product search helper in `PricingEngine.searchProducts(...)` and now merges it with backend results when Settings is in `BudgetPilot` connection mode with a valid backend URL. The Add Item field waits 1.1 seconds after typing before calling `/api/products/search`, preserving a local-first fallback. The backend adds USDA FoodData Central branded-food matches with product names, brands, packages, UPCs, and FDC IDs. USDA results are labeled `USDA catalog`, accept a missing price, and never claim store price or availability. Live store API prices continue to rank ahead of discovery and sample-catalog rows. The server also serializes Amazon catalog calls at just under one request per second.

USDA discovery is enabled in the gitignored local `.env` with a production data.gov API key. A live `cheerios` request and signed-in simulator render were successful on August 25, 2026: the app showed the generic `Any brand` row followed by branded USDA package choices. Product discovery now has a 24-hour bounded memory cache and a persistent Supabase tier. Cache keys are SHA-256 hashes; raw grocery searches are not persisted. A live repeated `honey nut cheerios` request improved from about 1.01 seconds to 0.003 seconds with identical results. After replacing `DEMO_KEY`, a fresh `kashi go cinnamon crisp` request returned three products with no provider errors and wrote the result to Supabase. The current backend suite has 70 passing tests.

Migration `20260825151951_add_product_search_cache.sql` is live in the dedicated PantryCents project. `public.product_search_cache` has RLS enabled, no `anon`/`authenticated` privileges, service-role-only CRUD grants, and an expiration index. Supabase advisors show the expected informational `RLS Enabled No Policy` notice because clients are intentionally default-denied. The server-only Supabase key is configured in the gitignored local `.env`. A live `plain rolled oats` search created one cache row, and the same search reused that row after a backend restart without changing its `fetched_at` timestamp.

Security migration `20260827005500_harden_customer_data_boundaries.sql` is also live and recorded in the dedicated PantryCents migration ledger. A direct post-migration query verified all six checks: migration recorded, list owner updates denied, list name updates retained, item parent-list updates denied, all three private RLS helper functions use an empty fixed search path, and all three list validation constraints exist. Anonymous REST access to `grocery_lists` returns no rows. The atomic list RPC now rejects inaccessible lists, non-array/malformed payloads, more than 500 items, invalid item text, and invalid sort order before deleting anything.

The Python backend now fails closed in production unless it has a strong server token, an exact allowed hostname, and Supabase user-token verification. Production analysis and product search require a verified Supabase bearer token; legacy list/webhook/status routes always require the separate server token. Exact CORS, Host validation, request/body bounds, per-principal rate limits, redacted logs, CSP and related security headers, and HSTS are covered by tests. Docker publishes to loopback by default and is configured with a read-only root filesystem, dropped capabilities, no-new-privileges, and a health check. Docker is not installed on this Mac, so `docker compose config --quiet` remains unrun here.

The iOS Settings tab includes an Account panel backed by:

- `AuthModels.swift`: public PantryCents Supabase/Auth config and session model.
- `SupabaseAuthClient.swift`: Supabase Auth client for social ID-token exchange, email/password sign-in and account creation, and eight-digit password recovery using the public anon key.
- `KeychainSessionStore.swift`: Keychain storage for Supabase access/refresh sessions.
- `AccountViewModel.swift`: Apple nonce handling, native Google Sign-In, email/password sign-in, account creation and password recovery, Supabase token exchange, account status, and sign-out state.
- `SupabaseGroceryListClient.swift`: Supabase REST client for authenticated active grocery-list save/load.
- `ios/Config/Auth.example.xcconfig`: checked-in public iOS build setting template that optionally includes gitignored `LocalAuth.xcconfig`.

The local Mac has the PantryCents public Supabase client key plus Google iOS public IDs in `ios/Config/LocalAuth.xcconfig`. The login screen supports native Google and Supabase email/password accounts. Email confirmation is enabled in Supabase; the iOS app has confirmation-link callback and resend support at `pantrycents://auth/confirm`, plus eight-digit signup-code entry, and that exact URL is saved in **Authentication > URL Configuration > Redirect URLs**. Live testing found blank/unusable messages from the default Supabase mailer and Gmail scanners consuming single-use confirmation links. Custom Gmail SMTP is now enabled, and the confirm-signup template sends `{{ .Token }}` with subject `Your PantryCents verification code`; live eight-digit verification completed successfully and created a signed-in Supabase session. Supabase is configured for eight-digit email OTPs with a one-hour expiration. Password recovery is implemented and live-tested as an eight-digit recovery-code flow followed by an authenticated password update. The hosted recovery template sends `{{ .Token }}` with subject `Your PantryCents password reset code`; Supabase returned success for recovery request, OTP verification, and password update, then the app restored the signed-in session and both cloud grocery items. Gmail may thread repeated recovery messages and collapse later bodies behind **Show trimmed content**, so always use the newest code. Supabase Auth automatically links verified identities with the same email address, so email/password, Google, and Apple retain one user UUID and one set of lists. The Google provider is enabled in the dedicated PantryCents Supabase project, including the iOS-required **Skip nonce checks** option. The native Google SDK, URL scheme, custom native-style button, and Supabase ID-token exchange are wired; the exchange sends both Google's ID token and access token. Google sign-in is live-tested with the same verified email: Supabase retained one user, linked both email and Google identities, and preserved the existing cloud grocery list and items. Authenticated cloud load and automatic save are live-tested with needed and checked items through the transactional `replace_grocery_list_items` RPC; anonymous execution is revoked and RLS remains active. Apple Developer setup is intentionally parked until the paid account is active. Never put the service-role key in the iOS app.

For unsigned simulator builds only, `KeychainSessionStore` falls back to simulator-local `UserDefaults` when Apple returns `errSecMissingEntitlement` (`-34018`). Device builds continue to use Keychain exclusively. Keychain sessions and the optional backend token are device-only and available only while unlocked. Signed-in list caches now migrate out of preferences into complete-file-protection storage, use hashed account filenames, and are excluded from backups. Google Sign-In itself still requires a signed simulator app because its SDK uses Keychain. After any test command that sets `CODE_SIGNING_ALLOWED=NO`, run a normal simulator `xcodebuild build` and install that signed artifact before testing Google login; the expected local signing identity is `Sign to Run Locally` with an `application-identifier` entitlement. The current suite has 33 passing iOS tests, including Google token payload, bearer-authenticated backend search, protected per-account cache, and password-recovery request coverage.

The browser app and iOS app now expose About, Privacy, Support, and Terms without requiring access to a signed-in grocery list. The native sign-in screen uses compact links, Settings has an Information panel, and the browser has links beneath both its account gate and signed-in workspace. Matching public pages live under `docs/`. Privacy and Terms are deliberately labeled as drafts pending legal review. Before public launch, counsel must finalize them and the GitHub support route must be replaced with a branded support email.

## Setup On Mac

```bash
git clone https://github.com/BudgetPilotLLC/grocery-shopping-assistant.git PantryCents
cd PantryCents
python3 -m unittest discover -s tests -p "test_*.py" -v
python3 -m app.server
```

Open:

```text
http://127.0.0.1:8787
```

For LAN/iPhone testing:

```bash
export GROCERY_ASSISTANT_TOKEN="choose-a-long-random-token"
python3 -m app.server --host 0.0.0.0 --port 8787
```

Then use the printed `/api/apple-note` URL from the server output.

## OneDrive On Mac

The default list file is:

```text
data/grocery-list.txt
```

If using OneDrive on macOS, set `GROCERY_LIST_PATH` to the actual synced file path. Common OneDrive locations vary by install, for example:

```bash
export GROCERY_LIST_PATH="$HOME/Library/CloudStorage/OneDrive-Personal/Grocery List.txt"
python3 -m app.server
```

Do not hard-code personal local paths into committed docs or source files.

## Environment Variables

Create a private `.env` from `.env.example` for provider integrations:

```bash
cp .env.example .env
```

Do not commit `.env`.

Current placeholders:

- `GROCERY_ASSISTANT_TOKEN`
- `GROCERY_LIST_PATH`
- `AMAZON_PROVIDER`
- `AMAZON_MARKETPLACE`
- `AMAZON_ASSOCIATE_TAG`
- `AMAZON_CREATORS_CREDENTIAL_ID`
- `AMAZON_CREATORS_SECRET`
- `AMAZON_CREATORS_API_VERSION`
- `AMAZON_FRESH_PROVIDER`
- `AMAZON_FRESH_ZIP`

Future affiliate/provider IDs should be added to `.env.example` as placeholders first, then read from private `.env` values.

Future Supabase/Auth placeholders are also present in `.env.example`. Treat `SUPABASE_SERVICE_ROLE_KEY`, Apple private keys, and provider credentials as server-only secrets. Do not ship them in the iOS app or public web app.

`python3 -m app.server` now reads a local root `.env` safely when present. It does not override already-exported process environment variables and does not evaluate shell code from the file.

The local server exposes `GET /api/integrations/status` so a fresh session can see which Supabase, Google, Apple, store API, affiliate, and launch env vars are still missing. The response only includes secret presence booleans, not values.

## Backend/Auth Roadmap

The next strategic backend direction is documented in:

```text
docs/backend-auth-roadmap.md
docs/credential-checklist.md
```

Key decisions captured there:

- Reuse the shared BudgetPilot/FlowMint backend pattern, but create a separate PantryCents Supabase project.
- Do not store PantryCents customer data in the existing FlowMint/PilotBudget Supabase project.
- Dedicated PantryCents Supabase project: `lrrzzznsdgclfdmdrsxp` in `us-west-1`.
- Use Supabase/Postgres with Row Level Security for customer-owned data.
- Add email/password login, Google login, and Apple login.
- Keep PantryCents local-first on mobile, then add authenticated list sync.
- Add REST endpoints for product search, specific brand/product selection, generic item matching, nearby stores, and price comparison.
- Keep provider credentials and privileged database keys server-side only.
- iOS has the account/session foundation, Keychain storage, local Supabase public key config, live-tested email verification, live-tested Google identity linking, live-tested transactional grocery-list sync, and live-tested eight-digit password recovery. Apple Sign in remains parked until the Apple Developer Program account is active.
- The web app is now account-gated and uses the same PantryCents Supabase user/list contract as iOS. It has Google and email/password sign-in screens, eight-digit signup verification and password recovery, plus an RLS-backed checklist with add/edit/check/delete/clear, automatic transactional save, and manual cloud reload. The signed-out desktop and mobile-width layouts were browser-tested on August 26, 2026; a user sign-in is still needed to live-test cross-device list changes in the browser.

## Affiliate And Provider Status

The user has 11 Amazon Associate orders and generated Creators API credentials. The local `.env` contains the Associate tag, Credential ID, Credential Secret, and version `3.1`; it remains gitignored. The backend's safe status endpoint reports Amazon as configured.

The latest live `SearchItems` request received `HTTP 403 AccessDeniedException` with reason `AssociateNotEligible` after Amazon successfully issued an OAuth token. The adapter, OAuth exchange, endpoint, marketplace, request body, and fallback behavior are implemented and tested. Amazon still needs to grant catalog-search access after it recognizes 10 qualified shipped sales in the trailing 30 days. Do not replace or share the local secret. Once Amazon enables the account, retry `GET /api/products/search?q=milk&store=Amazon&limit=4`.

Important distinction:

- Affiliate links are for monetization and tracking.
- Price APIs/data feeds are for actual grocery comparison.

Do not scrape logged-in Amazon, Walmart, Sam's, Publix, Aldi, or Instacart account pages. Prefer official APIs, affiliate feeds, developer platforms, manual catalog import, or user-approved assisted export workflows.

Current likely providers/routes:

- Amazon: dedicated Creators API `SearchItems` adapter is implemented. It is currently access-denied by Amazon despite valid OAuth credentials. Amazon Fresh remains location-sensitive and separate.
- Instacart: later candidate for local grocery availability/pricing and stores like Publix/Aldi when applications reopen.
- Kroger: the first working direct-store live-price integration. The dedicated adapter exchanges server-side OAuth credentials, finds a nearby location by ZIP, and requests store-specific product prices and availability. The current app uses Kroger's Certification environment.
- Walmart: affiliate links available; live price data may need API/feed/provider route.
- Sam's Club: affiliate/creator routes exist; live catalog search may be possible through approved developer/API access.
- Publix/Aldi: likely via Instacart, manual catalog, affiliate/creator program, or approved partner feed.

On August 25, 2026, the signed-in iPhone simulator completed the full product flow against the local backend: searched `Kashi Go Cinnamon Crisp`, received branded USDA choices, added `Kashi Go Cereal Cinnamon 14oz`, checked it, relaunched the app, and loaded all three items from the Supabase cloud list with the Kashi item still checked. Simulator backend mode is `BudgetPilot` with `http://127.0.0.1:8787`.

Also on August 25, 2026, Kroger Certification OAuth succeeded against `api-ce.kroger.com`. A live backend search for `whole milk` near ZIP `45202` found a Kroger location and returned eight store-priced products with availability. The signed-in iPhone simulator then completed the same search through the app and displayed Kroger prices and package sizes alongside the generic `Any brand` option. Production uses separate credentials and the `api.kroger.com` host.

The signed-in simulator also verified the Compare tab's manual Live Prices refresh. With `milk` unchecked and ZIP `45202`, the app loaded eight Kroger offers, recalculated the basket using the best live result, displayed a Live marker and product link, and kept identity-only USDA results out of pricing. Live offers are memory-only and are invalidated whenever the list, ZIP, or selected stores change.

## Immediate Next Build Step

Recommended next coding task:

1. Keep Apple Sign in parked until the paid Apple Developer Program is active.
2. Persistent Supabase search caching is complete and verified across a backend restart.
3. USDA now uses a production data.gov API key and has been live-tested successfully.
4. Keep live store API credentials on the server and continue using `/api/products/search` as the mobile-facing lookup surface. When Amazon resolves the access denial, test from the iPhone simulator with the local backend URL.
5. Kroger Products and Locations are implemented and live-tested from both the backend and iPhone simulator in Certification. Create separate Production credentials before release. Keep Instacart queued for when applications reopen.
6. Live basket refresh is implemented and simulator-tested. The next comparison milestone is replacing sample prices for additional stores with approved provider data so every cross-store total has a trustworthy source.
7. Web account gating and shared list sync are implemented. Next, sign in at `http://127.0.0.1:8787`, verify that an iPhone list edit appears after web reload, then add product search and live Kroger refresh to the web checklist/Compare flow.
8. Use managed Supabase on Free for production. Port product search and pricing to Edge Functions before release. Keep the personal home server separate.

Suggested env placeholders:

```text
AMAZON_ASSOCIATE_TAG=
WALMART_AFFILIATE_ID=
SAMS_AFFILIATE_ID=
INSTACART_AFFILIATE_ID=
ALDI_AFFILIATE_ID=
IMPACT_ACCOUNT_ID=
RAKUTEN_SITE_ID=
```

## Public Site Notes

The GitHub Pages site in `docs/` is part marketing page, part affiliate approval page. It includes:

- PantryCents explanation.
- Amazon Associate disclosure.
- Starter recommendations page.
- About, Privacy, Support, and draft Terms pages.
- Impact/Instacart verification tag and content segment.

At handoff, both of these live URLs included the Impact verification token:

```text
https://budgetpilotllc.github.io/
https://budgetpilotllc.github.io/grocery-shopping-assistant/
```

Current token used:

```text
Impact-Site-Verification: 79274455-e686-468c-b9ef-aafa080c1880
```

The root site lives in a separate repo:

```text
https://github.com/BudgetPilotLLC/BudgetPilotLLC.github.io
```

Only edit that repo if working on account-level GitHub Pages or affiliate verification.

## Verification Commands

Run these before pushing:

```bash
python3 -m unittest discover -s tests -p "test_*.py" -v
git status -sb
```

Check for accidental local machine/network info before publishing:

```bash
git grep -n -I -E "C:\\\\Users\\\\|192\\.168\\.|10\\.[0-9]+\\.|172\\.(1[6-9]|2[0-9]|3[0-1])\\." -- . ':!docs/assets/app-preview.png'
```

Expected result: no output.

Check for accidental secret-looking content:

```bash
git grep -n -I -E "password|secret|token|api[_-]?key|access[_-]?key|client[_-]?secret|refresh[_-]?token" -- .
```

Placeholders and source variable names are okay. Real credentials are not.

## Suggested First Prompt For Mac Codex

```text
Read MAC_CODEX_HANDOFF.md and the project README. Then inspect web/app.js, app/product_search.py, app/server.py, and docs/backend-auth-roadmap.md. Sign in to the local web app and verify one iPhone list edit appears after web reload. Then bring backend product search and live Kroger-backed price refresh into the web checklist and Compare flow without weakening account gating or Supabase RLS. Do not add real credentials to the repo.
```
