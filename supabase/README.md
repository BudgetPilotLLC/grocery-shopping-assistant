# PantryCents Supabase

PantryCents uses its own Supabase project and must not share the FlowMint/PilotBudget database.

Project:

- Name: `PantryCents`
- Ref: `lrrzzznsdgclfdmdrsxp`
- Region: `us-west-1`
- Organization: `Edge Business Ventures`
- Created: `2026-08-22`

Applied migrations:

- `20260822215509_initial_pantrycents_schema.sql`
- `20260822215543_harden_initial_schema.sql`
- `20260825123000_atomic_grocery_list_replace.sql` (applied remotely as version `20260825120635`)
- `20260825151951_add_product_search_cache.sql`
- `20260827005500_harden_customer_data_boundaries.sql`
- `20260827091500_reject_customer_text_control_characters.sql`

Security notes:

- Row Level Security is enabled on every public PantryCents table.
- Customer-owned tables are scoped by `auth.uid()` and household membership.
- Client update grants cannot change profile IDs, household membership keys, list ownership, or an item's parent list.
- Atomic list replacement rejects inaccessible lists, malformed payloads, oversized lists, and invalid item text/order values before deleting existing rows.
- Customer-entered list names and item text reject invisible control characters at the database boundary while retaining legitimate punctuation.
- Catalog and price tables are readable to authenticated users only.
- `product_search_cache` stores hashed query keys and normalized provider results. It has RLS enabled, no client grants, and service-role-only access.
- When exposing SQL-created tables through Supabase's Data API, verify schema/API settings and grants in addition to RLS.
- Service-role keys, provider API keys, Apple private keys, and OAuth secrets stay server-side only.
- The iOS app should use public client configuration plus user sessions, never privileged keys.

Authentication notes:

- Email confirmation is enabled for this project (`mailer_autoconfirm` is false).
- The iOS confirmation callback is `pantrycents://auth/confirm`, and that exact value is saved in **Authentication > URL Configuration > Redirect URLs**.
- Supabase Auth automatically links verified email/password, Google, and Apple identities that use the same email address. The linked identities retain one `auth.users` UUID, so grocery lists stay attached to the same account.
- Existing distinct accounts are not merged by the mobile app. Support-assisted data migration is required if duplicate user UUIDs were created before identity linking was in place.
