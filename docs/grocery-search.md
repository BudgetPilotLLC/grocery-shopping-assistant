# Grocery search on Supabase

The first migration covers Kroger product search. Send GET to
`/functions/v1/grocery-search?q=milk&zip=45202&limit=12` with the project
publishable key in `apikey` and a signed-in user's bearer token in
`Authorization`. Use a 2–100 character term, five-digit US ZIP and limit 1–20.
Only request Kroger. The response includes the location and a products array
using the iOS search keys. Promo eligibility and checkout totals are unverified.

Set production KROGER_CLIENT_ID and KROGER_CLIENT_SECRET in Edge Function
secrets and enable KROGER_SEARCH_ENABLED=true only after provider approval.
Leave disabled for certification credentials. Missing configuration returns
503. No sample data or home server fallback is used.

Run `node --test tests/grocery-search.test.mjs` on Node 24. Before client
rollout, verify signed-in searches against a known location, check promo
conditions, and add shared quota controls. The 20 searches per minute per
user limit is local to each worker. Monitor Free usage. Basket analysis,
other providers and the app cutover remain separate migration steps.
