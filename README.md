# PantryCents

## Production backend

Use managed Supabase on the Free plan for Auth, Postgres with row-level security, and Edge Functions. Keep provider credentials in server-side secrets. Python and Docker are for local development only. Before release, port search and pricing to hosted Edge Functions and connect the clients. The personal home server is outside this architecture.

A local grocery price board that reads a grocery list, compares matching products by store, and shows the cheapest option plus price per serving.

The current app works with a OneDrive-friendly grocery list file at `data/grocery-list.txt` and a local catalog file at `data/catalog.csv`. It is built so live providers can be added later, with Instacart as the cleanest route for many local grocery retailers.

Signed-in iOS list caches are stored in a complete-file-protection container outside preferences and excluded from backups. Auth sessions and the optional legacy backend token use device-only Keychain storage.

## Run It

```powershell
python -m app.server
```

Then open:

```text
http://127.0.0.1:8787
```

## Web App

The browser app is account-gated and uses the same dedicated PantryCents Supabase project as the iPhone app. It supports Google and local email/password sign-in, eight-digit email verification, and eight-digit password recovery. Signed-in customers see a checklist rather than the legacy anonymous textarea: add, edit, check, uncheck, delete, clear purchased items, and manually reload the cloud list.

Web list changes are saved through the same authenticated `replace_grocery_list_items` RPC used by iOS. Supabase RLS scopes every list and item request to the signed-in user, so signing out hides the list and another account cannot load it. ZIP and store selections remain browser-local preferences for now.

Public About, Privacy, Support, and Terms pages are linked below both the signed-out account gate and the signed-in app. Privacy and Terms are clearly marked as starter drafts pending legal review. Support currently routes through the BudgetPilotLLC GitHub profile until a branded support email is published.

The server exposes `GET /api/web-config` with only the public Supabase URL, public anon/publishable key, and Google availability flag. It never returns the service-role key, OAuth client secret, or store-provider credentials. Local development can reuse the gitignored iOS public key.

## iPhone App

The native SwiftUI iPhone app lives in:

```text
ios/PantryCents.xcodeproj
```

Open it with Xcode and run the `PantryCents` scheme on an iPhone simulator or device. The first mobile build is local-first: it bundles `data/catalog.csv` and `data/grocery-list.txt`, then analyzes the grocery basket directly on-device without requiring the Python web server. The List tab is a checklist: add rows with the plus button, tap circles to check or uncheck items, use the pencil to edit rows, and clear purchased rows when you are done. Typing in the add field also surfaces catalog-backed product choices, so the user can add the typed generic item or tap a specific store product. Only unchecked rows are included in basket analysis. The app saves the list, checked state, ZIP, selected stores, and connection settings locally, then can share a plain-text grocery plan from the Compare or Stores tabs.

PantryCents uses its own Supabase project and database rather than the FlowMint/PilotBudget project. The sign-in screen supports Google plus local email/password accounts; new local accounts require email confirmation before signing in. Apple sign-in remains pending the paid Apple Developer account. The working backend plan is in [docs/backend-auth-roadmap.md](docs/backend-auth-roadmap.md).

The current integration checklist is in [docs/credential-checklist.md](docs/credential-checklist.md). It lists what is still needed from Supabase, Google, Apple, affiliate programs, and live store API providers.

The Settings tab includes an Account panel for the dedicated PantryCents Supabase project. Native Google Sign-In is configured with the public iOS client values, a reversed URL scheme, and a Supabase ID-token exchange; its session is stored in Keychain. Apple sign-in remains disabled until the paid Apple Developer account is active.

About, Privacy, Support, and draft Terms are available from the native sign-in screen and from an Information panel in Settings. The in-app wording matches the browser and public-site disclosures.

The app target reads `ios/Config/Auth.example.xcconfig`, which optionally includes the gitignored `ios/Config/LocalAuth.xcconfig` on this Mac. That local file contains the public PantryCents Supabase client key and Google iOS public values. Do not put Google web secrets or Supabase service keys in it.

The safe placeholder file for iOS public auth values is `ios/Config/Auth.example.xcconfig`. Use only public client values there when wiring credentials; server/service keys stay out of iOS.

The Settings tab can keep the app in on-device mode or point it at the current Python server. For local simulator testing, run the server and set the backend URL to:

```text
http://127.0.0.1:8787
```

For a physical iPhone on the same Wi-Fi, use the LAN URL printed by `python -m app.server --host 0.0.0.0 --port 8787`. Pull and Push require `GROCERY_ASSISTANT_TOKEN`; paste the same token into Settings. The Pull action reads `/api/latest-list`; Push writes the current list to `/api/apple-note`.

The app also accepts imported grocery text through a custom URL scheme:

```text
pantrycents://import?text=Groceries%3A%0A-%20milk%0A-%20eggs
```

In Apple Shortcuts, URL-encode the note or list body, append it as the `text` query value, then open that URL. PantryCents will replace the current list, save it locally, and analyze it on-device.

Command-line simulator build:

```bash
xcodebuild -project ios/PantryCents.xcodeproj -scheme PantryCents -configuration Debug -sdk iphonesimulator -destination 'platform=iOS Simulator,name=iPhone 17' build
```

Command-line test build:

```bash
xcodebuild build-for-testing -project ios/PantryCents.xcodeproj -scheme PantryCents -configuration Debug -sdk iphonesimulator -destination 'generic/platform=iOS Simulator'
```

Command-line test run:

```bash
xcodebuild -project ios/PantryCents.xcodeproj -scheme PantryCents -configuration Debug -sdk iphonesimulator -destination 'platform=iOS Simulator,name=iPhone 17' test
```

To accept Apple Shortcuts posts from an iPhone on the same Wi-Fi, run it on your LAN interface:

```powershell
$env:GROCERY_ASSISTANT_TOKEN="choose-a-long-token"
python -m app.server --host 0.0.0.0 --port 8787
```

The app prints the local URL and the Apple Note webhook URL when it starts.

## Docker

```powershell
Copy-Item .env.example .env
# edit .env
$env:GROCERY_ASSISTANT_TOKEN="choose-a-long-token"
docker compose up --build
```

For the Jellyfin/server deployment notes, see [docs/server-docker.md](docs/server-docker.md).

See [security controls](docs/security.md) for the local reference server.

## Public GitHub Pages Site

The Amazon Associates-facing public site lives in `docs/` and is designed to be served by GitHub Pages:

```text
https://budgetpilotllc.github.io/grocery-shopping-assistant/
```

Setup steps are in [docs/github-pages.md](docs/github-pages.md).

The site includes a starter recommendations page at `/recommendations.html`. Its Amazon links currently use the Associate tag `budgetpilotllc-20`; update that tag if Amazon assigned a different Store ID.

The public site also includes `/about.html`, `/privacy.html`, `/support.html`, and `/terms.html`. Privacy and Terms are working drafts and must be finalized by counsel before launch.

## Product Names

- Grocery app: `PantryCents`
- Budgeting app: `FlowMint`
- Company/account umbrella: `BudgetPilotLLC` / future `BudgetPilot Labs LLC`

## How It Works

- Paste a grocery list into the app, or POST note text to `/api/apple-note`.
- The parser understands list lines such as `2 lb chicken breast`, `milk x2`, `12 eggs`, and `rice (servings 10)`.
- The matcher compares each item against `data/catalog.csv`.
- The result shows:
  - cheapest split-store basket
  - cheapest single-store basket
  - price per serving
  - missing items
  - store-by-store totals

## Product Search API

The local server exposes the first product-search endpoint:

```text
GET /api/products/search?q=milk&store=Aldi&store=Publix&zip=30301&limit=12
```

The response always includes a `generic_item` option, so a customer can add `milk` and compare across matching brands. It also includes `products` for exact products, so a customer can choose a specific brand, package, or store item when they care about that exact product. Today this can merge live Kroger Products API results, opt-in generic REST provider results, dedicated Amazon Creators API results, USDA branded-food discovery, and `data/catalog.csv`. A bounded memory cache is active by default, and an optional service-only Supabase tier preserves hashed search results across backend restarts. USDA results provide product identity only and are never presented as store prices. See [docs/store-api-integrations.md](docs/store-api-integrations.md).

When the iPhone app is in `BudgetPilot` connection mode and has a backend URL, its Add Item field waits briefly after typing, calls this endpoint, and combines live results with the on-device catalog. It remains local-first when no backend URL is configured.

The Compare tab also has a manual Live Prices refresh. It searches each unchecked grocery item through the same backend, folds only priced `store_api` results into the current basket analysis, marks provider-backed offers as Live, and recalculates item and store totals. These temporary offers are cleared whenever the list, ZIP, or store selection changes so stale location-specific prices are not reused.

## Integration Readiness API

The local server exposes a safe status endpoint:

```text
GET /api/integrations/status
```

It reports whether Supabase, Google login, Apple login, live store APIs, and affiliate IDs have the required environment variables present. It does not return token, key, secret, or provider URL values. When a server token is configured, and always in production, this route requires that token.

## OneDrive List

Since this project is already inside OneDrive, the simplest phone workflow is to edit:

```text
data/grocery-list.txt
```

The assistant reads that synced file whenever it loads or refreshes. To point it at a different OneDrive file:

```powershell
$env:GROCERY_LIST_PATH="$env:USERPROFILE\OneDrive\Grocery List.txt"
python -m app.server
```

See [docs/onedrive.md](docs/onedrive.md).

## Apple Notes

Apple does not provide a general Apple Notes API. Apple Developer Technical Support answered that there is no CRUD API for Apple Notes, and AppleScript access is macOS-only. Because this project is running on Windows, the practical bridge is Apple Shortcuts: have a Shortcut read the shared note and POST the note body to this app. OneDrive is cleaner if you are happy editing a synced grocery list file.

See [docs/apple-shortcuts.md](docs/apple-shortcuts.md).

Source: [Apple Developer Forums: Apple Notes API](https://origin-devforums.apple.com/forums/thread/813810?answerId=873771022)

## Live Prices

Kroger is the first working live-price provider: PantryCents resolves a nearby Kroger-family location from the ZIP code, then returns location-specific products, prices, and availability. Instacart remains the preferred future route for nearby retailers such as Publix and Aldi when developer applications reopen. Amazon requires the affiliate/product API path.

See [docs/live-pricing.md](docs/live-pricing.md).

Amazon and Amazon Fresh are separate stores in the catalog and UI. See [docs/amazon.md](docs/amazon.md) for the live-price options and limitations.

Sources:

- [Instacart Developer Platform](https://docs.instacart.com/developer_platform_api)
- [Amazon Product Advertising API 5.0](https://webservices.amazon.com/paapi5/documentation/)
- [Amazon PA-API buying price notice](https://webservices.amazon.com/paapi5/documentation/use-cases/buying-price.html)
- [Sam's Advertising Partners Catalog Item Search](https://developer.samsclub.com/API/catalog-item-search/)

## Catalog Format

Edit `data/catalog.csv` with your own prices. The sample rows are demonstrative placeholders, not a live price feed.

Required columns:

```csv
store,product,category,aliases,size_qty,size_unit,package_desc,price,servings,url,last_updated,zip,notes
```

Optional link columns:

```csv
affiliate_url,store_product_id,provider
```

Useful notes:

- `aliases` is a semicolon-separated list used for matching.
- `size_qty` and `size_unit` are used to decide how many packages are needed.
- `servings` drives price-per-serving.
- `url` is a plain store/product URL.
- `affiliate_url` is used only when you already have an approved tracking URL.
- `store_product_id` and `provider` let the app build safe provider links later; currently Amazon ASINs can become Associate links when `AMAZON_ASSOCIATE_TAG` is configured.
- `zip` lets you keep location-specific prices.

## Affiliate Links

PantryCents keeps affiliate tracking separate from grocery price calculations. The pricing engine still chooses products by catalog price, package size, servings, and match score. The server adds `purchase_url` fields afterward when a catalog row has a safe `url`, an approved `affiliate_url`, or enough Amazon metadata plus `AMAZON_ASSOCIATE_TAG`.

Keep affiliate IDs in `.env`, not in committed source files. `.env.example` includes placeholders for Amazon, Walmart, Sam's Club, Instacart, Aldi, Impact, and Rakuten IDs.

## Tests

```powershell
python -m unittest discover -s tests -p "test_*.py" -v
```
