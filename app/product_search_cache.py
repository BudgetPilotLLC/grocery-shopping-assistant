from __future__ import annotations

from collections import OrderedDict
from dataclasses import dataclass
from datetime import datetime, timezone
import hashlib
import json
import os
import threading
import time
from typing import Any, Callable, Mapping
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode, urlparse
from urllib.request import Request, urlopen

from .store_api_providers import StoreAPIProduct


UrlOpen = Callable[..., Any]


@dataclass(frozen=True)
class ProductSearchCacheConfig:
    ttl_seconds: int = 86_400
    max_memory_entries: int = 256
    supabase_url: str = ""
    service_role_key: str = ""
    timeout: float = 2.0

    @property
    def is_remote_enabled(self) -> bool:
        parsed = urlparse(self.supabase_url)
        return parsed.scheme in {"http", "https"} and bool(parsed.netloc) and bool(self.service_role_key)

    @classmethod
    def from_env(cls, environ: Mapping[str, str] | None = None) -> "ProductSearchCacheConfig":
        env = environ if environ is not None else os.environ
        return cls(
            ttl_seconds=positive_int(env.get("PRODUCT_SEARCH_CACHE_TTL"), 86_400),
            max_memory_entries=positive_int(env.get("PRODUCT_SEARCH_CACHE_MAX_ENTRIES"), 256),
            supabase_url=str(env.get("SUPABASE_URL", "")).strip().rstrip("/"),
            service_role_key=str(env.get("SUPABASE_SERVICE_ROLE_KEY", "")).strip(),
            timeout=positive_float(env.get("PRODUCT_SEARCH_CACHE_TIMEOUT"), 2.0),
        )


@dataclass(frozen=True)
class CacheLookup:
    hit: bool
    products: list[StoreAPIProduct]
    tier: str = ""


@dataclass
class MemoryCacheEntry:
    products: list[dict]
    expires_at: float


class ProductSearchCache:
    def __init__(self, clock: Callable[[], float] = time.time) -> None:
        self.clock = clock
        self.memory: OrderedDict[str, MemoryCacheEntry] = OrderedDict()
        self.lock = threading.Lock()

    def lookup(
        self,
        provider: str,
        query: str,
        limit: int,
        config: ProductSearchCacheConfig,
        opener: UrlOpen = urlopen,
    ) -> CacheLookup:
        key = cache_key(provider, query, limit)
        now = self.clock()
        with self.lock:
            entry = self.memory.get(key)
            if entry and entry.expires_at > now:
                self.memory.move_to_end(key)
                return CacheLookup(True, products_from_payload(entry.products), "memory")
            if entry:
                del self.memory[key]

        if not config.is_remote_enabled:
            return CacheLookup(False, [])

        try:
            remote_entry = fetch_supabase_cache(provider, key, now, config, opener=opener)
        except ProductSearchCacheError:
            return CacheLookup(False, [])
        if remote_entry is None:
            return CacheLookup(False, [])

        self._store_memory(key, remote_entry.products, remote_entry.expires_at, config.max_memory_entries)
        return CacheLookup(True, products_from_payload(remote_entry.products), "supabase")

    def store(
        self,
        provider: str,
        query: str,
        limit: int,
        products: list[StoreAPIProduct],
        config: ProductSearchCacheConfig,
        opener: UrlOpen = urlopen,
    ) -> None:
        key = cache_key(provider, query, limit)
        fetched_at = self.clock()
        expires_at = fetched_at + max(1, config.ttl_seconds)
        payload = [product_payload(product) for product in products]
        self._store_memory(key, payload, expires_at, config.max_memory_entries)

        if not config.is_remote_enabled:
            return
        try:
            upsert_supabase_cache(
                provider,
                key,
                payload,
                fetched_at,
                expires_at,
                config,
                opener=opener,
            )
        except ProductSearchCacheError:
            return

    def _store_memory(
        self,
        key: str,
        products: list[dict],
        expires_at: float,
        max_entries: int,
    ) -> None:
        with self.lock:
            self.memory[key] = MemoryCacheEntry(products=products, expires_at=expires_at)
            self.memory.move_to_end(key)
            while len(self.memory) > max(1, max_entries):
                self.memory.popitem(last=False)


class ProductSearchCacheError(Exception):
    pass


DEFAULT_PRODUCT_SEARCH_CACHE = ProductSearchCache()


def fetch_supabase_cache(
    provider: str,
    key: str,
    now: float,
    config: ProductSearchCacheConfig,
    opener: UrlOpen = urlopen,
) -> MemoryCacheEntry | None:
    params = urlencode(
        {
            "provider": f"eq.{provider}",
            "query_hash": f"eq.{key}",
            "expires_at": f"gt.{iso_timestamp(now)}",
            "select": "products,expires_at",
            "limit": "1",
        }
    )
    request = Request(
        f"{config.supabase_url}/rest/v1/product_search_cache?{params}",
        headers=supabase_headers(config.service_role_key),
    )
    response = read_json(request, config.timeout, opener)
    if not isinstance(response, list) or not response:
        return None
    row = response[0]
    if not isinstance(row, dict) or not isinstance(row.get("products"), list):
        return None
    expires_at = parse_timestamp(row.get("expires_at"))
    if expires_at <= now:
        return None
    return MemoryCacheEntry(products=row["products"], expires_at=expires_at)


def upsert_supabase_cache(
    provider: str,
    key: str,
    products: list[dict],
    fetched_at: float,
    expires_at: float,
    config: ProductSearchCacheConfig,
    opener: UrlOpen = urlopen,
) -> None:
    params = urlencode({"on_conflict": "provider,query_hash"})
    request = Request(
        f"{config.supabase_url}/rest/v1/product_search_cache?{params}",
        data=json.dumps(
            {
                "provider": provider,
                "query_hash": key,
                "products": products,
                "result_count": len(products),
                "fetched_at": iso_timestamp(fetched_at),
                "expires_at": iso_timestamp(expires_at),
            }
        ).encode("utf-8"),
        headers={
            **supabase_headers(config.service_role_key),
            "Content-Type": "application/json",
            "Prefer": "resolution=merge-duplicates,return=minimal",
        },
        method="POST",
    )
    read_json(request, config.timeout, opener, allow_empty=True)


def read_json(request: Request, timeout: float, opener: UrlOpen, allow_empty: bool = False) -> Any:
    try:
        with opener(request, timeout=timeout) as response:
            body = response.read()
            if allow_empty and not body:
                return None
            return json.loads(body.decode("utf-8"))
    except HTTPError as error:
        raise ProductSearchCacheError(f"Supabase cache returned HTTP {error.code}.") from error
    except (OSError, URLError, json.JSONDecodeError) as error:
        raise ProductSearchCacheError("Supabase cache request failed.") from error


def supabase_headers(service_role_key: str) -> dict[str, str]:
    return {
        "Accept": "application/json",
        "apikey": service_role_key,
        "Authorization": f"Bearer {service_role_key}",
        "User-Agent": "PantryCents/0.1",
    }


def cache_key(provider: str, query: str, limit: int) -> str:
    normalized_query = " ".join(query.lower().split())
    raw = f"{provider.strip().lower()}\0{normalized_query}\0{max(0, limit)}"
    return hashlib.sha256(raw.encode("utf-8")).hexdigest()


def product_payload(product: StoreAPIProduct) -> dict:
    return {
        "provider": product.provider,
        "store": product.store,
        "name": product.name,
        "brand": product.brand,
        "category": product.category,
        "package_desc": product.package_desc,
        "price": product.price,
        "currency": product.currency,
        "url": product.url,
        "image_url": product.image_url,
        "store_product_id": product.store_product_id,
        "upc": product.upc,
        "in_stock": product.in_stock,
        "zip": product.zip,
        "data_source": product.data_source,
    }


def products_from_payload(payload: list[dict]) -> list[StoreAPIProduct]:
    products = []
    for item in payload:
        if not isinstance(item, dict):
            continue
        name = str(item.get("name", "")).strip()
        if not name:
            continue
        products.append(
            StoreAPIProduct(
                provider=str(item.get("provider", "")).strip(),
                store=str(item.get("store", "")).strip(),
                name=name,
                brand=str(item.get("brand", "")).strip(),
                category=str(item.get("category", "")).strip(),
                package_desc=str(item.get("package_desc", "")).strip(),
                price=optional_float(item.get("price")),
                currency=str(item.get("currency", "USD")).strip() or "USD",
                url=str(item.get("url", "")).strip(),
                image_url=str(item.get("image_url", "")).strip(),
                store_product_id=str(item.get("store_product_id", "")).strip(),
                upc=str(item.get("upc", "")).strip(),
                in_stock=item.get("in_stock") if isinstance(item.get("in_stock"), bool) else None,
                zip=str(item.get("zip", "")).strip(),
                data_source=str(item.get("data_source", "store_api")).strip() or "store_api",
            )
        )
    return products


def iso_timestamp(value: float) -> str:
    return datetime.fromtimestamp(value, tz=timezone.utc).isoformat().replace("+00:00", "Z")


def parse_timestamp(value: Any) -> float:
    if not isinstance(value, str):
        return 0
    try:
        return datetime.fromisoformat(value.replace("Z", "+00:00")).timestamp()
    except ValueError:
        return 0


def optional_float(value: Any) -> float | None:
    if value is None:
        return None
    try:
        return float(value)
    except (TypeError, ValueError):
        return None


def positive_int(value: Any, fallback: int) -> int:
    try:
        parsed = int(value)
        return parsed if parsed > 0 else fallback
    except (TypeError, ValueError):
        return fallback


def positive_float(value: Any, fallback: float) -> float:
    try:
        parsed = float(value)
        return parsed if parsed > 0 else fallback
    except (TypeError, ValueError):
        return fallback
