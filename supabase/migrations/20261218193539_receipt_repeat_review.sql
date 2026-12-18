-- Only repeat a current, manually approved receipt. Never chain auto-approvals.
alter table pc_pricing.observations add column auto_anchor uuid references pc_pricing.observations(id);

create function pc_pricing.review_repeat() returns trigger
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
 where a.store_key=new.store_key and a.upc=new.upc and a.source='receipt'
 and a.auto_anchor is null and not a.rejected and a.conditions is null
 and a.observed_at<new.observed_at and a.expires_at>now() and h.expires_at>now()
 and a.cents=new.cents and a.quantity=new.quantity and a.unit=new.unit
 and lower(trim(a.product))=lower(trim(new.product))
 and lower(trim(k.product_name))=lower(trim(a.product))
 and k.package_qty=a.quantity and k.package_unit=a.unit
 and h.price=new.cents/100.0
 order by a.observed_at desc limit 1 for update of a;
 if anchor is null then return new; end if;
 if exists(select from pc_pricing.observations x where x.store_key=new.store_key and x.upc=new.upc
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
revoke all on function pc_pricing.review_repeat() from public,anon,authenticated;
create trigger review_repeat after insert on pc_pricing.observations
 for each row when (new.source='receipt') execute function pc_pricing.review_repeat();

create function pc_pricing.withdraw_repeats() returns trigger
language plpgsql security invoker set search_path='' as $$
begin
 update public.price_snapshots set expires_at=now() where expires_at>now()
 and observation_id in (select id from pc_pricing.observations where auto_anchor=new.id);
 update pc_pricing.observations set rejected=true where auto_anchor=new.id and not rejected;
 return new;
end $$;
revoke all on function pc_pricing.withdraw_repeats() from public,anon,authenticated;
create trigger withdraw_repeats after update of rejected on pc_pricing.observations
 for each row when (new.rejected and not old.rejected and new.auto_anchor is null)
 execute function pc_pricing.withdraw_repeats();
