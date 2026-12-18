# Florida price collection

The pilot includes 3 Tampa stores and 59 Orlando locations across Publix, Walmart, ALDI, Winn-Dixie and Sam's Club. Use Scan to choose the exact address. Review submissions in Manage prices. A location becomes searchable by UPC after a report is approved. Skip conditional offers including membership-only prices. ALDI identifiers use ZIP and street number because the [Orlando store listings](https://careers.aldi.us/employment/orlando-store-jobs/61/36699/6252001-4155751-4167060-4167147/4) provide street addresses. Check the [locator](https://www.aldi.us/store/aldi/pages/locator/l/fl/orlando) before approving.

For manual entry use the PantryCents SQL Editor as project admin. Confirm the location using public.stores.website_url. Accept only permitted in-store observations or redacted receipt facts. Never store photos, loyalty numbers or personal details. Use a 12-digit UPC-A as text. Record the entire package price in USD cents, not the unit price. Skip variable-weight items.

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
