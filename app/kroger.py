from __future__ import annotations

import base64
from dataclasses import dataclass
import json
import os
import re
import threading
import time
from typing import Any, Callable, Mapping
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode, urlparse
from urllib.request import Request, urlopen

from .store_api_providers import StoreAPIProduct, parse_bool, parse_price, truthy


UrlOpen = Callable[..., Any]
DEFAULT_API_BASE_URL = "https://api.kroger.com/v1"
DEFAULT_TOKEN_URL = "https://api.kroger.com/v1/connect/oauth2/token"
PRODUCT_SCOPE = "product.compact"


class KrogerAPIError(Exception):
    pass


@dataclass(frozen=True)
class KrogerConfig:
    enabled: bool
    client_id: str
    client_secret: str
    api_base_url: str = DEFAULT_API_BASE_URL
    token_url: str = DEFAULT_TOKEN_URL
    timeout: float = 4.0
    location_cache_ttl: int = 86_400

    @classmethod
    def from_env(cls, environ: Mapping[str, str] | None = None) -> "KrogerConfig":
        env = environ if environ is not None else os.environ
        return cls(
            enabled=truthy(str(env.get("KROGER_SEARCH_ENABLED", ""))),
            client_id=str(env.get("KROGER_CLIENT_ID", "")).strip(),
            client_secret=str(env.get("KROGER_CLIENT_SECRET", "")).strip(),
            api_base_url=str(env.get("KROGER_API_BASE_URL", DEFAULT_API_BASE_URL)).strip().rstrip("/"),
            token_url=str(env.get("KROGER_TOKEN_URL", DEFAULT_TOKEN_URL)).strip(),
            timeout=positive_float(env.get("KROGER_TIMEOUT"), 4.0),
            location_cache_ttl=positive_int(env.get("KROGER_LOCATION_CACHE_TTL"), 86_400),
        )

    @property
    def is_enabled(self) -> bool:
        return self.enabled

    @property
    def missing_env(self) -> list[str]:
        required = {
            "KROGER_CLIENT_ID": self.client_id,
            "KROGER_CLIENT_SECRET": self.client_secret,
        }
        return [name for name, value in required.items() if not value]

    def validate(self) -> None:
        if not self.enabled:
            raise KrogerAPIError("Kroger search is disabled.")
        if self.missing_env:
            raise KrogerAPIError("Kroger API credentials are incomplete.")
        validate_https_url(self.api_base_url, "Kroger API base URL")
        validate_https_url(self.token_url, "Kroger token URL")


@dataclass(frozen=True)
class CachedAccessToken:
    value: str
    expires_at: float


@dataclass(frozen=True)
class KrogerLocation:
    location_id: str
    name: str
    chain: str


@dataclass(frozen=True)
class CachedLocation:
    location: KrogerLocation
    expires_at: float


_TOKEN_CACHE: dict[tuple[str, str], CachedAccessToken] = {}
_TOKEN_CACHE_LOCK = threading.Lock()
_LOCATION_CACHE: dict[tuple[str, str], CachedLocation] = {}
_LOCATION_CACHE_LOCK = threading.Lock()


def search_kroger_products(
    query: str,
    zip_code: str,
    limit: int = 10,
    config: KrogerConfig | None = None,
    environ: Mapping[str, str] | None = None,
    opener: UrlOpen = urlopen,
    token_cache: dict[tuple[str, str], CachedAccessToken] | None = None,
    location_cache: dict[tuple[str, str], CachedLocation] | None = None,
    clock: Callable[[], float] = time.time,
) -> tuple[list[StoreAPIProduct], KrogerLocation]:
    active_config = config or KrogerConfig.from_env(environ)
    active_config.validate()
    normalized_query = " ".join(query.split())
    if not normalized_query:
        return [], KrogerLocation("", "", "")

    normalized_zip = normalize_zip(zip_code)
    access_token = fetch_access_token(
        active_config,
        opener=opener,
        token_cache=token_cache,
        clock=clock,
    )
    location = resolve_location(
        normalized_zip,
        access_token,
        active_config,
        opener=opener,
        location_cache=location_cache,
        clock=clock,
    )
    payload = get_json(
        f"{active_config.api_base_url}/products?{urlencode(product_query(normalized_query, location, limit))}",
        access_token,
        active_config,
        opener,
        "Kroger Products API",
    )
    items = payload.get("data") if isinstance(payload, dict) else []
    if not isinstance(items, list):
        return [], location

    products = [
        normalize_kroger_product(item, normalized_zip)
        for item in items[: min(max(1, limit), 50)]
        if isinstance(item, dict)
    ]
    return [product for product in products if product.name], location


def fetch_access_token(
    config: KrogerConfig,
    opener: UrlOpen = urlopen,
    token_cache: dict[tuple[str, str], CachedAccessToken] | None = None,
    clock: Callable[[], float] = time.time,
) -> str:
    cache = token_cache if token_cache is not None else _TOKEN_CACHE
    cache_key = (config.client_id, config.token_url)
    now = clock()
    with _TOKEN_CACHE_LOCK:
        cached = cache.get(cache_key)
        if cached and cached.expires_at > now:
            return cached.value

        credentials = base64.b64encode(f"{config.client_id}:{config.client_secret}".encode("utf-8")).decode("ascii")
        request = Request(
            config.token_url,
            data=urlencode(
                {
                    "grant_type": "client_credentials",
                    "scope": PRODUCT_SCOPE,
                }
            ).encode("utf-8"),
            headers={
                "Authorization": f"Basic {credentials}",
                "Content-Type": "application/x-www-form-urlencoded",
                "Accept": "application/json",
                "User-Agent": "PantryCents/0.1",
            },
            method="POST",
        )
        payload = read_json(request, config.timeout, opener, "Kroger authentication")
        access_token = str(payload.get("access_token", "")).strip() if isinstance(payload, dict) else ""
        if not access_token:
            raise KrogerAPIError("Kroger authentication returned no access token.")

        expires_in = positive_float(payload.get("expires_in") if isinstance(payload, dict) else None, 1800.0)
        cache[cache_key] = CachedAccessToken(
            access_token,
            now + max(60.0, expires_in - 60.0),
        )
        return access_token


def resolve_location(
    zip_code: str,
    access_token: str,
    config: KrogerConfig,
    opener: UrlOpen = urlopen,
    location_cache: dict[tuple[str, str], CachedLocation] | None = None,
    clock: Callable[[], float] = time.time,
) -> KrogerLocation:
    cache = location_cache if location_cache is not None else _LOCATION_CACHE
    cache_key = (config.client_id, zip_code)
    now = clock()
    with _LOCATION_CACHE_LOCK:
        cached = cache.get(cache_key)
        if cached and cached.expires_at > now:
            return cached.location
        if cached:
            del cache[cache_key]

    payload = get_json(
        f"{config.api_base_url}/locations?{urlencode({'filter.zipCode.near': zip_code, 'filter.limit': '1'})}",
        access_token,
        config,
        opener,
        "Kroger Locations API",
    )
    locations = payload.get("data") if isinstance(payload, dict) else []
    if not isinstance(locations, list) or not locations:
        raise KrogerAPIError("Kroger found no stores near that ZIP code.")
    first = locations[0]
    if not isinstance(first, dict):
        raise KrogerAPIError("Kroger returned an unreadable store location.")

    location = KrogerLocation(
        location_id=str(first.get("locationId", "")).strip(),
        name=str(first.get("name", "")).strip(),
        chain=str(first.get("chain", "")).strip(),
    )
    if not location.location_id:
        raise KrogerAPIError("Kroger returned no store location ID.")

    with _LOCATION_CACHE_LOCK:
        cache[cache_key] = CachedLocation(
            location,
            now + max(60, config.location_cache_ttl),
        )
    return location


def normalize_kroger_product(item: dict, zip_code: str) -> StoreAPIProduct:
    selected_item = priced_item(item.get("items"))
    price_payload = selected_item.get("price") if isinstance(selected_item, dict) else None
    fulfillment = selected_item.get("fulfillment") if isinstance(selected_item, dict) else None
    categories = item.get("categories")
    category = str(categories[0]).strip() if isinstance(categories, list) and categories else ""
    product_id = str(item.get("productId", "")).strip()
    return StoreAPIProduct(
        provider="kroger",
        store="Kroger",
        name=str(item.get("description", "")).strip(),
        brand=str(item.get("brand", "")).strip(),
        category=category,
        package_desc=str(selected_item.get("size", "")).strip() if isinstance(selected_item, dict) else "",
        price=kroger_price(price_payload),
        currency="USD",
        url=f"https://www.kroger.com/p/{product_id}" if product_id else "",
        image_url=kroger_image_url(item.get("images")),
        store_product_id=product_id,
        upc=str(item.get("upc", "")).strip(),
        in_stock=fulfillment_availability(fulfillment),
        zip=zip_code,
        raw=None,
    )


def priced_item(value: Any) -> dict:
    if not isinstance(value, list):
        return {}
    items = [item for item in value if isinstance(item, dict)]
    return next((item for item in items if kroger_price(item.get("price")) is not None), items[0] if items else {})


def kroger_price(value: Any) -> float | None:
    if not isinstance(value, dict):
        return parse_price(value)
    promo = parse_price(value.get("promo"))
    regular = parse_price(value.get("regular"))
    if promo is not None and promo > 0:
        return promo
    return regular if regular is not None and regular > 0 else None


def fulfillment_availability(value: Any) -> bool | None:
    if not isinstance(value, dict) or not value:
        return None
    parsed = [parse_bool(item) for item in value.values()]
    known = [item for item in parsed if item is not None]
    if not known:
        return None
    return any(known)


def kroger_image_url(value: Any) -> str:
    if not isinstance(value, list):
        return ""
    images = [image for image in value if isinstance(image, dict)]
    images.sort(key=lambda image: str(image.get("perspective", "")).upper() != "FRONT")
    for image in images:
        sizes = image.get("sizes")
        if not isinstance(sizes, list):
            continue
        valid_sizes = [size for size in sizes if isinstance(size, dict) and size.get("url")]
        for preferred in ("medium", "small", "large", "xlarge"):
            match = next(
                (size for size in valid_sizes if str(size.get("size", "")).lower() == preferred),
                None,
            )
            if match:
                return str(match["url"]).strip()
        if valid_sizes:
            return str(valid_sizes[0]["url"]).strip()
    return ""


def product_query(query: str, location: KrogerLocation, limit: int) -> dict[str, str]:
    return {
        "filter.term": query,
        "filter.locationId": location.location_id,
        "filter.limit": str(min(max(1, limit), 50)),
    }


def get_json(
    url: str,
    access_token: str,
    config: KrogerConfig,
    opener: UrlOpen,
    error_context: str,
) -> Any:
    request = Request(
        url,
        headers={
            "Authorization": f"Bearer {access_token}",
            "Accept": "application/json",
            "User-Agent": "PantryCents/0.1",
        },
    )
    return read_json(request, config.timeout, opener, error_context)


def read_json(request: Request, timeout: float, opener: UrlOpen, error_context: str) -> Any:
    try:
        with opener(request, timeout=timeout) as response:
            return json.loads(response.read().decode("utf-8"))
    except HTTPError as error:
        raise KrogerAPIError(f"{error_context} returned HTTP {error.code}.") from error
    except (OSError, URLError, json.JSONDecodeError) as error:
        raise KrogerAPIError(f"{error_context} request failed.") from error


def normalize_zip(value: str) -> str:
    cleaned = value.strip()
    if not re.fullmatch(r"\d{5}(?:-\d{4})?", cleaned):
        raise KrogerAPIError("Enter a valid 5-digit ZIP code for Kroger pricing.")
    return cleaned[:5]


def validate_https_url(value: str, label: str) -> None:
    parsed = urlparse(value)
    if parsed.scheme != "https" or not parsed.netloc:
        raise KrogerAPIError(f"{label} must use HTTPS.")


def positive_float(value: Any, fallback: float) -> float:
    try:
        parsed = float(value)
    except (TypeError, ValueError):
        return fallback
    return parsed if parsed > 0 else fallback


def positive_int(value: Any, fallback: int) -> int:
    try:
        parsed = int(value)
    except (TypeError, ValueError):
        return fallback
    return parsed if parsed > 0 else fallback
