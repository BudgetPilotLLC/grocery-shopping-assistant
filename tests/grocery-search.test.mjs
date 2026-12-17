import { test } from "node:test";
import assert from "node:assert/strict";
import { createSearch } from "../supabase/functions/grocery-search/search.js";

const request = (params = "q=milk&zip=45202") =>
  new Request("https://example.org/?" + params, { headers: { authorization: "Bearer test" } });
function fixture(enabled = true, rows = [], user = { id: "user" }) {
  const calls = [];
  const handler = createSearch(k => k === "KROGER_SEARCH_ENABLED" ? String(enabled) : "test",
    async (url, init) => {
      calls.push(url);
      if (url.endsWith("/user")) return Response.json(user);
      assert.doesNotMatch(init.headers.Authorization, /Bearer test/);
      if (url.endsWith("/token")) return Response.json({ access_token: "provider", expires_in: 3600 });
      if (url.includes("/locations?")) return Response.json({ data: [{ locationId: "123" }] });
      return Response.json({ data: rows });
    });
  return { handler, calls };
}

test("rejects missing auth, anonymous users and invalid searches before provider calls", async () => {
  const { handler, calls } = fixture(true, [], { id: "x", is_anonymous: true });
  assert.equal((await handler(new Request("https://example.org"))).status, 401);
  for (const query of ["zip=45202", "q=milk&zip=bad", "q=milk&zip=45202&limit=21", "q=milk&zip=45202&stores=Aldi"])
    assert.equal((await handler(request(query))).status, 400);
  assert.equal((await handler(request())).status, 401);
  assert.equal(calls.length, 1);
});

test("no sample price fallback when disabled", async () => {
  const { handler, calls } = fixture(false);
  assert.equal((await handler(request())).status, 503);
  assert.equal(calls.length, 1);
});

test("scopes prices by location, skips invalid and unavailable items, reuses OAuth token", async () => {
  const row = (id, price, fulfillment) => ({
    productId: id, description: "Milk", items: [{ price, fulfillment, size: "1 gal" }],
  });
  const { handler, calls } = fixture(true, [
    row("1", { regular: 4, promo: 3.49 }), row("2", { promo: 0, regular: 5 }),
    row("3", { regular: -1 }), row("4", { regular: 1 }, { pickup: false }),
  ]);
  const { products } = await (await handler(request())).json();
  assert.deepEqual(products.map(p => p.price), [3.49, 5]);
  assert.equal(products[0].package_desc, "1 gal");
  assert.match(calls[2], /near=45202/);
  assert.match(calls[3], /locationId=123/);
  for (let i = 1; i < 20; i++) assert.equal((await handler(request())).status, 200);
  assert.equal((await handler(request())).status, 429);
  assert.equal(calls.filter(url => url.endsWith("/token")).length, 1);
});
