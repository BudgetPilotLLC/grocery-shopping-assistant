-- Private product references. An exact name/size is a hint, never evidence of stock.
insert into public.stores(provider,provider_store_id,banner,name,region,zip,website_url)
values ('pantrycents','publix-605','Publix','Orlando, 5265 S John Young Pkwy','FL','32839',
'https://www.publix.com/locations/605-publix-plaza-at-millenia')
on conflict (provider,provider_store_id) where provider_store_id is not null do nothing;

create table pc_pricing.pack_refs (
 upc text primary key check(pc_pricing.valid_upc(upc)),
 product text not null, qty numeric not null check(qty>0),
 unit text not null, reference_url text not null,
 unique(product,qty,unit)
);
alter table pc_pricing.pack_refs enable row level security;
revoke all on pc_pricing.pack_refs from public,anon,authenticated;
insert into pc_pricing.pack_refs values
 ('072486002205','Jiffy corn muffin mix',8.5,'oz','https://go-upc.com/search?q=072486002205'),
 ('052100098609','McCormick brown gravy mix',0.87,'oz','https://www.vitacost.com/products/mccormick-brown-gravy-mix-0-87-oz-24-g-125861'),
 ('016000306301','Betty Crocker sugar cookie mix',17.5,'oz','https://www.target.com/p/-/A-13016105'),
 ('038900001025','Dole pineapple slices in heavy syrup',20,'oz','https://www.dolefoodservice.com/product/16'),
 ('051000246370','Campbell''s condensed cheddar cheese soup',10.5,'oz','https://www.target.com/p/-/A-13519316');

create view pc_pricing.orlando_matches with (security_invoker=true) as
select a.id ad_id,a.banner,a.market,a.product,a.pack,a.cents,a.terms,a.starts,a.ends,a.checked,a.source_url,
 p.upc,p.qty,p.unit,p.reference_url,s.provider_store_id store_key,o.id observation_id,
 case when p.upc is null then 'needs_barcode'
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
 on s.banner=a.banner and o.upc=p.upc and o.quantity=p.qty and o.unit=p.unit
 and not o.rejected and o.expires_at>now() and o.observed_at<=now()
 and (o.observed_at at time zone (case when o.source='weekly_ad' then 'America/New_York' else 'UTC' end))::date between a.starts and a.ends
left join public.price_snapshots h on h.observation_id=o.id
where not a.dismissed and a.market in ('Orlando','Florida','US')
 and (now() at time zone 'America/New_York')::date between a.starts and a.ends;
revoke all on pc_pricing.orlando_matches from public,anon,authenticated;

-- Operator supplies an independently checked branch ad. No inferred UPC, price or branch.
create table pc_pricing.branch_evidence (
 observation_id uuid primary key references pc_pricing.observations(id),
 ad_id uuid not null, store_url text not null, evidence_url text not null,
 ends date not null, reviewed_at timestamptz not null default now()
);
alter table pc_pricing.branch_evidence enable row level security;
revoke all on pc_pricing.branch_evidence from public,anon,authenticated;

create function pc_pricing.stage_branch_ad(lead uuid,branch text,branch_url text,
 proof_url text,barcode text,package_qty numeric,package_unit text,amount integer,
 through_day date,confirmed_unconditional boolean) returns uuid
language plpgsql security invoker set search_path='' as $$
declare
 m record;
 oid uuid;
 today date := (now() at time zone 'America/New_York')::date;
begin
 if confirmed_unconditional is not true or proof_url is null or branch_url is null
 or proof_url !~ '^https://(www[.])?(publix[.]com|walmart[.]com|aldi[.]us|winndixie[.]com)/[A-Za-z0-9/_-]+$'
 or proof_url=branch_url or length(proof_url)>500 or split_part(proof_url,'/',3)<>split_part(branch_url,'/',3)
 or through_day is null or through_day<today then raise exception 'Invalid branch evidence'; end if;
 perform 1 from pc_pricing.ad_leads where id=lead for update;
 select distinct v.product,v.ends into strict m from pc_pricing.orlando_matches v
 join public.stores s on s.provider='pantrycents' and s.name like 'Orlando,%'
 and s.region='FL' and s.banner=v.banner and s.provider_store_id=branch and s.website_url=branch_url
 where v.ad_id=lead and v.upc=barcode and v.qty=package_qty and v.unit=package_unit
 and v.checked=today and v.cents=amount and v.ends>=through_day
 and v.terms !~* '(member|loyalty|reward|coupon|bogo|multi.buy|minimum|buy [0-9]|with card|digital|conditional)';
 select e.observation_id into oid from pc_pricing.branch_evidence e
 join pc_pricing.observations o on o.id=e.observation_id
 where e.ad_id=lead and o.store_key=branch and o.upc=barcode and o.cents=amount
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
revoke execute on function pc_pricing.stage_branch_ad(uuid,text,text,text,text,numeric,text,integer,date,boolean) from public,anon,authenticated;
