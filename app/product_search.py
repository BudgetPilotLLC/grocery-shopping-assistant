from __future__ import annotations

from dataclasses import dataclass
import hashlib
from typing import Iterable

from .parser import tokenize
from .pricing import CatalogOffer, DEFAULT_STORES
from .store_api_providers import StoreAPIProduct, score_store_api_product


@dataclass
class ProductSearchMatch:
    offer: CatalogOffer
    score: float

    def to_dict(self) -> dict:
        price_per_serving = self.offer.price_per_serving
        return {
            "id": catalog_product_id(self.offer),
            "mode": "specific",
            "name": self.offer.product,
            "list_item_text": self.offer.product,
            "category": self.offer.category,
            "aliases": self.offer.aliases,
            "store": self.offer.store,
            "provider": self.offer.provider,
            "store_product_id": self.offer.store_product_id,
            "package_desc": self.offer.package_desc,
            "price": round(self.offer.price, 2),
            "price_per_serving": round(price_per_serving, 3) if price_per_serving is not None else None,
            "url": self.offer.url,
            "zip": self.offer.zip,
            "score": round(self.score, 3),
            "data_source": "catalog",
        }


def search_products(
    query: str,
    catalog: Iterable[CatalogOffer],
    stores: Iterable[str] | None = None,
    zip_code: str = "",
    limit: int = 12,
    live_products: Iterable[StoreAPIProduct] | None = None,
) -> dict:
    normalized_query = " ".join(query.strip().split())
    selected_stores = list(stores or DEFAULT_STORES)
    selected_store_set = set(selected_stores)
    normalized_zip = zip_code.strip()

    matches: list[ProductSearchMatch] = []
    products: list[dict] = []
    if normalized_query:
        for offer in catalog:
            if offer.store not in selected_store_set:
                continue
            if not zip_matches(offer.zip, normalized_zip):
                continue
            score = score_offer(normalized_query, offer)
            if score >= 0.16:
                matches.append(ProductSearchMatch(offer=offer, score=score))

        for product in live_products or []:
            if product.data_source == "store_api" and product.store not in selected_store_set:
                continue
            score = score_store_api_product(normalized_query, product)
            if score >= 0.16:
                products.append(product.to_search_dict(score))

    products.extend(match.to_dict() for match in matches)
    products.sort(key=product_sort_key)
    limited_products = products[: max(0, limit)]

    return {
        "query": normalized_query,
        "generic_item": generic_item_payload(normalized_query),
        "products": limited_products,
        "count": len(limited_products),
        "total_matches": len(products),
        "stores": selected_stores,
        "zip": normalized_zip,
    }


def score_offer(query: str, offer: CatalogOffer) -> float:
    query_tokens = tokenize(query)
    haystack_parts = [
        offer.product,
        offer.category,
        offer.store,
        offer.provider,
        *offer.aliases,
    ]
    haystack = " ".join(part for part in haystack_parts if part)
    offer_tokens = tokenize(haystack)
    if not query_tokens or not offer_tokens:
        return 0.0

    overlap = query_tokens & offer_tokens
    union = query_tokens | offer_tokens
    score = len(overlap) / len(union)

    lowered_query = query.lower()
    lowered_product = offer.product.lower()
    lowered_aliases = [alias.lower() for alias in offer.aliases]
    if lowered_query == lowered_product:
        score += 0.75
    elif lowered_query in lowered_product:
        score += 0.35
    if any(lowered_query == alias for alias in lowered_aliases):
        score += 0.55
    elif any(lowered_query in alias or alias in lowered_query for alias in lowered_aliases):
        score += 0.25
    if query_tokens <= offer_tokens:
        score += 0.2

    return score


def generic_item_payload(query: str) -> dict:
    return {
        "mode": "generic",
        "text": query,
        "list_item_text": query,
        "label": f"Compare all matching brands for {query}" if query else "Compare matching brands",
    }


def catalog_product_id(offer: CatalogOffer) -> str:
    raw_parts = [
        offer.provider,
        offer.store_product_id,
        offer.store,
        offer.product,
        offer.package_desc,
        offer.zip,
    ]
    digest = hashlib.sha1("|".join(raw_parts).encode("utf-8")).hexdigest()[:16]
    return f"catalog:{digest}"


def product_sort_key(product: dict) -> tuple:
    price = product.get("price")
    if not isinstance(price, (int, float)):
        price = 999999
    source_priority = {
        "store_api": 0,
        "product_catalog": 1,
        "catalog": 2,
    }.get(product.get("data_source"), 3)
    return (
        source_priority,
        -float(product.get("score") or 0),
        price,
        product.get("store") or "",
        product.get("name") or "",
    )


def zip_matches(offer_zip: str, requested_zip: str) -> bool:
    if not requested_zip:
        return True
    normalized_offer_zip = offer_zip.strip()
    if not normalized_offer_zip or normalized_offer_zip.lower() == "sample":
        return True
    return normalized_offer_zip == requested_zip
