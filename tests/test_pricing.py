import unittest
from pathlib import Path

from app.pricing import CatalogOffer, analyze_note, load_catalog


class PricingTests(unittest.TestCase):
    def test_real_prices_never_mix_with_samples_or_other_zip_codes(self):
        from dataclasses import replace
        milk = load_catalog(Path("data/catalog.csv"))[0]
        real = replace(milk, price=6, zip="32801", notes="")
        wrong = replace(real, price=2, zip="45202")
        result = analyze_note("whole milk", [milk, wrong, real], zip_code="32801")
        self.assertFalse(result["demo_prices"])
        self.assertEqual(result["split_total"], 6)
        self.assertEqual(analyze_note("whole milk", [milk, wrong], zip_code="32801")["matched_count"], 0)

    def test_analyzes_split_basket(self):
        catalog = load_catalog(Path("data/catalog.csv"))
        result = analyze_note("1 gal whole milk\n12 eggs\n2 lb chicken breast", catalog)

        self.assertEqual(result["item_count"], 3)
        self.assertEqual(result["matched_count"], 3)
        self.assertGreater(result["split_total"], 0)
        self.assertEqual(result["missing"], [])
        self.assertIsNotNone(result["items"][0]["best_offer"]["price_per_serving"])

    def test_count_item_uses_catalog_pack_size(self):
        catalog = [
            CatalogOffer(
                store="Aldi",
                product="Large Eggs",
                category="Dairy",
                aliases=["eggs"],
                size_qty=12,
                size_unit="item",
                package_desc="12 ct",
                price=2.89,
                servings=0,
                url="",
                affiliate_url="",
                store_product_id="",
                provider="",
                last_updated="",
                zip="",
                notes="",
            )
        ]

        result = analyze_note("12 eggs", catalog, stores=["Aldi"])

        self.assertEqual(result["split_total"], 2.89)
        self.assertEqual(result["items"][0]["best_offer"]["package_count"], 1)


if __name__ == "__main__":
    unittest.main()
