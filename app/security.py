from __future__ import annotations

from collections import deque
from dataclasses import dataclass
import hashlib
import hmac
import ipaddress
import json
import threading
import time
from typing import Callable, Mapping
from urllib.error import HTTPError, URLError
from urllib.parse import urlparse
from urllib.request import Request, urlopen


class AuthVerificationUnavailable(RuntimeError):
    pass


@dataclass(frozen=True)
class SecurityConfig:
    environment: str
    allowed_hosts: tuple[str, ...]
    allowed_origins: tuple[str, ...]
    max_body_bytes: int
    max_request_target_bytes: int
    analyze_requests_per_minute: int
    search_requests_per_minute: int
    webhook_requests_per_minute: int
    trust_cloudflare: bool
    supabase_url: str
    supabase_anon_key: str
    auth_timeout_seconds: float

    @classmethod
    def from_env(
        cls,
        environ: Mapping[str, str],
        *,
        supabase_url: str = "",
        supabase_anon_key: str = "",
    ) -> "SecurityConfig":
        environment = str(environ.get("PANTRYCENTS_ENV", "development")).strip().lower()
        if environment not in {"development", "test", "production"}:
            environment = "development"
        origins = tuple(
            origin
            for origin in (
                normalize_origin(value)
                for value in str(environ.get("PANTRYCENTS_ALLOWED_ORIGINS", "")).split(",")
            )
            if origin
        )
        hosts = tuple(
            host
            for host in (
                normalize_host(value)
                for value in str(environ.get("PANTRYCENTS_ALLOWED_HOSTS", "")).split(",")
            )
            if host
        )
        return cls(
            environment=environment,
            allowed_hosts=hosts,
            allowed_origins=origins,
            max_body_bytes=positive_int(environ.get("PANTRYCENTS_MAX_BODY_BYTES"), 65_536, 1_024, 1_048_576),
            max_request_target_bytes=positive_int(
                environ.get("PANTRYCENTS_MAX_REQUEST_TARGET_BYTES"),
                4_096,
                512,
                16_384,
            ),
            analyze_requests_per_minute=positive_int(
                environ.get("PANTRYCENTS_ANALYZE_PER_MINUTE"), 60, 1, 600
            ),
            search_requests_per_minute=positive_int(
                environ.get("PANTRYCENTS_SEARCH_PER_MINUTE"), 30, 1, 300
            ),
            webhook_requests_per_minute=positive_int(
                environ.get("PANTRYCENTS_WEBHOOK_PER_MINUTE"), 20, 1, 300
            ),
            trust_cloudflare=parse_bool(environ.get("PANTRYCENTS_TRUST_CLOUDFLARE")),
            supabase_url=str(environ.get("SUPABASE_URL", "")).strip() or supabase_url.strip(),
            supabase_anon_key=(
                str(environ.get("SUPABASE_ANON_KEY", "")).strip() or supabase_anon_key.strip()
            ),
            auth_timeout_seconds=positive_float(
                environ.get("PANTRYCENTS_AUTH_TIMEOUT"), 4.0, 1.0, 15.0
            ),
        )

    @property
    def is_production(self) -> bool:
        return self.environment == "production"

    @property
    def requires_user_auth(self) -> bool:
        return self.is_production

    @property
    def supabase_auth_configured(self) -> bool:
        parsed = urlparse(self.supabase_url)
        return parsed.scheme == "https" and bool(parsed.netloc) and bool(self.supabase_anon_key)

    def validate_for_startup(self, server_token: str) -> None:
        if not self.is_production:
            return
        if not strong_secret(server_token):
            raise ValueError(
                "Production requires GROCERY_ASSISTANT_TOKEN with at least 32 non-placeholder characters."
            )
        if not self.supabase_auth_configured:
            raise ValueError(
                "Production requires SUPABASE_URL and SUPABASE_ANON_KEY for user-token verification."
            )
        if not self.allowed_hosts:
            raise ValueError("Production requires PANTRYCENTS_ALLOWED_HOSTS.")
        if not self.trust_cloudflare:
            raise ValueError(
                "Production requires PANTRYCENTS_TRUST_CLOUDFLARE=true and a private Cloudflare Tunnel origin."
            )
        insecure_origins = [origin for origin in self.allowed_origins if not origin.startswith("https://")]
        if insecure_origins:
            raise ValueError("Production CORS origins must use HTTPS.")


class SlidingWindowRateLimiter:
    def __init__(self, window_seconds: int = 60, clock: Callable[[], float] = time.monotonic):
        self.window_seconds = max(1, window_seconds)
        self.clock = clock
        self._events: dict[str, deque[float]] = {}
        self._lock = threading.Lock()

    def allow(self, key: str, limit: int) -> tuple[bool, int]:
        now = self.clock()
        cutoff = now - self.window_seconds
        with self._lock:
            events = self._events.setdefault(key, deque())
            while events and events[0] <= cutoff:
                events.popleft()
            if len(events) >= max(1, limit):
                retry_after = max(1, int(self.window_seconds - (now - events[0])) + 1)
                return False, retry_after
            events.append(now)
            if len(self._events) > 2_048:
                self._events = {
                    event_key: values
                    for event_key, values in self._events.items()
                    if values and values[-1] > cutoff
                }
            return True, 0


class SupabaseTokenVerifier:
    def __init__(
        self,
        supabase_url: str,
        anon_key: str,
        *,
        timeout_seconds: float = 4.0,
        cache_seconds: int = 30,
        opener: Callable = urlopen,
        clock: Callable[[], float] = time.monotonic,
    ):
        self.user_url = f"{supabase_url.rstrip('/')}/auth/v1/user"
        self.anon_key = anon_key
        self.timeout_seconds = timeout_seconds
        self.cache_seconds = max(0, cache_seconds)
        self.opener = opener
        self.clock = clock
        self._cache: dict[str, tuple[float, str]] = {}
        self._lock = threading.Lock()

    def verify(self, access_token: str) -> str | None:
        token = access_token.strip()
        if not token or len(token) > 8_192:
            return None
        digest = hashlib.sha256(token.encode("utf-8")).hexdigest()
        now = self.clock()
        with self._lock:
            cached = self._cache.get(digest)
            if cached and cached[0] > now:
                return cached[1]

        request = Request(
            self.user_url,
            headers={
                "Accept": "application/json",
                "apikey": self.anon_key,
                "Authorization": f"Bearer {token}",
                "User-Agent": "PantryCents-Backend/1",
            },
            method="GET",
        )
        try:
            with self.opener(request, timeout=self.timeout_seconds) as response:
                body = response.read(65_537)
        except HTTPError as error:
            if error.code in {401, 403}:
                return None
            raise AuthVerificationUnavailable("The account verification service is unavailable.") from error
        except (URLError, TimeoutError, OSError) as error:
            raise AuthVerificationUnavailable("The account verification service is unavailable.") from error

        if len(body) > 65_536:
            raise AuthVerificationUnavailable("The account verification response was too large.")
        try:
            payload = json.loads(body.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError) as error:
            raise AuthVerificationUnavailable("The account verification response was invalid.") from error
        user_id = str(payload.get("id", "")).strip() if isinstance(payload, dict) else ""
        if not user_id or len(user_id) > 128:
            return None

        if self.cache_seconds:
            with self._lock:
                self._cache[digest] = (now + self.cache_seconds, user_id)
                if len(self._cache) > 1_024:
                    self._cache = {
                        key: value for key, value in self._cache.items() if value[0] > now
                    }
        return user_id


def normalize_origin(value: str) -> str:
    cleaned = str(value or "").strip().rstrip("/")
    parsed = urlparse(cleaned)
    if parsed.scheme not in {"http", "https"} or not parsed.netloc:
        return ""
    if parsed.path or parsed.params or parsed.query or parsed.fragment:
        return ""
    return f"{parsed.scheme.lower()}://{parsed.netloc.lower()}"


def normalize_host(value: str) -> str:
    cleaned = str(value or "").strip().lower()
    if not cleaned or any(character in cleaned for character in "/?#@"):
        return ""
    parsed = urlparse(f"//{cleaned}")
    if not parsed.hostname:
        return ""
    try:
        port = parsed.port
    except ValueError:
        return ""
    hostname = parsed.hostname.lower()
    return f"{hostname}:{port}" if port is not None else hostname


def valid_ip(value: str) -> str:
    cleaned = str(value or "").strip()
    try:
        return str(ipaddress.ip_address(cleaned))
    except ValueError:
        return ""


def is_loopback_ip(value: str) -> bool:
    try:
        return ipaddress.ip_address(str(value or "").strip()).is_loopback
    except ValueError:
        return False


def cloudflare_visitor_scheme(value: str) -> str:
    raw_value = str(value or "").strip()
    if not raw_value or len(raw_value) > 256:
        return ""
    try:
        payload = json.loads(raw_value)
    except json.JSONDecodeError:
        return ""
    if not isinstance(payload, dict):
        return ""
    scheme = str(payload.get("scheme", "")).strip().lower()
    return scheme if scheme in {"http", "https"} else ""


def strong_secret(value: str) -> bool:
    cleaned = str(value or "").strip()
    lowered = cleaned.lower()
    return (
        len(cleaned) >= 32
        and lowered not in {"choose-a-long-random-token", "replace-me", "placeholder"}
        and not lowered.startswith("your_")
    )


def secrets_match(expected: str, supplied: str) -> bool:
    if not expected or not supplied:
        return False
    return hmac.compare_digest(expected.encode("utf-8"), supplied.encode("utf-8"))


def parse_bool(value: str | None) -> bool:
    return str(value or "").strip().lower() in {"1", "true", "yes", "on", "enabled"}


def positive_int(value: str | None, fallback: int, minimum: int, maximum: int) -> int:
    try:
        parsed = int(str(value or "").strip())
    except ValueError:
        parsed = fallback
    return min(max(parsed, minimum), maximum)


def positive_float(value: str | None, fallback: float, minimum: float, maximum: float) -> float:
    try:
        parsed = float(str(value or "").strip())
    except ValueError:
        parsed = fallback
    return min(max(parsed, minimum), maximum)
