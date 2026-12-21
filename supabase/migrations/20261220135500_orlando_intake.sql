begin;
create extension if not exists pg_cron;
create extension if not exists http with schema extensions;
create table pc_pricing.orlando_open (
 source_id bigint primary key, address text not null, store_key text,
 purchased date not null, label text, pack text, code text,
 cents int not null, last_seen timestamptz not null default now()
);
alter table pc_pricing.orlando_open enable row level security;
revoke all on pc_pricing.orlando_open from public,anon,authenticated;
create function pc_pricing.street(v text) returns text language sql immutable strict set search_path='' as $$
 select trim(regexp_replace(regexp_replace(regexp_replace(regexp_replace(regexp_replace(regexp_replace(lower(v),'[.,]','','g'),'\meast\M','e','g'),'\mwest\M','w','g'),'\mboulevard\M','blvd','g'),'\mstreet\M','st','g'),' +',' ','g'))
$$;
create function pc_pricing.refresh_orlando() returns integer language plpgsql security invoker set search_path='' as $$
declare response record; affected integer;
begin
 select status,content into strict response from extensions.http_get('https://prices.openfoodfacts.org/api/v1/prices?lat=28.5383&lon=-81.3792&radius_km=35&currency=USD&order_by=-date&size=50');
 if response.status<>200 or length(response.content)>2000000 or jsonb_typeof(response.content::jsonb->'items') is distinct from 'array' then raise exception 'Open Prices unavailable'; end if;
 insert into pc_pricing.orlando_open(source_id,address,store_key,purchased,label,pack,code,cents)
 with raw as (
 select j,j#>>'{location,osm_display_name}' addr,j#>>'{location,osm_address_postcode}' zip
 from jsonb_array_elements(response.content::jsonb->'items') j
 where j->>'currency'='USD' and j->>'type'='PRODUCT' and j->>'duplicate_of' is null
 and j#>>'{location,osm_address_country_code}'='US' and j->>'id' ~ '^[0-9]{1,16}$'
 and j->>'price' ~ '^[0-9]{1,4}([.][0-9]{1,2}0*)?$' and j->>'date' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
 limit 50)
 select distinct on (j->>'id') (j->>'id')::bigint,addr,
 (select case when count(*)=1 then min(provider_store_id) end from public.stores s
 where s.provider='pantrycents' and s.region='FL' and s.zip=r.zip and s.name like 'Orlando, %'
 and lower(s.banner)=lower(split_part(addr,',',1))
 and pc_pricing.street(split_part(addr,',',2)||' '||split_part(addr,',',3))=pc_pricing.street(substr(s.name,10))),
 (j->>'date')::date,left(j#>>'{product,product_name}',120),left(j#>>'{product,quantity}',60),left(j->>'product_code',16),((j->>'price')::numeric*100)::int
 from raw r where addr like '%, Orlando, Orange County, Florida, '||zip||', United States'
 and lower(split_part(addr,',',1)) in ('publix','aldi','walmart','walmart supercenter','winn-dixie','sam''s club')
 and (j->>'price')::numeric>0 and (j->>'date')::date<=current_date
 on conflict(source_id) do update set last_seen=now(),store_key=excluded.store_key,address=excluded.address,purchased=excluded.purchased,label=excluded.label,pack=excluded.pack,code=excluded.code,cents=excluded.cents;
 get diagnostics affected=row_count;
 return affected;
end $$;
revoke all on function pc_pricing.refresh_orlando(),pc_pricing.street(text) from public,anon,authenticated;
create view pc_pricing.orlando_intake with (security_invoker=true) as
 select 'Open Prices' as origin,source_id::text as ref,store_key,purchased,label,cents from pc_pricing.orlando_open
 union all
 select 'Opt-in receipt',i.id::text,i.store_key,i.day,i.product,i.cents from pc_pricing.receipt_inbox i
 join public.stores s on s.provider='pantrycents' and s.provider_store_id=i.store_key and s.region='FL'
 where not i.superseded and i.cents>0 and (s.name like 'Orlando,%' or i.store_key='publix-405')
 and s.banner in ('Publix','Walmart','ALDI','Winn-Dixie','Sam''s Club')
 union all
 select 'Retailer',id::text,store_key,checked::date,product,cents from pc_pricing.store_checks;
revoke all on pc_pricing.orlando_intake from public,anon,authenticated;
select cron.schedule('pc-orlando-open-daily','12 12 * * *','select pc_pricing.refresh_orlando()');
commit;
