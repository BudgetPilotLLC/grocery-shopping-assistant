import { createSearch } from "./search.js";

Deno.serve(createSearch((key: string) => Deno.env.get(key), fetch));
