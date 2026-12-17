from io import BytesIO
import json
from urllib.error import HTTPError
import unittest

from app.security import (
    SecurityConfig,
    SlidingWindowRateLimiter,
    SupabaseTokenVerifier,
    cloudflare_visitor_scheme,
    is_loopback_ip,
    normalize_host,
    normalize_origin,
    secrets_match,
    strong_secret,
    valid_ip,
)


class FakeResponse:
    def __init__(self, payload: dict):
        self.body = json.dumps(payload).encode("utf-8")

    def __enter__(self):
        return self

    def __exit__(self, exc_type, exc_value, traceback):
        return False

    def read(self, _limit: int) -> bytes:
        return self.body


class MutableClock:
    def __init__(self):
        self.value = 100.0

    def __call__(self) -> float:
        return self.value


class SecurityTests(unittest.TestCase):
    def test_production_configuration_requires_auth_and_strong_server_token(self):
        config = SecurityConfig.from_env(
            {
                "PANTRYCENTS_ENV": "production",
                "PANTRYCENTS_ALLOWED_HOSTS": "app.pantrycents.example",
                "PANTRYCENTS_ALLOWED_ORIGINS": "https://app.pantrycents.example",
                "PANTRYCENTS_TRUST_CLOUDFLARE": "true",
                "SUPABASE_URL": "https://project.supabase.co",
                "SUPABASE_ANON_KEY": "public-key",
            }
        )

        self.assertTrue(config.requires_user_auth)
        with self.assertRaises(ValueError):
            config.validate_for_startup("short")
        config.validate_for_startup("a" * 32)

    def test_production_requires_private_cloudflare_origin(self):
        config = SecurityConfig.from_env(
            {
                "PANTRYCENTS_ENV": "production",
                "PANTRYCENTS_ALLOWED_HOSTS": "app.example.com",
                "SUPABASE_URL": "https://project.supabase.co",
                "SUPABASE_ANON_KEY": "public-key",
            }
        )

        with self.assertRaises(ValueError):
            config.validate_for_startup("a" * 32)

    def test_production_rejects_insecure_cors_origin(self):
        config = SecurityConfig.from_env(
            {
                "PANTRYCENTS_ENV": "production",
                "PANTRYCENTS_ALLOWED_HOSTS": "app.example.com",
                "PANTRYCENTS_ALLOWED_ORIGINS": "http://app.example.com",
                "PANTRYCENTS_TRUST_CLOUDFLARE": "true",
                "SUPABASE_URL": "https://project.supabase.co",
                "SUPABASE_ANON_KEY": "public-key",
            }
        )

        with self.assertRaises(ValueError):
            config.validate_for_startup("a" * 32)

    def test_security_config_bounds_untrusted_numeric_values(self):
        config = SecurityConfig.from_env(
            {
                "PANTRYCENTS_MAX_BODY_BYTES": "99999999",
                "PANTRYCENTS_SEARCH_PER_MINUTE": "0",
                "PANTRYCENTS_AUTH_TIMEOUT": "100",
            }
        )

        self.assertEqual(config.max_body_bytes, 1_048_576)
        self.assertEqual(config.search_requests_per_minute, 1)
        self.assertEqual(config.auth_timeout_seconds, 15.0)

    def test_sliding_window_rate_limiter_recovers_after_window(self):
        clock = MutableClock()
        limiter = SlidingWindowRateLimiter(window_seconds=60, clock=clock)

        self.assertEqual(limiter.allow("search:user", 2), (True, 0))
        self.assertEqual(limiter.allow("search:user", 2), (True, 0))
        allowed, retry_after = limiter.allow("search:user", 2)
        self.assertFalse(allowed)
        self.assertGreaterEqual(retry_after, 1)

        clock.value += 61
        self.assertEqual(limiter.allow("search:user", 2), (True, 0))

    def test_supabase_verifier_uses_user_endpoint_and_hash_cache(self):
        calls = []

        def opener(request, timeout):
            calls.append((request, timeout))
            return FakeResponse({"id": "user-123"})

        verifier = SupabaseTokenVerifier(
            "https://project.supabase.co",
            "public-key",
            opener=opener,
        )

        self.assertEqual(verifier.verify("signed-user-token"), "user-123")
        self.assertEqual(verifier.verify("signed-user-token"), "user-123")
        self.assertEqual(len(calls), 1)
        request, timeout = calls[0]
        self.assertEqual(request.full_url, "https://project.supabase.co/auth/v1/user")
        self.assertEqual(request.get_header("Authorization"), "Bearer signed-user-token")
        self.assertEqual(request.get_header("Apikey"), "public-key")
        self.assertEqual(timeout, 4.0)
        self.assertNotIn("signed-user-token", verifier._cache)

    def test_supabase_verifier_rejects_auth_http_error(self):
        def opener(request, timeout):
            raise HTTPError(request.full_url, 401, "Unauthorized", {}, BytesIO(b"{}"))

        verifier = SupabaseTokenVerifier(
            "https://project.supabase.co",
            "public-key",
            opener=opener,
        )

        self.assertIsNone(verifier.verify("invalid-token"))

    def test_origin_ip_and_secret_helpers_are_strict(self):
        self.assertEqual(normalize_host("APP.Example.com:8443"), "app.example.com:8443")
        self.assertEqual(normalize_host("example.com/path"), "")
        self.assertEqual(normalize_origin("https://APP.Example.com/"), "https://app.example.com")
        self.assertEqual(normalize_origin("https://example.com/path"), "")
        self.assertEqual(valid_ip("203.0.113.4"), "203.0.113.4")
        self.assertEqual(valid_ip("not-an-ip"), "")
        self.assertTrue(secrets_match("same-secret", "same-secret"))
        self.assertFalse(secrets_match("same-secret", "different"))
        self.assertFalse(strong_secret("choose-a-long-random-token"))
        self.assertTrue(strong_secret("A9" * 20))
        self.assertTrue(is_loopback_ip("127.0.0.1"))
        self.assertFalse(is_loopback_ip("203.0.113.4"))
        self.assertEqual(cloudflare_visitor_scheme('{"scheme":"https"}'), "https")
        self.assertEqual(cloudflare_visitor_scheme('{"scheme":"ftp"}'), "")
        self.assertEqual(cloudflare_visitor_scheme("not-json"), "")


if __name__ == "__main__":
    unittest.main()
