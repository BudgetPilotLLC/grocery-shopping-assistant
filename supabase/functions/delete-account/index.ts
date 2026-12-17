// Only the authenticated owner can delete their account. Never accept a target ID.
const base = Deno.env.get("SUPABASE_URL") + "/auth/v1";
const admin = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Cache-Control": "no-store",
};
const reply = (status: number, message: string) =>
  Response.json({ message }, { status, headers: cors });

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") return new Response(null, { headers: cors });
  if (request.method !== "POST") return reply(405, "Use POST.");
  const authorization = request.headers.get("authorization") ?? "";
  if (!authorization.startsWith("Bearer ")) return reply(401, "Sign in again.");
  const body = await request.json().catch(() => null);
  if (body?.confirm !== "DELETE" || Object.keys(body).length !== 1)
    return reply(400, "Confirm account deletion.");
  const userResponse = await fetch(base + "/user", {headers: {apikey: admin, authorization}});
  if (!userResponse.ok) return reply(401, "Sign in again.");
  const user = await userResponse.json();
  // Auth validated this exact bearer token above. Refreshing a JWT is not reauthentication.
  const payload = authorization.split(".")[1].replace(/-/g, "+").replace(/_/g, "/");
  const claims = JSON.parse(atob(payload));
  const now = Date.now() / 1000;
  if (!user.id || claims.sub !== user.id || !claims.amr?.some(
    (a: {method: string; timestamp: number}) =>
      ["password", "oauth", "otp", "id_token"].includes(a.method) &&
      a.timestamp <= now && now - a.timestamp < 600
  )) return reply(403, "Sign out, sign back in, then delete within 10 minutes.");
  const result = await fetch(base + "/admin/users/" + encodeURIComponent(user.id), {
    method: "DELETE", headers: {apikey: admin, authorization: "Bearer " + admin},
  });
  return result.ok ? reply(200, "Account deleted.") : reply(502, "Account deletion failed.");
});
