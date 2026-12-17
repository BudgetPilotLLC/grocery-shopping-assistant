# Amazon and Amazon Fresh Prices

The assistant treats `Amazon` and `Amazon Fresh` as separate stores.

- `Amazon` is for regular Amazon.com grocery, pantry, bulk, and household listings.
- `Amazon Fresh` is for location-sensitive grocery delivery or Amazon Fresh store offers.

Both are currently represented in `data/catalog.csv`, so the comparison UI includes them immediately.

## Live Product Search

PantryCents now has a server-only Amazon Creators API adapter for regular Amazon.com product search. It exchanges the Amazon Credential ID and Secret for a one-hour OAuth token, then calls `SearchItems` with the Amazon Associate Partner Tag. The adapter asks Amazon for its product title, image, featured offer price, stock state, and Amazon-provided detail URL. It does not send those credentials to the iPhone app.

Amazon's older Product Advertising API is deprecated and points developers to the Creators API. The current adapter uses the Creators API rather than PA-API credential fields.

Amazon's Selling Partner Product Pricing API can retrieve pricing and offer information for products in the Amazon catalog, but it is built for sellers and requires seller/API roles.

Amazon Fresh is more complicated because Fresh offers are local and delivery-specific. Amazon's own advertising docs distinguish Fresh offers from Amazon.com core offers, and mention Fresh REC ads can include live pricing, but that is an advertising product rather than a general consumer grocery price API.

Practical options:

- Keep Amazon and Amazon Fresh rows updated in `data/catalog.csv`.
- Add a credentialed Amazon/Creators API connector for regular Amazon.com offers.
- Use a paid grocery data provider if exact Fresh prices are required by ZIP code.
- Avoid scraping unless you explicitly accept the fragility and terms-of-service risk.

## Credentials

Do not put your normal Amazon shopping email/password in `.env`.

Use `.env` for official API/provider credentials only:

```text
AMAZON_PROVIDER=creators_api
AMAZON_MARKETPLACE=www.amazon.com
AMAZON_ASSOCIATE_TAG=yourtag-20
AMAZON_CREATORS_CREDENTIAL_ID=
AMAZON_CREATORS_SECRET=
AMAZON_CREATORS_API_VERSION=3.1
AMAZON_CREATORS_TIMEOUT=5
AMAZON_FRESH_PROVIDER=disabled
AMAZON_FRESH_ZIP=
```

For a North America credential, version `3.1` uses Amazon's `api.amazon.com` token endpoint. The app keeps the resulting access token in backend memory until shortly before expiry, then refreshes it. Amazon currently limits a `SearchItems` response to ten items; PantryCents respects that cap and waits briefly after the customer stops typing before starting a live mobile search.

Logged-in website scraping is not the default plan because it is fragile, may violate site terms, can break on MFA/CAPTCHA, and would place sensitive shopping-account access inside a headless browser/container.

If we later decide to do an explicit personal-use assisted capture flow, keep it separate from normal API credentials. A safer pattern would be:

- You open Amazon/Fresh yourself.
- The app imports a cart/export/page snapshot you provide.
- The assistant extracts prices from that snapshot without storing your Amazon password.

Sources:

- [Amazon Creators API: Using cURL](https://affiliate-program.amazon.com/creatorsapi/docs/en-us/get-started/using-curl)
- [Amazon Creators API: SearchItems](https://affiliate-program.amazon.com/creatorsapi/docs/en-us/api-reference/operations/search-items)
- [Amazon Creators API: OffersV2](https://affiliate-program.amazon.com/creatorsapi/docs/en-us/api-reference/resources/offersV2)
- [Amazon Selling Partner Product Pricing API](https://developer-docs.amazon.com/sp-api/docs/product-pricing-api)
- [Amazon Fresh advertising resources](https://advertising.amazon.com/resources/ad-specs/fresh)
