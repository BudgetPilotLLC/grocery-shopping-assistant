import json
import unittest

from app.store_api_providers import (
    StoreAPIProduct,
    configured_providers,
    search_configured_store_apis,
    score_store_api_product,
)


class FakeHTTPResponse:
    def __init__(self, payload):
        self.payload = payload

    def __enter__(self):
        return self

    def __exit__(self, exc_type, exc, traceback):
        return False

    def read(self):
        return json.dumps(self.payload).encode("utf-8")


class StoreAPIProviderTests(unittest.TestCase):
    def test_live_search_is_disabled_by_default(self):
        result = search_configured_store_apis("milk", stores=["Aldi"], environ={})

        self.assertEqual(result.products, [])
        self.assertEqual(result.sources, [])

    def test_configured_provider_fetches_and_normalizes_products(self):
        requests = []

        def opener(request, timeout):
            requests.append((request, timeout))
            return FakeHTTPResponse(
                {
                    "items": [
                        {
                            "productName": "Fairlife 2% Milk",
                            "brandName": "Fairlife",
                            "categoryName": "Dairy",
                            "size": "52 fl oz",
                            "currentPrice": "$4.98",
                            "productUrl": "https://store.example/products/123",
                            "itemId": "123",
                            "upc": "001234",
                            "inStock": True,
                        }
                    ]
                }
            )

        env = {
            "STORE_API_SEARCH_ENABLED": "true",
            "STORE_API_SEARCH_PROVIDERS": "teststore",
            "STORE_API_TESTSTORE_PROVIDER": "test-provider",
            "STORE_API_TESTSTORE_STORE": "Aldi",
            "STORE_API_TESTSTORE_SEARCH_URL": "https://api.example/search?q={query}&zip={zip}&limit={limit}",
            "STORE_API_TESTSTORE_TOKEN": "secret-token",
            "STORE_API_TESTSTORE_TIMEOUT": "1.5",
        }

        result = search_configured_store_apis(
            "2% milk",
            stores=["Aldi"],
            zip_code="30301",
            limit=4,
            environ=env,
            opener=opener,
        )

        self.assertEqual(len(result.products), 1)
        product = result.products[0]
        self.assertEqual(product.provider, "test-provider")
        self.assertEqual(product.store, "Aldi")
        self.assertEqual(product.name, "Fairlife 2% Milk")
        self.assertEqual(product.brand, "Fairlife")
        self.assertEqual(product.price, 4.98)
        self.assertEqual(product.store_product_id, "123")
        self.assertEqual(product.zip, "30301")
        self.assertEqual(result.sources[0]["status"], "ok")
        self.assertIn("q=2%25+milk", requests[0][0].full_url)
        self.assertEqual(requests[0][1], 1.5)
        self.assertEqual(requests[0][0].headers["Authorization"], "Bearer secret-token")

    def test_amazon_creators_uses_native_adapter_without_generic_provider_flag(self):
        requests = []

        def opener(request, timeout):
            requests.append(request)
            if "auth/o2/token" in request.full_url:
                return FakeHTTPResponse({"access_token": "amazon-token", "expires_in": 3600})
            return FakeHTTPResponse(
                {
                    "searchResult": {
                        "items": [
                            {
                                "asin": "B000000001",
                                "detailPageURL": "https://www.amazon.com/dp/B000000001?tag=budgetpilotllc-20",
                                "itemInfo": {"title": {"displayValue": "Amazon Whole Milk"}},
                                "offersV2": {
                                    "listings": [
                                        {
                                            "isBuyBoxWinner": True,
                                            "price": {"money": {"amount": 5.49, "currency": "USD"}},
                                            "availability": {"type": "IN_STOCK"},
                                        }
                                    ]
                                },
                            }
                        ]
                    }
                }
            )

        result = search_configured_store_apis(
            "milk",
            stores=["Amazon"],
            environ={
                "AMAZON_PROVIDER": "creators_api",
                "AMAZON_ASSOCIATE_TAG": "budgetpilotllc-20",
                "AMAZON_CREATORS_CREDENTIAL_ID": "credential-id",
                "AMAZON_CREATORS_SECRET": "credential-secret",
                "AMAZON_CREATORS_API_VERSION": "3.1",
            },
            opener=opener,
        )

        self.assertEqual(len(result.products), 1)
        self.assertEqual(result.products[0].provider, "amazon_creators")
        self.assertEqual(result.products[0].price, 5.49)
        self.assertEqual(result.sources[0]["status"], "ok")
        self.assertEqual(len(requests), 2)

    def test_kroger_uses_oauth_and_location_without_generic_provider_flag(self):
        requests = []

        def opener(request, timeout):
            requests.append(request)
            if request.full_url.endswith("/connect/oauth2/token"):
                return FakeHTTPResponse({"access_token": "kroger-token", "expires_in": 1800})
            if "/locations?" in request.full_url:
                return FakeHTTPResponse({"data": [{"locationId": "01400943", "name": "Kroger"}]})
            return FakeHTTPResponse(
                {
                    "data": [
                        {
                            "productId": "0001111041700",
                            "upc": "0001111041700",
                            "brand": "Kroger",
                            "description": "Kroger Whole Milk",
                            "items": [{"size": "1 gal", "price": {"regular": 4.29}}],
                        }
                    ]
                }
            )

        result = search_configured_store_apis(
            "milk",
            stores=["Kroger"],
            zip_code="45202",
            environ={
                "KROGER_SEARCH_ENABLED": "true",
                "KROGER_CLIENT_ID": "provider-test-id",
                "KROGER_CLIENT_SECRET": "provider-test-secret",
            },
            opener=opener,
        )

        self.assertEqual(len(result.products), 1)
        self.assertEqual(result.products[0].provider, "kroger")
        self.assertEqual(result.products[0].price, 4.29)
        self.assertEqual(result.sources[0]["provider"], "kroger")
        self.assertEqual(result.sources[0]["status"], "ok")
        self.assertEqual(len(requests), 3)

    def test_kroger_waits_for_zip_before_calling_provider(self):
        result = search_configured_store_apis(
            "milk",
            stores=["Kroger"],
            environ={
                "KROGER_SEARCH_ENABLED": "true",
                "KROGER_CLIENT_ID": "client-id",
                "KROGER_CLIENT_SECRET": "client-secret",
            },
        )

        self.assertEqual(result.products, [])
        self.assertEqual(result.sources[0]["status"], "skipped")
        self.assertIn("ZIP", result.sources[0]["message"])

    def test_unselected_store_provider_is_skipped(self):
        env = {
            "STORE_API_SEARCH_ENABLED": "true",
            "STORE_API_SEARCH_PROVIDERS": "walmart",
            "STORE_API_WALMART_STORE": "Walmart",
            "STORE_API_WALMART_SEARCH_URL": "https://api.example/search?q={query}",
        }

        result = search_configured_store_apis("eggs", stores=["Aldi"], environ=env)

        self.assertEqual(result.products, [])
        self.assertEqual(result.sources[0]["status"], "skipped")

    def test_invalid_provider_url_reports_error(self):
        env = {
            "STORE_API_SEARCH_ENABLED": "true",
            "STORE_API_SEARCH_PROVIDERS": "bad",
            "STORE_API_BAD_STORE": "Aldi",
            "STORE_API_BAD_SEARCH_URL": "file:///tmp/products.json",
        }

        result = search_configured_store_apis("eggs", stores=["Aldi"], environ=env)

        self.assertEqual(result.products, [])
        self.assertEqual(result.sources[0]["status"], "error")

    def test_configured_providers_support_field_mapping_overrides(self):
        env = {
            "STORE_API_SEARCH_PROVIDERS": "custom",
            "STORE_API_CUSTOM_SEARCH_URL": "https://api.example/search?q={query}",
            "STORE_API_CUSTOM_FIELD_NAME": "node.title",
        }

        provider = configured_providers(env)[0]

        self.assertEqual(provider.field_paths["name"], ["node.title"])

    def test_store_api_score_prefers_query_overlap(self):
        product = StoreAPIProduct(
            provider="test",
            store="Aldi",
            name="Fairlife 2% Milk",
            brand="Fairlife",
            category="Dairy",
        )

        self.assertGreater(score_store_api_product("fairlife milk", product), 0.5)


if __name__ == "__main__":
    unittest.main()
