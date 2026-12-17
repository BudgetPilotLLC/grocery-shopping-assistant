create or replace function private.is_household_member(target_household_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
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
set search_path = ''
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
set search_path = ''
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

revoke update on public.profiles from authenticated;
grant update (display_name, default_zip, preferred_stores) on public.profiles to authenticated;

revoke update on public.households from authenticated;
grant update (name) on public.households to authenticated;

revoke update on public.household_members from authenticated;
grant update (role) on public.household_members to authenticated;

revoke update on public.grocery_lists from authenticated;
grant update (name, status, archived_at, updated_at) on public.grocery_lists to authenticated;

revoke update on public.grocery_list_items from authenticated;
grant update (
    item_text,
    parsed_quantity,
    parsed_unit,
    category,
    checked,
    sort_order,
    selected_product_id,
    selected_store_product_id
) on public.grocery_list_items to authenticated;

alter table public.grocery_lists
add constraint grocery_lists_name_length_check
check (char_length(btrim(name)) between 1 and 120) not valid;

alter table public.grocery_list_items
add constraint grocery_list_items_text_length_check
check (char_length(btrim(item_text)) between 1 and 500) not valid;

alter table public.grocery_list_items
add constraint grocery_list_items_sort_order_check
check (sort_order between 0 and 9999) not valid;

create or replace function public.replace_grocery_list_items(
    p_grocery_list_id uuid,
    p_items jsonb
)
returns void
language plpgsql
security invoker
set search_path = ''
as $$
begin
    if p_grocery_list_id is null then
        raise exception 'A grocery list ID is required.' using errcode = '22023';
    end if;

    if jsonb_typeof(coalesce(p_items, '[]'::jsonb)) <> 'array' then
        raise exception 'Grocery list items must be an array.' using errcode = '22023';
    end if;

    if jsonb_array_length(coalesce(p_items, '[]'::jsonb)) > 500 then
        raise exception 'A grocery list cannot contain more than 500 items.' using errcode = '22023';
    end if;

    if not exists (
        select 1
        from public.grocery_lists
        where id = p_grocery_list_id
    ) then
        raise exception 'The grocery list is unavailable.' using errcode = '42501';
    end if;

    if exists (
        select 1
        from jsonb_to_recordset(coalesce(p_items, '[]'::jsonb)) as item(
            id uuid,
            item_text text,
            checked boolean,
            sort_order integer
        )
        where item.id is null
           or char_length(btrim(coalesce(item.item_text, ''))) not between 1 and 500
           or item.sort_order is null
           or item.sort_order not between 0 and 9999
    ) then
        raise exception 'One or more grocery list items are invalid.' using errcode = '22023';
    end if;

    delete from public.grocery_list_items
    where grocery_list_id = p_grocery_list_id;

    insert into public.grocery_list_items (
        id,
        grocery_list_id,
        item_text,
        checked,
        sort_order
    )
    select
        item.id,
        p_grocery_list_id,
        btrim(item.item_text),
        coalesce(item.checked, false),
        item.sort_order
    from jsonb_to_recordset(coalesce(p_items, '[]'::jsonb)) as item(
        id uuid,
        item_text text,
        checked boolean,
        sort_order integer
    );

    update public.grocery_lists
    set updated_at = now()
    where id = p_grocery_list_id;
end;
$$;

revoke all on function public.replace_grocery_list_items(uuid, jsonb) from public, anon;
grant execute on function public.replace_grocery_list_items(uuid, jsonb) to authenticated, service_role;
