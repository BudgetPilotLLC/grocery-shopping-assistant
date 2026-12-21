alter table pc_pricing.ad_leads disable trigger confirm_flyer;
create policy withhold_retailer_ads on public.price_snapshots as restrictive for select to public using (
 source is distinct from 'weekly_ad' or not exists (
 select 1 from public.store_products k join public.stores s on s.id=k.store_id
 where k.id=price_snapshots.store_product_id and s.banner in ('Whole Foods Market','Amazon Fresh','Winn-Dixie')
 ));
update public.price_snapshots h set expires_at=now() from public.store_products k join public.stores s on s.id=k.store_id
where h.store_product_id=k.id and h.provider='pantrycents' and s.provider_store_id='whole-foods-10580' and h.source='weekly_ad' and h.expires_at>now();
