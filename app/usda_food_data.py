from __future__ import annotations

from dataclasses import dataclass
import json
import os
from typing import Any, Callable, Mapping
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode
from urllib.request import Request, urlopen

from .store_api_providers import StoreAPIProduct, truthy
from .product_search_cache import (
    DEFAULT_PRODUCT_SEARCH_CACHE,
    ProductSearchCache,
    ProductSearchCacheConfig,
)


UrlOpen = Callable[..., Any]


@dataclass(frozen=True)
class USDAFoodDataConfig:
    enabled: bool
    api_key: str
    endpoint: str = "https://api.nal.usda.gov/fdc/v1/foods/search"
    timeout: float = 4.0

    @property
    def is_enabled(self) -> bool:
        return self.enabled and bool(self.api_key)

    @classmethod
    def from_env(cls, environ: dict[str, str] | None = None) -> "USDAFoodDataConfig":
        env = environ if environ is not None else os.environ
        return cls(
            enabled=truthy(env.get("USDA_FDC_SEARCH_ENABLED", "")),
            api_key=env.get("USDA_FDC_API_KEY", "").strip(),
            endpoint=env.get("USDA_FDC_SEARCH_URL", "").strip()
            or "https://api.nal.usda.gov/fdc/v1/foods/search",
            timeout=parse_timeout(env.get("USDA_FDC_TIMEOUT"), 4.0),
        )


class USDAFoodDataError(Exception):
    pass


def search_usda_branded_foods(
    query: str,
    limit: int = 8,
    config: USDAFoodDataConfig | None = None,
    environ: Mapping[str, str] | None = None,
    opener: UrlOpen = urlopen,
    cache: ProductSearchCache | None = DEFAULT_PRODUCT_SEARCH_CACHE,
    cache_config: ProductSearchCacheConfig | None = None,
) -> list[StoreAPIProduct]:
    active_config = config or USDAFoodDataConfig.from_env(dict(environ) if environ is not None else None)
    active_cache_config = cache_config or ProductSearchCacheConfig.from_env(environ)
    normalized_query = " ".join(query.strip().split())
    if not active_config.is_enabled or not normalized_query or limit <= 0:
        return []

    if cache is not None:
        cached = cache.lookup(
            "usda_fdc",
            normalized_query,
            limit,
            active_cache_config,
            opener=opener,
        )
        if cached.hit:
            return cached.products

    params = urlencode(
        {
            "api_key": active_config.api_key,
            "query": normalized_query,
            "dataType": "Branded",
            "pageSize": min(max(limit * 2, limit), 50),
        }
    )
    request = Request(
        f"{active_config.endpoint}?{params}",
        headers={
            "Accept": "application/json",
            "User-Agent": "PantryCents/0.1 (https://budgetpilotllc.github.io/grocery-shopping-assistant/)",
        },
    )

    try:
        with opener(request, timeout=active_config.timeout) as response:
            payload = json.loads(response.read().decode("utf-8"))
    except HTTPError as error:
        raise USDAFoodDataError(f"HTTP {error.code}") from error
    except (OSError, URLError, json.JSONDecodeError) as error:
        raise USDAFoodDataError("USDA FoodData Central request failed.") from error

    foods = payload.get("foods", []) if isinstance(payload, dict) else []
    products: list[StoreAPIProduct] = []
    seen = set()
    for food in foods:
        if not isinstance(food, dict):
            continue
        product = normalize_usda_food(food)
        if not product.name:
            continue
        identity = product.upc or "|".join(
            [product.brand.lower(), product.name.lower(), product.package_desc.lower()]
        )
        if identity in seen:
            continue
        seen.add(identity)
        products.append(product)
        if len(products) >= limit:
            break
    if cache is not None:
        cache.store(
            "usda_fdc",
            normalized_query,
            limit,
            products,
            active_cache_config,
            opener=opener,
        )
    return products


def normalize_usda_food(food: dict) -> StoreAPIProduct:
    fdc_id = clean_string(food.get("fdcId"))
    brand = clean_string(food.get("brandName")) or clean_string(food.get("brandOwner"))
    return StoreAPIProduct(
        provider="usda_fdc",
        store="",
        name=clean_string(food.get("description")),
        brand=brand,
        category=clean_string(food.get("foodCategory")),
        package_desc=clean_string(food.get("packageWeight"))
        or clean_string(food.get("householdServingFullText")),
        url=f"https://fdc.nal.usda.gov/fdc-app.html#/food-details/{fdc_id}/nutrients" if fdc_id else "",
        store_product_id=fdc_id,
        upc=clean_string(food.get("gtinUpc")),
        data_source="product_catalog",
        raw=food,
    )


def source_status(status: str, count: int, message: str = "") -> dict:
    return {
        "provider": "usda_fdc",
        "store": "",
        "kind": "product_catalog",
        "status": status,
        "count": count,
        "message": message,
    }


def clean_string(value: Any) -> str:
    return str(value).strip() if value is not None else ""


def parse_timeout(value: str | None, fallback: float) -> float:
    try:
        return float(value) if value is not None else fallback
    except ValueError:
        return fallback
