begin;
create or replace trigger route_repeat after insert or update of size_hint on pc_pricing.receipt_inbox for each row execute function pc_pricing.route_repeat();
create or replace function pc_pricing.confirm_flyer() returns trigger language plpgsql security invoker set search_path='' as $$
declare oid uuid; u text; branch constant text := 'whole-foods-10580'; link constant text := 'https://www.wholefoodsmarket.com/sales-flyer?store-id=10580';
begin
if old.banner='Whole Foods Market' and (new.dismissed or (new.product,new.pack,new.cents,new.terms,new.starts,new.ends,new.source_url,new.banner,new.market) is distinct from (old.product,old.pack,old.cents,old.terms,old.starts,old.ends,old.source_url,old.banner,old.market)) then
update public.price_snapshots h set expires_at=now() from pc_pricing.branch_evidence e where e.ad_id=old.id and e.evidence_url=link and h.observation_id=e.observation_id and h.expires_at>now();
return new; end if;
if new.dismissed or old.dismissed or new.banner<>'Whole Foods Market' or new.market<>'Orlando' or new.source_url<>link or new.pack not in ('1 lb','1 ct') or new.ends is null
or new.checked<>(now() at time zone 'America/New_York')::date or new.checked<=old.checked or new.checked not between new.starts and new.ends
or (new.banner,new.market,new.product,new.pack,new.cents,new.terms,new.starts,new.ends,new.source_url) is distinct from (old.banner,old.market,old.product,old.pack,old.cents,old.terms,old.starts,old.ends,old.source_url)
or new.product !~ '^Organic [A-Za-z -]{3,70}$' or new.product ~* '( or |select|assorted|bundle|coupon|member|with |bogo)' then return new; end if;
u:=substr(new.pack,3);
if new.terms !~ ('^Winter Park North 10580[.] Public sale[.] Prime member [$][0-9]+[.][0-9]{2}'||case when u='lb' then '/lb' else ' ea' end||'[.] Regular [$][0-9]+[.][0-9]{2}'||case when u='lb' then '/lb' else ' ea' end||'$') then return new; end if;
if new.cents < 100*split_part(split_part(new.terms,'$',2),case when u='lb' then '/' else ' ' end,1)::numeric or new.cents >= 100*split_part(split_part(new.terms,'$',3),case when u='lb' then '/' else ' ' end,1)::numeric then return new; end if;
perform pg_advisory_xact_lock(hashtextextended(branch||lower(new.product)||u,0));
if not exists(select from public.stores where provider='pantrycents' and provider_store_id=branch and banner=new.banner and zip='32789' and website_url=link)
or exists(select from pc_pricing.observations where store_key=branch and lower(product)=lower(new.product) and unit=u and quantity=1 and expires_at>now())
or exists(select from pc_pricing.branch_evidence where ad_id=new.id) then return new; end if;
insert into pc_pricing.observations(store_key,product,quantity,unit,cents,source,observed_at,expires_at) values(branch,new.product,1,u,new.cents,'weekly_ad',now(),least(now()+interval '7 days',(new.ends+1)::timestamp at time zone 'America/New_York')) returning id into oid;
insert into pc_pricing.branch_evidence(observation_id,ad_id,store_url,evidence_url,ends) values(oid,new.id,'https://www.wholefoodsmarket.com/stores/winterparknorth',link,new.ends);
perform pc_pricing.approve(oid);
return new;
end $$;
revoke all on function pc_pricing.confirm_flyer() from public,anon,authenticated;
create or replace trigger confirm_flyer after update on pc_pricing.ad_leads for each row execute function pc_pricing.confirm_flyer();
commit;
