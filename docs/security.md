# PantryCents Security Baseline

This is the working security baseline for the PantryCents web app, backend, and iOS app. It reduces common exposure, but it is not a substitute for a pre-launch security review.

## Implemented

- Production starts only with a strong server token, an exact hostname allowlist, and working Supabase public auth configuration.
- Customer analysis and product-search requests require a verified Supabase access token in production.
- Legacy list, webhook, and integration-status routes require the separate server token.
- CORS is same-origin by default and supports only explicitly listed HTTPS origins.
- Request targets, bodies, grocery text, product queries, ZIP codes, store names, and store counts are bounded and validated.
- Product search, analysis, and webhook routes use per-principal rate limits.
- API responses are not cached, logs omit query strings and grocery data, and errors do not expose stack traces.
- Responses include CSP, frame, content-type, referrer, permissions, cross-origin, and production HSTS headers.
- Production requires a private Cloudflare Tunnel, rejects public traffic not marked as HTTPS by Cloudflare, and still permits loopback health checks.
- Docker binds to loopback by default, drops Linux capabilities, blocks privilege escalation, and uses a read-only root filesystem.
- The iOS app sends the signed-in customer's Supabase bearer token to protected backend routes.
- iOS auth sessions and the optional legacy backend token use device-only Keychain protection when the device is unlocked.
- Signed-in iOS grocery-list caches use complete file protection, exclude account identifiers from filenames, and are excluded from device backups.
- Supabase row-level security remains the customer-data boundary for cloud grocery lists.
- Supabase client grants keep ownership and relationship identifiers immutable, while list replacement validates access and bounds before changing rows.
- Supabase Auth owns customer credentials and stores salted password hashes in its private auth schema; PantryCents never stores plaintext or reversibly encrypted customer passwords in public tables.
- Current web and iOS fields cap and normalize email, password, verification code, grocery item, ZIP, backend URL, and backend token input before network or database operations.
- Structured fields use character allowlists, and free-form grocery text rejects invisible control characters while retaining legitimate punctuation. Database writes use structured Supabase calls and a static RPC rather than SQL string construction.

## Secret Boundaries

Safe in web or iOS clients:

- Supabase project URL
- Supabase anon/publishable key
- Google iOS client ID and reversed client ID

Server-only:

- Supabase service-role key
- Google OAuth client secret
- Kroger client secret
- Amazon Creators secret
- store-provider tokens
- `GROCERY_ASSISTANT_TOKEN`
- Cloudflare Tunnel token

Never add server-only values to `web/`, the Xcode project, an xcconfig committed to Git, screenshots, support messages, or browser JavaScript. Keep the production `.env` outside source control and restrict it to the deployment account.

Do not add a PantryCents password column. Passwords must stay in Supabase Auth as one-way hashes. If a future backend feature must store a recoverable third-party secret, keep it server-side and use Supabase Vault or a dedicated secrets manager rather than a normal customer table.

## Production Environment

Use this shape after the real hostname is known:

```dotenv
PANTRYCENTS_ENV=production
PANTRYCENTS_ALLOWED_HOSTS=app.example.com
PANTRYCENTS_ALLOWED_ORIGINS=
PANTRYCENTS_TRUST_CLOUDFLARE=true
PANTRYCENTS_BIND_ADDRESS=127.0.0.1
GROCERY_ASSISTANT_TOKEN=<at-least-32-random-characters>
SUPABASE_URL=https://<project-ref>.supabase.co
SUPABASE_ANON_KEY=<public-anon-or-publishable-key>
```

Generate the server token on the server with `openssl rand -hex 32`. Leave `PANTRYCENTS_ALLOWED_ORIGINS` blank while the website and API share one hostname. Never enable `PANTRYCENTS_TRUST_CLOUDFLARE` when port 8787 is publicly reachable without Cloudflare.

## Before Public Launch

1. Deploy through Cloudflare Tunnel and confirm port 8787 is not forwarded by the router or host firewall.
2. Add the exact production URL to Supabase Auth redirect URLs and test local email, Google, recovery, and sign-out flows.
3. Rotate any credential that was ever committed, displayed publicly, or sent through an untrusted channel.
4. Re-run backend tests, signed iOS tests, and browser auth/search tests against the production hostname.
5. Add account deletion and data export flows before App Store submission.
6. Complete the App Store privacy details and iOS privacy manifest for every shipping SDK.
7. Have counsel finalize Privacy and Terms, then publish a monitored security/support address.
8. Document Supabase restore procedures and test recovery from a non-production backup.

## Later Hardening

- Add centralized, redacted operational logs and alerts without recording list contents or product-search terms.
- Add dependency and secret scanning in CI.
- Consider App Attest after Apple Developer Program enrollment.
- Schedule an independent application and Supabase RLS review before handling meaningful production traffic.
