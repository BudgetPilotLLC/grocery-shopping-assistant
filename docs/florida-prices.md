# Florida price collection

Use the PantryCents SQL Editor as project admin. The pilot covers publix-1721, walmart-2627 and walmart-5964 in Tampa. Confirm the location using public.stores.website_url. Accept only permitted in-store observations or redacted receipt facts. Never store photos, loyalty numbers or personal details. Use a 12-digit UPC-A as text. Record the entire package price in USD cents, not the unit price. Skip variable-weight items.

Replace the placeholders below before running. Use the actual observation time with UTC offset and an exclusive expiration no more than seven days later. Use the earlier advertised end when applicable. Enter every restriction in conditions. Only unconditional prices can be approved.

```sql
insert into pc_pricing.observations
(store_key,upc,product,quantity,unit,cents,source,observed_at,expires_at,conditions)
values ('<store_key>','<upc>','<brand and product>',<package_quantity>,'<unit>',
<price_cents>,'shelf','<timestamp>','<expiration>',null)
returning *;
```

Choose shelf, receipt or weekly_ad. Units are oz, fl oz, lb, g, kg, ml, l, ct and gal. Verify store, time, barcode, package and conditions against the source before approving. Leave inaccurate entries unapproved.

```sql
select pc_pricing.approve('<reviewed UUID>');
select * from public.fl_current_prices where store_key='publix-1721';
```

Approval is idempotent. A newer approved observation supersedes an older one even after expiration. Treat results as dated estimates without stock guarantees. Never use raw history as a current offer. No background jobs or receipt storage. Monitor database size before expanding coverage. Run tests/florida-prices.sql as a single transaction on an isolated test database.
