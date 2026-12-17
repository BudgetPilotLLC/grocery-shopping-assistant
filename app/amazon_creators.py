from __future__ import annotations

from dataclasses import dataclass
import json
import os
import re
import threading
import time
from typing import Any, Callable, Mapping
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen

from .store_api_providers import StoreAPIProduct


UrlOpen = Callable[..., Any]

CREATORS_API_SEARCH_URL = "https://creatorsapi.amazon/catalog/v1/searchItems"
TOKEN_ENDPOINTS = {
    "3.1": "https://api.amazon.com/auth/o2/token",
    "3.2": "https://api.amazon.co.uk/auth/o2/token",
    "3.3": "https://api.amazon.co.jp/auth/o2/token",
}
SEARCH_RESOURCES = [
    "images.primary.medium",
    "itemInfo.title",
    "itemInfo.byLineInfo",
    "itemInfo.classifications",
    "offersV2.listings.price",
    "offersV2.listings.availability",
    "offersV2.listings.condition",
    "offersV2.listings.isBuyBoxWinner",
]


class AmazonCreatorsError(Exception):
    pass


@dataclass(frozen=True)
class AmazonCreatorsConfig:
    provider: str
    marketplace: str
    associate_tag: str
    credential_id: str
    credential_secret: str
    credential_version: str
    timeout: float

    @classmethod
    def from_env(cls, environ: Mapping[str, str] | None = None) -> "AmazonCreatorsConfig":
        env = environ if environ is not None else os.environ
        provider = str(env.get("AMAZON_PROVIDER", "disabled")).strip().lower()
        marketplace = normalize_marketplace(str(env.get("AMAZON_MARKETPLACE", "www.amazon.com")))
        return cls(
            provider=provider,
            marketplace=marketplace,
            associate_tag=str(env.get("AMAZON_ASSOCIATE_TAG", "")).strip(),
            credential_id=str(env.get("AMAZON_CREATORS_CREDENTIAL_ID", "")).strip(),
            credential_secret=str(env.get("AMAZON_CREATORS_SECRET", "")).strip(),
            credential_version=str(env.get("AMAZON_CREATORS_API_VERSION", "3.1")).strip() or "3.1",
            timeout=positive_float(env.get("AMAZON_CREATORS_TIMEOUT"), 5.0),
        )

    @property
    def is_enabled(self) -> bool:
        return self.provider in {"creators", "creators_api", "amazon_creators"}

    @property
    def missing_env(self) -> list[str]:
        required = {
            "AMAZON_ASSOCIATE_TAG": self.associate_tag,
            "AMAZON_CREATORS_CREDENTIAL_ID": self.credential_id,
            "AMAZON_CREATORS_SECRET": self.credential_secret,
            "AMAZON_CREATORS_API_VERSION": self.credential_version,
        }
        return [name for name, value in required.items() if not value]

    def validate(self) -> None:
        if not self.is_enabled:
            raise AmazonCreatorsError("Amazon Creators API is disabled.")
        if self.missing_env:
            raise AmazonCreatorsError("Amazon Creators API credentials are incomplete.")
        if self.credential_version not in TOKEN_ENDPOINTS:
            raise AmazonCreatorsError("Amazon Creators API credential version is not supported.")


@dataclass(frozen=True)
class CachedAccessToken:
    value: str
    expires_at: float


_TOKEN_CACHE: dict[tuple[str, str], CachedAccessToken] = {}
_TOKEN_CACHE_LOCK = threading.Lock()


class SearchRateLimiter:
    def __init__(
        self,
        min_interval: float = 1.05,
        clock: Callable[[], float] = time.monotonic,
        sleeper: Callable[[float], None] = time.sleep,
    ) -> None:
        self.min_interval = min_interval
        self.clock = clock
        self.sleeper = sleeper
        self.last_request_at: float | None = None
        self.lock = threading.Lock()

    def wait_for_slot(self) -> None:
        with self.lock:
            if self.last_request_at is not None:
                remaining = self.min_interval - (self.clock() - self.last_request_at)
                if remaining > 0:
                    self.sleeper(remaining)
            self.last_request_at = self.clock()


_SEARCH_RATE_LIMITER = SearchRateLimiter()


def search_amazon_creators(
    query: str,
    zip_code: str = "",
    limit: int = 10,
    config: AmazonCreatorsConfig | None = None,
    environ: Mapping[str, str] | None = None,
    opener: UrlOpen = urlopen,
    token_cache: dict[tuple[str, str], CachedAccessToken] | None = None,
    clock: Callable[[], float] = time.time,
    rate_limiter: SearchRateLimiter | None = _SEARCH_RATE_LIMITER,
) -> list[StoreAPIProduct]:
    active_config = config or AmazonCreatorsConfig.from_env(environ)
    active_config.validate()
    normalized_query = " ".join(query.split())
    if not normalized_query:
        return []

    access_token = fetch_access_token(
        active_config,
        opener=opener,
        token_cache=token_cache,
        clock=clock,
    )
    payload = {
        "keywords": normalized_query,
        "partnerTag": active_config.associate_tag,
        "marketplace": active_config.marketplace,
        "itemCount": min(max(1, limit), 10),
        "availability": "Available",
        "condition": "New",
        "resources": SEARCH_RESOURCES,
    }
    if rate_limiter is not None:
        rate_limiter.wait_for_slot()
    response = post_json(
        CREATORS_API_SEARCH_URL,
        payload,
        headers={
            "Authorization": f"Bearer {access_token}",
            "Content-Type": "application/json",
            "Accept": "application/json",
            "x-marketplace": active_config.marketplace,
            "User-Agent": "PantryCents/0.1",
        },
        opener=opener,
        timeout=active_config.timeout,
        error_context="Amazon Creators API",
    )
    search_result = response.get("searchResult") if isinstance(response, dict) else None
    items = search_result.get("items") if isinstance(search_result, dict) else []
    if not isinstance(items, list):
        return []
    return [
        normalize_amazon_item(item, zip_code)
        for item in items
        if isinstance(item, dict) and item_title(item)
    ]


def fetch_access_token(
    config: AmazonCreatorsConfig,
    opener: UrlOpen = urlopen,
    token_cache: dict[tuple[str, str], CachedAccessToken] | None = None,
    clock: Callable[[], float] = time.time,
) -> str:
    cache = token_cache if token_cache is not None else _TOKEN_CACHE
    cache_key = (config.credential_id, config.credential_version)
    now = clock()
    with _TOKEN_CACHE_LOCK:
        cached = cache.get(cache_key)
        if cached and cached.expires_at > now:
            return cached.value

        response = post_json(
            TOKEN_ENDPOINTS[config.credential_version],
            {
                "grant_type": "client_credentials",
                "client_id": config.credential_id,
                "client_secret": config.credential_secret,
                "scope": "creatorsapi::default",
            },
            headers={"Content-Type": "application/json", "Accept": "application/json"},
            opener=opener,
            timeout=config.timeout,
            error_context="Amazon authentication",
        )
        access_token = str(response.get("access_token", "")).strip() if isinstance(response, dict) else ""
        if not access_token:
            raise AmazonCreatorsError("Amazon authentication returned no access token.")

        expires_in = positive_float(response.get("expires_in") if isinstance(response, dict) else None, 3600.0)
        cache[cache_key] = CachedAccessToken(
            value=access_token,
            expires_at=now + max(60.0, expires_in - 60.0),
        )
        return access_token


def post_json(
    url: str,
    payload: dict,
    headers: Mapping[str, str],
    opener: UrlOpen,
    timeout: float,
    error_context: str,
) -> Any:
    request = Request(
        url,
        data=json.dumps(payload).encode("utf-8"),
        headers=dict(headers),
        method="POST",
    )
    try:
        with opener(request, timeout=timeout) as response:
            return json.loads(response.read().decode("utf-8"))
    except HTTPError as error:
        code = public_error_code(error)
        detail = f" ({code})" if code else ""
        raise AmazonCreatorsError(f"{error_context} returned HTTP {error.code}{detail}.") from error
    except (OSError, URLError, json.JSONDecodeError) as error:
        raise AmazonCreatorsError(f"{error_context} request failed.") from error


def normalize_amazon_item(item: dict, zip_code: str) -> StoreAPIProduct:
    listing = selected_listing(item)
    price = listing.get("price") if isinstance(listing, dict) else {}
    money = price.get("money") if isinstance(price, dict) else {}
    availability = listing.get("availability") if isinstance(listing, dict) else {}
    availability_type = str(availability.get("type", "")).strip().upper() if isinstance(availability, dict) else ""
    return StoreAPIProduct(
        provider="amazon_creators",
        store="Amazon",
        name=item_title(item),
        brand=display_value(value_at(item, "itemInfo.byLineInfo.brand")),
        category=display_value(value_at(item, "itemInfo.classifications.productGroup")),
        package_desc="Amazon listing",
        price=money_amount(money),
        currency=str(money.get("currency", "USD")).strip() if isinstance(money, dict) else "USD",
        url=str(item.get("detailPageURL", "")).strip(),
        image_url=str(value_at(item, "images.primary.medium.url") or "").strip(),
        store_product_id=str(item.get("asin", "")).strip(),
        in_stock=availability_value(availability_type),
        zip=zip_code,
        raw=item,
    )


def selected_listing(item: dict) -> dict:
    listings = value_at(item, "offersV2.listings")
    if not isinstance(listings, list):
        return {}
    typed_listings = [listing for listing in listings if isinstance(listing, dict)]
    return next((listing for listing in typed_listings if listing.get("isBuyBoxWinner") is True), typed_listings[0] if typed_listings else {})


def item_title(item: dict) -> str:
    return display_value(value_at(item, "itemInfo.title"))


def display_value(value: Any) -> str:
    if isinstance(value, dict):
        value = value.get("displayValue", "")
    return str(value or "").strip()


def money_amount(value: Any) -> float | None:
    if not isinstance(value, dict):
        return None
    try:
        return float(value.get("amount"))
    except (TypeError, ValueError):
        return None


def availability_value(value: str) -> bool | None:
    if not value:
        return None
    if value == "IN_STOCK":
        return True
    if value in {"OUT_OF_STOCK", "UNAVAILABLE"}:
        return False
    return None


def value_at(value: Any, path: str) -> Any:
    current = value
    for part in path.split("."):
        if not isinstance(current, dict):
            return None
        current = current.get(part)
    return current


def normalize_marketplace(value: str) -> str:
    normalized = value.strip().lower()
    aliases = {
        "us": "www.amazon.com",
        "usa": "www.amazon.com",
        "amazon.com": "www.amazon.com",
    }
    return aliases.get(normalized, normalized or "www.amazon.com")


def positive_float(value: Any, fallback: float) -> float:
    try:
        parsed = float(value)
    except (TypeError, ValueError):
        return fallback
    return parsed if parsed > 0 else fallback


def public_error_code(error: HTTPError) -> str:
    headers = error.headers or {}
    for header in ("x-amzn-errortype", "x-amzn-ErrorType", "x-amz-errortype"):
        header_value = headers.get(header, "")
        normalized = normalized_error_code(header_value)
        if normalized:
            return normalized

    try:
        payload = json.loads(error.read().decode("utf-8"))
    except (OSError, UnicodeDecodeError, json.JSONDecodeError):
        return ""

    candidates: list[Any] = []
    if isinstance(payload, dict):
        candidates.extend(payload.get(key) for key in ("code", "reason", "reasonCode", "error", "__type", "type"))
        errors = payload.get("errors")
        if isinstance(errors, list):
            for item in errors:
                if isinstance(item, dict):
                    candidates.extend(item.get(key) for key in ("code", "reason", "reasonCode", "error", "__type", "type"))

    for candidate in candidates:
        normalized = normalized_error_code(candidate)
        if normalized:
            return normalized
    return ""


def normalized_error_code(value: Any) -> str:
    candidate = str(value or "").strip().split(":", 1)[0]
    candidate = candidate.rsplit("#", 1)[-1].rsplit(".", 1)[-1]
    return candidate if re.fullmatch(r"[A-Za-z0-9_-]{1,120}", candidate) else ""
