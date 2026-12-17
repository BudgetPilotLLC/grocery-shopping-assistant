import unittest
from pathlib import Path

from app.product_search import search_products
from app.pricing import load_catalog
from app.server import parse_store_params
from app.store_api_providers import StoreAPIProduct


class ProductSearchTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.catalog = load_catalog(Path("data/catalog.csv"))

    def test_search_returns_generic_option_and_specific_products(self):
        result = search_products("milk", self.catalog, stores=["Aldi", "Publix"], limit=5)

        self.assertEqual(result["generic_item"]["mode"], "generic")
        self.assertEqual(result["generic_item"]["list_item_text"], "milk")
        self.assertGreaterEqual(result["total_matches"], 2)
        self.assertLessEqual(len(result["products"]), 5)
        self.assertTrue(any(product["name"] == "Whole Milk Gallon" for product in result["products"]))
        self.assertTrue(all(product["mode"] == "specific" for product in result["products"]))

    def test_search_can_filter_to_requested_stores(self):
        result = search_products("eggs", self.catalog, stores=["Aldi"], limit=10)

        self.assertGreater(result["total_matches"], 0)
        self.assertEqual({product["store"] for product in result["products"]}, {"Aldi"})

    def test_specific_product_search_ranks_exact_name_first(self):
        result = search_products("Grade A Large Eggs", self.catalog, stores=["Aldi", "Publix"], limit=3)

        self.assertEqual(result["products"][0]["name"], "Grade A Large Eggs")
        self.assertTrue(result["products"][0]["id"].startswith("catalog:"))
        self.assertEqual(result["products"][0]["list_item_text"], "Grade A Large Eggs")

    def test_zip_filter_keeps_sample_rows_for_prototype_catalog(self):
        result = search_products("chicken breast", self.catalog, stores=["Aldi"], zip_code="30301")

        self.assertGreater(result["total_matches"], 0)
        self.assertEqual(result["zip"], "30301")

    def test_blank_query_returns_generic_shell_without_matches(self):
        result = search_products("   ", self.catalog)

        self.assertEqual(result["query"], "")
        self.assertEqual(result["products"], [])
        self.assertEqual(result["total_matches"], 0)

    def test_live_store_api_products_are_merged_ahead_of_catalog_matches(self):
        live_products = [
            StoreAPIProduct(
                provider="test-provider",
                store="Aldi",
                name="Fairlife Whole Milk",
                brand="Fairlife",
                category="Dairy",
                price=4.98,
                store_product_id="abc123",
            )
        ]

        result = search_products(
            "milk",
            self.catalog,
            stores=["Aldi"],
            live_products=live_products,
            limit=3,
        )

        self.assertEqual(result["products"][0]["data_source"], "store_api")
        self.assertEqual(result["products"][0]["name"], "Fairlife Whole Milk")
        self.assertTrue(any(product["data_source"] == "catalog" for product in result["products"]))

    def test_discovery_products_are_not_removed_by_store_filter(self):
        discovery_products = [
            StoreAPIProduct(
                provider="usda_fdc",
                store="",
                name="Cheerios Cereal",
                brand="Cheerios",
                package_desc="18 oz",
                store_product_id="2517161",
                upc="00016000275287",
                data_source="product_catalog",
            )
        ]

        result = search_products(
            "cheerios",
            self.catalog,
            stores=["Aldi"],
            live_products=discovery_products,
            limit=3,
        )

        self.assertEqual(result["products"][0]["name"], "Cheerios Cereal")
        self.assertEqual(result["products"][0]["data_source"], "product_catalog")
        self.assertIsNone(result["products"][0]["price"])

    def test_parse_store_params_accepts_repeated_and_comma_separated_values(self):
        result = parse_store_params({"store": ["Aldi, Publix"], "stores": ["Amazon Fresh"]})

        self.assertEqual(result, ["Aldi", "Publix", "Amazon Fresh"])


if __name__ == "__main__":
    unittest.main()
