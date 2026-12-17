import { compare } from "./basket.js";

const headers = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Cache-Control": "no-store",
};
const reply = (status, body) => Response.json(body, { status, headers });
const maxBytes = 256 * 1024;

export function handler(env, send) {
  return async request => {
    if (request.method === "OPTIONS") return new Response(null, { headers });
    if (request.method !== "POST") return reply(405, { error: "Use POST" });
    const authorization = request.headers.get("authorization") ?? "";
    if (!/^Bearer \S+$/i.test(authorization)) return reply(401, { error: "Sign in" });
    if (Number(request.headers.get("content-length")) > maxBytes)
      return reply(413, { error: "Basket too large" });
    try {
      const auth = await send(env("SUPABASE_URL") + "/auth/v1/user", {
        headers: { authorization, apikey: env("SUPABASE_ANON_KEY") },
        redirect: "error", signal: AbortSignal.timeout(4000),
      });
      if (!auth.ok) return reply(auth.status >= 500 ? 503 : 401, { error: "Authentication failed" });
      const user = await auth.json();
      if (!user.id || user.is_anonymous) return reply(401, { error: "Sign in" });
    } catch {
      return reply(503, { error: "Authentication unavailable" });
    }
    try {
      const decoder = new TextDecoder("utf-8", { fatal: true });
      let bytes = 0, body = "";
      for await (const chunk of request.body) {
        bytes += chunk.length;
        if (bytes > maxBytes) return reply(413, { error: "Basket too large" });
        body += decoder.decode(chunk, { stream: true });
      }
      return reply(200, compare(JSON.parse(body + decoder.decode())));
    } catch {
      return reply(400, { error: "Invalid basket" });
    }
  };
}
