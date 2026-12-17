# Server Docker Deployment

This app can run as a small Docker service on the Jellyfin/server machine.

## Local Build Test

```powershell
docker compose up --build
```

Open:

```text
http://127.0.0.1:8787
```

## Server Shape

On the server:

```bash
git clone <repo-or-copy-folder> grocery-assistant
cd grocery-assistant
cp .env.example .env
nano .env
docker compose up -d --build
```

Docker publishes PantryCents to loopback by default. On the server itself, use:

```text
http://127.0.0.1:8787
```

The `data` folder is mounted as a volume, so your catalog CSV and grocery list file survive container rebuilds.

If you want OneDrive as the list source on the server, sync or mount a OneDrive folder into the `data` volume and set `GROCERY_LIST_PATH` to that mounted file. See [onedrive.md](onedrive.md).

For Amazon, put only official API/provider credentials in `.env`. Set `AMAZON_PROVIDER=creators_api` plus the Associate Tag, Creators Credential ID, Creators Secret, and credential version; do not put your Amazon shopping account username/password in Docker. See [amazon.md](amazon.md).

## Public Deployment

Do not expose or forward port 8787 to the internet. The recommended public shape is a Cloudflare Tunnel from `app.yourdomain.com` to `http://127.0.0.1:8787`; see [cloudflare-deployment.md](cloudflare-deployment.md).

Before public deployment, set `PANTRYCENTS_ENV=production`, `PANTRYCENTS_ALLOWED_HOSTS` to the exact app hostname, `PANTRYCENTS_TRUST_CLOUDFLARE=true`, a random 32-byte-or-longer `GROCERY_ASSISTANT_TOKEN`, and the PantryCents Supabase URL and anon key. Production fails closed when these values are missing.

For intentional same-Wi-Fi testing without Cloudflare, set `PANTRYCENTS_BIND_ADDRESS=0.0.0.0` temporarily and rely on the host firewall. Return it to `127.0.0.1` afterward.
