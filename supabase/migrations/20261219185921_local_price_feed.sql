-- Connect staged receipts to the existing human-anchor repeat review.
-- Keep the original line for deduplication. Only hide it if a snapshot was created.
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
  if new.size_hint<>'' and (split_part(new.size_hint,' ',1)::numeric<>candidate.qty
     or substr(new.size_hint,strpos(new.size_hint,' ')+1)<>candidate.unit) then return new; end if;
  if not exists(select from pc_pricing.observations a join public.price_snapshots h on h.observation_id=a.id
      where a.store_key=new.store_key and a.upc=candidate.upc and a.cents=new.cents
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
revoke all on function pc_pricing.route_repeat() from public,anon,authenticated;
create or replace trigger route_repeat after insert on pc_pricing.receipt_inbox
for each row execute function pc_pricing.route_repeat();
