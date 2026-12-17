import test from "node:test";
import assert from "node:assert/strict";
import { compare } from "../supabase/functions/basket-compare/basket.js";
import { handler } from "../supabase/functions/basket-compare/handler.js";

const offer = (store, price, extra = {}) => ({
  store, price, sample: false, zip: "32801", sizeUnit: "ct", sizeQuantity: 1, ...extra,
});
const line = (...offers) => ({ quantity: 1, unit: "item", offers });
const basket = (...lines) => ({ demo: false, zip: "32801", stores: ["A", "B"], lines });
const example = basket(line(offer("A", 2.10), offer("B", 4)), line(offer("A", 5), offer("B", 3.20)));

test("savings compare whole baskets in cents", () => {
  const result = compare(example);
  assert.equal(result.cheapest.store, "A");
  assert.equal(result.cheapest.cents, 710);
  assert.equal(result.splitCents, 530);
  assert.equal(result.savingsCents, 180);
  assert.deepEqual(result.results.map(row => row[0].candidate), [0, 1]);
});

test("partial stores cannot win and missing baselines produce no savings", () => {
  const a = line(offer("A", 2)), b = line(offer("B", 3));
  assert.equal(compare(basket(a, b)).savingsCents, null);
  const partial = compare(basket(a, line()));
  assert.equal(partial.cheapest, null);
  assert.equal(partial.matchedCount, 1);
  assert.equal(partial.splitCents, 200);
  assert.equal(compare(basket(a, line(offer("B", 1), offer("A", 4)))).cheapest.store, "A");
});

test("reject mixed sources, invalid prices, wrong ZIP and unselected stores", () => {
  const input = basket(line(offer("A", 1, { sample: true }), offer("A", 2, { zip: "45202" }),
    offer("A", 0), offer("A", 2.001), offer("C", 1), offer("B", 5)));
  assert.equal(compare(input).splitCents, 500);
  assert.equal(compare({ ...input, demo: true }).splitCents, 100);
});

test("package, serving and unit conversions round up, incompatible sizes are missing", () => {
  for (const [unit, quantity, sizeUnit, sizeQuantity, expected] of [
    ["dozen", 2, "ct", 12, 2], ["lb", 2, "oz", 12, 3], ["gal", 1, "qt", 2, 2],
    ["kg", 1, "g", 100, 10], ["lb", 1, "gal", 1, 0],
  ]) {
    const row = { ...line(offer("A", 1, { sizeUnit, sizeQuantity })), unit, quantity };
    assert.equal(compare(basket(row)).splitCents, expected * 100);
  }
  assert.equal(compare(basket({ ...line(offer("A", 1, { servings: 4 })), servingsRequested: 9 })).splitCents, 300);
});

test("ties avoid unnecessary trips and preserve every store candidate", () => {
  const row = line(...Array(9).fill(offer("B", 1)), offer("A", 1));
  const result = compare(basket(row, line(offer("A", 2))));
  assert.equal(result.savingsCents, 0);
  assert.equal(result.results[0][0].candidate, 9);
});

test("authenticated handler validates user and bounds input", async () => {
  const send = (user, body, token = "Bearer test") => handler(() => "mock", async () => Response.json(user))(
    new Request("https://example.org", { method: "POST", headers: { authorization: token }, body: JSON.stringify(body) }));
  assert.equal((await send({}, example, "")).status, 401);
  assert.equal((await send({ id: "1", is_anonymous: true }, example)).status, 401);
  assert.equal((await send({ id: "1" }, basket())).status, 400);
  assert.equal((await send({ id: "1" }, "x".repeat(262145))).status, 413);
  assert.deepEqual(await (await send({ id: "1" }, example)).json(), compare(example));
});
