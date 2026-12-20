begin;
insert into public.stores(provider,provider_store_id,banner,name,region,zip,website_url) values
('pantrycents','amazon-fresh-delivery-32818','Amazon Fresh','Orlando delivery','FL','32818','https://www.amazon.com/fmc/deals'),
('pantrycents','whole-foods-10580','Whole Foods Market','Winter Park North','FL','32789','https://www.wholefoodsmarket.com/sales-flyer?store-id=10580')
on conflict do nothing;
alter table pc_pricing.ad_leads drop constraint if exists ad_leads_banner_check;
alter table pc_pricing.ad_leads add constraint ad_leads_banner_check check (banner in ('Publix','Walmart','ALDI','Winn-Dixie','Sam''s Club','Amazon Fresh','Whole Foods Market'));
create table if not exists public.personal_grocery_history(
 owner_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
 banner text not null check(banner in ('Amazon Fresh','Whole Foods Market')),
 zip text not null check(zip ~ '^[0-9]{5}$'),
 purchased date not null check(purchased<=current_date),
 product text not null check(length(product) between 2 and 120),
 pack text not null check(length(pack) between 1 and 80),
 quantity int not null check(quantity between 1 and 100),
 line_cents int not null check(line_cents between 1 and 999999),
 unit_cents int not null check(unit_cents between 1 and 999999),
 basis text not null check(basis in ('lb','ordered package')),
 review boolean not null default false,
 primary key(owner_id,banner,zip,purchased,product,pack,quantity,line_cents)
);
alter table public.personal_grocery_history enable row level security;
revoke all on public.personal_grocery_history from public,anon,authenticated;
grant select,insert,delete on public.personal_grocery_history to authenticated;
drop policy if exists own_history on public.personal_grocery_history;
create policy own_history on public.personal_grocery_history for all to authenticated using(owner_id=auth.uid()) with check(owner_id=auth.uid());
commit;
