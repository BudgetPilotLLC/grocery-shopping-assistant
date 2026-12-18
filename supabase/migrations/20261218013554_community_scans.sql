-- No receipt files, shopper identifiers or OCR text in the observation table.
create table pc_pricing.reviewers (
 user_id uuid primary key references auth.users on delete cascade,
 verified_email text not null
);
create table pc_pricing.scan_limits (
 user_id uuid primary key references auth.users on delete cascade,
 day date not null, submissions int not null
);
alter table pc_pricing.reviewers enable row level security;
alter table pc_pricing.scan_limits enable row level security;
alter table pc_pricing.observations add column rejected boolean not null default false;
revoke all on all tables in schema pc_pricing from public,anon,authenticated;
grant usage on schema pc_pricing to authenticated;
create function pc_pricing.scan(action text, payload jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
 uid uuid := auth.uid();
 admin boolean;
 today date := (now() at time zone 'America/New_York')::date;
 d date;
 item text;
 oid uuid;
begin
 select exists(select from pc_pricing.reviewers r where r.user_id=u.id and r.verified_email=lower(u.email)
   and u.email_confirmed_at is not null)
 into admin from auth.users u join auth.sessions s on s.user_id=u.id
 where u.id=uid and s.id=(auth.jwt()->>'session_id')::uuid
 and (s.not_after is null or s.not_after>now()) and u.deleted_at is null
 and (u.banned_until is null or u.banned_until<=now()) and not u.is_anonymous;
 if not found then raise exception 'Sign in again'; end if;
 if action='setup' then
  return jsonb_build_object('admin',admin,'stores',coalesce((
    select jsonb_agg(jsonb_build_object('id',provider_store_id,'label',banner||' · '||name||' '||zip) order by banner,name)
    from public.stores where provider='pantrycents' and region='FL'),'[]'));
 elsif action='lookup' then
  return coalesce((select jsonb_agg(jsonb_build_object('store',store_key,'product',product_name,
    'size',package_qty::text,'unit',package_unit,'cents',round(price*100)::int,'day',(captured_at at time zone 'UTC')::date)
    order by price) from public.fl_current_prices where upc=payload->>'upc'),'[]');
 elsif action='share' then
  d := (payload->>'day')::date;
  item := trim(payload->>'product');
  if payload->'consent' is distinct from 'true'::jsonb or
   d is null or d not between today-6 and today or (d::timestamp at time zone 'UTC')+interval '7 days'<=now()
   or item is null or item !~ '[[:alpha:]]' or item ~ '[@[:cntrl:]]|([0-9][^[:alpha:]]*){7}'
   or (payload->>'source' in ('receipt','shelf')) is not true
   or not exists(select from public.stores where provider='pantrycents' and region='FL' and provider_store_id=payload->>'store')
  then raise exception 'Check consent, store, item and date'; end if;
  insert into pc_pricing.scan_limits as l values(uid,today,1)
  on conflict(user_id) do update set day=today,submissions=case when l.day=today then l.submissions+1 else 1 end
  where l.day<>today or l.submissions<50;
  if not found then raise exception 'Daily limit reached'; end if;
  insert into pc_pricing.observations(store_key,upc,product,quantity,unit,cents,source,observed_at,expires_at)
  values(payload->>'store',payload->>'upc',item,(payload->>'size')::numeric,payload->>'unit',
   (payload->>'cents')::int,payload->>'source',d::timestamp at time zone 'UTC',(d+7)::timestamp at time zone 'UTC')
  on conflict(store_key,upc,observed_at) do nothing;
  if not found then raise exception 'Already reported for that day'; end if;
  return 'true';
 end if;
 if not admin then raise exception 'Reviewer required' using errcode='42501'; end if;
 if action in ('approve','reject','withdraw') then
  select id into strict oid from pc_pricing.observations
   where id=(payload->>'id')::uuid and not rejected for update;
  if action='withdraw' then
    update public.price_snapshots set expires_at=now() where observation_id=oid and expires_at>now();
    if not found then raise exception 'Price no longer live'; end if;
    update pc_pricing.observations set rejected=true where id=oid;
  elsif exists(select from public.price_snapshots where observation_id=oid) then
    raise exception 'Already reviewed';
  elsif action='approve' then perform pc_pricing.approve(oid);
  else update pc_pricing.observations set rejected=true where id=oid;
  end if;
  return 'true';
 elsif action in ('queue','published') then
  return coalesce((select jsonb_agg(t) from (
   select o.id,o.store_key as store,o.product,o.quantity::text as size,o.unit,o.cents,o.source,o.upc,
    (o.observed_at at time zone 'UTC')::date as day,o.conditions
   from pc_pricing.observations o left join public.price_snapshots h on h.observation_id=o.id
   where not o.rejected and o.expires_at>now() and
   ((action='queue' and h.id is null) or (action='published' and h.expires_at>now()))
   order by o.observed_at,o.id limit 50 offset greatest(0,coalesce((payload->>'offset')::int,0))
  ) t),'[]');
 end if;
 raise exception 'Unknown action';
end $$;
revoke execute on function pc_pricing.scan(text,jsonb) from public,anon,authenticated;
grant execute on function pc_pricing.scan(text,jsonb) to authenticated;
create function public.community_scan(action text,payload jsonb)
returns jsonb language sql security invoker set search_path='' as $$
 select pc_pricing.scan(action,payload)
$$;
revoke execute on function public.community_scan(text,jsonb) from public,anon,authenticated;
grant execute on function public.community_scan(text,jsonb) to authenticated;
