# Archived Cloudflare proposal

Superseded by managed Supabase. Do not deploy this tunnel or connect a personal server.

Cloudflare is recommended for the public PantryCents web app. Use a Tunnel so the backend makes an outbound connection to Cloudflare and the server does not expose an inbound application port.

## Hostname Shape

Use one app hostname for both the website and API:

```text
https://app.yourdomain.com
```

Keeping `/api/*` on the same hostname avoids unnecessary cross-origin access. The root domain can later host a public company or product site.

## Domain And Tunnel

1. Register or transfer the chosen domain into the Cloudflare account.
2. Create a Cloudflare Tunnel and install `cloudflared` on the machine that runs PantryCents.
3. Add `app.yourdomain.com` as a public hostname for the tunnel.
4. Point the tunnel service to `http://127.0.0.1:8787` when `cloudflared` runs on the host. If it runs as another Compose service, point it to `http://grocery-assistant:8787` on the private Compose network.
5. Do not create a router port-forward for 8787. Keep `PANTRYCENTS_BIND_ADDRESS=127.0.0.1` for a host-installed connector.

Cloudflare's official Tunnel setup is at <https://developers.cloudflare.com/tunnel/>. Origin-protection guidance is at <https://developers.cloudflare.com/fundamentals/security/protect-your-origin-server/>.

## Backend Settings

Set these only after replacing the example hostname:

```dotenv
PANTRYCENTS_ENV=production
PANTRYCENTS_ALLOWED_HOSTS=app.yourdomain.com
PANTRYCENTS_ALLOWED_ORIGINS=
PANTRYCENTS_TRUST_CLOUDFLARE=true
PANTRYCENTS_BIND_ADDRESS=127.0.0.1
```

Production will refuse to start when the server token, allowed host, Supabase user-token verification, or private Cloudflare Tunnel configuration is missing.

## Cloudflare Settings

- In **SSL/TLS > Edge Certificates**, turn **Always Use HTTPS** on. The backend also rejects public tunnel requests unless Cloudflare marks the visitor scheme as HTTPS.
- Keep the app DNS record proxied through Cloudflare.
- Enable the DDoS and bot protections available on the account.
- Bypass Cloudflare caching for `/api/*`.
- Add rate-limiting rules for `/api/products/search` and `/api/analyze` as an outer limit. The app also enforces authenticated per-user limits.
- Prefer blocking abusive API traffic over an interactive browser challenge because a challenge can break native iOS requests.
- Do not put the customer application behind Cloudflare Access. Access is appropriate for a future private admin hostname, not public customer sign-in.

## Auth Updates

After the hostname works:

1. Add `https://app.yourdomain.com/**` to the allowed redirect URLs in Supabase Auth.
2. Set the Supabase site URL to the production app URL when production becomes the primary environment.
3. Keep the Google OAuth callback pointed at the PantryCents Supabase callback URL.
4. Test Google sign-in in a normal browser and local email verification/recovery in both web and iOS.

## Verification

```bash
docker compose config --quiet
docker compose up -d --build
curl -I https://app.yourdomain.com/
curl https://app.yourdomain.com/api/bootstrap
```

Confirm the public response uses HTTPS, includes the security headers, does not emit `Access-Control-Allow-Origin: *`, and returns `401` for protected API routes without credentials.
