from __future__ import annotations

from dataclasses import replace
from http.client import HTTPConnection
import json
import threading
import unittest

from app.security import SecurityConfig, SlidingWindowRateLimiter
from app.server import GroceryHandler, GroceryServer


class AcceptingVerifier:
    def verify(self, token: str) -> str | None:
        return "verified-user" if token == "valid-user-token" else None


def production_security(**overrides) -> SecurityConfig:
    values = {
        "environment": "production",
        "allowed_hosts": ("127.0.0.1",),
        "allowed_origins": ("https://app.example.com",),
        "max_body_bytes": 1_024,
        "max_request_target_bytes": 1_024,
        "analyze_requests_per_minute": 10,
        "search_requests_per_minute": 10,
        "webhook_requests_per_minute": 10,
        "trust_cloudflare": True,
        "supabase_url": "https://project.supabase.co",
        "supabase_anon_key": "public-key",
        "auth_timeout_seconds": 2.0,
    }
    values.update(overrides)
    return SecurityConfig(**values)


class ServerSecurityTests(unittest.TestCase):
    def setUp(self):
        self.server = GroceryServer(
            ("127.0.0.1", 0),
            GroceryHandler,
            token="t" * 32,
            security=production_security(),
            auth_verifier=AcceptingVerifier(),
            rate_limiter=SlidingWindowRateLimiter(),
        )
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.connection = HTTPConnection("127.0.0.1", self.server.server_port, timeout=3)

    def tearDown(self):
        self.connection.close()
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=3)

    def request(self, method: str, path: str, body=None, headers=None):
        request_headers = {
            "Host": "127.0.0.1",
            "CF-Connecting-IP": "203.0.113.4",
            "CF-Visitor": '{"scheme":"https"}',
            **(headers or {}),
        }
        self.connection.request(method, path, body=body, headers=request_headers)
        response = self.connection.getresponse()
        payload = response.read()
        return response, payload

    def test_static_response_has_security_headers_without_wildcard_cors(self):
        response, _ = self.request("GET", "/")

        self.assertEqual(response.status, 200)
        self.assertEqual(response.getheader("X-Content-Type-Options"), "nosniff")
        self.assertEqual(response.getheader("X-Frame-Options"), "DENY")
        self.assertIn("frame-ancestors 'none'", response.getheader("Content-Security-Policy"))
        self.assertIsNone(response.getheader("Access-Control-Allow-Origin"))
        self.assertIsNotNone(response.getheader("Strict-Transport-Security"))

    def test_cloudflare_public_request_must_have_https_visitor_scheme(self):
        insecure, _ = self.request("GET", "/", headers={"CF-Visitor": '{"scheme":"http"}'})
        malformed, _ = self.request("GET", "/", headers={"CF-Visitor": "not-json"})

        self.assertEqual(insecure.status, 426)
        self.assertEqual(malformed.status, 426)

    def test_unexpected_host_is_rejected(self):
        response, _ = self.request("GET", "/", headers={"Host": "attacker.example"})

        self.assertEqual(response.status, 400)

    def test_public_bootstrap_excludes_list_and_filesystem_paths(self):
        response, body = self.request("GET", "/api/bootstrap")
        payload = json.loads(body)

        self.assertEqual(response.status, 200)
        self.assertNotIn("note", payload)
        self.assertNotIn("path", json.dumps(payload).lower())
        self.assertIn("stores", payload["settings"])

    def test_legacy_list_and_status_routes_require_server_token(self):
        unauthorized, _ = self.request("GET", "/api/latest-list")
        authorized, body = self.request(
            "GET",
            "/api/integrations/status",
            headers={"X-Grocery-Token": "t" * 32},
        )

        self.assertEqual(unauthorized.status, 401)
        self.assertEqual(authorized.status, 200)
        self.assertIn("project", json.loads(body))

    def test_legacy_list_route_stays_closed_without_a_development_token(self):
        development_server = GroceryServer(
            ("127.0.0.1", 0),
            GroceryHandler,
            token="",
            security=replace(self.server.security, environment="development"),
            auth_verifier=AcceptingVerifier(),
            rate_limiter=SlidingWindowRateLimiter(),
        )
        thread = threading.Thread(target=development_server.serve_forever, daemon=True)
        thread.start()
        connection = HTTPConnection("127.0.0.1", development_server.server_port, timeout=3)
        try:
            connection.request("GET", "/api/latest-list")
            response = connection.getresponse()
            response.read()
            self.assertEqual(response.status, 401)
        finally:
            connection.close()
            development_server.shutdown()
            development_server.server_close()
            thread.join(timeout=3)

    def test_analyze_requires_valid_supabase_bearer_token(self):
        body = json.dumps({"text": "milk", "stores": ["Aldi"], "zip": "30301"})
        headers = {"Content-Type": "application/json"}
        unauthorized, _ = self.request("POST", "/api/analyze", body=body, headers=headers)
        headers["Authorization"] = "Bearer valid-user-token"
        authorized, payload = self.request("POST", "/api/analyze", body=body, headers=headers)

        self.assertEqual(unauthorized.status, 401)
        self.assertEqual(authorized.status, 200)
        self.assertIn("items", json.loads(payload))

    def test_invalid_origin_body_and_zip_are_rejected(self):
        forbidden, _ = self.request("OPTIONS", "/api/analyze", headers={"Origin": "https://evil.example"})
        insecure_same_host, _ = self.request(
            "OPTIONS",
            "/api/analyze",
            headers={"Origin": "http://127.0.0.1"},
        )
        invalid_json, _ = self.request(
            "POST",
            "/api/analyze",
            body="{",
            headers={
                "Content-Type": "application/json",
                "Authorization": "Bearer valid-user-token",
            },
        )
        invalid_zip, _ = self.request(
            "POST",
            "/api/analyze",
            body=json.dumps({"text": "milk", "stores": ["Aldi"], "zip": "javascript:"}),
            headers={
                "Content-Type": "application/json",
                "Authorization": "Bearer valid-user-token",
            },
        )

        self.assertEqual(forbidden.status, 403)
        self.assertEqual(insecure_same_host.status, 403)
        self.assertEqual(invalid_json.status, 400)
        self.assertEqual(invalid_zip.status, 400)

    def test_oversized_body_and_rate_limit_are_enforced(self):
        oversized, _ = self.request(
            "POST",
            "/api/analyze",
            body="x" * 1_025,
            headers={
                "Content-Type": "text/plain",
                "Authorization": "Bearer valid-user-token",
            },
        )
        self.assertEqual(oversized.status, 413)

        self.connection.close()
        self.connection = HTTPConnection("127.0.0.1", self.server.server_port, timeout=3)
        self.server.security = production_security(analyze_requests_per_minute=1)
        self.server.rate_limiter = SlidingWindowRateLimiter()
        body = json.dumps({"text": "milk", "stores": ["Aldi"], "zip": "30301"})
        headers = {
            "Content-Type": "application/json",
            "Authorization": "Bearer valid-user-token",
        }
        first, _ = self.request("POST", "/api/analyze", body=body, headers=headers)
        second, _ = self.request("POST", "/api/analyze", body=body, headers=headers)

        self.assertEqual(first.status, 200)
        self.assertEqual(second.status, 429)
        self.assertIsNotNone(second.getheader("Retry-After"))


if __name__ == "__main__":
    unittest.main()
