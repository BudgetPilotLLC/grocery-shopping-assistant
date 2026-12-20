begin;
do $$
declare anchor uuid; d date:=(now() at time zone 'America/New_York')::date;
begin
insert into pc_pricing.receipt_alias values('publix-405','TEST MILK',null,'Test milk',1,'gal');
insert into pc_pricing.observations(store_key,upc,product,quantity,unit,cents,source,observed_at,expires_at)
values('publix-405',null,'Test milk',1,'gal',399,'receipt',now()-interval '2 days',now()+interval '2 days') returning id into anchor;
perform pc_pricing.approve(anchor);
insert into pc_pricing.receipt_inbox(store_key,day,product,cents,barcode,size_hint,conditional)
values ('publix-405',d,'TEST MILK',399,'','',true),('publix-405',d,'TEST MILK',398,'','',false),
('publix-405',d,'TEST MILK',399,'','2 gal',false);
if exists(select from pc_pricing.observations where auto_anchor=anchor) then raise exception 'false positive'; end if;
insert into pc_pricing.receipt_inbox(store_key,day,product,cents,barcode,size_hint,conditional)
values('publix-405',d,'TEST MILK',399,'','1 gal',false);
if not exists(select from pc_pricing.observations where auto_anchor=anchor) then raise exception 'missing match'; end if;
insert into pc_pricing.observations(store_key,upc,product,quantity,unit,cents,source,observed_at,expires_at)
values('publix-405',null,'Test almond milk',1,'gal',399,'receipt',now()-interval '1 day',now()+interval '1 day');
if (select count(*) from public.fl_current_prices where upc='' and product_name='Test milk')<>1 then raise exception 'feed duplicate'; end if;
if exists(select from public.fl_current_prices where product_name='Test almond milk') then raise exception 'wrong product'; end if;
end $$;
do $$
declare
 b jsonb:=jsonb_build_object('store','walmart-4588','zip','32808','address','3101 W Princeton St',
 'day',(now() at time zone 'America/New_York')::date,'consent',true,
 'items','[{"product":"Jiffy corn muffin mix","qty":8.5,"unit":"oz","count":1,"unconditional":true,"cents":79}]'::jsonb);
begin
 if has_function_privilege('authenticated','pc_pricing.stage_receipt(jsonb)','execute')
 or has_function_privilege('anon','pc_pricing.stage_receipt(jsonb)','execute') then raise exception 'privilege leak'; end if;
 if pc_pricing.stage_receipt(b)<>1 then raise exception 'stage failed'; end if;
 if pc_pricing.stage_receipt(b)<>0 then raise exception 'duplicate'; end if;
 if exists(select from public.fl_current_prices where store_key='walmart-4588' and upc='')
 then raise exception 'publication leak'; end if;
end $$;
do $$
declare
 a uuid;
 o uuid;
 url text;
begin
 select website_url into strict url from public.stores where provider='pantrycents' and provider_store_id='walmart-4588';
 insert into pc_pricing.ad_leads(banner,market,product,pack,cents,terms,source_url,starts,ends,checked)
 values('Walmart','Orlando','Test plain milk','20 oz',321,'Test only','https://www.walmart.com/test',(now() at time zone 'America/New_York')::date,(now() at time zone 'America/New_York')::date+1,(now() at time zone 'America/New_York')::date)
 returning id into a;
 begin
 perform pc_pricing.stage_branch_ad(a,'walmart-4588',url,'https://www.walmart.com/test',null,20,'oz',322,(now() at time zone 'America/New_York')::date,true);
 raise exception 'Accepted wrong price';
 exception when no_data_found then null; end;
 o:=pc_pricing.stage_branch_ad(a,'walmart-4588',url,'https://www.walmart.com/test',null,20,'oz',321,(now() at time zone 'America/New_York')::date,true);
 if o is distinct from pc_pricing.stage_branch_ad(a,'walmart-4588',url,'https://www.walmart.com/test',null,20,'oz',321,(now() at time zone 'America/New_York')::date,true)
 or not exists(select from pc_pricing.orlando_matches where ad_id=a and observation_id=o and status='review')
 or exists(select from public.price_snapshots where observation_id=o)
 or has_table_privilege('authenticated','pc_pricing.orlando_matches','select')
 then raise exception 'Review isolation failed'; end if;
end $$;
rollback;
