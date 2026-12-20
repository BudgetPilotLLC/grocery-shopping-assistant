-- Barcode-free reports use exact product, package and branch identity. Never synthesize UPCs.
alter table pc_pricing.observations alter column upc drop not null;
create unique index observations_no_code on pc_pricing.observations
(store_key, lower(trim(product)), quantity, unit, observed_at) where upc is null;
alter table pc_pricing.receipt_alias drop constraint receipt_alias_pkey, alter column upc drop not null;
alter table pc_pricing.receipt_alias add unique nulls not distinct(store_key,label,upc,product,qty,unit);
create or replace function pc_pricing.approve(observation uuid) returns uuid
language plpgsql security invoker set search_path = '' as $$
declare
 o pc_pricing.observations%rowtype;
 s public.stores%rowtype;
 pid uuid;
 sku uuid;
 result uuid;
begin
 select * into strict o from pc_pricing.observations where id=observation for update;
 select * into strict s from public.stores where provider='pantrycents'
   and provider_store_id=o.store_key and region='FL' and zip ~ '^[0-9]{5}$';
 select id into result from public.price_snapshots where observation_id=o.id;
 if found then return result; end if;
 if o.rejected or o.conditions is not null or o.expires_at<=now() or o.observed_at>now() then
   raise exception 'Conditional or stale price cannot be approved';
 end if;
 if o.upc is null then
   -- JSON array prevents delimiters in names from collapsing product identities.
   declare ident text := o.store_key||':generic:'||jsonb_build_array(lower(trim(o.product)),trim_scale(o.quantity),o.unit)::text;
   begin
     perform pg_advisory_xact_lock(hashtextextended(ident,0));
     select id into sku from public.store_products where provider='pantrycents' and store_id=s.id and provider_product_id=ident;
     if not found then
       insert into public.products(canonical_name) values(trim(o.product)) returning id into pid;
       insert into public.store_products(store_id,product_id,provider,provider_product_id,product_name,package_qty,package_unit)
       values(s.id,pid,'pantrycents',ident,trim(o.product),o.quantity,o.unit) returning id into sku;
     end if;
   end;
 else
 insert into public.products(canonical_name,upc) values(trim(o.product),o.upc)
 on conflict do nothing;
 select id into strict pid from public.products where upc=o.upc;
 perform pg_advisory_xact_lock(hashtextextended(o.upc,0));
 if exists(select 1 from public.store_products where provider='pantrycents' and product_id=pid
   and (package_qty is distinct from o.quantity or package_unit is distinct from o.unit)) then
   raise exception 'Conflicting UPC package';
 end if;
 insert into public.store_products(store_id,product_id,provider,provider_product_id,product_name,package_qty,package_unit)
 values(s.id,pid,'pantrycents',o.store_key||':'||o.upc,trim(o.product),o.quantity,o.unit)
 on conflict do nothing;
 select id into strict sku from public.store_products where provider='pantrycents'
 and provider_product_id=o.store_key||':'||o.upc and store_id=s.id and product_id=pid;
 end if;
 insert into public.price_snapshots(store_product_id,zip,price,provider,source,captured_at,expires_at,observation_id)
 values(sku,s.zip,o.cents/100.0,'pantrycents',o.source,o.observed_at,o.expires_at,o.id) returning id into result;
 return result;
end $$;
create or replace function pc_pricing.scan(action text, payload jsonb) returns jsonb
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
    order by price) from public.fl_current_prices where upc<>'' and upc=payload->>'upc'),'[]');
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
  values(payload->>'store',nullif(payload->>'upc',''),item,(payload->>'size')::numeric,payload->>'unit',
   (payload->>'cents')::int,payload->>'source',d::timestamp at time zone 'UTC',(d+7)::timestamp at time zone 'UTC')
  on conflict do nothing;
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
create or replace function pc_pricing.receipt_review(action text,payload jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
 setup jsonb:=pc_pricing.scan('setup','{}');
 today date:=(now() at time zone 'America/New_York')::date;
 d date; r jsonb; item text; code text; hint text; n int:=0; added int:=0;
 peer text; line pc_pricing.receipt_inbox%rowtype;
begin
 if action='stage' then
  d:=(payload->>'day')::date;
  if payload->'consent' is distinct from 'true'::jsonb or d is null or d not between today-6 and today
   or not exists(select from jsonb_array_elements(setup->'stores') s where s->>'id'=payload->>'store')
   or jsonb_typeof(payload->'items') is distinct from 'array' or jsonb_array_length(payload->'items') not between 1 and 50
  then raise exception 'Invalid receipt'; end if;
  delete from pc_pricing.receipt_inbox where day<today-6;
  for r in select value from jsonb_array_elements(payload->'items') loop
   item:=upper(trim(r->>'product')); code:=coalesce(r->>'upc',''); hint:=coalesce(r->>'pack','');
   if item is null or length(item) not between 2 and 80 or item !~ '[A-Z]' or item ~ '[^A-Z0-9 .&''+-]|([0-9][^A-Z]*){7}|\m(CARD|PHONE|VISA|PAYMENT|ACCOUNT|AUTH|DEBIT|EMAIL|CASHIER|CUSTOMER|TOTAL|TAX|SAVINGS|CREDIT|BALANCE|REWARDS|ADDRESS|LOYALTY)\M'
    or (code<>'' and pc_pricing.valid_upc(code) is not true)
    or (hint<>'' and hint !~ '^[0-9]{1,6}(\.[0-9]{1,3})? (oz|fl oz|lb|g|kg|ml|l|ct|gal)$')
    or (r->>'cents' ~ '^(0|[1-9][0-9]{0,5})$') is not true then continue; end if;
   peer:=null;
   if r->>'deal'='bogo' and r->>'companion' ~ '^[A-Z .&+-]{2,80}$|^[A-Z .&+-]{2,70}[0-9]{1,3}C$' and exists(
    select from jsonb_array_elements(payload->'items') f where f->>'cents'='0' and regexp_replace(upper(trim(f->>'product')),' +F$','')=r->>'companion'
   ) then peer:=r->>'companion'; end if;
   insert into pc_pricing.receipt_inbox(store_key,day,product,cents,barcode,size_hint,conditional,deal,companion)
   values(payload->>'store',d,item,(r->>'cents')::int,code,hint,r->>'cents'='0' or coalesce(r->>'deal','') in ('possible','free','bogo') or payload->'conditional' is distinct from 'false'::jsonb,case when r->>'cents'='0' then 'free' when r->>'deal'='bogo' then 'bogo' when r->>'deal'='possible' then 'possible' else '' end,peer)
   on conflict do nothing;
   if found then added:=added+1; end if;
   n:=n+1;
  end loop;
  if added>0 then
   insert into pc_pricing.scan_limits as l values(auth.uid(),today,added)
   on conflict(user_id) do update set day=today,submissions=case when l.day=today then l.submissions+added else added end
   where l.day<>today or l.submissions+added<=50;
   if not found then raise exception 'Daily limit'; end if;
  end if;
  if payload->'counts'='true'::jsonb then return jsonb_build_object('accepted',n,'added',added); end if; return to_jsonb(n);
 end if;
 if setup->'admin' is distinct from 'true'::jsonb then raise exception 'Reviewer required'; end if;
 if action='inbox' then
  return (select coalesce(jsonb_agg(t),'[]') from (
   select i.id,i.store_key as store,i.product,i.cents,i.day,i.companion,i.confirmed_pair,i.conditional,i.deal,i.suggestion,i.barcode,i.size_hint as hint,
    m.upc,m.product as title,m.qty::text as size,m.unit
   from (select * from pc_pricing.receipt_inbox where not superseded and day>=today-6 order by day desc,id limit 50 offset greatest(0,coalesce((payload->>'offset')::int,0))) i
   left join lateral (
    select min(upc) upc,min(product) product,min(qty) qty,min(unit) unit from (
     select p.upc,p.product,p.qty,p.unit from pc_pricing.pack_refs p
     where (i.barcode<>'' and p.upc=i.barcode) or (i.barcode='' and regexp_replace(upper(p.product),'[^A-Z0-9]','','g')=regexp_replace(regexp_replace(i.product,' +F$',''),'[^A-Z0-9]','','g'))
     union select a.upc,a.product,a.qty,a.unit from pc_pricing.receipt_alias a
     where a.store_key=i.store_key and regexp_replace(a.label,' +F$','')=regexp_replace(i.product,' +F$','') and i.barcode in ('',a.upc)
    ) candidates where i.size_hint='' or (nullif(split_part(i.size_hint,' ',1),'')::numeric=qty and substr(i.size_hint,strpos(i.size_hint,' ')+1)=unit)
    having count(*)=1
   ) m on true
  ) t);
 end if;
 select * into strict line from pc_pricing.receipt_inbox where not superseded and id=(payload->>'id')::uuid for update;
 if action='resolve' then
  item:=trim(payload->>'product'); code:=nullif(payload->>'upc','');
  if line.cents=0 or line.deal in ('free','bogo') then raise exception 'Promotion only'; end if;
  if payload->'verified' is distinct from 'true'::jsonb or item !~ '[[:alpha:]]' or item ~ '[@[:cntrl:]]|([0-9][^[:alpha:]]*){7}'
    or (line.barcode<>'' and line.barcode is distinct from code) or line.day::timestamp at time zone 'UTC' <= now()-interval '7 days' then raise exception 'Verify receipt'; end if;
  insert into pc_pricing.observations(store_key,upc,product,quantity,unit,cents,source,observed_at,expires_at)
   values(line.store_key,code,item,(payload->>'size')::numeric,payload->>'unit',line.cents,'receipt',line.day::timestamp at time zone 'UTC',(line.day+7)::timestamp at time zone 'UTC');
  insert into pc_pricing.receipt_alias values(line.store_key,line.product,code,item,(payload->>'size')::numeric,payload->>'unit') on conflict do nothing;
 elsif action<>'dismiss' or action is null then raise exception 'Invalid action'; end if;
 delete from pc_pricing.receipt_inbox where id=line.id;
 return 'true';
end $$;
create or replace function pc_pricing.review_repeat() returns trigger
language plpgsql security invoker set search_path='' as $$
declare anchor uuid;
begin
 if new.source <> 'receipt' or new.conditions is not null or new.rejected
 or new.expires_at<=now() or new.observed_at>now()
 or new.observed_at < now()-interval '48 hours' then return new; end if;
 -- Lock the human decision against withdrawal until the insert commits.
 select a.id into anchor from pc_pricing.observations a
 join public.price_snapshots h on h.observation_id=a.id
 join public.store_products k on k.id=h.store_product_id
 where a.store_key=new.store_key and a.upc is not distinct from new.upc and a.source='receipt'
 and a.auto_anchor is null and not a.rejected and a.conditions is null
 and a.observed_at<new.observed_at and a.expires_at>now() and h.expires_at>now()
 and a.cents=new.cents and a.quantity=new.quantity and a.unit=new.unit
 and lower(trim(a.product))=lower(trim(new.product))
 and lower(trim(k.product_name))=lower(trim(a.product))
 and k.package_qty=a.quantity and k.package_unit=a.unit
 and h.price=new.cents/100.0
 order by a.observed_at desc limit 1 for update of a;
 if anchor is null then return new; end if;
 if exists(select from pc_pricing.observations x where x.store_key=new.store_key and x.upc is not distinct from new.upc
  and (new.upc is not null or (lower(trim(x.product))=lower(trim(new.product)) and x.quantity=new.quantity and x.unit=new.unit))
  and x.id<>new.id and x.expires_at>now() and
  (x.rejected or x.conditions is not null or x.cents<>new.cents or x.unit<>new.unit
   or x.quantity<>new.quantity or lower(trim(x.product))<>lower(trim(new.product))
   or x.observed_at>=new.observed_at or x.source<>'receipt')) then return new; end if;
 update pc_pricing.observations set auto_anchor=anchor where id=new.id;
 perform pc_pricing.approve(new.id);
 return new;
exception when others then
 -- The subtransaction rolls back both the link and publication. Preserve the queue entry.
 raise warning 'Receipt review deferred (%)',sqlstate;
 return new;
end $$;
create or replace function pc_pricing.route_repeat() returns trigger
language plpgsql security invoker set search_path='' as $$
declare
  candidate record;
  observed timestamptz := new.day::timestamp at time zone 'UTC';
  oid uuid;
begin
  if new.superseded or new.conditional or new.deal<>'' or new.cents<=0
     or new.companion is not null or new.origin<>'scan'
     or observed < now()-interval '48 hours' or observed>now() then return new; end if;
  -- A unique previously reviewed branch alias or a barcode with a matching pack.
  select * into strict candidate from (
    select a.upc,a.product,a.qty,a.unit from pc_pricing.receipt_alias a
    where a.store_key=new.store_key and new.barcode in ('',a.upc)
      and regexp_replace(a.label,' +F$','')=regexp_replace(new.product,' +F$','')
    union
    select p.upc,p.product,p.qty,p.unit from pc_pricing.pack_refs p
      where p.upc=new.barcode and new.size_hint<>''
  ) m;
  if candidate.upc is null and new.size_hint='' then return new; end if;
  if new.size_hint<>'' and (split_part(new.size_hint,' ',1)::numeric<>candidate.qty
     or substr(new.size_hint,strpos(new.size_hint,' ')+1)<>candidate.unit) then return new; end if;
  if not exists(select from pc_pricing.observations a join public.price_snapshots h on h.observation_id=a.id
      where a.store_key=new.store_key and a.upc is not distinct from candidate.upc and lower(trim(a.product))=lower(trim(candidate.product)) and a.quantity=candidate.qty and a.unit=candidate.unit and a.cents=new.cents
      and a.auto_anchor is null and a.source='receipt' and a.observed_at<observed
      and h.expires_at>now() and not a.rejected) then return new; end if;
  insert into pc_pricing.observations(store_key,upc,product,quantity,unit,cents,source,observed_at,expires_at)
    values(new.store_key,candidate.upc,candidate.product,candidate.qty,candidate.unit,new.cents,'receipt',
           observed,observed+interval '7 days') returning id into oid;
  if not exists(select from public.price_snapshots where observation_id=oid) then
    raise exception 'Requires review';
  end if;
  update pc_pricing.receipt_inbox set superseded=true where id=new.id;
  return new;
exception
  when no_data_found or too_many_rows or unique_violation then return new;
  when others then
    raise warning 'Receipt retained for review (%)',sqlstate;
    return new;
end $$;
create or replace view public.fl_current_prices with (security_invoker=true) as
select s.provider_store_id store_key,s.banner,s.name,s.zip,coalesce(p.upc,'') as upc,k.product_name,k.package_qty,k.package_unit,
 h.price,h.source,h.captured_at,h.expires_at
from public.stores s join public.store_products k on k.store_id=s.id
join public.products p on p.id=k.product_id
cross join lateral (
 select price,source,captured_at,expires_at from public.price_snapshots
 where store_product_id=k.id and provider='pantrycents' and observation_id is not null
 order by captured_at desc limit 1
) h where s.region='FL' and s.provider='pantrycents' and h.expires_at>now();
create or replace view pc_pricing.orlando_matches with (security_invoker=true) as
select a.id ad_id,a.banner,a.market,a.product,a.pack,a.cents,a.terms,a.starts,a.ends,a.checked,a.source_url,
 p.upc,p.qty,p.unit,p.reference_url,s.provider_store_id store_key,o.id observation_id,
 case when p.upc is null and lower(trim(a.pack)) !~ '^([0-9]+([.][0-9]+)? |per )(oz|fl oz|lb|g|kg|ml|l|ct|gal)$' then 'needs_package'
      when o.id is null then 'needs_store_evidence'
      when o.cents<>a.cents then 'price_conflict'
      when o.conditions is not null then 'conditional'
      when h.id is null then 'review'
      when h.expires_at<=now() then 'expired'
      else 'previously_approved' end as status
from pc_pricing.ad_leads a
left join pc_pricing.pack_refs p on lower(trim(a.product))=lower(p.product)
 and lower(trim(a.pack))=p.qty::text||' '||p.unit
left join (pc_pricing.observations o join public.stores s
 on s.provider='pantrycents' and s.provider_store_id=o.store_key and s.region='FL'
 and s.name like 'Orlando,%')
 on s.banner=a.banner and ((p.upc is not null and o.upc=p.upc and o.quantity=p.qty and o.unit=p.unit)
   or (o.upc is null and lower(trim(o.product))=lower(trim(a.product))
     and lower(trim(a.pack)) in (trim_scale(o.quantity)::text||' '||o.unit,case when o.quantity=1 then 'per '||o.unit end)))
 and not o.rejected and o.expires_at>now() and o.observed_at<=now()
 and (o.observed_at at time zone (case when o.source='weekly_ad' then 'America/New_York' else 'UTC' end))::date between a.starts and a.ends
left join public.price_snapshots h on h.observation_id=o.id
where not a.dismissed and a.market in ('Orlando','Florida','US')
 and (now() at time zone 'America/New_York')::date between a.starts and a.ends;
create or replace function pc_pricing.stage_branch_ad(lead uuid,branch text,branch_url text,
 proof_url text,barcode text,package_qty numeric,package_unit text,amount integer,
 through_day date,confirmed_unconditional boolean) returns uuid
language plpgsql security invoker set search_path='' as $$
declare
 m record;
 oid uuid;
 today date := (now() at time zone 'America/New_York')::date;
begin
 barcode:=nullif(barcode,'');
 if confirmed_unconditional is not true or proof_url is null or branch_url is null
 or proof_url !~ '^https://(www[.])?(publix[.]com|walmart[.]com|aldi[.]us|winndixie[.]com)/[A-Za-z0-9/_-]+$'
 or proof_url=branch_url or length(proof_url)>500 or split_part(proof_url,'/',3)<>split_part(branch_url,'/',3)
 or through_day is null or through_day<today then raise exception 'Invalid branch evidence'; end if;
 perform 1 from pc_pricing.ad_leads where id=lead for update;
 select distinct v.product,v.ends into strict m from pc_pricing.orlando_matches v
 join public.stores s on s.provider='pantrycents' and s.name like 'Orlando,%'
 and s.region='FL' and s.banner=v.banner and s.provider_store_id=branch and s.website_url=branch_url
 where v.ad_id=lead and ((barcode is not null and v.upc=barcode and v.qty=package_qty and v.unit=package_unit)
 or (barcode is null and lower(trim(v.pack)) in (trim_scale(package_qty)::text||' '||package_unit,
 case when package_qty=1 then 'per '||package_unit end)))
 and v.checked=today and v.cents=amount and v.ends>=through_day
 and v.terms !~* '(member|loyalty|reward|coupon|bogo|multi.buy|minimum|buy [0-9]|with card|digital|conditional)';
 select e.observation_id into oid from pc_pricing.branch_evidence e
 join pc_pricing.observations o on o.id=e.observation_id
 where e.ad_id=lead and o.store_key=branch and o.upc is not distinct from barcode and o.quantity=package_qty and o.unit=package_unit and o.cents=amount
 and e.ends=through_day and not o.rejected and o.expires_at>now() limit 1;
 if found then return oid; end if;
 insert into pc_pricing.observations(store_key,upc,product,quantity,unit,cents,source,observed_at,expires_at)
 values(branch,barcode,m.product,package_qty,package_unit,amount,'weekly_ad',now(),
 least(now()+interval '7 days',(through_day+1)::timestamp at time zone 'America/New_York'))
 returning id into oid;
 insert into pc_pricing.branch_evidence(observation_id,ad_id,store_url,evidence_url,ends)
 values(oid,lead,branch_url,proof_url,through_day);
 return oid;
end $$;
-- Operator-only redacted import. No receipt images, account IDs or free text.
create or replace function pc_pricing.stage_receipt(batch jsonb) returns integer
language plpgsql security invoker set search_path='' as $$
declare
 s public.stores%rowtype;
 p pc_pricing.pack_refs%rowtype;
 r jsonb;
 d date;
 first_seen timestamptz;
 n integer:=0;
 seen text[]:='{}';
begin
 if batch->'consent' is distinct from 'true'::jsonb
 or jsonb_typeof(batch->'items') is distinct from 'array'
 or jsonb_array_length(batch->'items') not between 1 and 50
 or (batch->>'day' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$') is not true
 then raise exception 'Invalid receipt or consent'; end if;
 select * into strict s from public.stores where provider='pantrycents' and region='FL'
 and name like 'Orlando, %' and provider_store_id=batch->>'store'
 and zip=batch->>'zip' and name='Orlando, '||(batch->>'address')
 and banner in ('Publix','Walmart','ALDI','Winn-Dixie');
 d:=(batch->>'day')::date;
 first_seen:=d::timestamp at time zone 'UTC';
 if d>(now() at time zone 'America/New_York')::date or first_seen+interval '7 days'<=now()
 then raise exception 'Receipt date outside review window'; end if;
 for r in select value from jsonb_array_elements(batch->'items') loop
   if r->'count' is distinct from '1'::jsonb or r->'unconditional' is distinct from 'true'::jsonb
   or jsonb_typeof(r->'cents') is distinct from 'number' or (r->>'cents' ~ '^[1-9][0-9]{0,5}$') is not true
   or jsonb_typeof(r->'qty') is distinct from 'number' or (r ? 'upc' and jsonb_typeof(r->'upc') not in ('null','string'))
   or coalesce(nullif(r->>'upc',''),jsonb_build_array(trim(r->>'product'),trim_scale((r->>'qty')::numeric),r->>'unit')::text)=any(seen) then raise exception 'Invalid or duplicate package'; end if;
   if nullif(r->>'upc','') is null then
     p.upc:=null; p.product:=trim(r->>'product'); p.qty:=(r->>'qty')::numeric; p.unit:=r->>'unit';
     if p.product !~ '[[:alpha:]]' or p.product ~ '[@[:cntrl:]]|([0-9][^[:alpha:]]*){7}' then raise exception 'Check name'; end if;
   else
   select * into strict p from pc_pricing.pack_refs where upc=r->>'upc'
    and product=r->>'product' and qty=(r->>'qty')::numeric and unit=r->>'unit';
   end if;
   seen:=array_append(seen,coalesce(p.upc,jsonb_build_array(p.product,trim_scale(p.qty),p.unit)::text));
   insert into pc_pricing.observations(store_key,upc,product,quantity,unit,cents,source,observed_at,expires_at)
   values(s.provider_store_id,p.upc,p.product,p.qty,p.unit,(r->>'cents')::int,'receipt',first_seen,first_seen+interval '7 days')
   on conflict do nothing;
   if found then n:=n+1;
   elsif not exists(select from pc_pricing.observations o where o.store_key=s.provider_store_id
    and o.upc is not distinct from p.upc and o.observed_at=first_seen and o.source='receipt' and not o.rejected and o.conditions is null
    and o.cents=(r->>'cents')::int and o.quantity=p.qty and o.unit=p.unit and o.product=p.product)
   then raise exception 'Existing observation needs review'; end if;
 end loop;
 return n;
end $$;
revoke execute on function pc_pricing.stage_receipt(jsonb) from public,anon,authenticated;
