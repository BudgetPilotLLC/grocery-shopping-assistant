from __future__ import annotations

import argparse
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import mimetypes
import os
from pathlib import Path
import re
import socket
from urllib.parse import parse_qs, urlparse

from .affiliate_links import decorate_analysis_links
from .integration_readiness import PANTRYCENTS_SUPABASE_URL, integration_status
from .product_search import search_products
from .pricing import DEFAULT_STORES, analyze_note, load_catalog
from .security import (
    AuthVerificationUnavailable,
    SecurityConfig,
    SlidingWindowRateLimiter,
    SupabaseTokenVerifier,
    cloudflare_visitor_scheme,
    is_loopback_ip,
    normalize_host,
    normalize_origin,
    secrets_match,
    valid_ip,
)
from .store_api_providers import search_configured_store_apis


ROOT = Path(__file__).resolve().parents[1]
WEB_ROOT = ROOT / "web"
DATA_ROOT = ROOT / "data"
CATALOG_PATH = DATA_ROOT / "catalog.csv"
DEFAULT_LIST_PATH = DATA_ROOT / "grocery-list.txt"
LEGACY_NOTE_PATH = DATA_ROOT / "apple_note.txt"
LOCAL_IOS_AUTH_CONFIG = ROOT / "ios" / "Config" / "LocalAuth.xcconfig"
MAX_ANALYSIS_TEXT_LENGTH = 50_000
MAX_PRODUCT_QUERY_LENGTH = 200
MAX_STORE_COUNT = 20
MAX_STORE_NAME_LENGTH = 80


class RequestFailure(Exception):
    def __init__(self, status: HTTPStatus, message: str, headers: dict[str, str] | None = None):
        super().__init__(message)
        self.status = status
        self.message = message
        self.headers = headers or {}


class GroceryHandler(BaseHTTPRequestHandler):
    server_version = "PantryCents"
    sys_version = ""

    def version_string(self) -> str:
        return "PantryCents"

    def do_OPTIONS(self) -> None:
        try:
            self.validate_request_boundary()
            self.send_response(HTTPStatus.NO_CONTENT)
            self.add_default_headers()
            self.send_header("Content-Length", "0")
            self.end_headers()
        except RequestFailure as error:
            self.write_request_failure(error)

    def do_GET(self) -> None:
        try:
            self.validate_request_boundary()
            parsed = urlparse(self.path)
            if parsed.path == "/api/bootstrap":
                self.write_json(bootstrap_payload())
                return
            if parsed.path == "/api/state":
                self.require_trusted_access()
                self.write_json(self.state_payload())
                return
            if parsed.path in {"/api/latest-note", "/api/latest-list"}:
                self.require_trusted_access()
                self.write_json({"text": read_list(), "source": source_payload()})
                return
            if parsed.path == "/api/products/search":
                principal = self.require_api_access()
                self.enforce_rate_limit("search", principal, self.server.security.search_requests_per_minute)
                self.write_json(self.product_search_payload(parsed.query))
                return
            if parsed.path == "/api/integrations/status":
                self.require_trusted_access()
                self.write_json(integration_status())
                return
            if parsed.path == "/api/web-config":
                self.write_json(web_auth_config())
                return
            if parsed.path.startswith("/api/"):
                raise RequestFailure(HTTPStatus.NOT_FOUND, "Not found")
            self.serve_static(parsed.path)
        except RequestFailure as error:
            self.write_request_failure(error)
        except (BrokenPipeError, ConnectionResetError):
            return
        except Exception:
            self.log_server_error()
            self.write_json({"error": "Internal server error"}, HTTPStatus.INTERNAL_SERVER_ERROR)

    def do_POST(self) -> None:
        try:
            self.validate_request_boundary()
            parsed = urlparse(self.path)
            if parsed.path == "/api/analyze":
                principal = self.require_api_access()
                self.enforce_rate_limit("analyze", principal, self.server.security.analyze_requests_per_minute)
                payload = self.read_payload()
                text, stores, zip_code = validated_analysis_input(payload)
                self.write_json(self.analysis_payload(text, stores, zip_code))
                return

            if parsed.path == "/api/apple-note":
                principal = self.require_trusted_access()
                self.enforce_rate_limit(
                    "webhook", principal, self.server.security.webhook_requests_per_minute
                )
                payload = self.read_payload(allow_raw_text=True)
                text, stores, zip_code = validated_analysis_input(payload)
                write_list(text)
                self.write_json({"saved": True, **self.analysis_payload(text, stores, zip_code)})
                return

            raise RequestFailure(HTTPStatus.NOT_FOUND, "Not found")
        except RequestFailure as error:
            self.write_request_failure(error)
        except (BrokenPipeError, ConnectionResetError):
            return
        except Exception:
            self.log_server_error()
            self.write_json({"error": "Internal server error"}, HTTPStatus.INTERNAL_SERVER_ERROR)

    def state_payload(self) -> dict:
        note = read_list()
        return {
            "note": note,
            "analysis": self.analysis_payload(note, DEFAULT_STORES, ""),
            "catalog": catalog_payload(),
            "settings": {
                "stores": DEFAULT_STORES,
                "endpoint": "/api/apple-note",
                "token_required": bool(self.server.token),
                "source": source_payload(),
            },
        }

    def analysis_payload(self, text: str, stores: list[str], zip_code: str) -> dict:
        catalog = load_catalog(CATALOG_PATH)
        analysis = analyze_note(text, catalog, stores=stores, zip_code=zip_code)
        return decorate_analysis_links(analysis)

    def product_search_payload(self, query_string: str) -> dict:
        params = parse_qs(query_string)
        query = validated_product_query(params.get("q", [""])[-1])
        zip_code = validated_zip(params.get("zip", [""])[-1])
        stores = validated_stores(parse_store_params(params) or DEFAULT_STORES)
        limit = min(max(parse_int(params.get("limit", ["12"])[-1], 12), 1), 20)
        live_result = search_configured_store_apis(
            query,
            stores=stores,
            zip_code=zip_code,
            limit=limit,
        )
        payload = search_products(
            query,
            load_catalog(CATALOG_PATH),
            stores=stores,
            zip_code=zip_code,
            limit=limit,
            live_products=live_result.products,
        )
        payload["live_sources"] = live_result.sources
        return payload

    def read_payload(self, allow_raw_text: bool = False) -> dict:
        raw_length = self.headers.get("Content-Length")
        if raw_length is None:
            raise RequestFailure(HTTPStatus.LENGTH_REQUIRED, "Content-Length is required")
        try:
            length = int(raw_length)
        except ValueError as error:
            raise RequestFailure(HTTPStatus.BAD_REQUEST, "Invalid Content-Length") from error
        if length < 0:
            raise RequestFailure(HTTPStatus.BAD_REQUEST, "Invalid Content-Length")
        if length > self.server.security.max_body_bytes:
            self.close_connection = True
            raise RequestFailure(HTTPStatus.REQUEST_ENTITY_TOO_LARGE, "Request body is too large")
        body = self.rfile.read(length) if length else b""
        content_type = self.headers.get("Content-Type", "").split(";", 1)[0].strip().lower()
        if content_type == "application/json":
            try:
                payload = json.loads(body.decode("utf-8") or "{}")
            except (UnicodeDecodeError, json.JSONDecodeError) as error:
                raise RequestFailure(HTTPStatus.BAD_REQUEST, "Invalid JSON body") from error
            if not isinstance(payload, dict):
                raise RequestFailure(HTTPStatus.BAD_REQUEST, "JSON body must be an object")
            return payload
        if content_type == "application/x-www-form-urlencoded":
            try:
                parsed = parse_qs(body.decode("utf-8"))
            except UnicodeDecodeError as error:
                raise RequestFailure(HTTPStatus.BAD_REQUEST, "Invalid form body") from error
            return {key: values[-1] for key, values in parsed.items()}
        if allow_raw_text and content_type in {"", "text/plain"}:
            try:
                return {"text": body.decode("utf-8")}
            except UnicodeDecodeError as error:
                raise RequestFailure(HTTPStatus.BAD_REQUEST, "Invalid text body") from error
        raise RequestFailure(HTTPStatus.UNSUPPORTED_MEDIA_TYPE, "Unsupported Content-Type")

    def require_trusted_access(self) -> str:
        if self.has_trusted_token():
            return f"trusted:{self.client_identifier()}"
        raise RequestFailure(HTTPStatus.UNAUTHORIZED, "Authentication required")

    def require_api_access(self) -> str:
        if self.has_trusted_token():
            return f"trusted:{self.client_identifier()}"
        if not self.server.security.requires_user_auth:
            return f"development:{self.client_identifier()}"
        access_token = self.bearer_token()
        if not access_token:
            raise RequestFailure(HTTPStatus.UNAUTHORIZED, "Authentication required")
        try:
            user_id = self.server.auth_verifier.verify(access_token)
        except AuthVerificationUnavailable as error:
            raise RequestFailure(HTTPStatus.SERVICE_UNAVAILABLE, str(error)) from error
        if not user_id:
            raise RequestFailure(HTTPStatus.UNAUTHORIZED, "Authentication required")
        return f"user:{user_id}"

    def has_trusted_token(self) -> bool:
        expected = self.server.token
        if not expected:
            return False
        supplied = self.headers.get("X-Grocery-Token", "").strip()
        if secrets_match(expected, supplied):
            return True
        return secrets_match(expected, self.bearer_token())

    def bearer_token(self) -> str:
        header = self.headers.get("Authorization", "").strip()
        match = re.fullmatch(r"Bearer\s+([^\s]+)", header, flags=re.IGNORECASE)
        return match.group(1) if match else ""

    def enforce_rate_limit(self, route: str, principal: str, limit: int) -> None:
        allowed, retry_after = self.server.rate_limiter.allow(f"{route}:{principal}", limit)
        if not allowed:
            raise RequestFailure(
                HTTPStatus.TOO_MANY_REQUESTS,
                "Too many requests. Try again shortly.",
                {"Retry-After": str(retry_after)},
            )

    def client_identifier(self) -> str:
        if self.server.security.trust_cloudflare:
            cloudflare_ip = valid_ip(self.headers.get("CF-Connecting-IP", ""))
            if cloudflare_ip:
                return cloudflare_ip
        return valid_ip(self.client_address[0]) or "unknown"

    def validate_request_boundary(self) -> None:
        if len(self.path.encode("utf-8", errors="ignore")) > self.server.security.max_request_target_bytes:
            raise RequestFailure(HTTPStatus.REQUEST_URI_TOO_LONG, "Request target is too long")
        if self.server.security.is_production:
            host = normalize_host(self.headers.get("Host", ""))
            if host not in self.server.security.allowed_hosts:
                raise RequestFailure(HTTPStatus.BAD_REQUEST, "Host is not allowed")
            self.require_secure_transport()
        origin = self.headers.get("Origin", "").strip()
        if origin and not self.origin_is_allowed(origin):
            raise RequestFailure(HTTPStatus.FORBIDDEN, "Origin is not allowed")

    def require_secure_transport(self) -> None:
        cloudflare_ip = valid_ip(self.headers.get("CF-Connecting-IP", ""))
        if is_loopback_ip(self.client_address[0]) and not cloudflare_ip:
            return
        if not cloudflare_ip or cloudflare_visitor_scheme(self.headers.get("CF-Visitor", "")) != "https":
            raise RequestFailure(HTTPStatus.UPGRADE_REQUIRED, "HTTPS is required")

    def origin_is_allowed(self, origin: str) -> bool:
        normalized = normalize_origin(origin)
        if not normalized:
            return False
        host = self.headers.get("Host", "").strip().lower()
        parsed = urlparse(normalized)
        if self.server.security.is_production and parsed.scheme != "https":
            return False
        if host and parsed.netloc.lower() == host:
            return True
        return normalized in self.server.security.allowed_origins

    def serve_static(self, request_path: str) -> None:
        relative = "index.html" if request_path in {"", "/"} else request_path.lstrip("/")
        target = (WEB_ROOT / relative).resolve()
        if WEB_ROOT.resolve() not in target.parents and target != WEB_ROOT.resolve():
            self.write_json({"error": "Invalid path"}, HTTPStatus.BAD_REQUEST)
            return
        if not target.exists() or not target.is_file():
            self.write_json({"error": "Not found"}, HTTPStatus.NOT_FOUND)
            return
        content_type = mimetypes.guess_type(str(target))[0] or "application/octet-stream"
        body = target.read_bytes()
        self.send_response(HTTPStatus.OK)
        self.add_default_headers(content_type)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def write_json(self, payload: dict, status: HTTPStatus = HTTPStatus.OK) -> None:
        body = json.dumps(payload, indent=2).encode("utf-8")
        self.send_response(status)
        self.add_default_headers("application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def write_request_failure(self, error: RequestFailure) -> None:
        body = json.dumps({"error": error.message}).encode("utf-8")
        self.send_response(error.status)
        self.add_default_headers("application/json; charset=utf-8")
        for name, value in error.headers.items():
            self.send_header(name, value)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def add_default_headers(self, content_type: str | None = None) -> None:
        self.send_header("Cache-Control", "no-store" if self.path.startswith("/api/") else "no-cache")
        self.send_header("Content-Security-Policy", content_security_policy(self.server.security))
        self.send_header("Cross-Origin-Opener-Policy", "same-origin-allow-popups")
        self.send_header("Cross-Origin-Resource-Policy", "same-origin")
        self.send_header("Permissions-Policy", "camera=(), microphone=(), geolocation=(), payment=()")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("X-Frame-Options", "DENY")
        if self.server.security.is_production:
            self.send_header("Strict-Transport-Security", "max-age=31536000; includeSubDomains")
        origin = self.headers.get("Origin", "").strip()
        if origin and self.origin_is_allowed(origin):
            self.send_header("Access-Control-Allow-Origin", normalize_origin(origin))
            self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
            self.send_header(
                "Access-Control-Allow-Headers",
                "Accept, Content-Type, X-Grocery-Token, Authorization",
            )
            self.send_header("Vary", "Origin")
        if content_type:
            self.send_header("Content-Type", content_type)

    def log_message(self, fmt: str, *args) -> None:
        status = str(args[1]) if len(args) > 1 else "unknown"
        print(f"PantryCents request: {self.command} {urlparse(self.path).path} -> {status}")

    def log_server_error(self) -> None:
        print(f"PantryCents request failed: {self.command} {urlparse(self.path).path}")


class GroceryServer(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(
        self,
        server_address: tuple[str, int],
        handler_class,
        token: str = "",
        *,
        security: SecurityConfig | None = None,
        auth_verifier: SupabaseTokenVerifier | None = None,
        rate_limiter: SlidingWindowRateLimiter | None = None,
    ):
        self.token = token
        public_auth = web_auth_config()
        self.security = security or SecurityConfig.from_env(
            os.environ,
            supabase_url=public_auth["supabase_url"],
            supabase_anon_key=public_auth["supabase_anon_key"],
        )
        self.security.validate_for_startup(token)
        super().__init__(server_address, handler_class)
        self.auth_verifier = auth_verifier or SupabaseTokenVerifier(
            self.security.supabase_url,
            self.security.supabase_anon_key,
            timeout_seconds=self.security.auth_timeout_seconds,
        )
        self.rate_limiter = rate_limiter or SlidingWindowRateLimiter()


def configured_list_path() -> Path:
    raw_path = os.environ.get("GROCERY_LIST_PATH")
    if not raw_path:
        return DEFAULT_LIST_PATH
    path = Path(raw_path).expanduser()
    if not path.is_absolute():
        path = ROOT / path
    return path


def read_list() -> str:
    list_path = configured_list_path()
    if list_path.exists():
        return list_path.read_text(encoding="utf-8")
    if LEGACY_NOTE_PATH.exists():
        return LEGACY_NOTE_PATH.read_text(encoding="utf-8")
    return ""


def write_list(text: str) -> None:
    list_path = configured_list_path()
    list_path.parent.mkdir(parents=True, exist_ok=True)
    list_path.write_text(text, encoding="utf-8")


def source_payload() -> dict:
    list_path = configured_list_path()
    return {
        "exists": list_path.exists(),
        "mode": "onedrive-file" if "OneDrive" in str(list_path) else "local-file",
    }


def catalog_payload() -> dict:
    offers = load_catalog(CATALOG_PATH)
    stores = sorted({offer.store for offer in offers})
    return {
        "rows": len(offers),
        "stores": stores,
    }


def bootstrap_payload() -> dict:
    catalog = catalog_payload()
    return {
        "catalog": catalog,
        "settings": {
            "stores": DEFAULT_STORES,
            "token_required": True,
        },
    }


def parse_store_params(params: dict[str, list[str]]) -> list[str]:
    raw_values = params.get("store", []) + params.get("stores", [])
    stores = []
    for raw_value in raw_values:
        for part in raw_value.split(","):
            value = part.strip()
            if value and value not in stores:
                stores.append(value)
    return stores


def parse_int(value: str, fallback: int) -> int:
    try:
        return int(value)
    except (TypeError, ValueError):
        return fallback


def validated_analysis_input(payload: dict) -> tuple[str, list[str], str]:
    raw_text = payload.get("text", "")
    if not isinstance(raw_text, str):
        raise RequestFailure(HTTPStatus.BAD_REQUEST, "text must be a string")
    if len(raw_text) > MAX_ANALYSIS_TEXT_LENGTH:
        raise RequestFailure(HTTPStatus.REQUEST_ENTITY_TOO_LARGE, "Grocery list is too large")
    if has_disallowed_control_characters(raw_text, allowed="\t\r\n"):
        raise RequestFailure(HTTPStatus.BAD_REQUEST, "Grocery list contains invalid characters")
    stores = validated_stores(payload.get("stores") or DEFAULT_STORES)
    zip_code = validated_zip(payload.get("zip", ""))
    return raw_text, stores, zip_code


def validated_stores(value: object) -> list[str]:
    if isinstance(value, str):
        candidates = value.split(",")
    elif isinstance(value, list):
        candidates = value
    else:
        raise RequestFailure(HTTPStatus.BAD_REQUEST, "stores must be a list")
    if len(candidates) > MAX_STORE_COUNT:
        raise RequestFailure(HTTPStatus.BAD_REQUEST, "Too many stores")
    stores: list[str] = []
    for candidate in candidates:
        if not isinstance(candidate, str):
            raise RequestFailure(HTTPStatus.BAD_REQUEST, "Store names must be strings")
        store = candidate.strip()
        if not store:
            continue
        if len(store) > MAX_STORE_NAME_LENGTH or has_disallowed_control_characters(store):
            raise RequestFailure(HTTPStatus.BAD_REQUEST, "Invalid store name")
        if store not in stores:
            stores.append(store)
    if not stores:
        raise RequestFailure(HTTPStatus.BAD_REQUEST, "Select at least one store")
    return stores


def validated_zip(value: object) -> str:
    if not isinstance(value, str):
        raise RequestFailure(HTTPStatus.BAD_REQUEST, "zip must be a string")
    cleaned = value.strip()
    if cleaned and not re.fullmatch(r"\d{5}(?:-\d{4})?", cleaned):
        raise RequestFailure(HTTPStatus.BAD_REQUEST, "ZIP code must be 5 digits or ZIP+4")
    return cleaned


def validated_product_query(value: object) -> str:
    if not isinstance(value, str):
        raise RequestFailure(HTTPStatus.BAD_REQUEST, "q must be a string")
    if has_disallowed_control_characters(value):
        raise RequestFailure(HTTPStatus.BAD_REQUEST, "Product query contains invalid characters")
    cleaned = " ".join(value.split())
    if not cleaned:
        raise RequestFailure(HTTPStatus.BAD_REQUEST, "Product query is required")
    if len(cleaned) > MAX_PRODUCT_QUERY_LENGTH:
        raise RequestFailure(HTTPStatus.BAD_REQUEST, "Product query is too long")
    return cleaned


def has_disallowed_control_characters(value: str, allowed: str = "") -> bool:
    return any(
        character not in allowed and (ord(character) < 32 or 127 <= ord(character) <= 159)
        for character in value
    )


def content_security_policy(security: SecurityConfig) -> str:
    connect_sources = ["'self'"]
    parsed = urlparse(security.supabase_url)
    if parsed.scheme == "https" and parsed.netloc:
        connect_sources.extend([f"https://{parsed.netloc}", f"wss://{parsed.netloc}"])
    directives = [
        "default-src 'self'",
        "base-uri 'none'",
        "object-src 'none'",
        "frame-ancestors 'none'",
        "form-action 'self'",
        "script-src 'self' https://unpkg.com https://cdn.jsdelivr.net",
        "style-src 'self' 'unsafe-inline'",
        "img-src 'self' data:",
        "font-src 'self'",
        f"connect-src {' '.join(connect_sources)}",
    ]
    if security.is_production:
        directives.append("upgrade-insecure-requests")
    return "; ".join(directives)


def web_auth_config(
    environ: dict[str, str] | None = None,
    local_auth_path: Path | None = None,
) -> dict:
    env = environ if environ is not None else os.environ
    local_values = read_xcconfig(local_auth_path or LOCAL_IOS_AUTH_CONFIG)
    supabase_url = str(env.get("SUPABASE_URL", "")).strip() or PANTRYCENTS_SUPABASE_URL
    anon_key = first_public_value(
        env.get("SUPABASE_ANON_KEY"),
        env.get("PANTRYCENTS_SUPABASE_ANON_KEY"),
        local_values.get("PANTRYCENTS_SUPABASE_ANON_KEY"),
    )
    google_setting = first_public_value(
        env.get("WEB_GOOGLE_SIGN_IN_ENABLED"),
        local_values.get("PANTRYCENTS_GOOGLE_SIGN_IN_ENABLED"),
    )
    return {
        "supabase_url": supabase_url,
        "supabase_anon_key": anon_key,
        "supabase_configured": bool(supabase_url and anon_key),
        "google_sign_in_enabled": parse_bool(google_setting, default=bool(anon_key)),
    }


def read_xcconfig(path: Path) -> dict[str, str]:
    if not path.exists() or not path.is_file():
        return {}

    values: dict[str, str] = {}
    for raw_line in path.read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("//") or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        key = key.strip()
        if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", key):
            continue
        values[key] = value.strip()
    return values


def first_public_value(*values: str | None) -> str:
    for value in values:
        cleaned = str(value or "").strip()
        lowered = cleaned.lower()
        if not cleaned or cleaned.startswith("$("):
            continue
        if lowered.startswith("your_") or lowered in {"disabled", "placeholder", "replace-me"}:
            continue
        return cleaned
    return ""


def parse_bool(value: str, default: bool = False) -> bool:
    cleaned = str(value or "").strip().lower()
    if cleaned in {"1", "true", "yes", "on", "enabled"}:
        return True
    if cleaned in {"0", "false", "no", "off", "disabled"}:
        return False
    return default


def local_ip() -> str:
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
            sock.connect(("8.8.8.8", 80))
            return sock.getsockname()[0]
    except OSError:
        return "127.0.0.1"


def main() -> None:
    load_local_env()
    parser = argparse.ArgumentParser(description="Run PantryCents")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", default=8787, type=int)
    parser.add_argument("--token", default=os.environ.get("GROCERY_ASSISTANT_TOKEN", ""))
    args = parser.parse_args()

    DATA_ROOT.mkdir(parents=True, exist_ok=True)
    server = GroceryServer((args.host, args.port), GroceryHandler, token=args.token)
    display_host = "127.0.0.1" if args.host in {"0.0.0.0", ""} else args.host
    print(f"PantryCents: http://{display_host}:{args.port}")
    if args.host == "0.0.0.0":
        print(f"LAN URL: http://{local_ip()}:{args.port}")
        print(f"Apple Note webhook: http://{local_ip()}:{args.port}/api/apple-note")
    else:
        print(f"Apple Note webhook: http://{display_host}:{args.port}/api/apple-note")
    if args.token:
        print("Apple Note webhook token: required via X-Grocery-Token header")
    else:
        print("Legacy list and Apple Note routes: disabled until a server token is configured")
    print(f"Grocery list file: {configured_list_path()}")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nStopping server")
    finally:
        server.server_close()


def load_local_env(path: Path | None = None) -> None:
    env_path = path or ROOT / ".env"
    if not env_path.exists() or not env_path.is_file():
        return

    for raw_line in env_path.read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        key = key.strip()
        if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", key):
            continue
        value = value.strip()
        if len(value) >= 2 and value[0] == value[-1] and value[0] in {"'", '"'}:
            value = value[1:-1]
        os.environ.setdefault(key, value)


if __name__ == "__main__":
    main()
