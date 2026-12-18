begin;
do $$
declare
 d timestamptz:=date_trunc('day',now() at time zone 'UTC') at time zone 'UTC';
 a uuid; b uuid; c uuid;
begin
 insert into pc_pricing.observations(store_key,upc,product,quantity,unit,cents,source,observed_at,expires_at)
 values('walmart-4588','036000291452','Test milk',1,'gal',399,'receipt',d-interval '2 days',d+interval '5 days') returning id into a;
 if exists(select from public.price_snapshots where observation_id=a) then raise exception 'first auto';end if;
 perform pc_pricing.approve(a);
 insert into pc_pricing.observations(store_key,upc,product,quantity,unit,cents,source,observed_at,expires_at)
 values('walmart-4588','036000291452','Test milk',1,'gal',399,'receipt',d-interval '1 day',d+interval '6 days') returning id into b;
 if not exists(select from pc_pricing.observations o join public.price_snapshots h on o.id=h.observation_id where o.id=b and o.auto_anchor=a and h.price=3.99) then raise exception 'repeat failed';end if;
 insert into pc_pricing.observations(store_key,upc,product,quantity,unit,cents,source,observed_at,expires_at)
 values('walmart-4588','036000291452','Test milk',1,'gal',409,'receipt',d,d+interval '7 days') returning id into c;
 if exists(select from public.price_snapshots where observation_id=c) then raise exception 'changed accepted';end if;
 update pc_pricing.observations set rejected=true where id=a;
 if exists(select from public.price_snapshots where observation_id=b and expires_at>now()) then raise exception 'withdraw failed';end if;
end $$;
rollback;
