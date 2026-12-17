alter table public.grocery_lists
add constraint grocery_lists_name_no_control_characters_check
check (name !~ '[[:cntrl:]]') not valid;

alter table public.grocery_list_items
add constraint grocery_list_items_text_no_control_characters_check
check (item_text !~ '[[:cntrl:]]') not valid;
