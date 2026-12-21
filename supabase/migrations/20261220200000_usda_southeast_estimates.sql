create table public.usda_southeast (
 label text not null check(length(label) between 3 and 110),
 reported date not null, cents integer not null check(cents between 1 and 10000),
 ads integer not null check(ads>=10),page int not null check(page>0),
 primary key(reported,label)
);
alter table public.usda_southeast enable row level security;
revoke all on public.usda_southeast from public,anon,authenticated;
grant select on public.usda_southeast to authenticated;
create policy current_estimates on public.usda_southeast for select to authenticated using (reported between current_date-13 and current_date);
