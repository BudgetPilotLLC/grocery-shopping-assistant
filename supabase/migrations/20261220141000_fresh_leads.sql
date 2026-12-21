begin;
create table pc_pricing.fresh_leads (
 delivery_zip text not null check(delivery_zip='32818'),
 observed date not null, asin text not null check(asin ~ '^[A-Z0-9]{10}$'),
 label text not null check(length(label) between 1 and 120),
 cents int not null check(cents between 1 and 99999),
 primary key(delivery_zip,observed,asin)
);
alter table pc_pricing.fresh_leads enable row level security;
revoke all on pc_pricing.fresh_leads from public,anon,authenticated;
commit;
