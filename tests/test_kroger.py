import json
from urllib.parse import parse_qs, urlparse
import unittest

from app.kroger import KrogerAPIError, KrogerConfig, search_kroger_products


class FakeHTTPResponse:
    def __init__(self, payload):
        self.payload = payload

    def __enter__(self):
        return self

    def __exit__(self, exc_type, exc, traceback):
        return False

    def read(self):
        return json.dumps(self.payload).encode("utf-8")


class KrogerTests(unittest.TestCase):
    def setUp(self):
        self.config = KrogerConfig(
            enabled=True,
            client_id="client-id",
            client_secret="client-secret",
            timeout=2.5,
        )

    def test_search_authenticates_resolves_location_and_normalizes_price(self):
        requests = []

        def opener(request, timeout):
            requests.append((request, timeout))
            if request.full_url.endswith("/connect/oauth2/token"):
                return FakeHTTPResponse({"access_token": "kroger-token", "expires_in": 1800})
            if "/locations?" in request.full_url:
                return FakeHTTPResponse(
                    {
                        "data": [
                            {
                                "locationId": "01400943",
                                "name": "Kroger Downtown",
                                "chain": "KROGER",
                            }
                        ]
                    }
                )
            return FakeHTTPResponse(
                {
                    "data": [
                        {
                            "productId": "0001111041700",
                            "upc": "0001111041700",
                            "brand": "Kroger",
                            "description": "Kroger Whole Milk",
                            "categories": ["Dairy"],
                            "images": [
                                {
                                    "perspective": "front",
                                    "sizes": [
                                        {"size": "small", "url": "https://images.example/small.jpg"},
                                        {"size": "medium", "url": "https://images.example/medium.jpg"},
                                    ],
                                }
                            ],
                            "items": [
                                {
                                    "size": "1 gal",
                                    "price": {"regular": 4.29, "promo": 3.79},
                                    "fulfillment": {"inStore": True, "curbside": True},
                                }
                            ],
                        }
                    ]
                }
            )

        products, location = search_kroger_products(
            "whole milk",
            zip_code="45202",
            limit=4,
            config=self.config,
            opener=opener,
            token_cache={},
            location_cache={},
            clock=lambda: 1_000.0,
        )

        self.assertEqual(location.location_id, "01400943")
        self.assertEqual(len(products), 1)
        product = products[0]
        self.assertEqual(product.provider, "kroger")
        self.assertEqual(product.store, "Kroger")
        self.assertEqual(product.name, "Kroger Whole Milk")
        self.assertEqual(product.price, 3.79)
        self.assertEqual(product.package_desc, "1 gal")
        self.assertEqual(product.image_url, "https://images.example/medium.jpg")
        self.assertTrue(product.in_stock)
        self.assertEqual(product.zip, "45202")

        self.assertEqual(len(requests), 3)
        token_request = requests[0][0]
        self.assertEqual(token_request.get_method(), "POST")
        self.assertTrue(token_request.get_header("Authorization").startswith("Basic "))
        self.assertEqual(parse_qs(token_request.data.decode("utf-8"))["scope"], ["product.compact"])
        self.assertEqual(requests[0][1], 2.5)

        location_query = parse_qs(urlparse(requests[1][0].full_url).query)
        self.assertEqual(location_query["filter.zipCode.near"], ["45202"])
        product_query = parse_qs(urlparse(requests[2][0].full_url).query)
        self.assertEqual(product_query["filter.term"], ["whole milk"])
        self.assertEqual(product_query["filter.locationId"], ["01400943"])

    def test_token_and_location_are_reused_between_searches(self):
        requests = []

        def opener(request, timeout):
            requests.append(request.full_url)
            if request.full_url.endswith("/connect/oauth2/token"):
                return FakeHTTPResponse({"access_token": "token", "expires_in": 1800})
            if "/locations?" in request.full_url:
                return FakeHTTPResponse({"data": [{"locationId": "location", "name": "Kroger"}]})
            return FakeHTTPResponse({"data": []})

        token_cache = {}
        location_cache = {}
        for query in ("milk", "eggs"):
            search_kroger_products(
                query,
                zip_code="45202",
                config=self.config,
                opener=opener,
                token_cache=token_cache,
                location_cache=location_cache,
                clock=lambda: 1_000.0,
            )

        self.assertEqual(len([url for url in requests if url.endswith("/connect/oauth2/token")]), 1)
        self.assertEqual(len([url for url in requests if "/locations?" in url]), 1)
        self.assertEqual(len([url for url in requests if "/products?" in url]), 2)

    def test_search_requires_a_valid_zip_before_network_calls(self):
        calls = []

        with self.assertRaisesRegex(KrogerAPIError, "5-digit ZIP"):
            search_kroger_products(
                "milk",
                zip_code="",
                config=self.config,
                opener=lambda request, timeout: calls.append(request),
                token_cache={},
                location_cache={},
            )

        self.assertEqual(calls, [])


if __name__ == "__main__":
    unittest.main()
