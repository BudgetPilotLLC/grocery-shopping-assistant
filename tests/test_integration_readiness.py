import unittest

from app.integration_readiness import (
    PANTRYCENTS_PROJECT_REF,
    PANTRYCENTS_SUPABASE_URL,
    integration_status,
)


class IntegrationReadinessTests(unittest.TestCase):
    def test_empty_env_reports_missing_inputs_without_secrets(self):
        result = integration_status({})

        self.assertEqual(result["project"]["supabase_project_ref"], PANTRYCENTS_PROJECT_REF)
        self.assertFalse(result["supabase"]["configured"])
        self.assertIn("SUPABASE_ANON_KEY", result["supabase"]["missing_env"])
        self.assertIn("GOOGLE_OAUTH_CLIENT_SECRET", result["auth"]["google"]["missing_env"])
        self.assertNotIn("APPLE_BUNDLE_ID", result["auth"]["apple"]["missing_env"])
        self.assertTrue(result["needed_from_user"])
        self.assertNotIn("secret-token", str(result))

    def test_configured_auth_and_supabase_sections_are_ready(self):
        result = integration_status(
            {
                "SUPABASE_URL": PANTRYCENTS_SUPABASE_URL,
                "SUPABASE_ANON_KEY": "anon-value",
                "SUPABASE_SERVICE_ROLE_KEY": "service-role-value",
                "GOOGLE_OAUTH_CLIENT_ID": "google-web-id",
                "GOOGLE_OAUTH_CLIENT_SECRET": "google-secret",
                "GOOGLE_IOS_CLIENT_ID": "google-ios-id",
                "GOOGLE_REVERSED_CLIENT_ID": "com.googleusercontent.apps.123",
                "APPLE_BUNDLE_ID": "com.budgetpilot.pantrycents",
                "APPLE_SERVICES_ID": "com.budgetpilot.pantrycents.web",
                "APPLE_TEAM_ID": "TEAMID1234",
                "APPLE_KEY_ID": "KEYID1234",
                "APPLE_PRIVATE_KEY_PATH": "/secure/apple/AuthKey_KEYID1234.p8",
            }
        )

        self.assertTrue(result["supabase"]["configured"])
        self.assertTrue(result["auth"]["google"]["configured"])
        self.assertTrue(result["auth"]["apple"]["configured"])
        self.assertEqual(result["supabase"]["project_ref"], PANTRYCENTS_PROJECT_REF)
        self.assertNotIn("service-role-value", str(result))
        self.assertNotIn("google-secret", str(result))

    def test_store_api_readiness_tracks_enabled_provider_requirements(self):
        result = integration_status(
            {
                "STORE_API_SEARCH_ENABLED": "true",
                "STORE_API_SEARCH_PROVIDERS": "walmart",
                "STORE_API_WALMART_PROVIDER": "walmart",
                "STORE_API_WALMART_STORE": "Walmart",
                "STORE_API_WALMART_SEARCH_URL": "https://api.example/search?q={query}",
            }
        )

        self.assertFalse(result["store_apis"]["configured"])
        self.assertEqual(result["store_apis"]["provider_count"], 1)
        provider = result["store_apis"]["providers"][0]
        self.assertEqual(provider["slug"], "walmart")
        self.assertTrue(provider["search_url_present"])
        self.assertFalse(provider["token_present"])
        self.assertIn("STORE_API_WALMART_TOKEN", provider["missing_env"])
        self.assertNotIn("https://api.example", str(result))

    def test_store_api_readiness_is_configured_when_provider_has_required_env(self):
        result = integration_status(
            {
                "STORE_API_SEARCH_ENABLED": "enabled",
                "STORE_API_SEARCH_PROVIDERS": "instacart",
                "STORE_API_INSTACART_PROVIDER": "instacart",
                "STORE_API_INSTACART_STORE": "Instacart",
                "STORE_API_INSTACART_SEARCH_URL": "https://api.example/search?q={query}",
                "STORE_API_INSTACART_TOKEN": "secret-token",
            }
        )

        self.assertTrue(result["store_apis"]["configured"])
        self.assertTrue(result["store_apis"]["providers"][0]["configured"])
        self.assertNotIn("secret-token", str(result))

    def test_amazon_creators_readiness_uses_server_only_credentials(self):
        result = integration_status(
            {
                "AMAZON_PROVIDER": "creators_api",
                "AMAZON_ASSOCIATE_TAG": "budgetpilotllc-20",
                "AMAZON_CREATORS_CREDENTIAL_ID": "credential-id",
                "AMAZON_CREATORS_SECRET": "credential-secret",
                "AMAZON_CREATORS_API_VERSION": "3.1",
            }
        )

        self.assertTrue(result["store_apis"]["configured"])
        self.assertEqual(result["store_apis"]["providers"][0]["slug"], "amazon_creators")
        self.assertTrue(result["store_apis"]["providers"][0]["credential_id_present"])
        self.assertTrue(result["store_apis"]["providers"][0]["credential_secret_present"])
        self.assertNotIn("credential-secret", str(result))

    def test_kroger_readiness_uses_server_only_oauth_credentials(self):
        result = integration_status(
            {
                "KROGER_SEARCH_ENABLED": "true",
                "KROGER_CLIENT_ID": "kroger-client-id",
                "KROGER_CLIENT_SECRET": "kroger-client-secret",
            }
        )

        self.assertTrue(result["store_apis"]["configured"])
        provider = result["store_apis"]["providers"][0]
        self.assertEqual(provider["slug"], "kroger")
        self.assertTrue(provider["client_id_present"])
        self.assertTrue(provider["client_secret_present"])
        self.assertTrue(provider["zip_required_for_prices"])
        self.assertNotIn("kroger-client-secret", str(result))

    def test_usda_product_discovery_tracks_server_side_key(self):
        result = integration_status(
            {
                "USDA_FDC_SEARCH_ENABLED": "true",
                "USDA_FDC_API_KEY": "DEMO_KEY",
            }
        )

        self.assertTrue(result["product_discovery"]["configured"])
        self.assertTrue(result["product_discovery"]["using_demo_key"])
        self.assertTrue(result["product_discovery"]["memory_cache_enabled"])
        self.assertEqual(result["product_discovery"]["cache_ttl_seconds"], 86_400)
        self.assertFalse(result["product_discovery"]["persistent_cache_configured"])
        self.assertNotIn("DEMO_KEY", str(result))

    def test_product_discovery_reports_persistent_cache_when_service_role_is_server_side(self):
        result = integration_status(
            {
                "USDA_FDC_SEARCH_ENABLED": "true",
                "USDA_FDC_API_KEY": "food-key",
                "SUPABASE_URL": PANTRYCENTS_SUPABASE_URL,
                "SUPABASE_SERVICE_ROLE_KEY": "server-secret",
                "PRODUCT_SEARCH_CACHE_TTL": "3600",
            }
        )

        self.assertTrue(result["product_discovery"]["persistent_cache_configured"])
        self.assertEqual(result["product_discovery"]["cache_ttl_seconds"], 3_600)
        self.assertNotIn("server-secret", str(result))


if __name__ == "__main__":
    unittest.main()
