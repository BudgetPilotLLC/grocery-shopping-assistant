create or replace function private.set_updated_at()
returns trigger
language plpgsql
set search_path = pg_catalog
as $$
begin
    new.updated_at = now();
    return new;
end;
$$;

create index grocery_list_items_selected_store_product_id_idx
    on public.grocery_list_items(selected_store_product_id);

create index affiliate_click_events_store_product_id_idx
    on public.affiliate_click_events(store_product_id);

create index affiliate_click_events_grocery_list_item_id_idx
    on public.affiliate_click_events(grocery_list_item_id);
