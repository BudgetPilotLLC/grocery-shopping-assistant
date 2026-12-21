create table pc_pricing.collector_key (id boolean primary key check(id), digest text not null);
create table pc_pricing.branch_leads (store_key text not null,observed date not null,label text not null,cents integer not null,primary key(store_key,observed,label,cents));
alter table pc_pricing.collector_key enable row level security;
alter table pc_pricing.branch_leads enable row level security;
revoke all on pc_pricing.collector_key,pc_pricing.branch_leads from public,anon,authenticated;
create function pc_pricing.intake_daily(token text, d date, batch jsonb) returns int language plpgsql security definer set search_path='' as $$
declare n int; m int;
begin
 if length(token) is distinct from 64 or not exists(select from pc_pricing.collector_key where digest=encode(sha256(convert_to(token,'UTF8')),'hex')) then raise exception 'Denied'; end if;
 if d is distinct from (now() at time zone 'America/New_York')::date or jsonb_array_length(batch)>300 or pg_column_size(batch)>100000 then raise exception 'Invalid batch'; end if;
 insert into pc_pricing.fresh_leads select '32818',d,asin,label,cents from jsonb_to_recordset(batch) as r(asin text,label text,cents integer,store_key text)
 where store_key='amazon-fresh-delivery-32818' on conflict do nothing;
 get diagnostics n=row_count;
 insert into pc_pricing.branch_leads select r.store_key,d,r.label,r.cents from jsonb_to_recordset(batch) as r(store_key text,label text,cents integer)
 join public.stores s on s.provider='pantrycents' and s.provider_store_id=r.store_key and s.region='FL' and s.name like 'Orlando, %'
 where length(r.label) between 1 and 120 and r.cents between 1 and 99999 and s.banner in ('Publix','Walmart','ALDI','Winn-Dixie','Sam''s Club') on conflict do nothing;
 get diagnostics m=row_count;
 return n+m;
end $$;
create function public.orlando_daily(token text,d date,batch jsonb) returns int language sql security invoker set search_path='' return pc_pricing.intake_daily(token,d,batch);
revoke all on function public.orlando_daily(text,date,jsonb),pc_pricing.intake_daily(text,date,jsonb) from public,authenticated;
grant execute on function public.orlando_daily(text,date,jsonb),pc_pricing.intake_daily(text,date,jsonb) to anon;
