from __future__ import annotations

from dataclasses import dataclass
import hashlib
import json
import os
import re
from typing import Any, Callable, Iterable
from urllib.error import HTTPError, URLError
from urllib.parse import quote_plus, urlparse
from urllib.request import Request, urlopen

from .parser import tokenize


UrlOpen = Callable[..., Any]


@dataclass
class StoreAPIProduct:
    provider: str
    store: str
    name: str
    brand: str = ""
    category: str = ""
    package_desc: str = ""
    price: float | None = None
    currency: str = "USD"
    url: str = ""
    image_url: str = ""
    store_product_id: str = ""
    upc: str = ""
    in_stock: bool | None = None
    zip: str = ""
    data_source: str = "store_api"
    raw: dict | None = None

    def to_search_dict(self, score: float) -> dict:
        return {
            "id": store_api_product_id(self),
            "mode": "specific",
            "name": self.name,
            "list_item_text": self.name,
            "category": self.category,
            "aliases": [value for value in [self.brand, self.upc] if value],
            "store": self.store,
            "provider": self.provider,
            "store_product_id": self.store_product_id,
            "brand": self.brand,
            "package_desc": self.package_desc,
            "price": round(self.price, 2) if self.price is not None else None,
            "price_per_serving": None,
            "currency": self.currency,
            "url": self.url,
            "image_url": self.image_url,
            "upc": self.upc,
            "in_stock": self.in_stock,
            "zip": self.zip,
            "score": round(score, 3),
            "data_source": self.data_source,
        }


@dataclass
class StoreAPISearchResult:
    products: list[StoreAPIProduct]
    sources: list[dict]


@dataclass
class StoreAPIProviderConfig:
    slug: str
    provider: str
    store: str
    search_url: str
    token: str = ""
    auth_header: str = "Authorization"
    auth_scheme: str = "Bearer"
    timeout: float = 3.0
    results_path: str = "items"
    field_paths: dict[str, list[str]] | None = None


DEFAULT_FIELD_PATHS = {
    "name": ["name", "title", "productName", "description"],
    "brand": ["brand", "brandName", "manufacturer"],
    "category": ["category", "categoryName", "department"],
    "package_desc": ["package_desc", "packageDescription", "size", "sizeDescription", "packageSize"],
    "price": ["price", "currentPrice", "price.value", "pricing.price", "offer.price", "offers.0.price"],
    "currency": ["currency", "price.currency", "pricing.currency"],
    "url": ["url", "productUrl", "webUrl", "links.web", "links.product"],
    "image_url": ["image", "imageUrl", "thumbnail", "images.0.url"],
    "store_product_id": ["id", "productId", "itemId", "sku", "asin", "storeProductId"],
    "upc": ["upc", "gtin", "barcode"],
    "in_stock": ["in_stock", "inStock", "available", "availability.inStock"],
}


def search_configured_store_apis(
    query: str,
    stores: Iterable[str] | None,
    zip_code: str = "",
    limit: int = 12,
    environ: dict[str, str] | None = None,
    opener: UrlOpen = urlopen,
) -> StoreAPISearchResult:
    env = environ or os.environ
    requested_stores = set(stores or [])
    products: list[StoreAPIProduct] = []
    sources: list[dict] = []

    # Kroger uses OAuth client credentials and requires a location lookup before
    # its Products API can return store-specific prices.
    from .kroger import KrogerAPIError, KrogerConfig, search_kroger_products

    kroger_config = KrogerConfig.from_env(env)
    if kroger_config.is_enabled:
        if requested_stores and "Kroger" not in requested_stores:
            sources.append(kroger_source_status("skipped", 0, "Store not selected."))
        elif not zip_code.strip():
            sources.append(kroger_source_status("skipped", 0, "Enter ZIP for Kroger pricing."))
        else:
            try:
                found, _ = search_kroger_products(
                    query,
                    zip_code=zip_code,
                    limit=limit,
                    config=kroger_config,
                    opener=opener,
                )
                products.extend(found)
                sources.append(kroger_source_status("ok", len(found)))
            except KrogerAPIError as error:
                sources.append(kroger_source_status("error", 0, str(error)))

    # Amazon's credential flow and JSON shape are provider-specific, unlike the
    # configurable GET adapters below.
    from .amazon_creators import AmazonCreatorsConfig, AmazonCreatorsError, search_amazon_creators

    amazon_config = AmazonCreatorsConfig.from_env(env)
    if amazon_config.is_enabled:
        if requested_stores and "Amazon" not in requested_stores:
            sources.append(amazon_source_status("skipped", 0, "Store not selected."))
        else:
            try:
                found = search_amazon_creators(
                    query,
                    zip_code=zip_code,
                    limit=limit,
                    config=amazon_config,
                    opener=opener,
                )
                products.extend(found)
                sources.append(amazon_source_status("ok", len(found)))
            except AmazonCreatorsError as error:
                sources.append(amazon_source_status("error", 0, str(error)))

    # USDA supplies broad branded-food identity data, not store prices or
    # availability. It is queried independently of the customer's store filter.
    from .product_search_cache import ProductSearchCacheConfig
    from .usda_food_data import USDAFoodDataConfig, USDAFoodDataError, search_usda_branded_foods
    from .usda_food_data import source_status as usda_source_status

    usda_config = USDAFoodDataConfig.from_env(env)
    if usda_config.is_enabled:
        try:
            found = search_usda_branded_foods(
                query,
                limit=limit,
                config=usda_config,
                environ=env,
                opener=opener,
                cache_config=ProductSearchCacheConfig.from_env(env),
            )
            products.extend(found)
            sources.append(usda_source_status("ok", len(found)))
        except USDAFoodDataError as error:
            sources.append(usda_source_status("error", 0, str(error)))

    if not truthy(env.get("STORE_API_SEARCH_ENABLED", "")):
        return StoreAPISearchResult(products=products, sources=sources)

    providers = configured_providers(env)

    for provider in providers:
        if requested_stores and provider.store not in requested_stores:
            sources.append(source_status(provider, "skipped", 0, "Store not selected."))
            continue

        try:
            found = fetch_provider_products(provider, query, zip_code, limit, opener=opener)
            products.extend(found)
            sources.append(source_status(provider, "ok", len(found)))
        except StoreAPIProviderError as error:
            sources.append(source_status(provider, "error", 0, str(error)))

    return StoreAPISearchResult(products=products, sources=sources)


def configured_providers(env: dict[str, str]) -> list[StoreAPIProviderConfig]:
    slugs = [
        slug.strip().lower()
        for slug in env.get("STORE_API_SEARCH_PROVIDERS", "").split(",")
        if slug.strip()
    ]
    providers = []
    for slug in slugs:
        prefix = f"STORE_API_{env_key(slug)}_"
        search_url = env.get(prefix + "SEARCH_URL", "").strip()
        if not search_url:
            continue
        field_paths = {
            field: configured_field_paths(env, prefix, field, defaults)
            for field, defaults in DEFAULT_FIELD_PATHS.items()
        }
        providers.append(
            StoreAPIProviderConfig(
                slug=slug,
                provider=env.get(prefix + "PROVIDER", slug).strip() or slug,
                store=env.get(prefix + "STORE", slug.title()).strip() or slug.title(),
                search_url=search_url,
                token=env.get(prefix + "TOKEN", "").strip(),
                auth_header=env.get(prefix + "AUTH_HEADER", "Authorization").strip() or "Authorization",
                auth_scheme=env.get(prefix + "AUTH_SCHEME", "Bearer").strip(),
                timeout=parse_float(env.get(prefix + "TIMEOUT"), parse_float(env.get("STORE_API_SEARCH_TIMEOUT"), 3.0)),
                results_path=env.get(prefix + "RESULTS_PATH", "items").strip() or "items",
                field_paths=field_paths,
            )
        )
    return providers


def fetch_provider_products(
    provider: StoreAPIProviderConfig,
    query: str,
    zip_code: str,
    limit: int,
    opener: UrlOpen = urlopen,
) -> list[StoreAPIProduct]:
    url = format_search_url(provider.search_url, query=query, zip_code=zip_code, limit=limit, store=provider.store)
    validate_url(url)

    request = Request(
        url,
        headers={
            "Accept": "application/json",
            "User-Agent": "PantryCents/0.1",
        },
    )
    if provider.token:
        token_value = f"{provider.auth_scheme} {provider.token}".strip() if provider.auth_scheme else provider.token
        request.add_header(provider.auth_header, token_value)

    try:
        with opener(request, timeout=provider.timeout) as response:
            payload = json.loads(response.read().decode("utf-8"))
    except HTTPError as error:
        raise StoreAPIProviderError(f"HTTP {error.code}") from error
    except (OSError, URLError, json.JSONDecodeError) as error:
        raise StoreAPIProviderError("Provider request failed.") from error

    items = extract_items(payload, provider.results_path)
    products = [
        normalize_product(provider, item, zip_code)
        for item in items[: max(0, limit)]
        if isinstance(item, dict)
    ]
    return [product for product in products if product.name]


def normalize_product(provider: StoreAPIProviderConfig, item: dict, zip_code: str) -> StoreAPIProduct:
    paths = provider.field_paths or DEFAULT_FIELD_PATHS
    return StoreAPIProduct(
        provider=provider.provider,
        store=provider.store,
        name=str(first_value(item, paths["name"], "")).strip(),
        brand=str(first_value(item, paths["brand"], "")).strip(),
        category=str(first_value(item, paths["category"], "")).strip(),
        package_desc=str(first_value(item, paths["package_desc"], "")).strip(),
        price=parse_price(first_value(item, paths["price"], None)),
        currency=str(first_value(item, paths["currency"], "USD") or "USD").strip() or "USD",
        url=str(first_value(item, paths["url"], "")).strip(),
        image_url=str(first_value(item, paths["image_url"], "")).strip(),
        store_product_id=str(first_value(item, paths["store_product_id"], "")).strip(),
        upc=str(first_value(item, paths["upc"], "")).strip(),
        in_stock=parse_bool(first_value(item, paths["in_stock"], None)),
        zip=zip_code,
        raw=item,
    )


def score_store_api_product(query: str, product: StoreAPIProduct) -> float:
    query_tokens = tokenize(query)
    haystack = " ".join(
        value
        for value in [
            product.name,
            product.brand,
            product.category,
            product.store,
            product.provider,
            product.upc,
        ]
        if value
    )
    product_tokens = tokenize(haystack)
    if not query_tokens or not product_tokens:
        return 0.0

    overlap = query_tokens & product_tokens
    union = query_tokens | product_tokens
    score = len(overlap) / len(union)
    lowered_query = query.lower()
    lowered_name = product.name.lower()
    lowered_brand = product.brand.lower()

    if lowered_query == lowered_name:
        score += 0.75
    elif lowered_query in lowered_name:
        score += 0.35
    if lowered_brand and lowered_brand in lowered_query:
        score += 0.15
    if query_tokens <= product_tokens:
        score += 0.2
    if product.in_stock is False:
        score -= 0.15

    return score


class StoreAPIProviderError(Exception):
    pass


def configured_field_paths(env: dict[str, str], prefix: str, field: str, defaults: list[str]) -> list[str]:
    raw_value = env.get(prefix + f"FIELD_{env_key(field)}", "")
    if not raw_value.strip():
        return defaults
    return [path.strip() for path in raw_value.split(",") if path.strip()]


def format_search_url(template: str, query: str, zip_code: str, limit: int, store: str) -> str:
    values = {
        "query": quote_plus(query),
        "q": quote_plus(query),
        "zip": quote_plus(zip_code),
        "limit": str(max(0, limit)),
        "store": quote_plus(store),
    }
    return template.format_map(DefaultFormatMap(values))


def validate_url(url: str) -> None:
    parsed = urlparse(url)
    if parsed.scheme not in {"http", "https"} or not parsed.netloc:
        raise StoreAPIProviderError("Provider URL must be http or https.")


def extract_items(payload: Any, path: str) -> list:
    value = value_at_path(payload, path)
    if isinstance(value, list):
        return value
    if isinstance(value, dict):
        for key in ("items", "products", "results", "data"):
            nested = value.get(key)
            if isinstance(nested, list):
                return nested
    return []


def first_value(item: dict, paths: list[str], fallback: Any) -> Any:
    for path in paths:
        value = value_at_path(item, path)
        if value not in (None, ""):
            return value
    return fallback


def value_at_path(value: Any, path: str) -> Any:
    current = value
    for part in path.split("."):
        if isinstance(current, list):
            if not part.isdigit():
                return None
            index = int(part)
            if index >= len(current):
                return None
            current = current[index]
        elif isinstance(current, dict):
            current = current.get(part)
        else:
            return None
    return current


def parse_price(value: Any) -> float | None:
    if value is None or value == "":
        return None
    if isinstance(value, (int, float)):
        return float(value)
    if isinstance(value, dict):
        return parse_price(value.get("amount") or value.get("value") or value.get("price"))
    if isinstance(value, str):
        cleaned = re.sub(r"[^0-9.]+", "", value)
        return parse_float(cleaned, None)
    return None


def parse_float(value: Any, fallback: float | None) -> float | None:
    try:
        return float(value)
    except (TypeError, ValueError):
        return fallback


def parse_bool(value: Any) -> bool | None:
    if isinstance(value, bool):
        return value
    if isinstance(value, str):
        lowered = value.strip().lower()
        if lowered in {"true", "yes", "1", "in_stock", "available"}:
            return True
        if lowered in {"false", "no", "0", "out_of_stock", "unavailable"}:
            return False
    return None


def truthy(value: str) -> bool:
    return value.strip().lower() in {"1", "true", "yes", "on", "enabled"}


def source_status(provider: StoreAPIProviderConfig, status: str, count: int, message: str = "") -> dict:
    return {
        "provider": provider.provider,
        "store": provider.store,
        "status": status,
        "count": count,
        "message": message,
    }


def amazon_source_status(status: str, count: int, message: str = "") -> dict:
    return {
        "provider": "amazon_creators",
        "store": "Amazon",
        "status": status,
        "count": count,
        "message": message,
    }


def kroger_source_status(status: str, count: int, message: str = "") -> dict:
    return {
        "provider": "kroger",
        "store": "Kroger",
        "status": status,
        "count": count,
        "message": message,
    }


def store_api_product_id(product: StoreAPIProduct) -> str:
    raw_parts = [
        product.provider,
        product.store,
        product.store_product_id,
        product.upc,
        product.name,
        product.package_desc,
        product.zip,
    ]
    digest = hashlib.sha1("|".join(raw_parts).encode("utf-8")).hexdigest()[:16]
    return f"store-api:{digest}"


def env_key(value: str) -> str:
    return re.sub(r"[^A-Z0-9]+", "_", value.upper()).strip("_")


class DefaultFormatMap(dict):
    def __missing__(self, key: str) -> str:
        return ""
