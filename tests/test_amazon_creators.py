import json
import unittest
from urllib.error import HTTPError

from app.amazon_creators import (
    AmazonCreatorsConfig,
    CachedAccessToken,
    SearchRateLimiter,
    search_amazon_creators,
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


class QueuedOpener:
    def __init__(self, payloads):
        self.payloads = list(payloads)
        self.requests = []

    def __call__(self, request, timeout):
        self.requests.append((request, timeout))
        return FakeHTTPResponse(self.payloads.pop(0))


class AmazonCreatorsTests(unittest.TestCase):
    def test_search_exchanges_credentials_and_normalizes_buy_box_offer(self):
        opener = QueuedOpener(
            [
                {"access_token": "access-token", "expires_in": 3600},
                {
                    "searchResult": {
                        "items": [
                            {
                                "asin": "B000000001",
                                "detailPageURL": "https://www.amazon.com/dp/B000000001?tag=budgetpilotllc-20",
                                "images": {"primary": {"medium": {"url": "https://images.example/milk.jpg"}}},
                                "itemInfo": {
                                    "title": {"displayValue": "Organic Whole Milk, 64 Fl Oz"},
                                    "byLineInfo": {"brand": {"displayValue": "Happy Dairy"}},
                                    "classifications": {"productGroup": {"displayValue": "Grocery"}},
                                },
                                "offersV2": {
                                    "listings": [
                                        {
                                            "isBuyBoxWinner": False,
                                            "price": {"money": {"amount": 9.99, "currency": "USD"}},
                                            "availability": {"type": "OUT_OF_STOCK"},
                                        },
                                        {
                                            "isBuyBoxWinner": True,
                                            "price": {"money": {"amount": 6.49, "currency": "USD"}},
                                            "availability": {"type": "IN_STOCK"},
                                        },
                                    ]
                                },
                            }
                        ]
                    }
                },
            ]
        )
        config = AmazonCreatorsConfig.from_env(
            {
                "AMAZON_PROVIDER": "creators_api",
                "AMAZON_MARKETPLACE": "US",
                "AMAZON_ASSOCIATE_TAG": "budgetpilotllc-20",
                "AMAZON_CREATORS_CREDENTIAL_ID": "credential-id",
                "AMAZON_CREATORS_SECRET": "credential-secret",
                "AMAZON_CREATORS_API_VERSION": "3.1",
            }
        )

        products = search_amazon_creators(
            "whole milk",
            zip_code="30301",
            limit=20,
            config=config,
            opener=opener,
            token_cache={},
            rate_limiter=SearchRateLimiter(min_interval=0),
        )

        self.assertEqual(len(products), 1)
        product = products[0]
        self.assertEqual(product.name, "Organic Whole Milk, 64 Fl Oz")
        self.assertEqual(product.brand, "Happy Dairy")
        self.assertEqual(product.category, "Grocery")
        self.assertEqual(product.price, 6.49)
        self.assertEqual(product.store_product_id, "B000000001")
        self.assertTrue(product.in_stock)
        self.assertEqual(product.zip, "30301")

        token_request, token_timeout = opener.requests[0]
        self.assertEqual(token_request.full_url, "https://api.amazon.com/auth/o2/token")
        self.assertEqual(token_timeout, 5.0)
        token_body = json.loads(token_request.data.decode("utf-8"))
        self.assertEqual(token_body["client_id"], "credential-id")
        self.assertEqual(token_body["scope"], "creatorsapi::default")

        search_request, _ = opener.requests[1]
        self.assertEqual(search_request.full_url, "https://creatorsapi.amazon/catalog/v1/searchItems")
        self.assertEqual(search_request.headers["Authorization"], "Bearer access-token")
        self.assertEqual(search_request.headers["X-marketplace"], "www.amazon.com")
        search_body = json.loads(search_request.data.decode("utf-8"))
        self.assertEqual(search_body["keywords"], "whole milk")
        self.assertEqual(search_body["partnerTag"], "budgetpilotllc-20")
        self.assertEqual(search_body["itemCount"], 10)

    def test_search_reuses_unexpired_token(self):
        opener = QueuedOpener(
            [
                {"access_token": "cached-token", "expires_in": 3600},
                {"searchResult": {"items": []}},
                {"searchResult": {"items": []}},
            ]
        )
        config = AmazonCreatorsConfig.from_env(
            {
                "AMAZON_PROVIDER": "creators_api",
                "AMAZON_ASSOCIATE_TAG": "budgetpilotllc-20",
                "AMAZON_CREATORS_CREDENTIAL_ID": "credential-id",
                "AMAZON_CREATORS_SECRET": "credential-secret",
                "AMAZON_CREATORS_API_VERSION": "3.1",
            }
        )
        cache: dict[tuple[str, str], CachedAccessToken] = {}

        rate_limiter = SearchRateLimiter(min_interval=0)
        search_amazon_creators("milk", config=config, opener=opener, token_cache=cache, rate_limiter=rate_limiter)
        search_amazon_creators("eggs", config=config, opener=opener, token_cache=cache, rate_limiter=rate_limiter)

        self.assertEqual(len(opener.requests), 3)
        self.assertEqual(opener.requests[0][0].full_url, "https://api.amazon.com/auth/o2/token")
        self.assertEqual(opener.requests[1][0].headers["Authorization"], "Bearer cached-token")
        self.assertEqual(opener.requests[2][0].headers["Authorization"], "Bearer cached-token")

    def test_http_error_exposes_only_safe_amazon_reason_code(self):
        def opener(request, timeout):
            if "auth/o2/token" in request.full_url:
                return FakeHTTPResponse({"access_token": "access-token", "expires_in": 3600})
            error = HTTPError(request.full_url, 403, "Forbidden", hdrs=None, fp=None)
            error.read = lambda: b'{"reason":"AssociateNotEligible","message":"credential-secret must never appear"}'
            raise error

        config = AmazonCreatorsConfig.from_env(
            {
                "AMAZON_PROVIDER": "creators_api",
                "AMAZON_ASSOCIATE_TAG": "budgetpilotllc-20",
                "AMAZON_CREATORS_CREDENTIAL_ID": "credential-id",
                "AMAZON_CREATORS_SECRET": "credential-secret",
                "AMAZON_CREATORS_API_VERSION": "3.1",
            }
        )

        with self.assertRaisesRegex(Exception, "AssociateNotEligible") as raised:
            search_amazon_creators(
                "milk",
                config=config,
                opener=opener,
                token_cache={},
                rate_limiter=SearchRateLimiter(min_interval=0),
            )

        self.assertNotIn("credential-secret", str(raised.exception))

    def test_http_error_recognizes_amazon_error_type(self):
        def opener(request, timeout):
            if "auth/o2/token" in request.full_url:
                return FakeHTTPResponse({"access_token": "access-token", "expires_in": 3600})
            error = HTTPError(request.full_url, 403, "Forbidden", hdrs=None, fp=None)
            error.read = lambda: b'{"__type":"com.amazon.creators.AccessDeniedException"}'
            raise error

        config = AmazonCreatorsConfig.from_env(
            {
                "AMAZON_PROVIDER": "creators_api",
                "AMAZON_ASSOCIATE_TAG": "budgetpilotllc-20",
                "AMAZON_CREATORS_CREDENTIAL_ID": "credential-id",
                "AMAZON_CREATORS_SECRET": "credential-secret",
            }
        )

        with self.assertRaisesRegex(Exception, "AccessDeniedException"):
            search_amazon_creators(
                "milk",
                config=config,
                opener=opener,
                token_cache={},
                rate_limiter=SearchRateLimiter(min_interval=0),
            )

    def test_rate_limiter_waits_until_next_search_slot(self):
        now = [10.0]
        waits = []
        limiter = SearchRateLimiter(
            min_interval=1.05,
            clock=lambda: now[0],
            sleeper=lambda seconds: waits.append(seconds),
        )

        limiter.wait_for_slot()
        now[0] = 10.4
        limiter.wait_for_slot()

        self.assertEqual(len(waits), 1)
        self.assertAlmostEqual(waits[0], 0.65)
