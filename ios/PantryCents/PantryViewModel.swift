import Foundation
import Observation

@Observable
final class PantryViewModel {
    var listEntries: [GroceryListEntry] {
        didSet {
            guard listEntries != oldValue else { return }
            if listEntries.activeNoteText != oldValue.activeNoteText { invalidateLivePrices() }
            guard let activeUserID else { return }
            guard !applyingSync else { return }
            cacheEdits(activeUserID)
            syncStatus = "Syncing…"
        }
    }
    var zipCode: String {
        didSet {
            guard zipCode != oldValue else { return }
            branches = []
            resetLocalPrices()
            preferred = UserDefaults.standard.dictionary(forKey: preferenceKey) as? [String:String] ?? [:]
            PantryStorage.saveZipCode(zipCode)
            invalidateLivePrices()
            analyze()
        }
    }
    var selectedStores: Set<String>
    var catalog: [CatalogOffer]
    var analysis: BasketAnalysis
    private(set) var comparingBasket = false
    private(set) var comparisonMessage: String?

    @MainActor
    func compareBasket(session: AuthSession?, configuration: PantryAuthConfiguration) async {
        guard !comparingBasket else { return }
        guard let session, !session.isExpired, session.userID == activeUserID,
              let base = configuration.supabaseURL else {
            comparisonMessage = "Sign in again to compare."
            return
        }
        let snapshot = analysis
        let demo = isDemoPricing
        comparingBasket = true
        comparisonMessage = nil
        defer { comparingBasket = false }
        do {
            var request = URLRequest(url: base.appendingPathComponent("functions/v1/basket-compare"))
            request.timeoutInterval = 15
            request.httpMethod = "POST"
            request.setValue("Bearer " + session.accessToken, forHTTPHeaderField: "Authorization")
            request.setValue(configuration.supabaseAnonKey, forHTTPHeaderField: "apikey")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try snapshot.comparisonBody(demo: demo)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard session.userID == activeUserID, snapshot == analysis, !Task.isCancelled else { return }
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                comparisonMessage = "Couldn’t compare this basket. Current totals are unchanged."
                return
            }
            analysis = try snapshot.applyingComparison(data, demo: demo)
            lastAnalyzedAt = .now
        } catch {
            if snapshot == analysis, session.userID == activeUserID {
                comparisonMessage = "Comparison unavailable. Current totals are unchanged."
            }
        }
    }
    var backendConfiguration: PantryBackendConfiguration {
        didSet {
            guard backendConfiguration != oldValue else { return }
            PantryStorage.saveBackendConfiguration(backendConfiguration)
            remoteProductSearchResults = []
            invalidateLivePrices()
            analyze()
        }
    }
    private(set) var lastAnalyzedAt: Date
    private(set) var importStatus: String?
    private(set) var syncStatus: String?
    private(set) var isSyncing = false
    private(set) var remoteProductSearchQuery = ""
    private(set) var remoteProductSearchResults: [ProductSearchResult] = []
    private(set) var isSearchingProducts = false
    private(set) var liveCatalogOffers: [CatalogOffer] = []
    private(set) var isRefreshingLivePrices = false
    private(set) var livePriceStatus: String?
    private(set) var lastLivePriceRefreshAt: Date?
    @ObservationIgnored private var activeUserID: String?
    @ObservationIgnored private var cloudSnapshot: [GroceryListEntry]?

    func needsAutomaticSave(for userID: String) -> Bool {
        CloudListSavePolicy.shouldSave(owner: activeUserID, session: userID, snapshot: cloudSnapshot, current: listEntries)
    }
    @ObservationIgnored private var backendAccessToken = ""

    init(
        listEntries: [GroceryListEntry] = [],
        zipCode: String = PantryStorage.loadZipCode(),
        catalog: [CatalogOffer] = CatalogLoader.loadCatalog()
    ) {
        self.listEntries = listEntries
        self.zipCode = zipCode
        self.catalog = catalog
        self.selectedStores = PantryStorage.loadSelectedStores(fallback: PricingEngine.defaultStores + PricingEngine.liveOnlyStores)
        self.backendConfiguration = PantryStorage.loadBackendConfiguration()
        self.lastAnalyzedAt = .now
        self.importStatus = nil
        self.syncStatus = nil
        self.analysis = PricingEngine.analyze(
            text: listEntries.activeNoteText,
            catalog: catalog,
            stores: PricingEngine.defaultStores,
            zip: zipCode
        )
        analyze()
    }

    var availableStores: [String] {
        let catalogStores = Set(catalog.map(\.store))
        if !isDemoPricing {
            return PricingEngine.liveOnlyStores.filter { name in
                name == "Kroger" || branches.contains { $0.banner == name && (name != "Amazon Fresh" || $0.zip == zipCode) }
            }
        }
        let preferredStores = PricingEngine.defaultStores.filter {
            catalogStores.contains($0)
        }
        let extraStores = catalogStores.subtracting(preferredStores).sorted()
        return preferredStores + extraStores
    }

    var selectedStoreList: [String] {
        let selected = availableStores.filter { selectedStores.contains($0) }
        return selected.isEmpty ? availableStores : selected
    }

    var noteText: String {
        listEntries.allNoteText
    }

    var activeEntries: [GroceryListEntry] {
        listEntries.filter { !$0.isChecked }
    }

    var checkedEntries: [GroceryListEntry] {
        listEntries.filter(\.isChecked)
    }

    var isDemoPricing: Bool { backendConfiguration.mode == .thisDevice }

    func analyze() {
        comparisonMessage = nil
        let stores = selectedStoreList.isEmpty ? availableStores : selectedStoreList
        analysis = PricingEngine.analyze(
            text: listEntries.activeNoteText,
            catalog: isDemoPricing ? catalog : liveCatalogOffers,
            stores: stores,
            zip: zipCode
        )
        lastAnalyzedAt = .now
    }

    func toggleStore(_ store: String) {
        guard availableStores.contains(store) else { return }
        if selectedStoreList.count == 1 && selectedStoreList.contains(store) { return }
        selectedStores.formUnion(selectedStoreList)
        if selectedStores.contains(store) {
            selectedStores.remove(store)
        } else {
            selectedStores.insert(store)
        }
        PantryStorage.saveSelectedStores(selectedStores)
        invalidateLivePrices()
        analyze()
    }

    func resetSampleList() {
        listEntries = GroceryListEntry.entries(fromNoteText: CatalogLoader.loadSampleList())
        importStatus = nil
        analyze()
    }

    func addListItem(_ text: String) {
        let cleaned = GroceryListEntry.cleanedText(text)
        guard !cleaned.isEmpty, listEntries.count < PantryInput.maxGroceryListItems else { return }
        listEntries.insert(GroceryListEntry(text: cleaned), at: 0)
        importStatus = nil
        analyze()
    }

    func productSearchResults(for query: String, limit: Int = 4) -> [ProductSearchResult] {
        let localResults = PricingEngine.searchProducts(
            query: query,
            catalog: isDemoPricing ? catalog : localOffers,
            stores: selectedStoreList.isEmpty ? availableStores : selectedStoreList,
            zip: zipCode,
            limit: limit
        )
        let normalizedQuery = normalizedProductSearchQuery(query)
        guard normalizedQuery == remoteProductSearchQuery else { return localResults }

        var seen = Set<String>()
        let remote = isDemoPricing ? [] : remoteProductSearchResults.filter { $0.dataSource != "catalog" }
        let merged = (localResults + remote).filter { result in
            let key = [
                result.store.lowercased(),
                result.name.lowercased(),
                result.packageDescription.lowercased(),
            ].joined(separator: "|")
            return seen.insert(key).inserted
        }
        return Array(merged.prefix(limit))
    }

    @MainActor
    func refreshProductSearch(query: String, limit: Int = 4) async {
        let normalizedQuery = normalizedProductSearchQuery(query)
        guard backendConfiguration.isBackendReady, !normalizedQuery.isEmpty else {
            remoteProductSearchQuery = normalizedQuery
            remoteProductSearchResults = []
            return
        }

        let signature = livePriceRequestSignature
        isSearchingProducts = true
        defer { isSearchingProducts = false }

        do {
            guard backendConfiguration.mode != .supabase || selectedStoreList.contains("Kroger") else { remoteProductSearchResults = []; return }
            let results = try await backendClient.searchProducts(
                query: normalizedQuery,
                stores: selectedStoreList.isEmpty ? availableStores : selectedStoreList,
                zip: zipCode,
                limit: limit
            )
            guard !Task.isCancelled, signature == livePriceRequestSignature else { return }
            remoteProductSearchQuery = normalizedQuery
            remoteProductSearchResults = results
        } catch {
            guard !Task.isCancelled else { return }
            remoteProductSearchQuery = normalizedQuery
            remoteProductSearchResults = []
        }
    }

    private(set) var branches: [LocalBranch] = []
    private(set) var regional: [RegionEstimate] = []
    private(set) var deliveries: [DeliveryLine] = []
    private(set) var historyError = ""
    private(set) var loadingHistory = false
    private var historyRequest = UUID()
    private func resetLocalPrices() {
        historyRequest = UUID()
        loadingHistory = false
        historyError = ""
        deliveries = []
        history = []
        showHistory = false
        localPrices = []; regional = []
    }
    var showHistory = false
    private(set) var history: [LocalPrice] = []
    private var localPrices: [LocalPrice] = []
    private var preferred = [String:String]()
    private var preferenceKey: String { "PantryCents.branches." + (activeUserID ?? "") + "." + zipCode }
    private var refreshID = UUID()
    private var cached = [String:(Date,[ProductSearchResult])]()
    var automaticPriceKey: String {
        [activeUserID ?? "", listEntries.activeNoteText, zipCode, selectedStores.sorted().joined(separator: ","),
         backendConfiguration.mode.rawValue, preferred.values.sorted().joined(separator: ",")].joined(separator: "|")
    }

    func chosenBranch(_ banner: String) -> LocalBranch? {
        let options = branches.filter { $0.banner == banner }
        return options.first { $0.id == preferred[banner] } ??
            options.first { $0.zip == zipCode } ??
            options.first { branch in localPrices.contains { $0.store_key == branch.id } } ?? options.first
    }

    @MainActor
    func loadHistory() async {
        let request = UUID()
        historyRequest = request
        loadingHistory = true
        historyError = ""
        defer { if historyRequest == request { loadingHistory = false } }
        let client = backendClient
        let zip = zipCode
        let orders: [DeliveryLine]? = try? await client.localRows("personal_grocery_history", zip: zip)
        let rows: [LocalPrice]? = try? await client.localRows("fl_receipt_history", zip: zip)
        guard request == historyRequest, showHistory, !Task.isCancelled else { return }
        historyError = [orders == nil ? "Delivery history unavailable." : "", rows == nil ? "Store history unavailable." : ""].filter { !$0.isEmpty }.joined(separator: " ")
        deliveries = orders ?? []
        history = (rows ?? []).filter { row in
            selectedStoreList.contains(row.banner) && chosenBranch(row.banner)?.id == row.store_key
        }
    }

    func choose(_ branch: LocalBranch) {
        preferred[branch.banner] = branch.id
        UserDefaults.standard.set(preferred, forKey: preferenceKey)
        invalidateLivePrices()
        analyze()
    }

    private var localOffers: [CatalogOffer] {
        guard backendConfiguration.mode == .supabase else { return [] }
        let chosen = selectedStoreList.compactMap { chosenBranch($0) }
        return localPrices.compactMap { row in
            guard let branch = chosen.first(where: { $0.id == row.store_key }) else { return nil }
            return row.offer(at: branch, shoppingZIP: zipCode)
        }
    }

    @MainActor
    func refreshLivePrices(limitPerItem: Int = 8, automatic: Bool = false) async {
        let hosted = backendConfiguration.mode == .supabase
        guard backendConfiguration.isBackendReady else { return }
        let id = UUID()
        refreshID = id
        let key = automaticPriceKey
        let user = activeUserID
        func current() -> Bool {
            !Task.isCancelled && refreshID == id && key == automaticPriceKey && activeUserID == user
        }
        isRefreshingLivePrices = true
        defer { if refreshID == id { isRefreshingLivePrices = false } }
        guard !hosted || zipCode.range(of: #"^[0-9]{5}$"#, options: .regularExpression) != nil else {
            livePriceStatus = "Choose a shopping ZIP using the location icon on your list."
            return
        }
        livePriceStatus = "Checking nearby prices…"
        let client = backendClient
        var localFailed = false
        if hosted {
            do {
                let stores: [LocalBranch] = try await client.localRows("stores", zip: zipCode)
                guard current() else { return }
                branches = stores.sorted { a,b in
                    if (a.zip == zipCode) != (b.zip == zipCode) { return a.zip == zipCode }
                    return a.address < b.address
                }
                let prices: [LocalPrice] = try await client.localRows("fl_current_prices", zip: zipCode)
                guard current() else { return }
                localPrices = prices
                let estimates: [RegionEstimate] = (try? await client.localRows("usda_southeast", zip: zipCode)) ?? []
                guard current() else { return }
                regional = RegionEstimate.latest(estimates)
                history = []
                if showHistory { await loadHistory(); guard current() else { return } }
            } catch {
                guard current() else { return }
                localFailed = true
                localPrices = []; regional = []
                if showHistory { await loadHistory(); guard current() else { return } }
            }
        }
        let stores = selectedStoreList
        liveCatalogOffers = localOffers
        analyze()
        var seen = Set<String>()
        let queries = GroceryParser.parseNoteText(listEntries.activeNoteText).compactMap { item -> String? in
            let query = normalizedProductSearchQuery(item.name)
            return !query.isEmpty && seen.insert(query).inserted ? query : nil
        }
        var results = [ProductSearchResult]()
        var failed = false
        var requests = 0
        var unavailable = false
        cached = cached.filter { Date().timeIntervalSince($0.value.0) < 300 }
        if !hosted || stores.contains("Kroger") {
            for query in queries {
                guard current() else { return }
                let cacheKey = zipCode + "|" + query
                if hosted, (automatic || requests >= 15), let hit = cached[cacheKey] {
                    results += hit.1
                    continue
                }
                if hosted && (query.count < 2 || query.count > 100 || unavailable) { failed = true; continue }
                if hosted && requests >= 15 {
                    livePriceStatus = "Checking the rest of your list in a minute…"
                    try? await Task.sleep(for: .seconds(61))
                    guard current() else { return }
                    requests = 0
                }
                requests += 1
                do {
                    let rows = try await client.searchProducts(query: query, stores: stores, zip: zipCode, limit: limitPerItem)
                    guard current() else { return }
                    if hosted { cached[cacheKey] = (.now, rows) }
                    results += rows
                    if !rows.isEmpty {
                        liveCatalogOffers = localOffers + PricingEngine.liveCatalogOffers(from: results)
                        analyze()
                    }
                } catch {
                    guard current() else { return }
                    failed = true
                    if hosted { unavailable = true }
                }
            }
        }
        guard current() else { return }
        liveCatalogOffers = localOffers + PricingEngine.liveCatalogOffers(from: results)
        analyze()
        lastLivePriceRefreshAt = liveCatalogOffers.isEmpty ? nil : .now
        if localFailed || failed {
            livePriceStatus = [localFailed ? "Local prices unavailable." : "", failed ? "Some live searches could not finish." : ""].filter { !$0.isEmpty }.joined(separator: " ")
        } else if queries.isEmpty {
            livePriceStatus = "Add an unchecked item to compare prices."
        } else if analysis.matchedCount == 0 {
            livePriceStatus = "No current prices match this list. Check your ZIP and store choices."
        } else {
            livePriceStatus = "Priced \(analysis.matchedCount) of \(analysis.itemCount) items."
        }
    }

    func updateListItem(_ entry: GroceryListEntry, text: String) {
        let cleaned = GroceryListEntry.cleanedText(text)
        guard !cleaned.isEmpty else { return }
        guard let index = listEntries.firstIndex(where: { $0.id == entry.id }) else { return }
        listEntries[index].text = cleaned
        importStatus = nil
        analyze()
    }

    func toggleListItem(_ entry: GroceryListEntry) {
        guard let index = listEntries.firstIndex(where: { $0.id == entry.id }) else { return }
        listEntries[index].isChecked.toggle()
        analyze()
    }

    func deleteListItems(at offsets: IndexSet, checked: Bool) {
        let ids = offsets.compactMap { index in
            listEntries.filter { $0.isChecked == checked }[safe: index]?.id
        }
        listEntries.removeAll { ids.contains($0.id) }
        analyze()
    }

    func deleteListItem(_ entry: GroceryListEntry) {
        listEntries.removeAll { $0.id == entry.id }
        analyze()
    }

    func clearCheckedItems() {
        listEntries.removeAll(where: \.isChecked)
        analyze()
    }

    func importList(from url: URL) {
        guard let importedText = ListImportURL.text(from: url) else {
            importStatus = "Import link was not recognized."
            return
        }

        listEntries = GroceryListEntry.entries(fromNoteText: importedText)
        importStatus = "Imported \(GroceryParser.parseNoteText(importedText).count) items."
        analyze()
    }

    @ObservationIgnored private var applyingSync = false
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var runningSync: Task<Bool, Never>?

    private func cacheEdits(_ user: String) {
        guard let cloudSnapshot else { return }
        PantryStorage.cacheList(ListCheckpoint(base: cloudSnapshot, current: listEntries), for: user)
    }

    @MainActor
    func restoreCloudList(authSession: AuthSession, configuration: PantryAuthConfiguration) async {
        endAccountSession()
        let user = authSession.userID
        let saved = PantryStorage.checkpoint(user)
        let cached = saved?.current ?? PantryStorage.loadListEntries(forUserID: user)
        listEntries = cached
        cloudSnapshot = saved?.base ?? cached
        activeUserID = user
        preferred = UserDefaults.standard.dictionary(forKey: preferenceKey) as? [String:String] ?? [:]
        backendAccessToken = authSession.accessToken
        analyze()
        _ = await syncCloud(authSession, configuration)
    }

    func endAccountSession() {
        generation = UUID()
        runningSync?.cancel()
        runningSync = nil
        isSyncing = false
        cloudSnapshot = nil
        cached = [:]
        resetLocalPrices()
        branches = []
        preferred = [:]
        activeUserID = nil
        backendAccessToken = ""
        listEntries = []
        importStatus = nil
        syncStatus = nil
        remoteProductSearchQuery = ""
        remoteProductSearchResults = []
        invalidateLivePrices()
        analyze()
    }

    @MainActor
    func syncCloud(_ session: AuthSession, _ configuration: PantryAuthConfiguration) async -> Bool {
        let user = session.userID
        let run = generation
        guard activeUserID == user, !session.isExpired else { return false }
        if let runningSync {
            let ok = await runningSync.value
            guard run == generation, ok else { return false }
            if !needsAutomaticSave(for: user) { return true }
        }
        if let next = runningSync { return await next.value }
        let task = Task { @MainActor in
            self.isSyncing = true
            defer {
                if run == self.generation { self.runningSync = nil; self.isSyncing = false }
            }
            let client = SupabaseGroceryListClient(configuration: configuration)
            do {
                self.backendAccessToken = session.accessToken
                let remote = try await client.fetchActiveList(authSession: session)
                guard run == self.generation, let base = self.cloudSnapshot else { return false }
                let merged = ListCheckpoint(base: base, current: self.listEntries).merged(with: remote)
                guard merged.count <= PantryInput.maxGroceryListItems else {
                    self.syncStatus = "List full. Remove a few items to resume syncing."
                    return false
                }
                self.applyingSync = true
                self.cloudSnapshot = remote
                if merged != self.listEntries { self.listEntries = merged; self.analyze() }
                self.applyingSync = false
                self.cacheEdits(user)
                if merged != remote {
                    try await client.saveActiveList(merged, authSession: session)
                    guard run == self.generation else { return false }
                    self.cloudSnapshot = merged
                    self.cacheEdits(user)
                }
                self.syncStatus = self.listEntries == merged ? nil : "Syncing…"
                return true
            } catch {
                if run == self.generation { self.syncStatus = "Sync paused. We’ll retry automatically." }
                return false
            }
        }
        runningSync = task
        return await task.value
    }

    @MainActor
    func pullLatestListFromBackend() async {
        guard backendConfiguration.isBackendReady else {
            syncStatus = "Add a backend URL first."
            return
        }

        isSyncing = true
        defer { isSyncing = false }

        do {
            let text = try await backendClient.fetchLatestList()
            listEntries = GroceryListEntry.entries(fromNoteText: text)
            importStatus = "Pulled \(GroceryParser.parseNoteText(text).count) items."
            syncStatus = "Latest list loaded."
            analyze()
        } catch {
            syncStatus = error.localizedDescription
        }
    }

    @MainActor
    func pushCurrentListToBackend() async {
        guard backendConfiguration.isBackendReady else {
            syncStatus = "Add a backend URL first."
            return
        }

        isSyncing = true
        defer { isSyncing = false }

        do {
            try await backendClient.pushAppleNote(
                text: listEntries.activeNoteText,
                stores: selectedStoreList,
                zip: zipCode
            )
            syncStatus = "Current list pushed."
        } catch {
            syncStatus = error.localizedDescription
        }
    }

    func shareSummary() -> String {
        var lines: [String] = [
            "PantryCents Grocery Plan",
            isDemoPricing ? "Demo prices only" : "Provider prices",
            analysis.matchedCount == 0 ? "No priced items" :
                "\(analysis.matchedCount < analysis.itemCount ? "Partial subtotal" : "Split basket"): \(analysis.splitTotal.formattedCurrency)",
        ]

        if let store = analysis.cheapestSingleStore {
            lines.append("Cheapest single store: \(store.store) \(store.total.formattedCurrency)")
        } else {
            lines.append("Cheapest single store: Missing items")
        }

        lines.append("Matched: \(analysis.matchedCount) / \(analysis.itemCount)")
        lines.append("")

        for item in analysis.items {
            if let bestOffer = item.bestOffer {
                lines.append(
                    "\(item.item.name.capitalized): \(bestOffer.offer.store) \(bestOffer.offer.product) - \(bestOffer.totalPrice.formattedCurrency)"
                )
            } else {
                lines.append("\(item.item.name.capitalized): No catalog match")
            }
        }

        return lines.joined(separator: "\n")
    }

    private func normalizedProductSearchQuery(_ query: String) -> String {
        query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    private var livePriceRequestSignature: String {
        [
            listEntries.activeNoteText,
            zipCode.trimmingCharacters(in: .whitespacesAndNewlines),
            selectedStoreList.sorted().joined(separator: ","),
            activeUserID ?? "",
            backendConfiguration.mode.rawValue,
            backendConfiguration.baseURL,
        ].joined(separator: "|")
    }

    private func invalidateLivePrices() {
        regional = []
        refreshID = UUID()
        isRefreshingLivePrices = false
        remoteProductSearchResults = []
        liveCatalogOffers = []
        livePriceStatus = nil
        lastLivePriceRefreshAt = nil
    }

    private var backendClient: BackendClient {
        BackendClient(
            configuration: backendConfiguration,
            userAccessToken: backendAccessToken
        )
    }
}

private extension Double {
    var formattedCurrency: String {
        formatted(.currency(code: "USD"))
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
