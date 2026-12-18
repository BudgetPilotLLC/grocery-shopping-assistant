-- Ad leads have no store/UPC guarantee. Never join to public price snapshots.
create table pc_pricing.ad_leads (
 id uuid primary key default gen_random_uuid(),
 banner text not null check (banner in ('Publix','Walmart','ALDI','Winn-Dixie','Sam''s Club')),
 market text not null check (market in ('Orlando','Tampa','Florida','US')),
 product text not null check (length(btrim(product)) between 2 and 120),
 pack text not null check (length(btrim(pack)) between 1 and 48),
 cents int not null check (cents between 1 and 999999),
 terms text not null check (length(btrim(terms)) between 2 and 180),
 source_url text not null check (source_url ~ '^https://[a-z0-9.-]+/[^\s]*$' and length(source_url)<=500),
 starts date not null, ends date, checked date not null,
 dismissed boolean not null default false,
 check (starts<=checked and checked-starts<=45 and (ends is null or (ends>=checked and ends-starts<=45))),
 check (banner<>'Sam''s Club' or terms ilike '%member%')
);
create unique index ad_identity on pc_pricing.ad_leads
 (banner,market,lower(btrim(product)),lower(btrim(pack)),starts);
alter table pc_pricing.ad_leads enable row level security;
revoke all on pc_pricing.ad_leads from public,anon,authenticated;

-- Operator only. Missing end dates expire after the check day.
create function pc_pricing.collect_ads(batch jsonb) returns integer
language plpgsql security invoker set search_path='' as $$
declare
 today date := (now() at time zone 'America/New_York')::date;
 n integer;
begin
 if jsonb_array_length(batch) not between 1 and 100 or batch is null then
  raise exception 'Expected 1 to 100 ads';
 end if;
 if exists(select from jsonb_array_elements(batch) r where (r->>'checked')::date is distinct from today
   or r->>'cents' is null or (r->>'cents') !~ '^[1-9][0-9]{0,5}$') then
   raise exception 'Need current check date and whole cents';
 end if;
 insert into pc_pricing.ad_leads as old(banner,market,product,pack,cents,terms,source_url,starts,ends,checked)
 select banner,market,btrim(product),btrim(pack),cents,terms,source_url,starts,ends,checked
 from jsonb_to_recordset(batch) as x(banner text,market text,product text,pack text,cents int,
 terms text,source_url text,starts date,ends date,checked date)
 on conflict (banner,market,lower(btrim(product)),lower(btrim(pack)),starts)
 do update set checked=excluded.checked,ends=excluded.ends,terms=excluded.terms,
 cents=excluded.cents,source_url=excluded.source_url
 where not old.dismissed and (old.checked,old.ends,old.terms,old.cents,old.source_url)
 is distinct from (excluded.checked,excluded.ends,excluded.terms,excluded.cents,excluded.source_url);
 get diagnostics n=row_count;
 delete from pc_pricing.ad_leads where coalesce(ends,checked)<today-90;
 return n;
end $$;
revoke execute on function pc_pricing.collect_ads(jsonb) from public,anon,authenticated;

create function pc_pricing.ad_review(action text,payload jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare today date := (now() at time zone 'America/New_York')::date;
begin
 if (pc_pricing.scan('setup','{}')->>'admin') is distinct from 'true' then
  raise exception 'Reviewer required' using errcode='42501';
 end if;
 if action='dismiss' then
   update pc_pricing.ad_leads set dismissed=true where id=(payload->>'id')::uuid;
   return to_jsonb(found);
 end if;
 if action is distinct from 'list' then raise exception 'Unknown action'; end if;
 return coalesce((select jsonb_agg(t) from (
   select id,banner,market,product,pack,cents,terms,source_url,starts,ends,checked
   from pc_pricing.ad_leads where not dismissed and today between starts and coalesce(ends,checked)
   order by coalesce(ends,checked),banner,product,id
   limit 50 offset greatest(0,coalesce((payload->>'offset')::int,0))
 ) t),'[]');
end $$;
revoke execute on function pc_pricing.ad_review(text,jsonb) from public,anon,authenticated;
grant execute on function pc_pricing.ad_review(text,jsonb) to authenticated;
create function public.weekly_ads(action text,payload jsonb) returns jsonb
language sql security invoker set search_path='' as $$
 select pc_pricing.ad_review(action,payload)
$$;
revoke execute on function public.weekly_ads(text,jsonb) from public,anon,authenticated;
grant execute on function public.weekly_ads(text,jsonb) to authenticated;
