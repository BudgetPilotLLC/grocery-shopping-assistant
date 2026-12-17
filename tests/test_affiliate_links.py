import unittest

from app.affiliate_links import (
    AffiliateConfig,
    build_offer_link,
    decorate_analysis_links,
    offer_with_purchase_link,
)


class AffiliateLinkTests(unittest.TestCase):
    def test_catalog_affiliate_url_wins_over_store_url(self):
        link = build_offer_link(
            {
                "store": "Aldi",
                "url": "https://example.com/store-item",
                "affiliate_url": "https://partners.example.com/aldi-item",
            },
            AffiliateConfig(),
        )

        self.assertIsNotNone(link)
        self.assertEqual(link.url, "https://partners.example.com/aldi-item")
        self.assertTrue(link.is_affiliate)
        self.assertEqual(link.source, "catalog-affiliate-url")

    def test_amazon_catalog_url_gets_configured_associate_tag(self):
        link = build_offer_link(
            {
                "store": "Amazon",
                "url": "https://www.amazon.com/dp/B000000001?tag=old-tag-20&th=1",
            },
            AffiliateConfig(amazon_associate_tag="budgetpilotllc-20"),
        )

        self.assertIsNotNone(link)
        self.assertEqual(link.url, "https://www.amazon.com/dp/B000000001?th=1&tag=budgetpilotllc-20")
        self.assertTrue(link.is_affiliate)
        self.assertEqual(link.source, "amazon-associate-tag")

    def test_amazon_asin_gets_configured_associate_tag(self):
        link = build_offer_link(
            {
                "store": "Amazon",
                "store_product_id": "b000000001",
            },
            AffiliateConfig(amazon_associate_tag="budgetpilotllc-20"),
        )

        self.assertIsNotNone(link)
        self.assertEqual(link.url, "https://www.amazon.com/dp/B000000001?tag=budgetpilotllc-20")
        self.assertTrue(link.is_affiliate)

    def test_safe_store_url_is_not_marked_affiliate_without_tracking_config(self):
        offer = offer_with_purchase_link(
            {
                "store": "Publix",
                "product": "Publix Whole Milk",
                "url": "https://www.publix.com/pd/example",
            },
            AffiliateConfig(),
        )

        self.assertEqual(offer["purchase_url"], "https://www.publix.com/pd/example")
        self.assertEqual(offer["purchase_link_type"], "store")
        self.assertEqual(offer["purchase_link_source"], "catalog-url")

    def test_unsafe_urls_are_ignored(self):
        offer = offer_with_purchase_link(
            {
                "store": "Publix",
                "url": "javascript:alert(1)",
                "affiliate_url": "file:///tmp/not-for-browser",
            },
            AffiliateConfig(),
        )

        self.assertEqual(offer["purchase_url"], "")
        self.assertEqual(offer["purchase_link_type"], "")

    def test_decorates_best_offers_and_store_totals(self):
        analysis = {
            "items": [
                {
                    "name": "rice",
                    "best_offer": {
                        "store": "Amazon",
                        "store_product_id": "B000000001",
                    },
                    "offers": [
                        {
                            "store": "Amazon",
                            "store_product_id": "B000000001",
                        }
                    ],
                }
            ],
            "store_totals": [
                {
                    "store": "Amazon",
                    "items": [
                        {
                            "item": "rice",
                            "store": "Amazon",
                            "store_product_id": "B000000001",
                        }
                    ],
                }
            ],
        }

        result = decorate_analysis_links(
            analysis,
            AffiliateConfig(amazon_associate_tag="budgetpilotllc-20"),
        )

        self.assertEqual(
            result["items"][0]["best_offer"]["purchase_url"],
            "https://www.amazon.com/dp/B000000001?tag=budgetpilotllc-20",
        )
        self.assertEqual(
            result["store_totals"][0]["items"][0]["purchase_url"],
            "https://www.amazon.com/dp/B000000001?tag=budgetpilotllc-20",
        )


if __name__ == "__main__":
    unittest.main()
