insert into public.stores(provider,provider_store_id,banner,name,region,zip,website_url)
values ('pantrycents','publix-405','Publix','Ocoee, 8863 W Colonial Dr','FL','34761','https://www.publix.com/locations/405-good-homes-plaza')
on conflict do nothing;
