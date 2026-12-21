begin;
create table pc_pricing.store_checks (
 id uuid primary key default gen_random_uuid(),
 store_key text not null, zip text not null, channel text not null,
 product text not null check(product=trim(product) and length(product) between 3 and 120),
 qty numeric not null check(qty between 0.001 and 999999 and qty=round(qty,3)),
 unit text not null check(unit in ('oz','fl oz','lb','g','kg','ml','l','ct','gal')),
 cents int not null check(cents between 1 and 999999),
 proof text not null, unrestricted boolean not null default false,
 checked timestamptz not null default now() check(checked<=now()),
 starts date not null, ends date not null check(ends>=starts and ends-starts<=35)
);
alter table pc_pricing.store_checks enable row level security;
revoke all on pc_pricing.store_checks from public,anon,authenticated;
create index store_checks_lookup on pc_pricing.store_checks(store_key,lower(product),qty,unit,checked desc);
create function pc_pricing.verify_store_check() returns trigger language plpgsql security invoker set search_path='' as $$
declare
 s public.stores%rowtype;
 prior pc_pricing.store_checks%rowtype;
 oid uuid;
 today date:=(now() at time zone 'America/New_York')::date;
begin
 select * into strict s from public.stores where provider='pantrycents' and provider_store_id=new.store_key and region='FL' and zip=new.zip;
 if new.channel<>(case when s.banner='Amazon Fresh' then 'delivery' else 'in_store' end)
 or new.proof !~ '^https://(www[.])?(amazon[.]com|publix[.]com|walmart[.]com|aldi[.]us|winndixie[.]com|samsclub[.]com)/[A-Za-z0-9/_-]+$'
 or split_part(new.proof,'/',3) is distinct from split_part(s.website_url,'/',3)
 or new.proof=s.website_url or s.banner not in ('Amazon Fresh','Publix','Walmart','ALDI','Winn-Dixie','Sam''s Club')
 then raise exception 'Wrong retailer, channel or evidence'; end if;
 if new.checked<now()-interval '1 hour' or today not between new.starts and new.ends then return new; end if;
 perform pg_advisory_xact_lock(hashtextextended(new.store_key||lower(new.product)||trim_scale(new.qty)::text||new.unit,0));
 update public.price_snapshots h set expires_at=now()
 from pc_pricing.branch_evidence e join pc_pricing.store_checks c on e.ad_id=c.id
 where h.observation_id=e.observation_id and h.expires_at>now()
 and c.store_key=new.store_key and lower(c.product)=lower(new.product) and c.qty=new.qty and c.unit=new.unit
 and (not new.unrestricted or c.cents<>new.cents or c.ends<>new.ends);
 if not new.unrestricted or new.product ~* '( or |select|assorted|bundle|coupon|member|with card|bogo|prime|reward|loyalty|buy [0-9])' then return new; end if;
 select * into prior from pc_pricing.store_checks c where c.store_key=new.store_key and lower(c.product)=lower(new.product)
 and c.qty=new.qty and c.unit=new.unit and c.id<>new.id and (c.checked at time zone 'America/New_York')::date<today order by checked desc limit 1;
 if not found or not prior.unrestricted or exists(select from pc_pricing.store_checks c where c.store_key=new.store_key and lower(c.product)=lower(new.product) and c.qty=new.qty and c.unit=new.unit and c.checked>=prior.checked and (not c.unrestricted or c.cents<>new.cents)) or prior.checked<now()-interval '48 hours'
 or (prior.checked at time zone 'America/New_York')::date not between new.starts and today-1
 or (prior.proof,prior.cents,prior.starts,prior.ends,prior.zip,prior.channel) is distinct from (new.proof,new.cents,new.starts,new.ends,new.zip,new.channel)
 or exists(select from pc_pricing.observations where store_key=new.store_key and lower(product)=lower(new.product) and quantity=new.qty and unit=new.unit and expires_at>now())
 then return new; end if;
 insert into pc_pricing.observations(store_key,product,quantity,unit,cents,source,observed_at,expires_at)
 values(new.store_key,new.product,new.qty,new.unit,new.cents,'weekly_ad',new.checked,least(new.checked+interval '7 days',(new.ends+1)::timestamp at time zone 'America/New_York')) returning id into oid;
 insert into pc_pricing.branch_evidence(observation_id,ad_id,store_url,evidence_url,ends) values(oid,new.id,s.website_url,new.proof,new.ends);
 perform pc_pricing.approve(oid);
 return new;
end $$;
revoke all on function pc_pricing.verify_store_check() from public,anon,authenticated;
create trigger verify_store_check after insert on pc_pricing.store_checks for each row execute function pc_pricing.verify_store_check();
commit;
