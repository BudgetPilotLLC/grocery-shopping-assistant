# Basket comparison

In iOS, open Compare and choose Compare with Supabase. Local estimates remain
available offline. Editing a list or changing stores resets the hosted result.
The app matches products locally and sends the current candidate prices on demand.
No retailer searches, database writes or background polling are required.

POST JSON to /functions/v1/basket-compare with the project apikey and signed-in
Bearer token. Provide demo (boolean), zip (five digits for non-demo), stores
(1–20 distinct names) and lines (1–150). Each line has quantity, unit, optional
servingsRequested and up to 100 offers with store, sample, zip, price in USD,
sizeQuantity, sizeUnit and servings. The body limit is 256 KiB.

Results reference zero-based candidate indices within each line. The first
candidate is the split choice. Plans report missing line indices. splitCents
is a partial subtotal when matchedCount is below the number of lines.
Only complete plans qualify as cheapest. Without one, savingsCents is null.
Estimates use submitted prices, exclude travel and taxes, and assume independent
lines and one location per store. Verify prices and promotions at checkout.

Run node --test tests/*.test.mjs on Node 24. Deploy basket-compare with JWT
verification enabled. The web development app still uses the Python endpoint.
