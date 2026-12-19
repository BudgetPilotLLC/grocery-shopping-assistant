# PantryCents Credential Checklist

This is the working list of items needed before PantryCents can move from local prototype to signed-in, live-product-search mobile app. Keep real credentials in `.env`, Supabase secrets, or Apple/Google developer consoles. Do not commit them.

## Supabase

PantryCents has its own Supabase project and must stay separate from FlowMint/PilotBudget customer data.

- Project name: `PantryCents`.
- Project ref: `lrrzzznsdgclfdmdrsxp`.
- Region: `us-west-1`.
- Public URL: `https://lrrzzznsdgclfdmdrsxp.supabase.co`.

Needed from the Supabase dashboard:

- `SUPABASE_ANON_KEY` or publishable client key for public clients
- `SUPABASE_SERVICE_ROLE_KEY` for server-only use
- Confirmation that Google and Apple providers are enabled only on the PantryCents project

iOS public build setting:

- `PANTRYCENTS_SUPABASE_ANON_KEY`

The current local Mac has `PANTRYCENTS_SUPABASE_ANON_KEY` set in gitignored `ios/Config/LocalAuth.xcconfig`, and the Xcode project reads it through `ios/Config/Auth.example.xcconfig`. The iOS app should receive only the public anon/publishable key. Keep `SUPABASE_SERVICE_ROLE_KEY` out of the app.

## Google Login

Current PantryCents status: the dedicated Supabase Google provider is enabled, the local iOS public IDs are configured, and the native SDK/URL scheme are wired. The next check is a live simulator sign-in followed by Cloud List Save and Load.

Needed from Google Cloud Console and Supabase Auth:

- Web OAuth client ID for Supabase: `GOOGLE_OAUTH_CLIENT_ID`
- Web OAuth client secret for Supabase: `GOOGLE_OAUTH_CLIENT_SECRET`
- iOS OAuth client ID: `GOOGLE_IOS_CLIENT_ID`
- Reversed iOS client ID for the app URL scheme: `GOOGLE_REVERSED_CLIENT_ID`
- OAuth consent screen name, logo, support email, privacy policy URL, and terms URL

iOS public build settings:

- `PANTRYCENTS_GOOGLE_IOS_CLIENT_ID`
- `PANTRYCENTS_GOOGLE_REVERSED_CLIENT_ID`
- `PANTRYCENTS_GOOGLE_SIGN_IN_ENABLED=YES` after the Google Sign-In SDK, URL scheme, and Supabase provider are wired

Supabase setup reference: [Supabase Google login](https://supabase.com/docs/guides/auth/social-login/auth-google).

## Apple Login

Apple login is intentionally parked until the paid Apple Developer Program is active. The UI can remain disabled while the rest of PantryCents moves forward.

The iOS bundle identifier is currently:

```text
com.edgebusinessventures.pantrycents
```

Needed from Apple Developer and Supabase Auth:

- Apple Developer Team ID: `APPLE_TEAM_ID`
- Services ID for Supabase redirects: `APPLE_SERVICES_ID`
- Sign in with Apple key ID: `APPLE_KEY_ID`
- Server-side private key file path: `APPLE_PRIVATE_KEY_PATH`
- Redirect URL configured in Apple Developer:

```text
https://lrrzzznsdgclfdmdrsxp.supabase.co/auth/v1/callback
```

iOS public build setting:

- `PANTRYCENTS_APPLE_SIGN_IN_ENABLED=enabled` after the Apple Developer capability and Supabase provider are configured

Supabase setup reference: [Supabase Apple login](https://supabase.com/docs/guides/auth/social-login/auth-apple).

## Live Store Product APIs

PantryCents should get product search directly from approved store/provider REST APIs when available. The local adapter is configured by `STORE_API_SEARCH_*` environment variables and normalizes each provider into the same product shape.

Needed for each approved provider:

- Provider approval or partner account
- Official product-search REST endpoint
- API credential or token
- Required auth header/scheme
- JSON result path and field mappings when the provider response is not standard
- Rate limits and allowed cache duration

Likely first providers:

- Instacart Developer Platform: shopping links only. Review [developer terms](https://docs.instacart.com/developer_platform_api/guide/terms_and_policies/developer_terms/) before integration. Exclude Instacart content from cross-retailer comparisons.
- Walmart Marketplace or approved partner feed: product/item search.
- Sam's Club advertising/developer API: catalog item search when approved.
- Amazon Creators API: PantryCents now has a server-side `SearchItems` connector for regular Amazon.com products. It requires `AMAZON_PROVIDER=creators_api`, an Associate Tag, Credential ID, Credential Secret, and credential version. Keep all but the Associate Tag server-side.

Provider references are collected in [store-api-integrations.md](store-api-integrations.md).

## Affiliate IDs

Affiliate IDs are separate from live product APIs. They should influence outbound links, not price ranking.

Needed when approved:

- `AMAZON_ASSOCIATE_TAG`
- `WALMART_AFFILIATE_ID`
- `SAMS_AFFILIATE_ID`
- `INSTACART_AFFILIATE_ID`
- `ALDI_AFFILIATE_ID`
- `IMPACT_ACCOUNT_ID`
- `RAKUTEN_SITE_ID`

## Launch Basics

Needed before App Store submission and public auth:

- Public privacy policy URL: `PRIVACY_POLICY_URL`
- Public terms URL with affiliate disclosure: `TERMS_URL`
- Support email: `SUPPORT_EMAIL`
- Final app icon and launch assets
- Store screenshots for App Store Connect
- Test account or reviewer notes if any gated features exist

## Readiness Endpoint

Run the local API and inspect:

```text
GET /api/integrations/status
```

The endpoint reports which credentials are present, which sections are configured, and the remaining `needed_from_user` list. It intentionally returns only booleans for tokens, keys, and secrets.
