# Store API Integrations

PantryCents product search should prefer approved live store/provider APIs, then fall back to branded-food discovery and cached Supabase/catalog data when live results are unavailable.

The local prototype supports generic REST providers through `STORE_API_SEARCH_*` environment variables and includes dedicated Kroger and Amazon Creators API adapters. Each configured provider maps its response into PantryCents' normalized product shape.

Use `GET /api/integrations/status` while setting up providers. It shows which provider env vars are present without returning the provider token or search URL.

## Search Flow

1. The app sends a query such as `milk`, selected stores, ZIP, and result limit.
2. PantryCents calls Kroger when the customer selected Kroger and supplied a ZIP code. It calls Amazon when `AMAZON_PROVIDER=creators_api` and the customer selected Amazon, and generic live REST providers when `STORE_API_SEARCH_ENABLED=true`.
3. Live provider products are normalized into fields such as product name, brand, store, package, price, URL, UPC, stock status, and provider product ID.
4. USDA FoodData Central can add branded product names, brands, package sizes, and UPCs. USDA results never claim a store price or availability.
5. Results from live APIs are merged with USDA and cached/catalog matches.
6. The response always includes a generic item option so users can compare all brands instead of locking to one product.

## Provider Notes

- [Kroger Public APIs](https://www.postman.com/kroger/the-kroger-co-s-public-workspace/collection/ki6utqb/kroger-public-apis) are the best current direct-store option. The public Products API searches Kroger's catalog and returns store-specific price and aisle data when a `locationId` is supplied. The public Locations API finds stores and chains, and the optional customer-authorized Cart API can add items to a Kroger cart. Register an app in the [Kroger Developer Portal](https://developer.kroger.com/) to obtain OAuth client credentials.
- [Instacart Developer Platform](https://docs.instacart.com/developer_platform_api) provides REST APIs for shopping experiences, product shopping lists, recipe pages, and API-key authenticated requests. Its shopping-list/recipe APIs match product names into products on Instacart Marketplace.
- [Walmart Marketplace Item Search](https://developer.walmart.com/us-marketplace/lang-es/reference/getsearchresult) supports querying the Walmart.com global product catalog by keyword, UPC, GTIN, or ASIN. Access is oriented around marketplace partners, sellers, and approved solution providers.
- [Sam's Club Catalog Item Search](https://developer.samsclub.com/API/catalog-item-search/) is available through Sam's Advertising Partners for searching advertiser items in retail catalogs on samsclub.com.
- [Amazon Creators API](https://affiliate-program.amazon.com/creatorsapi/docs/en-us/introduction) is Amazon's current REST-based product catalog API path for Associates/affiliate-style product experiences, with API reference operations including SearchItems.

Affiliate data feeds are a separate integration class from live store APIs. Target's approved affiliate feed includes product IDs, descriptions, and prices, while Walmart and Sam's Club affiliate programs can provide product data feeds. Their terms control where data may be displayed, how quickly price changes must be reflected, and whether price tracking or alerts are allowed. Do not use an affiliate feed for PantryCents comparison features until BudgetPilotLLC has advertiser approval and the program confirms the intended app use in writing.

No official public consumer product-and-local-price API is currently documented for Publix, Aldi, Albertsons/Safeway, Costco, or H-E-B. Publix states that its public catalog generally displays prices only for sale and pickup items, and Costco states that online and warehouse prices can differ. Treat browser-facing private endpoints and third-party scraping APIs as unsupported unless the retailer grants written permission.

Do not scrape logged-in store pages. Use approved APIs, partner feeds, affiliate APIs, or explicit user-authorized export workflows.

## Kroger Products And Locations

Kroger uses a server-side OAuth client-credentials exchange. The adapter finds the nearest Kroger-family location for the supplied ZIP code, then includes that location ID in product search so Kroger can return local price and availability.

```text
KROGER_SEARCH_ENABLED=true
KROGER_CLIENT_ID=
KROGER_CLIENT_SECRET=
KROGER_API_BASE_URL=https://api-ce.kroger.com/v1
KROGER_TOKEN_URL=https://api-ce.kroger.com/v1/connect/oauth2/token
KROGER_TIMEOUT=4
```

Use the `api-ce.kroger.com` URLs for a Certification application. Replace `api-ce.kroger.com` with `api.kroger.com` after creating Production credentials. Credentials from one environment are rejected by the other environment.

On August 25, 2026, the Certification integration completed OAuth, found a store near ZIP `45202`, and returned eight `whole milk` results with local prices and availability. No Kroger credential is stored in the iOS app.

## USDA Branded-Food Discovery

USDA FoodData Central provides free, public-domain branded-food identity data. It is useful for product and brand selection, but it is not a store pricing API. Keep its key on the backend:

```text
USDA_FDC_SEARCH_ENABLED=true
USDA_FDC_API_KEY=your_data_gov_key
USDA_FDC_TIMEOUT=4
```

The local backend now uses a production data.gov key. Keep it server-side. `DEMO_KEY` remains suitable only for initial exploration because it is limited to 30 requests per hour and 50 per day.

## Search Cache

Product discovery uses two cache tiers:

- A bounded in-memory cache makes repeated searches fast within one backend process.
- An optional Supabase cache preserves results across backend restarts when `SUPABASE_SERVICE_ROLE_KEY` is configured server-side.

Cache keys are SHA-256 hashes of provider, normalized query, and result limit. Raw grocery searches are not stored in the cache table. Cached results expire after `PRODUCT_SEARCH_CACHE_TTL` seconds, which defaults to 24 hours. Supabase cache failures are treated as misses so USDA and store search continue working.

The `public.product_search_cache` table has RLS enabled, no `anon` or `authenticated` grants, and no client policies. Only the backend service role can read or write it.

## Environment Pattern

```text
STORE_API_SEARCH_ENABLED=true
STORE_API_SEARCH_PROVIDERS=walmart

STORE_API_WALMART_PROVIDER=walmart
STORE_API_WALMART_STORE=Walmart
STORE_API_WALMART_SEARCH_URL=https://approved-api.example/search?q={query}&zip={zip}&limit={limit}
STORE_API_WALMART_TOKEN=
STORE_API_WALMART_AUTH_HEADER=Authorization
STORE_API_WALMART_AUTH_SCHEME=Bearer
STORE_API_WALMART_RESULTS_PATH=items
STORE_API_WALMART_FIELD_NAME=name,title,productName
STORE_API_WALMART_FIELD_PRICE=price,currentPrice,price.value
STORE_API_WALMART_FIELD_STORE_PRODUCT_ID=id,productId,itemId,sku
```

Provider credentials should stay in `.env` or server-side secret storage, never in the iOS app or public web app.

## Amazon Creators API

Amazon does not use the generic GET adapter because its current API requires a server-side OAuth exchange before `SearchItems` can run. Configure it separately:

```text
AMAZON_PROVIDER=creators_api
AMAZON_MARKETPLACE=www.amazon.com
AMAZON_ASSOCIATE_TAG=yourtag-20
AMAZON_CREATORS_CREDENTIAL_ID=
AMAZON_CREATORS_SECRET=
AMAZON_CREATORS_API_VERSION=3.1
```

No `STORE_API_SEARCH_ENABLED` flag is required for Amazon. The backend returns the API's Amazon detail URL directly, which preserves Amazon's required tracking parameters. See [amazon.md](amazon.md) for its scope and Amazon Fresh limitation.
