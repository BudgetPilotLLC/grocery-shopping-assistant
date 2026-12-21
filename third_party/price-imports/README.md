# Price import provenance

PantryCents uses local adaptations in scripts/partner-imports.mjs. Each license file in this directory is the unmodified upstream MIT notice for the linked revision.

- [Groceries MCP](https://github.com/ithinkicam/groceries-mcp/tree/3e065d629f3b5e0e0b58d789bd321e9cb53aa884) — src/models.ts and src/scrapers/publix.ts. StoreDeals buckets and sale amounts. Florida BOGOs never use the Virginia half-price estimate.
- [Flipp CLI](https://github.com/thomas-chong/flipp-cli/tree/9d408bc68ddd0350a4db2c2f72c772788ab29cb5) — src/types.ts and src/unit-price.ts. Flyer item fields, package patterns, compound detection and unit conversions adapted to include US gallons and fluid ounces.
- [ALDI](https://github.com/stiles/aldi/tree/4dbd3c6325fa56b8aaff41d19e9d1ac4899bb3a8) — fetch_all_products.py records export. The product name must supply the actual package.

Only data transformations are used. We did not install the upstream projects, execute their code, invoke their endpoints, import their datasets or enable any remote tools. Reviewed source files were retrieved at pinned revisions and checked against GitHub blob IDs. The adapters require only Node built-ins. This review covers selected files and manifests, not an audit of the upstream applications or their dependency trees. Code licenses do not establish data rights.
