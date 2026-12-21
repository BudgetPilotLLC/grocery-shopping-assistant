begin;
create temporary table samples on commit drop as select provider_store_id as k,zip,case when banner='Amazon Fresh' then 'delivery' else 'in_store' end as mode,'https://'||split_part(website_url,'/',3)||'/test' as url,(now() at time zone 'America/New_York')::date as d from public.stores where provider='pantrycents' and provider_store_id in ('publix-405','walmart-4588','aldi-fl-32808-1768','winn-dixie-2269','sams-club-6218','amazon-fresh-delivery-32818');
do $$ begin
for i in 1..3 loop
insert into pc_pricing.store_checks(store_key,zip,channel,proof,product,qty,unit,cents,starts,ends,checked,unrestricted)
select k,zip,mode,url,'Test Milk '||n,1,'gal',case when n=3 and i=1 then 399 else 349 end,d-2,d+2,case when i=1 then now()-interval '24 hours' else now() end,n<>2 from samples cross join generate_series(1,3) n;
end loop;
end $$;
set local role authenticated;
select banner,product_name,price,count(*) from public.fl_current_prices where product_name like 'Test Milk %' group by 1,2,3;
rollback;
