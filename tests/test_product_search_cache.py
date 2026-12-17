import json
import unittest
from urllib.error import URLError

from app.product_search_cache import (
    ProductSearchCache,
    ProductSearchCacheConfig,
    cache_key,
)
from app.store_api_providers import StoreAPIProduct


class FakeHTTPResponse:
    def __init__(self, payload):
        self.payload = payload

    def __enter__(self):
        return self

    def __exit__(self, exc_type, exc, traceback):
        return False

    def read(self):
        if self.payload is None:
            return b""
        return json.dumps(self.payload).encode("utf-8")


class ProductSearchCacheTests(unittest.TestCase):
    def test_cache_key_hashes_normalized_query(self):
        first = cache_key("USDA_FDC", "  Honey   Nut Cheerios ", 4)
        second = cache_key("usda_fdc", "honey nut cheerios", 4)

        self.assertEqual(first, second)
        self.assertEqual(len(first), 64)
        self.assertNotIn("cheerios", first)

    def test_memory_cache_returns_products_and_expires(self):
        now = [1_000.0]
        cache = ProductSearchCache(clock=lambda: now[0])
        config = ProductSearchCacheConfig(ttl_seconds=60)
        product = StoreAPIProduct(
            provider="usda_fdc",
            store="",
            name="Cheerios Cereal",
            brand="Cheerios",
            data_source="product_catalog",
        )

        cache.store("usda_fdc", "cheerios", 4, [product], config)
        hit = cache.lookup("usda_fdc", "cheerios", 4, config)

        self.assertTrue(hit.hit)
        self.assertEqual(hit.tier, "memory")
        self.assertEqual(hit.products[0].name, "Cheerios Cereal")

        now[0] += 61
        self.assertFalse(cache.lookup("usda_fdc", "cheerios", 4, config).hit)

    def test_memory_cache_evicts_oldest_entry(self):
        cache = ProductSearchCache(clock=lambda: 1_000.0)
        config = ProductSearchCacheConfig(ttl_seconds=60, max_memory_entries=1)
        product = StoreAPIProduct(provider="test", store="", name="Product")

        cache.store("test", "first", 4, [product], config)
        cache.store("test", "second", 4, [product], config)

        self.assertFalse(cache.lookup("test", "first", 4, config).hit)
        self.assertTrue(cache.lookup("test", "second", 4, config).hit)

    def test_supabase_cache_read_uses_service_key_headers(self):
        requests = []

        def opener(request, timeout):
            requests.append((request, timeout))
            return FakeHTTPResponse(
                [
                    {
                        "products": [
                            {
                                "provider": "usda_fdc",
                                "store": "",
                                "name": "Cheerios Cereal",
                                "brand": "Cheerios",
                                "data_source": "product_catalog",
                            }
                        ],
                        "expires_at": "2030-01-01T00:00:00Z",
                    }
                ]
            )

        cache = ProductSearchCache(clock=lambda: 1_000.0)
        config = ProductSearchCacheConfig(
            supabase_url="https://project.supabase.co",
            service_role_key="server-secret",
            timeout=1.5,
        )

        result = cache.lookup("usda_fdc", "cheerios", 4, config, opener=opener)

        self.assertTrue(result.hit)
        self.assertEqual(result.tier, "supabase")
        self.assertIn("query_hash=eq.", requests[0][0].full_url)
        self.assertNotIn("cheerios", requests[0][0].full_url)
        self.assertEqual(requests[0][0].headers["Apikey"], "server-secret")
        self.assertEqual(requests[0][0].headers["Authorization"], "Bearer server-secret")
        self.assertEqual(requests[0][1], 1.5)

    def test_supabase_cache_upsert_contains_hash_not_raw_query(self):
        requests = []

        def opener(request, timeout):
            requests.append(request)
            return FakeHTTPResponse(None)

        cache = ProductSearchCache(clock=lambda: 1_000.0)
        config = ProductSearchCacheConfig(
            ttl_seconds=60,
            supabase_url="https://project.supabase.co",
            service_role_key="server-secret",
        )
        product = StoreAPIProduct(provider="usda_fdc", store="", name="Cheerios Cereal")

        cache.store("usda_fdc", "family cereal search", 4, [product], config, opener=opener)

        request = requests[0]
        body = json.loads(request.data.decode("utf-8"))
        self.assertEqual(request.method, "POST")
        self.assertEqual(request.headers["Prefer"], "resolution=merge-duplicates,return=minimal")
        self.assertEqual(len(body["query_hash"]), 64)
        self.assertNotIn("family cereal search", json.dumps(body))

    def test_remote_cache_failure_falls_back_to_miss(self):
        cache = ProductSearchCache(clock=lambda: 1_000.0)
        config = ProductSearchCacheConfig(
            supabase_url="https://project.supabase.co",
            service_role_key="server-secret",
        )

        result = cache.lookup(
            "usda_fdc",
            "cheerios",
            4,
            config,
            opener=lambda request, timeout: (_ for _ in ()).throw(URLError("offline")),
        )

        self.assertFalse(result.hit)


if __name__ == "__main__":
    unittest.main()
