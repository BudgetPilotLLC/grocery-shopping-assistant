create function pc_pricing.receipt_suggestion(store text,label text) returns text
language sql immutable strict set search_path='' as $$
 select case when store like 'publix-%' then case
 when s ~ '^(GM|GENERAL MILLS) (CTC|CINNAMON TOAST CRUNCH) (CRL|CEREAL)( GS)?$' then 'General Mills Cinnamon Toast Crunch cereal'
 when s ~ '^(PILLS|PILLSBURY) GRANDS SOUTHERN( STYLE)?( 20C| 20 CT)?$' then 'Pillsbury Grands Southern Style biscuits'
 when s ~ '^NESTLE MINI CHOC(OLATE)? CHIPS?$' then 'Nestle mini chocolate chips'
 when s ~ '^(PBX|PUBLIX) MILK (RF|REDUCED FAT)( GREEN)?( GA| GAL)?$' then 'Publix reduced fat milk'
 when s ~ '^PRETZELS PEANUT ?BUTTER (PBX|PUBLIX)$' then 'Publix peanut butter pretzels'
 when s ~ '^(BLUEBERRY|CORN) MUFFINS?$' then initcap(s)
 end end from (select trim(regexp_replace(regexp_replace(upper(trim(label)),'[^A-Z0-9]+',' ','g'),' +F$','')) s) q
$$;
revoke execute on function pc_pricing.receipt_suggestion(text,text) from public,anon,authenticated;
alter table pc_pricing.receipt_inbox drop constraint receipt_inbox_cents_check,
 add constraint receipt_inbox_cents_check check(cents between 0 and 999999 and (cents>0 or conditional)),
 add column deal text not null default '',
 add column origin text not null default 'scan',
 add column suggestion text generated always as (pc_pricing.receipt_suggestion(store_key,product)) stored;
create or replace function pc_pricing.receipt_review(action text,payload jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
 setup jsonb:=pc_pricing.scan('setup','{}');
 today date:=(now() at time zone 'America/New_York')::date;
 d date; r jsonb; item text; code text; hint text; n int:=0; added int:=0;
 line pc_pricing.receipt_inbox%rowtype;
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
   insert into pc_pricing.receipt_inbox(store_key,day,product,cents,barcode,size_hint,conditional,deal)
   values(payload->>'store',d,item,(r->>'cents')::int,code,hint,r->>'cents'='0' or coalesce(r->>'deal','') in ('possible','free') or payload->'conditional' is distinct from 'false'::jsonb,case when r->>'cents'='0' then 'free' when r->>'deal'='possible' then 'possible' else '' end)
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
  return to_jsonb(n);
 end if;
 if setup->'admin' is distinct from 'true'::jsonb then raise exception 'Reviewer required'; end if;
 if action='inbox' then
  return (select coalesce(jsonb_agg(t),'[]') from (
   select i.id,i.store_key as store,i.product,i.cents,i.day,i.conditional,i.deal,i.suggestion,i.barcode,i.size_hint as hint,
    m.upc,m.product as title,m.qty::text as size,m.unit
   from (select * from pc_pricing.receipt_inbox where day>=today-6 order by day desc,id limit 50 offset greatest(0,coalesce((payload->>'offset')::int,0))) i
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
 select * into strict line from pc_pricing.receipt_inbox where id=(payload->>'id')::uuid for update;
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
