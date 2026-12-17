create table public.product_search_cache (
    provider text not null
        check (char_length(provider) between 1 and 80),
    query_hash text not null
        check (query_hash ~ '^[0-9a-f]{64}$'),
    products jsonb not null default '[]'::jsonb
        check (jsonb_typeof(products) = 'array'),
    result_count integer not null default 0
        check (result_count >= 0),
    fetched_at timestamptz not null default now(),
    expires_at timestamptz not null,
    primary key (provider, query_hash),
    check (expires_at > fetched_at)
);

create index product_search_cache_expires_at_idx
    on public.product_search_cache(expires_at);

alter table public.product_search_cache enable row level security;

revoke all on table public.product_search_cache from public, anon, authenticated;
grant select, insert, update, delete on table public.product_search_cache to service_role;

comment on table public.product_search_cache is
    'Server-only hashed provider search cache. Raw customer queries are never stored.';
