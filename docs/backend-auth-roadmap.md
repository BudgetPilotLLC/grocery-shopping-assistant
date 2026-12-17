# PantryCents Backend And Auth Roadmap

PantryCents should reuse the shared BudgetPilot backend pattern from FlowMint, but it must have its own Supabase project and database. Do not put PantryCents customer data in the FlowMint/PilotBudget Supabase project. The mobile app can stay useful offline, but account features should sync through a dedicated PantryCents backend.

## Recommended Order

1. Create a new dedicated PantryCents Supabase project as the database and auth foundation.
2. Add email/password, Apple, and Google login to the iOS app.
3. Create a PantryCents API layer for list sync, product search, and price comparison.
4. Add store/provider integrations behind that API.
5. Add customer data controls, audit checks, and privacy tooling before launch.

## Current Status

- Dedicated PantryCents Supabase project: complete and healthy.
- Google login: Supabase provider enabled; native iOS SDK, URL handling, Supabase token exchange, and Keychain session storage implemented and live-tested against the verified email account. The browser reuses the same linked Supabase identity.
- Email/password login: native iOS sign-in, account creation, verification-email resend, `pantrycents://auth/confirm` callback, and eight-digit signup-code verification are implemented and live-tested through Supabase Auth. Email confirmation is enabled on the hosted project, and the callback is saved in its Auth redirect allow-list. Custom Gmail SMTP is enabled and the confirmation template sends `{{ .Token }}` after the default Supabase mailer produced blank/unusable messages and Gmail link scanning consumed single-use links. Supabase is configured for eight-digit email OTPs with a one-hour expiration.
- Grocery-list sync: authenticated load and automatic save are implemented and live-tested with needed and checked items. Saves use one transactional Supabase RPC, retain item order and checked state, enforce RLS, and cannot be called by the anonymous role. Manual Save/Load controls remain available in Settings for retry and diagnostics.
- Web authentication and list sync: the browser is account-gated and reuses the same Supabase user, RLS policies, `grocery_lists` tables, and transactional replacement RPC as iOS. Google, email/password, eight-digit signup verification, and eight-digit password recovery are implemented. The web checklist supports add, edit, check, uncheck, delete, clear checked, automatic save, and manual cloud reload. Public About, Privacy, Support, and Terms pages are linked before and after sign-in.
- Identity matching: Supabase Auth automatically links verified email/password, Google, and Apple identities that have the same email address. One linked Supabase user UUID owns the grocery lists, so no app-side email-based data merge is used.
- Apple login: intentionally waiting for the paid Apple Developer Program.
- Product search API: implemented with generic-item and exact-product choices, local catalog fallback, generic REST provider support, and the Amazon Creators adapter.
- Amazon live products: OAuth credentials work, but Amazon catalog access is waiting on the provider's activation window after its `403 AccessDeniedException`.
- First non-Amazon grocery provider: Kroger Products and Locations are implemented and live-tested in Certification. Separate Production credentials are still required before release. Instacart remains queued while new developer applications are closed.

Apple login should be included when Google login is offered on iOS so sign-in options feel native and App Store review has the expected path.

## Supabase Foundation

Use a new PantryCents Supabase project for grocery customer data, with Supabase Auth or the shared BudgetPilot auth bridge issuing user identities. FlowMint and PantryCents can share backend conventions, but not a production database. Keep all sensitive keys on the server.

Current Supabase boundary:

- Existing `PilotBudget Project` is reserved for FlowMint/PilotBudget work.
- PantryCents uses a separate Supabase project: `PantryCents`.
- Project ref: `lrrzzznsdgclfdmdrsxp`.
- Region: `us-west-1`.
- Initial schema migrations live in `supabase/migrations/`.
- Shared code patterns are okay; shared customer tables are not.
- Cross-app company/admin tooling should use explicit API boundaries rather than direct table sharing.

Local readiness endpoint:

- `GET /api/integrations/status` reports whether Supabase keys, Google login, Apple login, store API credentials, affiliate IDs, and launch URLs are present.
- The endpoint only returns booleans for secrets and credentials.
- `GET /api/web-config` returns only public browser auth configuration. It does not return the service-role key or provider secrets.
- The companion checklist is in `docs/credential-checklist.md`.

Likely first tables:

- `profiles`: one row per auth user, basic app preferences only.
- `grocery_lists`: named lists owned by a user or household.
- `grocery_list_items`: list rows with text, parsed quantity, checked state, sort order, and optional selected product.
- `households`: optional shared shopping groups.
- `household_members`: user-to-household access with roles.
- `stores`: normalized store records by provider, banner, and region.
- `products`: canonical food and brand records.
- `store_products`: provider/store-specific product IDs, UPCs, package sizes, URLs, and affiliate metadata.
- `price_snapshots`: time- and ZIP-specific prices with provider source and freshness.
- `affiliate_click_events`: minimal, privacy-safe attribution events.

Security requirements:

- Enable Row Level Security on every customer-owned table.
- When exposing SQL-created tables through Supabase's Data API, verify API exposure and grants separately from RLS.
- Scope reads and writes with `auth.uid()` or household membership checks.
- Keep PantryCents RLS policies, auth redirect URLs, storage buckets, and Edge Functions separate from FlowMint.
- Never ship `SUPABASE_SERVICE_ROLE_KEY` in the iOS app or public web app.
- Use HTTPS only for backend traffic.
- Store provider credentials and affiliate secrets server-side.
- Add delete/export account flows before public launch.
- Keep price/catalog data separate from personal grocery list data.

## Product Search And Store API

The app needs a REST API that lets customers add either generic items or specific products.

Suggested endpoints:

- `GET /api/products/search?q=milk&zip=...&store_id=...`
- `GET /api/products/:id`
- `POST /api/lists`
- `GET /api/lists`
- `PATCH /api/lists/:id/items/:item_id`
- `POST /api/lists/:id/items`
- `POST /api/prices/compare`
- `GET /api/stores/nearby?zip=...`

Search behavior:

- If the user adds `milk`, PantryCents keeps it generic and compares matching milk products across brands and stores.
- If the user selects `Fairlife 2% 52 oz`, the list item locks to that product or UPC where provider data supports it.
- If a selected product is unavailable, the compare API should show substitutes instead of silently changing the item.
- Brand, size, unit, UPC, store product ID, provider, package count, and last-seen price should be normalized before they reach the mobile UI.
- The local prototype now exposes `GET /api/products/search` from `data/catalog.csv` with the same generic-vs-specific response shape planned for Supabase-backed search.

Provider integrations should sit behind adapter modules so Instacart, Walmart, Amazon, Sam's Club, and future grocery feeds can return a common product and price shape.

## Mobile App Work

The iOS app should keep its current local-first behavior and add sync as an account feature.

Planned pieces:

- Sign in with Apple.
- Sign in with Google.
- Email/password account recovery.
- Email confirmation-link deep linking, resend, and eight-digit signup-code verification: implemented and live-tested; `pantrycents://auth/confirm` is saved in the Supabase Auth redirect allow-list. Custom Gmail SMTP and the `{{ .Token }}` confirmation template are configured.
- Secure token storage in Keychain.
- Local offline cache for lists and recent comparisons.
- Conflict handling when the same list changes on multiple devices.
- Account settings for sign out, delete account, and data export.
- Optional household sharing later.

## Other Launch Needs

Before a real customer launch, add:

- Attorney review and finalization of the starter Privacy Policy for account data, grocery data, affiliate links, and price providers.
- Attorney review and finalization of the starter Terms and Conditions, including affiliate disclosure, governing law, dispute terms, and regional requirements.
- A branded support email to replace the temporary GitHub contact route.
- Provider rate-limit handling and cache freshness labels.
- Backend logging that avoids grocery-list contents unless needed for debugging.
- Error reporting with customer-safe redaction.
- Basic analytics for feature usage, not sensitive food or household details.
- Admin tools for provider status, catalog health, and price freshness.
