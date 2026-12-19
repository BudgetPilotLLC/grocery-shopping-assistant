alter table pc_pricing.receipt_inbox add column companion text, add column confirmed_pair boolean not null default false;
-- Keep the original records for audit without displaying duplicate observations.
alter table pc_pricing.receipt_inbox add column superseded boolean not null default false;
update pc_pricing.receipt_inbox set superseded=true
where store_key='publix-405' and day='2026-12-14' and (product,cents) in (('BLUEBERRY MUFFINS',559),('NESTLE MINI CHOC CHIP F',507))
and exists(select from pc_pricing.receipt_inbox b where b.store_key='publix-405' and b.day='2026-12-14' and
 b.product=case receipt_inbox.product when 'BLUEBERRY MUFFINS' then 'BLUEBERRY MUFFINS F' else 'NESTLE MINI CHOC CHIP' end and b.cents=receipt_inbox.cents);
create unique index receipt_publix_lines on pc_pricing.receipt_inbox(store_key,day,(regexp_replace(trim(product),' +F$','')),cents,barcode,size_hint) where not superseded and store_key like 'publix-%';
update pc_pricing.receipt_inbox i set deal='bogo',conditional=true,confirmed_pair=true,companion=v.free
from (values ('BLUEBERRY MUFFINS F',559,'CORN MUFFINS'),('GM CTC CRL GS F',899,'GM CTC CRL GS'),('PILLS GRANDS SOUTHERN 20C F',629,'PILLS GRANDS SOUTHERN 20C')) v(paid,amount,free)
where i.store_key='publix-405' and i.day='2026-12-14' and not i.superseded and i.product=v.paid and i.cents=v.amount and exists(select from pc_pricing.receipt_inbox b where b.day=i.day and b.store_key=i.store_key and b.cents=0 and regexp_replace(b.product,' +F$','')=v.free);
create or replace function pc_pricing.receipt_review(action text,payload jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
 setup jsonb:=pc_pricing.scan('setup','{}');
 today date:=(now() at time zone 'America/New_York')::date;
 d date; r jsonb; item text; code text; hint text; n int:=0; added int:=0;
 peer text; line pc_pricing.receipt_inbox%rowtype;
begin
 if action='stage' then
  d:=(payload->>'day')::date;
  if payload->'consent' is distinct from 'true'::jsonb or d is null or d not between today-6 and today
   or not exists(select from jsonb_array_elements(setup->'stores') s where s->>'id'=payload->>'store')
   or jsonb_typeof(payload->'items') is distinct from 'array' or jsonb_array_length(payload->'items') not between 1 and 50
  then raise exception 'Invalid receipt'; end if;
  delete from pc_pricing.receipt_inbox where day<today-6;
  for r in select value from jsonb_array_elements(payload->'items') loop
   item:=upper(trim(r->>'product')); code:=coalesce(r->>'upc',''); hint:=coalesce(r->>'pack','');
   if item is null or length(item) not between 2 and 80 or item !~ '[A-Z]' or item ~ '[^A-Z0-9 .&''+-]|([0-9][^A-Z]*){7}|\m(CARD|PHONE|VISA|PAYMENT|ACCOUNT|AUTH|DEBIT|EMAIL|CASHIER|CUSTOMER|TOTAL|TAX|SAVINGS|CREDIT|BALANCE|REWARDS|ADDRESS|LOYALTY)\M'
    or (code<>'' and pc_pricing.valid_upc(code) is not true)
    or (hint<>'' and hint !~ '^[0-9]{1,6}(\.[0-9]{1,3})? (oz|fl oz|lb|g|kg|ml|l|ct|gal)$')
    or (r->>'cents' ~ '^(0|[1-9][0-9]{0,5})$') is not true then continue; end if;
   peer:=null;
   if r->>'deal'='bogo' and r->>'companion' ~ '^[A-Z .&+-]{2,80}$|^[A-Z .&+-]{2,70}[0-9]{1,3}C$' and exists(
    select from jsonb_array_elements(payload->'items') f where f->>'cents'='0' and regexp_replace(upper(trim(f->>'product')),' +F$','')=r->>'companion'
   ) then peer:=r->>'companion'; end if;
   insert into pc_pricing.receipt_inbox(store_key,day,product,cents,barcode,size_hint,conditional,deal,companion)
   values(payload->>'store',d,item,(r->>'cents')::int,code,hint,r->>'cents'='0' or coalesce(r->>'deal','') in ('possible','free','bogo') or payload->'conditional' is distinct from 'false'::jsonb,case when r->>'cents'='0' then 'free' when r->>'deal'='bogo' then 'bogo' when r->>'deal'='possible' then 'possible' else '' end,peer)
   on conflict do nothing;
   if found then added:=added+1; end if;
   n:=n+1;
  end loop;
  if added>0 then
   insert into pc_pricing.scan_limits as l values(auth.uid(),today,added)
   on conflict(user_id) do update set day=today,submissions=case when l.day=today then l.submissions+added else added end
   where l.day<>today or l.submissions+added<=50;
   if not found then raise exception 'Daily limit'; end if;
  end if;
  if payload->'counts'='true'::jsonb then return jsonb_build_object('accepted',n,'added',added); end if; return to_jsonb(n);
 end if;
 if setup->'admin' is distinct from 'true'::jsonb then raise exception 'Reviewer required'; end if;
 if action='inbox' then
  return (select coalesce(jsonb_agg(t),'[]') from (
   select i.id,i.store_key as store,i.product,i.cents,i.day,i.companion,i.confirmed_pair,i.conditional,i.deal,i.suggestion,i.barcode,i.size_hint as hint,
    m.upc,m.product as title,m.qty::text as size,m.unit
   from (select * from pc_pricing.receipt_inbox where not superseded and day>=today-6 order by day desc,id limit 50 offset greatest(0,coalesce((payload->>'offset')::int,0))) i
   left join lateral (
    select min(upc) upc,min(product) product,min(qty) qty,min(unit) unit from (
     select p.upc,p.product,p.qty,p.unit from pc_pricing.pack_refs p
     where (i.barcode<>'' and p.upc=i.barcode) or (i.barcode='' and regexp_replace(upper(p.product),'[^A-Z0-9]','','g')=regexp_replace(regexp_replace(i.product,' +F$',''),'[^A-Z0-9]','','g'))
     union select a.upc,a.product,a.qty,a.unit from pc_pricing.receipt_alias a
     where a.store_key=i.store_key and regexp_replace(a.label,' +F$','')=regexp_replace(i.product,' +F$','') and i.barcode in ('',a.upc)
    ) candidates where i.size_hint='' or (nullif(split_part(i.size_hint,' ',1),'')::numeric=qty and substr(i.size_hint,strpos(i.size_hint,' ')+1)=unit)
    having count(*)=1
   ) m on true
  ) t);
 end if;
 select * into strict line from pc_pricing.receipt_inbox where not superseded and id=(payload->>'id')::uuid for update;
 if action='resolve' then
  item:=trim(payload->>'product'); code:=payload->>'upc';
  if line.cents=0 or line.deal in ('free','bogo') then raise exception 'Promotion only'; end if;
  if payload->'verified' is distinct from 'true'::jsonb or item !~ '[[:alpha:]]' or item ~ '[@[:cntrl:]]|([0-9][^[:alpha:]]*){7}'
    or line.barcode not in ('',code) or line.day::timestamp at time zone 'UTC' <= now()-interval '7 days' then raise exception 'Verify receipt'; end if;
  insert into pc_pricing.observations(store_key,upc,product,quantity,unit,cents,source,observed_at,expires_at)
   values(line.store_key,code,item,(payload->>'size')::numeric,payload->>'unit',line.cents,'receipt',line.day::timestamp at time zone 'UTC',(line.day+7)::timestamp at time zone 'UTC');
  insert into pc_pricing.receipt_alias values(line.store_key,line.product,code,item,(payload->>'size')::numeric,payload->>'unit') on conflict do nothing;
 elsif action<>'dismiss' or action is null then raise exception 'Invalid action'; end if;
 delete from pc_pricing.receipt_inbox where id=line.id;
 return 'true';
end $$;
