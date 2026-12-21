create or replace function pc_pricing.stage_receipt(batch jsonb) returns integer
language plpgsql security invoker set search_path='' as $$
declare
 s public.stores%rowtype;
 p pc_pricing.pack_refs%rowtype;
 r jsonb;
 d date;
 first_seen timestamptz;
 n integer:=0;
 seen text[]:='{}';
begin
 if batch->'consent' is distinct from 'true'::jsonb
 or jsonb_typeof(batch->'items') is distinct from 'array'
 or jsonb_array_length(batch->'items') not between 1 and 50
 or (batch->>'day' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$') is not true
 then raise exception 'Invalid receipt or consent'; end if;
 select * into strict s from public.stores where provider='pantrycents' and region='FL'
 and provider_store_id=batch->>'store'
 and zip=batch->>'zip' and name=(case when provider_store_id='publix-405' then 'Ocoee, ' else 'Orlando, ' end)||(batch->>'address')
 and banner in ('Publix','Walmart','ALDI','Winn-Dixie');
 d:=(batch->>'day')::date;
 first_seen:=d::timestamp at time zone 'UTC';
 if d>(now() at time zone 'America/New_York')::date or first_seen+interval '7 days'<=now()
 then raise exception 'Receipt date outside review window'; end if;
 for r in select value from jsonb_array_elements(batch->'items') loop
   if r->'count' is distinct from '1'::jsonb or r->'unconditional' is distinct from 'true'::jsonb
   or jsonb_typeof(r->'cents') is distinct from 'number' or (r->>'cents' ~ '^[1-9][0-9]{0,5}$') is not true
   or jsonb_typeof(r->'qty') is distinct from 'number' or (r ? 'upc' and jsonb_typeof(r->'upc') not in ('null','string'))
   or coalesce(nullif(r->>'upc',''),jsonb_build_array(trim(r->>'product'),trim_scale((r->>'qty')::numeric),r->>'unit')::text)=any(seen) then raise exception 'Invalid or duplicate package'; end if;
   if nullif(r->>'upc','') is null then
     p.upc:=null; p.product:=trim(r->>'product'); p.qty:=(r->>'qty')::numeric; p.unit:=r->>'unit';
     if p.product !~ '[[:alpha:]]' or p.product ~ '[@[:cntrl:]]|([0-9][^[:alpha:]]*){7}' then raise exception 'Check name'; end if;
   else
   select * into strict p from pc_pricing.pack_refs where upc=r->>'upc'
    and product=r->>'product' and qty=(r->>'qty')::numeric and unit=r->>'unit';
   end if;
   seen:=array_append(seen,coalesce(p.upc,jsonb_build_array(p.product,trim_scale(p.qty),p.unit)::text));
   insert into pc_pricing.observations(store_key,upc,product,quantity,unit,cents,source,observed_at,expires_at)
   values(s.provider_store_id,p.upc,p.product,p.qty,p.unit,(r->>'cents')::int,'receipt',first_seen,first_seen+interval '7 days')
   on conflict do nothing;
   if found then n:=n+1;
   elsif not exists(select from pc_pricing.observations o where o.store_key=s.provider_store_id
    and o.upc is not distinct from p.upc and o.observed_at=first_seen and o.source='receipt' and not o.rejected and o.conditions is null
    and o.cents=(r->>'cents')::int and o.quantity=p.qty and o.unit=p.unit and o.product=p.product)
   then raise exception 'Existing observation needs review'; end if;
 end loop;
 return n;
end $$;
revoke execute on function pc_pricing.stage_receipt(jsonb) from public,anon,authenticated;
