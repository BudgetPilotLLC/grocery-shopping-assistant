begin;
do $$
declare
 a uuid;
 o uuid;
 url text;
begin
 select website_url into strict url from public.stores where provider='pantrycents' and provider_store_id='walmart-4588';
 insert into pc_pricing.ad_leads(banner,market,product,pack,cents,terms,source_url,starts,ends,checked)
 values('Walmart','Orlando','Dole pineapple slices in heavy syrup','20 oz',321,'Test only','https://www.walmart.com/test',(now() at time zone 'America/New_York')::date,(now() at time zone 'America/New_York')::date+1,(now() at time zone 'America/New_York')::date)
 returning id into a;
 begin
 perform pc_pricing.stage_branch_ad(a,'walmart-4588',url,'https://www.walmart.com/test','038900001025',20,'oz',322,(now() at time zone 'America/New_York')::date,true);
 raise exception 'Accepted wrong price';
 exception when no_data_found then null; end;
 o:=pc_pricing.stage_branch_ad(a,'walmart-4588',url,'https://www.walmart.com/test','038900001025',20,'oz',321,(now() at time zone 'America/New_York')::date,true);
 if o is distinct from pc_pricing.stage_branch_ad(a,'walmart-4588',url,'https://www.walmart.com/test','038900001025',20,'oz',321,(now() at time zone 'America/New_York')::date,true)
 or not exists(select from pc_pricing.orlando_matches where ad_id=a and observation_id=o and status='review')
 or exists(select from public.price_snapshots where observation_id=o)
 or has_table_privilege('authenticated','pc_pricing.orlando_matches','select')
 then raise exception 'Review isolation failed'; end if;
end $$;
rollback;
