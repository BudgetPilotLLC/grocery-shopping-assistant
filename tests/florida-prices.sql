begin;
do $$
declare x uuid; y uuid;
begin
 insert into pc_pricing.observations(store_key,upc,product,quantity,unit,cents,source,observed_at,expires_at)
 values('publix-1721','036000291452','Rollback test',12,'ct',159,'shelf',now(),now()+interval '1 day') returning id into x;
 y:=pc_pricing.approve(x);
 if pc_pricing.approve(x)<>y or (select count(*) from public.fl_current_prices where upc='036000291452' and price=1.59)<>1 then raise exception 'price failed'; end if;
 if pc_pricing.valid_upc('036000291453') or has_schema_privilege('authenticated','pc_pricing','usage') or has_table_privilege('anon','public.fl_current_prices','select') or has_table_privilege('authenticated','public.price_snapshots','insert') then raise exception 'access or checksum failed'; end if;
 insert into pc_pricing.observations(store_key,upc,product,quantity,unit,cents,source,observed_at,expires_at,conditions)
 values('walmart-2627','036000291452','Rollback test',12,'ct',129,'weekly_ad',now(),now()+interval '1 day','member') returning id into x;
 begin
 perform pc_pricing.approve(x);
 raise exception 'promo leak' using errcode='22000';
 exception when raise_exception then if sqlerrm not like 'Conditional%' then raise; end if;
 end;
end $$;
set local role authenticated;
select count(*) as expected_one from public.fl_current_prices where upc='036000291452' and price=1.59;
rollback;
