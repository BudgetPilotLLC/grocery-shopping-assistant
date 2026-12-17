import os
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from app.server import RequestFailure, load_local_env, validated_analysis_input, validated_product_query, web_auth_config


class ServerTests(unittest.TestCase):
    def test_freeform_input_keeps_punctuation_but_rejects_control_characters(self):
        text, _, _ = validated_analysis_input(
            {"text": "O'Brien's milk 2%", "stores": ["Aldi"], "zip": "30301"}
        )

        self.assertEqual(text, "O'Brien's milk 2%")
        with self.assertRaises(RequestFailure):
            validated_analysis_input({"text": "milk\x00drop", "stores": ["Aldi"]})
        with self.assertRaises(RequestFailure):
            validated_product_query("milk\x7fdrop")

    def test_local_env_loader_reads_plain_values_without_overwriting_environment(self):
        previous_existing = os.environ.get("PANTRYCENTS_TEST_EXISTING")
        previous_new = os.environ.get("PANTRYCENTS_TEST_NEW")
        os.environ["PANTRYCENTS_TEST_EXISTING"] = "process-value"
        os.environ.pop("PANTRYCENTS_TEST_NEW", None)
        try:
            with TemporaryDirectory() as directory:
                path = Path(directory) / ".env"
                path.write_text(
                    """
                    # Local credentials
                    PANTRYCENTS_TEST_EXISTING=file-value
                    PANTRYCENTS_TEST_NEW='new-value'
                    INVALID-KEY=ignored
                    """,
                    encoding="utf-8",
                )

                load_local_env(path)

            self.assertEqual(os.environ["PANTRYCENTS_TEST_EXISTING"], "process-value")
            self.assertEqual(os.environ["PANTRYCENTS_TEST_NEW"], "new-value")
        finally:
            if previous_existing is None:
                os.environ.pop("PANTRYCENTS_TEST_EXISTING", None)
            else:
                os.environ["PANTRYCENTS_TEST_EXISTING"] = previous_existing
            if previous_new is None:
                os.environ.pop("PANTRYCENTS_TEST_NEW", None)
            else:
                os.environ["PANTRYCENTS_TEST_NEW"] = previous_new

    def test_web_auth_config_uses_only_public_client_values(self):
        with TemporaryDirectory() as directory:
            path = Path(directory) / "LocalAuth.xcconfig"
            path.write_text(
                """
                PANTRYCENTS_SUPABASE_ANON_KEY = public-anon-key
                PANTRYCENTS_GOOGLE_SIGN_IN_ENABLED = YES
                GOOGLE_OAUTH_CLIENT_SECRET = must-not-be-returned
                """,
                encoding="utf-8",
            )

            result = web_auth_config(
                {"SUPABASE_URL": "https://pantrycents.supabase.co"},
                local_auth_path=path,
            )

        self.assertEqual(result["supabase_url"], "https://pantrycents.supabase.co")
        self.assertEqual(result["supabase_anon_key"], "public-anon-key")
        self.assertTrue(result["supabase_configured"])
        self.assertTrue(result["google_sign_in_enabled"])
        self.assertNotIn("GOOGLE_OAUTH_CLIENT_SECRET", result)

    def test_web_auth_config_prefers_environment_and_rejects_placeholders(self):
        result = web_auth_config(
            {
                "SUPABASE_URL": "https://pantrycents.supabase.co",
                "SUPABASE_ANON_KEY": "environment-key",
                "WEB_GOOGLE_SIGN_IN_ENABLED": "false",
            },
            local_auth_path=Path("/does/not/exist"),
        )
        missing = web_auth_config(
            {"SUPABASE_ANON_KEY": "your_anon_key"},
            local_auth_path=Path("/does/not/exist"),
        )

        self.assertEqual(result["supabase_anon_key"], "environment-key")
        self.assertFalse(result["google_sign_in_enabled"])
        self.assertFalse(missing["supabase_configured"])
