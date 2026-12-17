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
        item.item_text,
        coalesce(item.checked, false),
        coalesce(item.sort_order, 0)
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
