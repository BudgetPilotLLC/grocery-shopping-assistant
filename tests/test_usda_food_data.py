import json
import unittest
from urllib.parse import parse_qs, urlparse

from app.product_search_cache import ProductSearchCache, ProductSearchCacheConfig
from app.usda_food_data import USDAFoodDataConfig, search_usda_branded_foods


class FakeHTTPResponse:
    def __init__(self, payload):
        self.payload = payload

    def __enter__(self):
        return self

    def __exit__(self, exc_type, exc, traceback):
        return False

    def read(self):
        return json.dumps(self.payload).encode("utf-8")


class USDAFoodDataTests(unittest.TestCase):
    def test_disabled_search_does_not_call_network(self):
        calls = []

        result = search_usda_branded_foods(
            "milk",
            config=USDAFoodDataConfig(enabled=False, api_key="DEMO_KEY"),
            opener=lambda request, timeout: calls.append(request),
        )

        self.assertEqual(result, [])
        self.assertEqual(calls, [])

    def test_search_normalizes_branded_food_identity_without_price(self):
        requests = []

        def opener(request, timeout):
            requests.append((request, timeout))
            return FakeHTTPResponse(
                {
                    "foods": [
                        {
                            "fdcId": 2517161,
                            "description": "Cheerios Cereal",
                            "brandName": "Cheerios",
                            "brandOwner": "General Mills",
                            "foodCategory": "Processed Cereal Products",
                            "packageWeight": "18 ONZ",
                            "gtinUpc": "00016000275287",
                        }
                    ]
                }
            )

        products = search_usda_branded_foods(
            "cheerios",
            limit=4,
            config=USDAFoodDataConfig(enabled=True, api_key="test-key", timeout=2.5),
            opener=opener,
        )

        self.assertEqual(len(products), 1)
        product = products[0]
        self.assertEqual(product.name, "Cheerios Cereal")
        self.assertEqual(product.brand, "Cheerios")
        self.assertEqual(product.package_desc, "18 ONZ")
        self.assertEqual(product.upc, "00016000275287")
        self.assertIsNone(product.price)
        self.assertEqual(product.data_source, "product_catalog")
        self.assertIn("2517161", product.url)

        query = parse_qs(urlparse(requests[0][0].full_url).query)
        self.assertEqual(query["query"], ["cheerios"])
        self.assertEqual(query["dataType"], ["Branded"])
        self.assertEqual(query["api_key"], ["test-key"])
        self.assertEqual(requests[0][1], 2.5)

    def test_search_deduplicates_repeated_upcs(self):
        def opener(request, timeout):
            return FakeHTTPResponse(
                {
                    "foods": [
                        {"fdcId": 1, "description": "First", "gtinUpc": "123"},
                        {"fdcId": 2, "description": "Second", "gtinUpc": "123"},
                    ]
                }
            )

        products = search_usda_branded_foods(
            "cereal",
            config=USDAFoodDataConfig(enabled=True, api_key="test-key"),
            opener=opener,
        )

        self.assertEqual([product.name for product in products], ["First"])

    def test_search_reuses_memory_cache_without_second_usda_request(self):
        requests = []

        def opener(request, timeout):
            requests.append(request)
            return FakeHTTPResponse(
                {"foods": [{"fdcId": 1, "description": "Cheerios Cereal"}]}
            )

        cache = ProductSearchCache(clock=lambda: 1_000.0)
        cache_config = ProductSearchCacheConfig(ttl_seconds=60)
        usda_config = USDAFoodDataConfig(enabled=True, api_key="test-key")

        first = search_usda_branded_foods(
            "cheerios",
            config=usda_config,
            opener=opener,
            cache=cache,
            cache_config=cache_config,
        )
        second = search_usda_branded_foods(
            "cheerios",
            config=usda_config,
            opener=opener,
            cache=cache,
            cache_config=cache_config,
        )

        self.assertEqual([product.name for product in first], [product.name for product in second])
        self.assertEqual([product.store_product_id for product in first], [product.store_product_id for product in second])
        self.assertEqual(len(requests), 1)


if __name__ == "__main__":
    unittest.main()
