create extension if not exists pgcrypto;

create schema if not exists private;
revoke all on schema private from public;
grant usage on schema private to authenticated, service_role;

create table public.profiles (
    id uuid primary key references auth.users(id) on delete cascade,
    display_name text,
    default_zip text,
    preferred_stores text[] not null default '{}'::text[],
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create table public.households (
    id uuid primary key default gen_random_uuid(),
    name text not null,
    created_by uuid references auth.users(id) on delete set null,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create table public.household_members (
    household_id uuid not null references public.households(id) on delete cascade,
    user_id uuid not null references auth.users(id) on delete cascade,
    role text not null default 'member' check (role in ('owner', 'admin', 'member')),
    created_at timestamptz not null default now(),
    primary key (household_id, user_id)
);

create table public.stores (
    id uuid primary key default gen_random_uuid(),
    provider text not null,
    provider_store_id text,
    banner text not null,
    name text not null,
    region text,
    zip text,
    website_url text,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create table public.products (
    id uuid primary key default gen_random_uuid(),
    canonical_name text not null,
    brand text,
    upc text,
    category text,
    aliases text[] not null default '{}'::text[],
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create table public.store_products (
    id uuid primary key default gen_random_uuid(),
    store_id uuid not null references public.stores(id) on delete cascade,
    product_id uuid not null references public.products(id) on delete cascade,
    provider text not null,
    provider_product_id text,
    product_name text not null,
    package_qty numeric(12, 3),
    package_unit text,
    package_desc text,
    url text,
    affiliate_url text,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create table public.price_snapshots (
    id uuid primary key default gen_random_uuid(),
    store_product_id uuid not null references public.store_products(id) on delete cascade,
    zip text,
    price numeric(12, 2) not null check (price >= 0),
    currency char(3) not null default 'USD',
    in_stock boolean,
    provider text not null,
    source text,
    captured_at timestamptz not null default now()
);

create table public.grocery_lists (
    id uuid primary key default gen_random_uuid(),
    owner_id uuid not null references auth.users(id) on delete cascade,
    household_id uuid references public.households(id) on delete cascade,
    name text not null default 'Grocery List',
    status text not null default 'active' check (status in ('active', 'archived')),
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    archived_at timestamptz
);

create table public.grocery_list_items (
    id uuid primary key default gen_random_uuid(),
    grocery_list_id uuid not null references public.grocery_lists(id) on delete cascade,
    item_text text not null,
    parsed_quantity numeric(12, 3),
    parsed_unit text,
    category text,
    checked boolean not null default false,
    sort_order integer not null default 0,
    selected_product_id uuid references public.products(id) on delete set null,
    selected_store_product_id uuid references public.store_products(id) on delete set null,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create table public.affiliate_click_events (
    id uuid primary key default gen_random_uuid(),
    user_id uuid references auth.users(id) on delete set null,
    store_product_id uuid references public.store_products(id) on delete set null,
    grocery_list_item_id uuid references public.grocery_list_items(id) on delete set null,
    provider text,
    destination_domain text,
    metadata jsonb not null default '{}'::jsonb,
    created_at timestamptz not null default now()
);

create index households_created_by_idx on public.households(created_by);
create index household_members_user_id_idx on public.household_members(user_id);
create unique index stores_provider_store_unique on public.stores(provider, provider_store_id)
    where provider_store_id is not null;
create index stores_zip_idx on public.stores(zip);
create unique index products_upc_unique on public.products(upc)
    where upc is not null;
create index products_name_idx on public.products(lower(canonical_name));
create index products_aliases_idx on public.products using gin(aliases);
create unique index store_products_provider_product_unique on public.store_products(provider, provider_product_id)
    where provider_product_id is not null;
create index store_products_store_id_idx on public.store_products(store_id);
create index store_products_product_id_idx on public.store_products(product_id);
create index store_products_name_idx on public.store_products(lower(product_name));
create index price_snapshots_store_product_id_idx on public.price_snapshots(store_product_id);
create index price_snapshots_zip_captured_at_idx on public.price_snapshots(zip, captured_at desc);
create index grocery_lists_owner_id_idx on public.grocery_lists(owner_id);
create index grocery_lists_household_id_idx on public.grocery_lists(household_id);
create index grocery_list_items_list_id_idx on public.grocery_list_items(grocery_list_id);
create index grocery_list_items_selected_product_id_idx on public.grocery_list_items(selected_product_id);
create index affiliate_click_events_user_id_idx on public.affiliate_click_events(user_id);

create or replace function private.set_updated_at()
returns trigger
language plpgsql
as $$
begin
    new.updated_at = now();
    return new;
end;
$$;

create trigger set_profiles_updated_at
before update on public.profiles
for each row execute function private.set_updated_at();

create trigger set_households_updated_at
before update on public.households
for each row execute function private.set_updated_at();

create trigger set_stores_updated_at
before update on public.stores
for each row execute function private.set_updated_at();

create trigger set_products_updated_at
before update on public.products
for each row execute function private.set_updated_at();

create trigger set_store_products_updated_at
before update on public.store_products
for each row execute function private.set_updated_at();

create trigger set_grocery_lists_updated_at
before update on public.grocery_lists
for each row execute function private.set_updated_at();

create trigger set_grocery_list_items_updated_at
before update on public.grocery_list_items
for each row execute function private.set_updated_at();

create or replace function private.is_household_member(target_household_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public, private
as $$
    select target_household_id is not null
        and (select auth.uid()) is not null
        and exists (
            select 1
            from public.household_members
            where household_id = target_household_id
              and user_id = (select auth.uid())
        );
$$;

create or replace function private.is_household_admin(target_household_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public, private
as $$
    select target_household_id is not null
        and (select auth.uid()) is not null
        and exists (
            select 1
            from public.household_members
            where household_id = target_household_id
              and user_id = (select auth.uid())
              and role in ('owner', 'admin')
        );
$$;

create or replace function private.can_access_list(target_list_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public, private
as $$
    select target_list_id is not null
        and (select auth.uid()) is not null
        and exists (
            select 1
            from public.grocery_lists
            where id = target_list_id
              and (
                  owner_id = (select auth.uid())
                  or private.is_household_member(household_id)
              )
        );
$$;

revoke all on function private.is_household_member(uuid) from public;
revoke all on function private.is_household_admin(uuid) from public;
revoke all on function private.can_access_list(uuid) from public;
grant execute on function private.is_household_member(uuid) to authenticated, service_role;
grant execute on function private.is_household_admin(uuid) to authenticated, service_role;
grant execute on function private.can_access_list(uuid) to authenticated, service_role;

grant select, insert, update, delete on public.profiles to authenticated;
grant select, insert, update, delete on public.households to authenticated;
grant select, insert, update, delete on public.household_members to authenticated;
grant select, insert, update, delete on public.grocery_lists to authenticated;
grant select, insert, update, delete on public.grocery_list_items to authenticated;
grant select on public.stores to authenticated;
grant select on public.products to authenticated;
grant select on public.store_products to authenticated;
grant select on public.price_snapshots to authenticated;
grant select, insert on public.affiliate_click_events to authenticated;

alter table public.profiles enable row level security;
alter table public.households enable row level security;
alter table public.household_members enable row level security;
alter table public.grocery_lists enable row level security;
alter table public.grocery_list_items enable row level security;
alter table public.stores enable row level security;
alter table public.products enable row level security;
alter table public.store_products enable row level security;
alter table public.price_snapshots enable row level security;
alter table public.affiliate_click_events enable row level security;

create policy "profiles_select_own"
on public.profiles for select
to authenticated
using ((select auth.uid()) = id);

create policy "profiles_insert_own"
on public.profiles for insert
to authenticated
with check ((select auth.uid()) = id);

create policy "profiles_update_own"
on public.profiles for update
to authenticated
using ((select auth.uid()) = id)
with check ((select auth.uid()) = id);

create policy "profiles_delete_own"
on public.profiles for delete
to authenticated
using ((select auth.uid()) = id);

create policy "households_select_members"
on public.households for select
to authenticated
using (
    created_by = (select auth.uid())
    or private.is_household_member(id)
);

create policy "households_insert_creator"
on public.households for insert
to authenticated
with check (created_by = (select auth.uid()));

create policy "households_update_admins"
on public.households for update
to authenticated
using (
    created_by = (select auth.uid())
    or private.is_household_admin(id)
)
with check (
    created_by = (select auth.uid())
    or private.is_household_admin(id)
);

create policy "households_delete_admins"
on public.households for delete
to authenticated
using (
    created_by = (select auth.uid())
    or private.is_household_admin(id)
);

create policy "household_members_select_household"
on public.household_members for select
to authenticated
using (private.is_household_member(household_id));

create policy "household_members_insert_owner_or_admin"
on public.household_members for insert
to authenticated
with check (
    (
        user_id = (select auth.uid())
        and role = 'owner'
        and exists (
            select 1
            from public.households
            where id = household_id
              and created_by = (select auth.uid())
        )
    )
    or private.is_household_admin(household_id)
);

create policy "household_members_update_admins"
on public.household_members for update
to authenticated
using (private.is_household_admin(household_id))
with check (private.is_household_admin(household_id));

create policy "household_members_delete_admins"
on public.household_members for delete
to authenticated
using (private.is_household_admin(household_id));

create policy "grocery_lists_select_accessible"
on public.grocery_lists for select
to authenticated
using (
    owner_id = (select auth.uid())
    or private.is_household_member(household_id)
);

create policy "grocery_lists_insert_owner_or_household"
on public.grocery_lists for insert
to authenticated
with check (
    owner_id = (select auth.uid())
    and (
        household_id is null
        or private.is_household_member(household_id)
    )
);

create policy "grocery_lists_update_accessible"
on public.grocery_lists for update
to authenticated
using (
    owner_id = (select auth.uid())
    or private.is_household_member(household_id)
)
with check (
    owner_id = (select auth.uid())
    or private.is_household_member(household_id)
);

create policy "grocery_lists_delete_owner_or_household_admin"
on public.grocery_lists for delete
to authenticated
using (
    owner_id = (select auth.uid())
    or private.is_household_admin(household_id)
);

create policy "grocery_list_items_select_accessible"
on public.grocery_list_items for select
to authenticated
using (private.can_access_list(grocery_list_id));

create policy "grocery_list_items_insert_accessible"
on public.grocery_list_items for insert
to authenticated
with check (private.can_access_list(grocery_list_id));

create policy "grocery_list_items_update_accessible"
on public.grocery_list_items for update
to authenticated
using (private.can_access_list(grocery_list_id))
with check (private.can_access_list(grocery_list_id));

create policy "grocery_list_items_delete_accessible"
on public.grocery_list_items for delete
to authenticated
using (private.can_access_list(grocery_list_id));

create policy "stores_select_authenticated"
on public.stores for select
to authenticated
using (true);

create policy "products_select_authenticated"
on public.products for select
to authenticated
using (true);

create policy "store_products_select_authenticated"
on public.store_products for select
to authenticated
using (true);

create policy "price_snapshots_select_authenticated"
on public.price_snapshots for select
to authenticated
using (true);

create policy "affiliate_click_events_select_own"
on public.affiliate_click_events for select
to authenticated
using (user_id = (select auth.uid()));

create policy "affiliate_click_events_insert_own"
on public.affiliate_click_events for insert
to authenticated
with check (user_id = (select auth.uid()));
