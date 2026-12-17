from __future__ import annotations

import os
from typing import Mapping
from urllib.parse import urlparse

from .amazon_creators import AmazonCreatorsConfig
from .kroger import KrogerConfig
from .store_api_providers import env_key, truthy


PANTRYCENTS_PROJECT_NAME = "PantryCents"
PANTRYCENTS_PROJECT_REF = "lrrzzznsdgclfdmdrsxp"
PANTRYCENTS_REGION = "us-west-1"
PANTRYCENTS_SUPABASE_URL = f"https://{PANTRYCENTS_PROJECT_REF}.supabase.co"
PANTRYCENTS_IOS_BUNDLE_ID = "com.budgetpilot.pantrycents"
PANTRYCENTS_APPLE_REDIRECT_URL = f"{PANTRYCENTS_SUPABASE_URL}/auth/v1/callback"


def integration_status(environ: Mapping[str, str] | None = None) -> dict:
    env = environ if environ is not None else os.environ
    supabase = supabase_status(env)
    google = google_status(env)
    apple = apple_status(env)
    store_apis = store_api_status(env)
    product_discovery = product_discovery_status(env)
    affiliate_links = affiliate_status(env)

    needed = []
    needed.extend(required_inputs("supabase", supabase))
    needed.extend(required_inputs("google_auth", google))
    needed.extend(required_inputs("apple_auth", apple))
    needed.extend(store_apis["needed_from_user"])
    needed.extend(product_discovery["needed_from_user"])
    needed.extend(affiliate_links["needed_from_user"])
    needed.extend(launch_inputs(env))

    return {
        "project": {
            "name": PANTRYCENTS_PROJECT_NAME,
            "supabase_project_ref": supabase["project_ref"],
            "supabase_region": PANTRYCENTS_REGION,
            "separate_from_flowmint": True,
        },
        "supabase": supabase,
        "auth": {
            "google": google,
            "apple": apple,
        },
        "store_apis": store_apis,
        "product_discovery": product_discovery,
        "affiliate_links": affiliate_links,
        "needed_from_user": needed,
    }


def supabase_status(env: Mapping[str, str]) -> dict:
    url = clean(env.get("SUPABASE_URL")) or PANTRYCENTS_SUPABASE_URL
    project_ref = clean(env.get("SUPABASE_PROJECT_REF")) or project_ref_from_url(url) or PANTRYCENTS_PROJECT_REF
    required = {
        "SUPABASE_URL": "Public project URL for client and server Supabase calls.",
        "SUPABASE_ANON_KEY": "Public anon/publishable key for authenticated client requests.",
        "SUPABASE_SERVICE_ROLE_KEY": "Server-only admin key for migrations, jobs, and trusted API work.",
    }
    missing = missing_env(env, required)
    return {
        "configured": not missing,
        "project_ref": project_ref,
        "expected_project_ref": PANTRYCENTS_PROJECT_REF,
        "url": url,
        "expected_url": PANTRYCENTS_SUPABASE_URL,
        "url_present": has_value(env, "SUPABASE_URL"),
        "anon_key_present": has_value(env, "SUPABASE_ANON_KEY"),
        "service_role_key_present": has_value(env, "SUPABASE_SERVICE_ROLE_KEY"),
        "required_env": env_presence(env, required),
        "missing_env": missing,
    }


def google_status(env: Mapping[str, str]) -> dict:
    required = {
        "GOOGLE_OAUTH_CLIENT_ID": "Google web OAuth client ID configured in Supabase Auth.",
        "GOOGLE_OAUTH_CLIENT_SECRET": "Google web OAuth client secret configured in Supabase Auth.",
        "GOOGLE_IOS_CLIENT_ID": "Google iOS OAuth client ID for the native app.",
        "GOOGLE_REVERSED_CLIENT_ID": "Reversed iOS client ID used by the app URL scheme.",
    }
    missing = missing_env(env, required)
    return {
        "configured": not missing,
        "supabase_provider_configured": has_value(env, "GOOGLE_OAUTH_CLIENT_ID")
        and has_value(env, "GOOGLE_OAUTH_CLIENT_SECRET"),
        "ios_configured": has_value(env, "GOOGLE_IOS_CLIENT_ID")
        and has_value(env, "GOOGLE_REVERSED_CLIENT_ID"),
        "required_env": env_presence(env, required),
        "missing_env": missing,
    }


def apple_status(env: Mapping[str, str]) -> dict:
    required = {
        "APPLE_SERVICES_ID": "Services ID used for Supabase Sign in with Apple redirects.",
        "APPLE_TEAM_ID": "Apple Developer Team ID.",
        "APPLE_KEY_ID": "Sign in with Apple key ID.",
        "APPLE_PRIVATE_KEY_PATH": "Server-side path to the Sign in with Apple private key file.",
    }
    missing = missing_env(env, required)
    bundle_id = clean(env.get("APPLE_BUNDLE_ID")) or PANTRYCENTS_IOS_BUNDLE_ID
    redirect_url = clean(env.get("APPLE_REDIRECT_URL")) or PANTRYCENTS_APPLE_REDIRECT_URL
    return {
        "configured": not missing,
        "native_ios_bundle_id": bundle_id,
        "expected_native_ios_bundle_id": PANTRYCENTS_IOS_BUNDLE_ID,
        "redirect_url": redirect_url,
        "expected_redirect_url": PANTRYCENTS_APPLE_REDIRECT_URL,
        "bundle_id_present": has_value(env, "APPLE_BUNDLE_ID"),
        "native_ios_configured": bool(bundle_id) and has_value(env, "APPLE_TEAM_ID"),
        "supabase_provider_configured": has_value(env, "APPLE_SERVICES_ID")
        and has_value(env, "APPLE_TEAM_ID")
        and has_value(env, "APPLE_KEY_ID")
        and has_value(env, "APPLE_PRIVATE_KEY_PATH"),
        "required_env": env_presence(env, required),
        "missing_env": missing,
    }


def store_api_status(env: Mapping[str, str]) -> dict:
    generic_enabled = truthy(clean(env.get("STORE_API_SEARCH_ENABLED")))
    slugs = provider_slugs(env)
    generic_providers = [provider_readiness(env, slug) for slug in slugs]
    kroger = kroger_readiness(env)
    amazon = amazon_creators_readiness(env)
    providers = ([kroger] if kroger else []) + ([amazon] if amazon else []) + generic_providers
    enabled = generic_enabled or bool(providers)
    needed = []

    if not enabled:
        needed.append(
            needed_item(
                "store_apis",
                "Choose the first approved live product-search provider.",
                [
                    "KROGER_SEARCH_ENABLED",
                    "AMAZON_PROVIDER",
                    "STORE_API_SEARCH_ENABLED",
                    "STORE_API_SEARCH_PROVIDERS",
                ],
            )
        )
    elif generic_enabled and not slugs:
        needed.append(
            needed_item(
                "store_apis",
                "Add at least one provider slug after approval, such as instacart, walmart, sams, or amazon_creators.",
                ["STORE_API_SEARCH_PROVIDERS"],
            )
        )

    for provider in providers:
        for name in provider["missing_env"]:
            needed.append(
                needed_item(
                    "store_apis",
                    f"Add {name} for the {provider['slug']} live product-search adapter.",
                    [name],
                )
            )

    return {
        "enabled": enabled,
        "configured": enabled and bool(providers) and all(provider["configured"] for provider in providers),
        "providers": providers,
        "provider_count": len(providers),
        "needed_from_user": needed,
    }


def product_discovery_status(env: Mapping[str, str]) -> dict:
    enabled = truthy(clean(env.get("USDA_FDC_SEARCH_ENABLED")))
    api_key_present = has_value(env, "USDA_FDC_API_KEY")
    needed = []
    if not enabled or not api_key_present:
        needed.append(
            needed_item(
                "product_discovery",
                "Enable USDA branded-food search with a free data.gov API key.",
                ["USDA_FDC_SEARCH_ENABLED", "USDA_FDC_API_KEY"],
            )
        )
    return {
        "enabled": enabled,
        "configured": enabled and api_key_present,
        "provider": "usda_fdc",
        "api_key_present": api_key_present,
        "using_demo_key": clean(env.get("USDA_FDC_API_KEY")) == "DEMO_KEY",
        "memory_cache_enabled": True,
        "cache_ttl_seconds": positive_int(env.get("PRODUCT_SEARCH_CACHE_TTL"), 86_400),
        "persistent_cache_configured": has_value(env, "SUPABASE_URL")
        and has_value(env, "SUPABASE_SERVICE_ROLE_KEY"),
        "needed_from_user": needed,
    }


def kroger_readiness(env: Mapping[str, str]) -> dict | None:
    config = KrogerConfig.from_env(env)
    if not config.is_enabled:
        return None

    required = {
        "KROGER_CLIENT_ID": "OAuth client ID for Kroger Products and Locations.",
        "KROGER_CLIENT_SECRET": "Server-only OAuth client secret for Kroger.",
    }
    missing = [name for name in required if not has_value(env, name)]
    return {
        "slug": "kroger",
        "provider": "kroger",
        "store": "Kroger",
        "configured": not missing,
        "client_id_present": has_value(env, "KROGER_CLIENT_ID"),
        "client_secret_present": has_value(env, "KROGER_CLIENT_SECRET"),
        "zip_required_for_prices": True,
        "required_env": env_presence(env, required),
        "missing_env": missing,
    }


def amazon_creators_readiness(env: Mapping[str, str]) -> dict | None:
    config = AmazonCreatorsConfig.from_env(env)
    if not config.is_enabled:
        return None

    required = {
        "AMAZON_ASSOCIATE_TAG": "Amazon Associates Partner Tag sent with each product request.",
        "AMAZON_CREATORS_CREDENTIAL_ID": "Amazon Creators API credential ID used to obtain an OAuth token.",
        "AMAZON_CREATORS_SECRET": "Amazon Creators API credential secret kept server-side only.",
        "AMAZON_CREATORS_API_VERSION": "Amazon credential version that selects the regional OAuth endpoint.",
    }
    missing = [
        name
        for name in required
        if name != "AMAZON_CREATORS_API_VERSION" and not has_value(env, name)
    ]
    return {
        "slug": "amazon_creators",
        "provider": "amazon_creators",
        "store": "Amazon",
        "configured": not missing,
        "credential_id_present": has_value(env, "AMAZON_CREATORS_CREDENTIAL_ID"),
        "credential_secret_present": has_value(env, "AMAZON_CREATORS_SECRET"),
        "credential_version": config.credential_version,
        "required_env": env_presence(env, required),
        "missing_env": missing,
    }


def provider_readiness(env: Mapping[str, str], slug: str) -> dict:
    prefix = f"STORE_API_{env_key(slug)}_"
    required = {
        prefix + "PROVIDER": "Provider identifier used in normalized product results.",
        prefix + "STORE": "Customer-facing store name for search filtering.",
        prefix + "SEARCH_URL": "Approved REST search URL template for this provider.",
        prefix + "TOKEN": "Server-side API credential or access token for this provider.",
    }
    missing = missing_env(env, required)
    return {
        "slug": slug,
        "provider": clean(env.get(prefix + "PROVIDER")) or slug,
        "store": clean(env.get(prefix + "STORE")) or slug.title(),
        "configured": not missing,
        "search_url_present": has_value(env, prefix + "SEARCH_URL"),
        "token_present": has_value(env, prefix + "TOKEN"),
        "required_env": env_presence(env, required),
        "missing_env": missing,
    }


def affiliate_status(env: Mapping[str, str]) -> dict:
    required = {
        "AMAZON_ASSOCIATE_TAG": "Amazon Associates tag for approved product links.",
        "WALMART_AFFILIATE_ID": "Walmart affiliate or partner tracking ID.",
        "SAMS_AFFILIATE_ID": "Sam's Club affiliate or partner tracking ID.",
        "INSTACART_AFFILIATE_ID": "Instacart affiliate or partner tracking ID.",
        "ALDI_AFFILIATE_ID": "Aldi affiliate or partner tracking ID, when available.",
        "IMPACT_ACCOUNT_ID": "Impact account ID for approved campaigns.",
        "RAKUTEN_SITE_ID": "Rakuten site ID for approved campaigns.",
    }
    configured_keys = [name for name in required if has_value(env, name)]
    needed = []
    if not configured_keys:
        needed.append(
            needed_item(
                "affiliate_links",
                "Add affiliate IDs after each program approves PantryCents.",
                list(required),
            )
        )
    return {
        "configured": bool(configured_keys),
        "configured_count": len(configured_keys),
        "required_env": env_presence(env, required),
        "needed_from_user": needed,
    }


def launch_inputs(env: Mapping[str, str]) -> list[dict]:
    required = {
        "PRIVACY_POLICY_URL": "Public privacy policy URL for app store, auth consent screens, and users.",
        "TERMS_URL": "Public terms URL with affiliate disclosure.",
        "SUPPORT_EMAIL": "Customer support email for app store and account flows.",
    }
    return [needed_item("launch", details, [name]) for name, details in required.items() if not has_value(env, name)]


def required_inputs(area: str, status: dict) -> list[dict]:
    return [
        needed_item(area, env_status["description"], [env_status["name"]])
        for env_status in status.get("required_env", [])
        if not env_status["present"]
    ]


def provider_slugs(env: Mapping[str, str]) -> list[str]:
    slugs = []
    for raw in clean(env.get("STORE_API_SEARCH_PROVIDERS")).split(","):
        slug = raw.strip().lower()
        if slug and slug not in slugs:
            slugs.append(slug)
    return slugs


def env_presence(env: Mapping[str, str], descriptions: Mapping[str, str]) -> list[dict]:
    return [
        {
            "name": name,
            "present": has_value(env, name),
            "secret": is_secret_env(name),
            "description": description,
        }
        for name, description in descriptions.items()
    ]


def missing_env(env: Mapping[str, str], descriptions: Mapping[str, str]) -> list[str]:
    return [name for name in descriptions if not has_value(env, name)]


def needed_item(area: str, item: str, env: list[str]) -> dict:
    return {
        "area": area,
        "item": item,
        "env": env,
    }


def has_value(env: Mapping[str, str], name: str) -> bool:
    return bool(clean(env.get(name)))


def clean(value: str | None) -> str:
    return (value or "").strip()


def positive_int(value: str | None, fallback: int) -> int:
    try:
        parsed = int(value) if value is not None else fallback
        return parsed if parsed > 0 else fallback
    except ValueError:
        return fallback


def project_ref_from_url(url: str) -> str:
    host = urlparse(url).netloc
    if host.endswith(".supabase.co"):
        return host.split(".", 1)[0]
    return ""


def is_secret_env(name: str) -> bool:
    markers = (
        "SECRET",
        "TOKEN",
        "PRIVATE",
        "SERVICE_ROLE",
        "ACCESS_KEY",
        "API_KEY",
        "ANON_KEY",
        "CLIENT_SECRET",
    )
    return any(marker in name.upper() for marker in markers)
