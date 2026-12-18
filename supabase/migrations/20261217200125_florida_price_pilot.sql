-- Florida pilot. Staff enter observations in SQL Editor. Only reviewed facts leave staging.
revoke all on public.stores, public.products, public.store_products, public.price_snapshots from public, anon, authenticated;
grant select on public.stores, public.products, public.store_products, public.price_snapshots to authenticated;
create schema pc_pricing;
revoke all on schema pc_pricing from public, anon, authenticated;

insert into public.stores(provider,provider_store_id,banner,name,region,zip,website_url) values
('pantrycents','publix-1721','Publix','Water Street Tampa, 555 Channelside Dr','FL','33602','https://www.publix.com/locations/1721-water-street-tampa'),
('pantrycents','walmart-2627','Walmart','Tampa, 2701 E Fletcher Ave','FL','33612','https://www.walmart.com/store/2627-tampa-fl'),
('pantrycents','walmart-5964','Walmart','Tampa, 1720 E Hillsborough Ave','FL','33610','https://www.walmart.com/store/5964-tampa-fl/');

create function pc_pricing.valid_upc(code text) returns boolean
language sql immutable strict set search_path = '' as $$
 select case when code ~ '^[0-9]{12}$' and code <> '000000000000' then
 (select sum(substr(code,i,1)::int * (1+2*(i%2))) % 10 = 0 from generate_series(1,12) i)
 else false end
$$;

create table pc_pricing.observations (
 id uuid primary key default gen_random_uuid(),
 store_key text not null,
 upc text not null check(pc_pricing.valid_upc(upc)),
 product text not null check(length(trim(product)) between 1 and 120),
 quantity numeric not null check(quantity between 0.001 and 999999 and quantity=round(quantity,3)),
 unit text not null check(unit in ('oz','fl oz','lb','g','kg','ml','l','ct','gal')),
 cents integer not null check(cents between 1 and 999999),
 source text not null check(source in ('shelf','receipt','weekly_ad')),
 observed_at timestamptz not null check(isfinite(observed_at) and observed_at<=now()),
 expires_at timestamptz not null check(expires_at>observed_at and expires_at<=observed_at+interval '7 days'),
 conditions text check(length(trim(conditions)) between 1 and 160),
 unique(store_key,upc,observed_at)
);
alter table pc_pricing.observations enable row level security;
revoke all on pc_pricing.observations from public,anon,authenticated;
alter table public.price_snapshots add column observation_id uuid unique references pc_pricing.observations(id),
 add column expires_at timestamptz;

create function pc_pricing.approve(observation uuid) returns uuid
language plpgsql security invoker set search_path = '' as $$
declare
 o pc_pricing.observations%rowtype;
 s public.stores%rowtype;
 pid uuid;
 sku uuid;
 result uuid;
begin
 select * into strict o from pc_pricing.observations where id=observation for update;
 select * into strict s from public.stores where provider='pantrycents'
   and provider_store_id=o.store_key and region='FL' and zip ~ '^[0-9]{5}$';
 select id into result from public.price_snapshots where observation_id=o.id;
 if found then return result; end if;
 if o.conditions is not null or o.expires_at<=now() or o.observed_at>now() then
   raise exception 'Conditional or stale price cannot be approved';
 end if;
 insert into public.products(canonical_name,upc) values(trim(o.product),o.upc)
 on conflict do nothing;
 select id into strict pid from public.products where upc=o.upc;
 perform pg_advisory_xact_lock(hashtextextended(o.upc,0));
 if exists(select 1 from public.store_products where provider='pantrycents' and product_id=pid
   and (package_qty is distinct from o.quantity or package_unit is distinct from o.unit)) then
   raise exception 'Conflicting UPC package';
 end if;
 insert into public.store_products(store_id,product_id,provider,provider_product_id,product_name,package_qty,package_unit)
 values(s.id,pid,'pantrycents',o.store_key||':'||o.upc,trim(o.product),o.quantity,o.unit)
 on conflict do nothing;
 select id into strict sku from public.store_products where provider='pantrycents'
 and provider_product_id=o.store_key||':'||o.upc and store_id=s.id and product_id=pid;
 insert into public.price_snapshots(store_product_id,zip,price,provider,source,captured_at,expires_at,observation_id)
 values(sku,s.zip,o.cents/100.0,'pantrycents',o.source,o.observed_at,o.expires_at,o.id) returning id into result;
 return result;
end $$;
revoke execute on all functions in schema pc_pricing from public,anon,authenticated;

create index pc_latest on public.price_snapshots(store_product_id,captured_at desc) where provider='pantrycents';
create view public.fl_current_prices with (security_invoker=true) as
select s.provider_store_id store_key,s.banner,s.name,s.zip,p.upc,k.product_name,k.package_qty,k.package_unit,
 h.price,h.source,h.captured_at,h.expires_at
from public.stores s join public.store_products k on k.store_id=s.id
join public.products p on p.id=k.product_id
cross join lateral (
 select price,source,captured_at,expires_at from public.price_snapshots
 where store_product_id=k.id and provider='pantrycents' and observation_id is not null
 order by captured_at desc limit 1
) h where s.region='FL' and s.provider='pantrycents' and h.expires_at>now();
revoke all on public.fl_current_prices from public,anon,authenticated;
grant select on public.fl_current_prices to authenticated;
