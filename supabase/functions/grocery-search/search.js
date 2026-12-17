const base = "https://api.kroger.com/v1";
const headers = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "GET, OPTIONS",
  "Cache-Control": "no-store",
};
const reply = (status, body) => Response.json(body, { status, headers });
const positive = n => typeof n === "number" && Number.isFinite(n) && n > 0;
const clean = s => typeof s === "string" ? s.trim() : "";

function product(row, zip, location) {
  const name = clean(row?.description);
  const id = clean(row?.productId);
  if (!name || !id || !Array.isArray(row.items)) return [];
  for (const item of row.items) {
    const promo = item?.price?.promo;
    const regular = item?.price?.regular;
    const price = positive(promo) ? promo : regular;
    if (!positive(price)) continue;
    const options = Object.values(item.fulfillment ?? {}).filter(v => typeof v === "boolean");
    if (options.length && !options.includes(true)) continue;
    return [{
      id: ["kroger", location, id].join(":"), store_product_id: id,
      provider: "kroger", store: "Kroger", data_source: "live", zip,
      location_id: location, name, list_item_text: name, brand: clean(row.brand),
      category: clean(row.categories?.[0]), package_desc: clean(item.size),
      price, currency: "USD", price_type: positive(promo) ? "promo" : "regular",
      url: "https://www.kroger.com/p/" + encodeURIComponent(id),
    }];
  }
  return [];
}

export function createSearch(env, send) {
  let token, expires = 0;
  // Best-effort per-worker burst control. Never persist searches or ZIP codes.
  const counts = new Map();
  let reset = 0;
  async function upstream(path, init) {
    const response = await send(base + path, {
      ...init, redirect: "error", signal: AbortSignal.timeout(4000),
    });
    if (!response.ok) {
      if (response.status === 401) expires = 0;
      throw new Error("Provider unavailable");
    }
    return response.json();
  }

  return async request => {
    if (request.method === "OPTIONS") return new Response(null, { headers });
    if (request.method !== "GET") return reply(405, { error: "Use GET" });
    const authorization = request.headers.get("authorization");
    if (!/^Bearer \S+$/i.test(authorization ?? "")) return reply(401, { error: "Sign in" });
    const params = new URL(request.url).searchParams;
    const q = clean(params.get("q"));
    const zip = params.get("zip") ?? "";
    const limit = Number(params.get("limit") ?? 12);
    if (q.length < 2 || q.length > 100 || /[\x00-\x1f\x7f]/.test(q) ||
        !/^\d{5}$/.test(zip) || !Number.isInteger(limit) || limit < 1 || limit > 20 ||
        params.getAll("stores").concat(params.getAll("store")).some(s => s !== "Kroger"))
      return reply(400, { error: "Check search, ZIP, store and limit" });

    try {
      const auth = await send(env("SUPABASE_URL") + "/auth/v1/user", {
        headers: { authorization, apikey: env("SUPABASE_ANON_KEY") },
        redirect: "error", signal: AbortSignal.timeout(4000),
      });
      if (!auth.ok) return reply(auth.status >= 500 ? 503 : 401, { error: "Authentication failed" });
      const user = await auth.json();
      if (!user.id || user.is_anonymous) return reply(401, { error: "Sign in" });
      const id = env("KROGER_CLIENT_ID"), secret = env("KROGER_CLIENT_SECRET");
      if (env("KROGER_SEARCH_ENABLED") !== "true" || !id || !secret)
        return reply(503, { error: "Live Kroger pricing is not configured" });

      if (Date.now() >= reset) {
        counts.clear();
        reset = Date.now() + 60000;
      }
      const count = counts.get(user.id) ?? 0;
      if (count >= 20) return reply(429, { error: "Try again later" });
      counts.set(user.id, count + 1);
      if (Date.now() >= expires) {
        const result = await upstream("/connect/oauth2/token", {
          method: "POST", headers: { Authorization: "Basic " + btoa(id + ":" + secret) },
          body: new URLSearchParams({ grant_type: "client_credentials", scope: "product.compact" }),
        });
        if (!clean(result.access_token)) throw new Error("Missing provider token");
        token = result.access_token;
        expires = Date.now() + Math.max(0, (Number(result.expires_in) || 0) - 60) * 1000;
      }
      const init = { headers: { Authorization: "Bearer " + token } };
      const locations = await upstream("/locations?filter.zipCode.near=" + zip + "&filter.limit=1", init);
      if (!Array.isArray(locations.data)) throw new Error("Invalid locations");
      if (!locations.data.length) return reply(200, { products: [], zip, location: null });
      const store = locations.data[0];
      const location = clean(store.locationId);
      if (!location) throw new Error("Missing location");
      const query = new URLSearchParams({
        "filter.term": q, "filter.locationId": location, "filter.limit": String(limit),
      });
      const result = await upstream("/products?" + query, init);
      if (!Array.isArray(result.data)) throw new Error("Invalid products");
      const products = result.data.slice(0, limit).flatMap(row => product(row, zip, location));
      return reply(200, { products, zip, location: { id: location, name: clean(store.name) } });
    } catch {
      return reply(502, { error: "Search temporarily unavailable" });
    }
  };
}
