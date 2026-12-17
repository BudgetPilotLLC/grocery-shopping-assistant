from __future__ import annotations

from dataclasses import dataclass
import os
import re
from typing import Mapping
from urllib.parse import parse_qsl, urlencode, urlparse, urlunparse


AMAZON_ASIN_RE = re.compile(r"^[A-Z0-9]{10}$", re.IGNORECASE)
SAFE_SCHEMES = {"http", "https"}


@dataclass(frozen=True)
class AffiliateConfig:
    amazon_associate_tag: str = ""
    walmart_affiliate_id: str = ""
    sams_affiliate_id: str = ""
    instacart_affiliate_id: str = ""
    aldi_affiliate_id: str = ""
    impact_account_id: str = ""
    rakuten_site_id: str = ""

    @classmethod
    def from_env(cls) -> "AffiliateConfig":
        return cls(
            amazon_associate_tag=os.environ.get("AMAZON_ASSOCIATE_TAG", "").strip(),
            walmart_affiliate_id=os.environ.get("WALMART_AFFILIATE_ID", "").strip(),
            sams_affiliate_id=os.environ.get("SAMS_AFFILIATE_ID", "").strip(),
            instacart_affiliate_id=os.environ.get("INSTACART_AFFILIATE_ID", "").strip(),
            aldi_affiliate_id=os.environ.get("ALDI_AFFILIATE_ID", "").strip(),
            impact_account_id=os.environ.get("IMPACT_ACCOUNT_ID", "").strip(),
            rakuten_site_id=os.environ.get("RAKUTEN_SITE_ID", "").strip(),
        )


@dataclass(frozen=True)
class PurchaseLink:
    url: str
    is_affiliate: bool
    source: str


def build_offer_link(
    offer: Mapping[str, object],
    config: AffiliateConfig | None = None,
) -> PurchaseLink | None:
    config = config or AffiliateConfig.from_env()

    catalog_affiliate_url = safe_http_url(value_text(offer.get("affiliate_url")))
    if catalog_affiliate_url:
        return PurchaseLink(
            url=catalog_affiliate_url,
            is_affiliate=True,
            source="catalog-affiliate-url",
        )

    catalog_url = safe_http_url(value_text(offer.get("url")))
    if is_amazon_offer(offer, catalog_url) and config.amazon_associate_tag:
        if catalog_url and is_amazon_url(catalog_url):
            return PurchaseLink(
                url=with_query_param(catalog_url, "tag", config.amazon_associate_tag),
                is_affiliate=True,
                source="amazon-associate-tag",
            )

        asin_url = amazon_asin_url(
            value_text(offer.get("store_product_id")),
            config.amazon_associate_tag,
        )
        if asin_url:
            return PurchaseLink(
                url=asin_url,
                is_affiliate=True,
                source="amazon-associate-tag",
            )

    if catalog_url:
        return PurchaseLink(
            url=catalog_url,
            is_affiliate=False,
            source="catalog-url",
        )

    return None


def offer_with_purchase_link(
    offer: Mapping[str, object],
    config: AffiliateConfig | None = None,
) -> dict:
    data = dict(offer)
    link = build_offer_link(data, config)
    data["purchase_url"] = link.url if link else ""
    data["purchase_link_type"] = "affiliate" if link and link.is_affiliate else ("store" if link else "")
    data["purchase_link_source"] = link.source if link else ""
    return data


def decorate_analysis_links(
    analysis: Mapping[str, object],
    config: AffiliateConfig | None = None,
) -> dict:
    config = config or AffiliateConfig.from_env()
    data = dict(analysis)
    data["items"] = [
        decorate_item_links(item, config)
        for item in data.get("items", [])
        if isinstance(item, Mapping)
    ]
    data["store_totals"] = [
        decorate_store_total_links(store_total, config)
        for store_total in data.get("store_totals", [])
        if isinstance(store_total, Mapping)
    ]

    cheapest = data.get("cheapest_single_store")
    if isinstance(cheapest, Mapping):
        data["cheapest_single_store"] = decorate_store_total_links(cheapest, config)

    return data


def decorate_item_links(item: Mapping[str, object], config: AffiliateConfig) -> dict:
    data = dict(item)
    best_offer = data.get("best_offer")
    if isinstance(best_offer, Mapping):
        data["best_offer"] = offer_with_purchase_link(best_offer, config)
    data["offers"] = [
        offer_with_purchase_link(offer, config)
        for offer in data.get("offers", [])
        if isinstance(offer, Mapping)
    ]
    return data


def decorate_store_total_links(store_total: Mapping[str, object], config: AffiliateConfig) -> dict:
    data = dict(store_total)
    data["items"] = [
        offer_with_purchase_link(offer, config)
        for offer in data.get("items", [])
        if isinstance(offer, Mapping)
    ]
    return data


def amazon_asin_url(store_product_id: str, associate_tag: str) -> str:
    asin = store_product_id.strip().upper()
    if not AMAZON_ASIN_RE.fullmatch(asin) or not associate_tag:
        return ""
    return with_query_param(f"https://www.amazon.com/dp/{asin}", "tag", associate_tag)


def is_amazon_offer(offer: Mapping[str, object], url: str = "") -> bool:
    store = value_text(offer.get("store")).lower()
    provider = value_text(offer.get("provider")).lower()
    return "amazon" in store or provider in {"amazon", "amazon-fresh", "amazon_associates", "amazon_creators"} or is_amazon_url(url)


def is_amazon_url(url: str) -> bool:
    parsed = urlparse(url)
    hostname = parsed.hostname or ""
    return hostname == "amazon.com" or hostname.endswith(".amazon.com")


def safe_http_url(value: str) -> str:
    url = value.strip()
    if not url:
        return ""
    parsed = urlparse(url)
    if parsed.scheme.lower() not in SAFE_SCHEMES or not parsed.netloc:
        return ""
    return url


def with_query_param(url: str, key: str, value: str) -> str:
    parsed = urlparse(url)
    query = [
        (existing_key, existing_value)
        for existing_key, existing_value in parse_qsl(parsed.query, keep_blank_values=True)
        if existing_key.lower() != key.lower()
    ]
    query.append((key, value))
    return urlunparse(parsed._replace(query=urlencode(query)))


def value_text(value: object) -> str:
    if value is None:
        return ""
    return str(value).strip()
