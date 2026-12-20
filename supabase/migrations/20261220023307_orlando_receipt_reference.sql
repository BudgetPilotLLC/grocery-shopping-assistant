create or replace function pc_pricing.receipt_words(label text) returns text
language sql immutable strict set search_path='' as $$
 select regexp_replace(trim(regexp_replace(upper(label),'[.,[:space:]]+',' ','g')),' F$','')
$$;
revoke all on function pc_pricing.receipt_words(text) from public,anon,authenticated;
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
      and (regexp_replace(a.label,' +F$','')=regexp_replace(new.product,' +F$','')
        or (new.size_hint<>'' and a.label !~ '[0-9]' and new.product !~ '[0-9]'
            and length(pc_pricing.receipt_words(a.label))>=5
            and pc_pricing.receipt_words(a.label)=pc_pricing.receipt_words(new.product)))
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
create function pc_pricing.eligible_history(oid uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select from pc_pricing.observations o where o.id=oid and not o.rejected
 and o.source='receipt' and o.conditions is null and o.auto_anchor is null
 and o.expires_at<=now() and o.observed_at>=now()-interval '30 days')
$$;
revoke all on function pc_pricing.eligible_history(uuid) from public,anon;
grant execute on function pc_pricing.eligible_history(uuid) to authenticated;
create view public.fl_receipt_history with (security_invoker=true) as
select s.provider_store_id store_key,s.banner,s.name,s.zip,coalesce(p.upc,'') as upc,k.product_name,k.package_qty,k.package_unit,
 h.price,h.source,h.captured_at,h.expires_at
from public.stores s join public.store_products k on k.store_id=s.id
join public.products p on p.id=k.product_id
cross join lateral (
 select observation_id,price,source,captured_at,expires_at from public.price_snapshots
 where store_product_id=k.id and provider='pantrycents' and observation_id is not null
 order by captured_at desc limit 1
) h where s.region='FL' and s.provider='pantrycents' and h.source='receipt' and h.expires_at<=now()
 and h.captured_at>=now()-interval '30 days' and pc_pricing.eligible_history(h.observation_id);

revoke all on public.fl_receipt_history from public,anon,authenticated;
grant select on public.fl_receipt_history to authenticated;

