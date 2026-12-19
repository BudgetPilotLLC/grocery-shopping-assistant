begin;
do $$
declare anchor uuid; d date:=(now() at time zone 'America/New_York')::date;
begin
insert into pc_pricing.receipt_alias values('publix-405','TEST MILK','012345678905','Test milk',1,'gal');
insert into pc_pricing.observations(store_key,upc,product,quantity,unit,cents,source,observed_at,expires_at)
values('publix-405','012345678905','Test milk',1,'gal',399,'receipt',now()-interval '2 days',now()+interval '2 days') returning id into anchor;
perform pc_pricing.approve(anchor);
insert into pc_pricing.receipt_inbox(store_key,day,product,cents,barcode,size_hint,conditional)
values ('publix-405',d,'TEST MILK',399,'','',true),('publix-405',d,'TEST MILK',398,'','',false),
('publix-405',d,'TEST MILK',399,'','2 gal',false);
if exists(select from pc_pricing.observations where auto_anchor=anchor) then raise exception 'false positive'; end if;
insert into pc_pricing.receipt_inbox(store_key,day,product,cents,barcode,size_hint,conditional)
values('publix-405',d,'TEST MILK',399,'','1 gal',false);
if not exists(select from pc_pricing.observations where auto_anchor=anchor) then raise exception 'missing match'; end if;
end $$;
rollback;
