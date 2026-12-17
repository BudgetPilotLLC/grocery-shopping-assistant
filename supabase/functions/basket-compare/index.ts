import { handler } from "./handler.js";

Deno.serve(handler((key: string) => Deno.env.get(key), fetch));
