import SwiftUI
import Vision
import VisionKit
import PhotosUI
import AVFoundation

private struct ScanSetup: Decodable {
    struct Store: Decodable, Identifiable { let id, label: String }
    var admin = false
    var stores: [Store] = []
    func label(_ key: String) -> String {
        let address = stores.first { $0.id == key }?.label ?? key
        return key == "publix-405" ? "Good Homes Plaza #405 - " + address : address
    }
}

private struct PriceRow: Decodable {
    let id, source, upc, conditions: String?
    let product, store, size, unit, day: String
    let cents: Int

    func summary(_ setup: ScanSetup) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(product).font(.headline)
            Text("\(size) \(unit) · \(Double(cents) / 100, format: .currency(code: "USD"))").bold()
            Text(setup.label(store))
            Text([day, source, upc, conditions].compactMap { $0 }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

@MainActor
private extension AccountViewModel {
    func scanRPC<T: Decodable>(_ action: String, _ payload: [String: Any] = [:], ads: Bool = false, inbox: Bool = false) async throws -> T {
        guard let session = activeSession, let root = configuration.supabaseURL else {
            throw URLError(.userAuthenticationRequired)
        }
        var request = URLRequest(url: root.appendingPathComponent(inbox ? "rest/v1/rpc/receipt_review" : ads ? "rest/v1/rpc/weekly_ads" : "rest/v1/rpc/community_scan"),
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + session.accessToken, forHTTPHeaderField: "Authorization")
        request.setValue(configuration.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["action": action, "payload": payload])
        let (data, response) = try await URLSession.shared.data(for: request)
        guard activeSession?.userID == session.userID,
              let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}

struct ScanView: View {
    let model: PantryViewModel
    let account: AccountViewModel
    @State private var setup = ScanSetup()
    @State private var draft = ScanDraft()
    @State private var items: [ScanDraft] = []
    @State private var results: [PriceRow] = []
    @State private var store = ""
    @State private var date = Date()
    @State private var consent = false
    @State private var busy = false
    @State private var message = ""
    let scanOwner: String
    @State private var cameraIntent: ScanAuthorization?
    @State private var camera = false
    @State private var receiptMode = true
    @State private var photo: PhotosPickerItem?
    @State private var batchReview = false
    @State private var dateConfirmed = false
    @State private var pasted = ""

    @State private var details = false
    @State private var conditional = true
    @State private var summary = ""
    @AppStorage("receiptSharingOwner") private var sharingOwner = ""
    private var owner: String { account.activeSession.map { String(describing: $0.userID) } ?? "" }
    private var isCurrentUser: Bool { !scanOwner.isEmpty && owner == scanOwner }
    private var automatic: Bool { isCurrentUser && sharingOwner == scanOwner }
    private var intent: ScanAuthorization { ScanAuthorization(user: scanOwner, automatic: automatic) }

    private func clearReceipt() {
        items = []; draft = ScanDraft(); store = ""; date = Date()
        summary = ""; details = false; pasted = ""; results = []
        message = ""; consent = false; dateConfirmed = false
    }

    var body: some View {
        Form {
            if receiptMode && !summary.isEmpty {
                Section {
                    Label("Receipt scanned", systemImage: "checkmark.circle.fill").font(.headline)
                    if !store.isEmpty { Text(setup.label(store)) }
                    Text(summary).font(.subheadline)
                    Button("Done") { clearReceipt() }
                        .buttonStyle(.borderedProminent)
                    if !items.isEmpty {
                        Button(details ? "Hide details" : "View or edit items") { details.toggle() }
                            .buttonStyle(.borderless)
                    }
                }
            } else {
                capture
            }
            if !receiptMode || details {
                review
            }
            if setup.admin {
                NavigationLink("Manage prices") { ReviewPrices(account: account, setup: setup) }
            }
        }
        .navigationTitle("Scan")
        .scrollDismissesKeyboard(.interactively)
        .disabled(busy)
        .overlay { if busy { ProgressView().padding().background(.regularMaterial, in: Capsule()) } }
        .task { await connect() }
        .onChange(of: draft) { old, new in
            consent = false
            if old.barcode != new.barcode || old.id != new.id { results = [] }
            if let i = items.firstIndex(where: { $0.id == new.id }) { items[i] = new }
        }
        .sheet(isPresented: $batchReview) {
            NavigationStack {
                List {
                    Text(setup.label(store))
                    Text(dayString)
                    ForEach(ready) { line in
                        VStack(alignment: .leading) {
                            Text(line.product + " · $" + line.price)
                            Text(line.barcode + " · " + line.size + " " + line.unit).font(.caption)
                        }
                    }
                    Text("Share only regular single-package prices with no discounts, personal details or member conditions. Approved prices become public and remain after account deletion.")
                    Button("Share these \(ready.count) prices for review") {
                        let lines = ready
                        batchReview = false
                        Task { await shareLines(lines) }
                    }.disabled(ready.isEmpty || busy)
                    Button("Cancel", role: .cancel) { batchReview = false }
                }.navigationTitle("Confirm prices")
            }
        }
        .onChange(of: store) { consent = false; dateConfirmed = false }
        .onChange(of: date) { consent = false; dateConfirmed = false }
        .alert("PantryCents", isPresented: Binding(get: { !message.isEmpty }, set: { if !$0 { message = "" } })) {
            Button("OK") { message = "" }
        } message: { Text(message) }
        .fullScreenCover(isPresented: $camera) {
            ScanCamera(receipt: receiptMode) { images in
                camera = false
                if let images, let capture = cameraIntent {
                    Task { await read(images, capture: capture) }
                }
                cameraIntent = nil
            }.ignoresSafeArea()
        }
        .onChange(of: photo) { _, choice in
            guard let choice, isCurrentUser else { return }
            let capture = intent
            Task {
                busy = true
                defer { photo = nil; busy = false }
                guard let data = try? await choice.loadTransferable(type: Data.self),
                      let image = UIImage(data: data) else { message = "Could not open photo."; return }
                await read([image], capture: capture)
            }
        }
    }

    @ViewBuilder private var review: some View {
            if !items.isEmpty {
                Section("Receipt · tap an item to review") {
                    ForEach(items) { row in
                        Button {
                            draft = row
                            message = ""
                        } label: {
                            HStack {
                                if row.id == draft.id { Image(systemName: "checkmark") }
                                Text(row.product)
                                Spacer()
                                Text("$" + row.price)
                            }
                        }
                    }.onDelete { items.remove(atOffsets: $0) }
                }
            }
            editor
            if !results.isEmpty {
                Section("Reviewed prices") {
                    ForEach(results, id: \.store) { $0.summary(setup) }
                }
            }
            sharing
            if !items.isEmpty && !setup.stores.isEmpty {
                Section("Receipt review") {
                    if !missingPacks.isEmpty {
                        Button("Look up missing sizes (\(missingPacks.count))") {
                            Task { await fillPacks() }
                        }
                        Text("Sends only these UPCs with your sign-in. Uses matching sizes from reviewed prices.").font(.caption)
                    }
                    Button("Send remaining items for private matching") {
                        Task {
                            busy = true
                            defer { busy = false }
                            await stage(items)
                        }
                    }.disabled(!dateConfirmed || store.isEmpty)
                    Text("Shares names, prices, available UPCs and sizes, store and date. Exclude personal information.").font(.caption)
                    Toggle("I checked the receipt date and store", isOn: $dateConfirmed)
                    Button("Review complete lines (\(ready.count))") { batchReview = true }
                        .disabled(ready.isEmpty || !dateConfirmed)
                    Text("Only complete lines with unique barcodes qualify. Edit or remove incorrect items. These remaining lines require confirmation.").font(.caption)
                }
            }
            Button("Clear scans", role: .destructive) { clearReceipt() }
    }

    private var capture: some View {
        Section {
            Picker("Capture", selection: $receiptMode) {
                Text("Receipt").tag(true)
                Text("Barcode").tag(false)
            }.pickerStyle(.segmented)
            Button {
                Task {
                    let capture = intent
                    guard UIImagePickerController.isSourceTypeAvailable(.camera),
                          !receiptMode || VNDocumentCameraViewController.isSupported,
                          await AVCaptureDevice.requestAccess(for: .video) else {
                        message = "Camera unavailable. Allow camera access in Settings, choose a photo or enter items below."
                        return
                    }
                    guard isCurrentUser else { return }
                    cameraIntent = capture
                    camera = true
                }
            } label: {
                Label(receiptMode ? "Scan receipt" : "Photograph barcode", systemImage: "camera")
            }
            PhotosPicker(selection: $photo, matching: .images) {
                Label("Choose a photo", systemImage: "photo")
            }
            if receiptMode {
                if !owner.isEmpty {
                    Toggle("Automatically share eligible prices", isOn: Binding(
                        get: { automatic }, set: { sharingOwner = $0 && isCurrentUser ? scanOwner : "" }
                    ))
                    Text("Optional. Future scans send item names, prices, store, date, promotion details and available barcodes and sizes to Supabase. Incomplete items go to private review. Approved prices can be shown to other users and remain after account deletion. Turn this off to stop future automatic submissions.").font(.caption)
                }
                DisclosureGroup("Enter receipt text") {
                    TextField("One item and price per line", text: $pasted, axis: .vertical)
                    Button("Read items") {
                        let capture = intent
                        Task { await parse(pasted, capture: capture); pasted = "" }
                    }
                }
            }
        } footer: {
            Text("Images stay on this device. Done clears the local scan.")
        }
    }

    private var editor: some View {
        Section {
            Button("Start new item") { draft = ScanDraft() }
            TextField("Product name", text: $draft.product)
            TextField("UPC-A or EAN-13 starting with 0", text: $draft.barcode).keyboardType(.numberPad)
            Button("Look up UPC in Florida pilot") {
                Task { await lookup() }
            }.disabled(ScanDraft.upc(draft.barcode) == nil)
            Button("Add product to my list") {
                let count = model.listEntries.count
                model.addListItem(draft.product)
                message = model.listEntries.count > count ? "Added to your synced list." : "Check the item name and list limit."
            }.disabled(draft.product.trimmingCharacters(in: .whitespaces).isEmpty)
        } header: { Text("Review item") }
        footer: { Text("Lookup sends just the UPC with your sign-in. Adding an item syncs its name to your account.") }
    }

    private var sharing: some View {
        Section("Optional price sharing") {
            if setup.stores.isEmpty {
                Button("Reconnect to Florida pilot") { Task { await connect() } }
            } else {
                Picker("Store", selection: $store) {
                    Text("Choose exact location").tag("")
                    ForEach(setup.stores) { Text(setup.label($0.id)).tag($0.id) }
                }.pickerStyle(.navigationLink)
                Button("Refresh store list") {
                    Task {
                        busy = true
                        defer { busy = false }
                        do { setup = try await account.scanRPC("setup") }
                        catch { message = "Could not refresh stores. Your scan is still here." }
                    }
                }
                DatePicker("Observed", selection: $date, in: Calendar.current.date(byAdding: .day, value: -6, to: Date())!...Date(), displayedComponents: .date)
                    .environment(\.timeZone, TimeZone(identifier: "America/New_York")!)
                Picker("Source", selection: $draft.receipt) {
                    Text("Receipt").tag(true)
                    Text("Shelf").tag(false)
                }
                TextField("Price for one package ($)", text: $draft.price).keyboardType(.decimalPad)
                HStack {
                    TextField("Package size", text: $draft.size).keyboardType(.decimalPad)
                    Picker("Unit", selection: $draft.unit) {
                        ForEach(["ct","oz","fl oz","lb","g","kg","ml","l","gal"], id: \.self) { Text($0) }
                    }
                }
                if payload == nil { Text(submissionHelp).foregroundStyle(.orange) }
                Text("Check the product, UPC, package size, date, store and regular price. Exclude coupons, member deals, personal details and multi-item totals.").font(.footnote)
                Toggle("Share this one price for review", isOn: $consent)
                Text("Supabase receives these fields and source. Approved prices are visible to other users. Price records remain separate from your account after deletion.").font(.caption)
                Button("Submit price") { Task { await submit() } }
                    .disabled(payload == nil)
            }
        }
    }

    private var dayString: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "America/New_York")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private var submissionHelp: String {
        if !draft.deal.isEmpty { return "Promotions can only go to private matching." }
        if !draft.product.isEmpty && !ScanDraft.safeLabel(draft.product) { return "Use only the product name. Remove personal and payment details." }
        var fields = [String]()
        if store.isEmpty { fields.append("store location") }
        if !draft.product.contains(where: \.isLetter) { fields.append("product name") }
        if ScanDraft.upc(draft.barcode) == nil { fields.append("valid UPC from the package") }
        if draft.cents == nil { fields.append("price") }
        if (Double(draft.size.replacingOccurrences(of: ",", with: ".")) ?? 0) <= 0 { fields.append("package size") }
        if !fields.isEmpty { return "Needed to submit: " + fields.joined(separator: ", ") + "." }
        return consent ? "Check the product name and package size for invalid characters." : "Turn on sharing below to submit this price."
    }

    private var payload: [String: Any]? {
        draft.contribution(store: store, day: dayString, consent: consent)
    }

    private var missingPacks: [String] {
        Array(Set(items.filter { $0.receipt && $0.size.isEmpty }
            .compactMap { ScanDraft.upc($0.barcode) }).sorted().prefix(50))
    }

    private func fillPacks() async {
        guard isCurrentUser, !Task.isCancelled else { return }
        guard !busy, let owner = account.activeSession?.userID else { return }
        busy = true
        defer { busy = false }
        var filled = 0
        for code in missingPacks {
            guard !Task.isCancelled, account.activeSession?.userID == owner else { break }
            do {
                let matches: [PriceRow] = try await account.scanRPC("lookup", ["upc": code])
                guard let pack = matches.first, matches.allSatisfy({
                    $0.unit == pack.unit && Double($0.size) == Double(pack.size)
                }) else { continue }
                for i in items.indices where items[i].receipt && items[i].size.isEmpty && ScanDraft.upc(items[i].barcode) == code {
                    items[i].size = pack.size
                    items[i].unit = pack.unit
                    if draft.id == items[i].id { draft = items[i] }
                    filled += 1
                }
            } catch {
                message = "Lookup interrupted. Check the remaining sizes manually."
                return
            }
        }
        message = "Filled \(filled) lines. Check each size before sharing."
    }

    private var ready: [ScanDraft] {
        let groups = Dictionary(grouping: items) { ScanDraft.upc($0.barcode) }
        return Array(items.filter { line in
            line.receipt && groups[ScanDraft.upc(line.barcode)]?.count == 1 &&
            line.contribution(store: store, day: dayString, consent: true) != nil
        }.prefix(50))
    }

    private func shareLines(_ lines: [ScanDraft]) async {
        guard isCurrentUser, !Task.isCancelled else { return }
        guard dateConfirmed, !busy, lines == ready, let owner = account.activeSession?.userID else { return }
        busy = true
        defer { busy = false; consent = false; dateConfirmed = false }
        var sent = 0
        for line in lines {
            guard account.activeSession?.userID == owner, !Task.isCancelled,
                  let body = line.contribution(store: store, day: dayString, consent: true) else { break }
            do {
                let ok: Bool = try await account.scanRPC("share", body)
                guard ok else { break }
                items.removeAll { $0.id == line.id }
                sent += 1
            } catch { break }
        }
        draft = items.first ?? ScanDraft()
        if !summary.isEmpty { summary = "\(sent) additional submissions confirmed." }
        message = "Confirmed \(sent) of \(lines.count) submissions. " + (sent == lines.count ? "Prices await review." : "Remaining lines kept. Check for duplicates, the daily limit or a lost connection.")
    }

    private func connect() async {
        do { setup = try await account.scanRPC("setup") }
        catch { setup = ScanSetup() }
    }

    private func submit() async {
        guard isCurrentUser, !Task.isCancelled else { return }
        guard let payload else { return }
        busy = true
        defer { busy = false; consent = false }
        do {
            let _: Bool = try await account.scanRPC("share", payload)
            message = "Submitted for review."
            if !summary.isEmpty { summary = "Price submitted for review." }
            items.removeAll { $0.id == draft.id }
            draft = ScanDraft()
        } catch { message = "Could not confirm submission. Check the date, duplicate prices, daily limit (50) and connection." }
    }

    private func lookup() async {
        guard isCurrentUser, !Task.isCancelled else { return }
        guard let code = ScanDraft.upc(draft.barcode) else { return }
        busy = true
        defer { busy = false }
        do {
            results = try await account.scanRPC("lookup", ["upc": code])
            if let first = results.first, results.allSatisfy({ $0.unit == first.unit && Double($0.size) == Double(first.size) }) {
                if draft.product.isEmpty { draft.product = first.product }
                draft.size = first.size
                draft.unit = first.unit
            } else { message = "No current price for this UPC. You can enter the product manually." }
        } catch { message = "Lookup unavailable. Check your connection and sign-in." }
    }

    private func parse(_ text: String, capture: ScanAuthorization) async {
        guard isCurrentUser else { return }
        busy = true
        defer { busy = false }
        let user = capture.user
        if setup.stores.isEmpty { await connect() }
        guard isCurrentUser, !Task.isCancelled else { return }
        let rows = ScanDraft.lines(text)
        guard let first = rows.first else { message = "No priced items found. Try a clearer photo or type the product and price manually."; return }
        items = rows
        draft = first
        dateConfirmed = false
        consent = false
        store = ScanDraft.branch(text, labels: Dictionary(uniqueKeysWithValues: setup.stores.map { ($0.id, $0.label) }))
        conditional = rows.contains(where: { $0.freeLine }) || !ScanDraft.allowsAutomaticSharing(text)
        let detected = ScanDraft.receiptDay(text)
        date = detected ?? Date()
        details = false
        summary = "\(rows.count) items read. Nothing shared."
        guard capture.permitsSharing(activeUser: account.activeSession?.userID, enabled: automatic) else { return }
        guard !store.isEmpty else { summary = "Store unclear. Nothing shared."; return }
        guard detected != nil else {
            summary = "Check the date under View or edit items. Nothing shared."
            return
        }
        let candidates = conditional ? [] : ready.filter { $0.deal.isEmpty }
        let incomplete = rows.filter { !candidates.contains($0) }
        var sent = 0
        for line in candidates {
            guard !Task.isCancelled, automatic, owner == user,
                  let body = line.contribution(store: store, day: dayString, consent: true) else { break }
            do {
                let ok: Bool = try await account.scanRPC("share", body)
                guard ok else { break }
                items.removeAll { $0.id == line.id }
                sent += 1
            } catch { continue }
        }
        draft = items.first ?? ScanDraft()
        summary = "\(sent) of \(candidates.count) complete prices confirmed."
        if !incomplete.isEmpty && automatic && user == owner {
            await stage(incomplete, prefix: candidates.isEmpty ? "" : summary + " ")
        }
    }

    private func stage(_ lines: [ScanDraft], prefix: String = "") async {
        guard isCurrentUser, !Task.isCancelled else { return }
        let batch = lines.prefix(50)
        let data = batch.compactMap { $0.matchingItem }
        guard !data.isEmpty else { summary = prefix + "No safe items to send."; return }
        do {
            struct Result: Decodable { let accepted, added: Int }
            let result: Result = try await account.scanRPC("stage", [
                "counts": true,
                "store": store, "day": dayString, "consent": true,
                "conditional": conditional, "items": data
            ], inbox: true)
            let count = result.accepted
            summary = prefix + "\(result.added) new, \(count - result.added) already recorded."
            if lines.count > count { summary += " \(lines.count - count) not confirmed." }
            if count == batch.count {
                let ids = Set(batch.map(\.id))
                items.removeAll { ids.contains($0.id) }
                draft = items.first ?? ScanDraft()
            }
        } catch {
            summary = prefix + "Matching submission unconfirmed. Check connection, date and daily limit."
        }
        details = false
    }

    private func read(_ images: [UIImage], capture: ScanAuthorization) async {
        guard isCurrentUser else { return }
        busy = true
        defer { busy = false }
        let receipt = receiptMode
        do {
            let text = try await Task.detached(priority: .userInitiated) {
                try ScanReader.recognize(images, receipt: receipt)
            }.value
            guard isCurrentUser, !Task.isCancelled else { return }
            if receipt { await parse(text, capture: capture) }
            else if let code = ScanDraft.upc(text) { draft.barcode = code; consent = false }
            else { message = "Center one UPC-A barcode in the photo or type the digits manually." }
        } catch { message = "Could not read the image. Try again or enter the item manually." }
    }
}

private struct ScanCamera: UIViewControllerRepresentable {
    let receipt: Bool
    let finish: ([UIImage]?) -> Void
    func makeCoordinator() -> Delegate { Delegate(finish) }
    func makeUIViewController(context: Context) -> UIViewController {
        if receipt {
            let camera = VNDocumentCameraViewController()
            camera.delegate = context.coordinator
            return camera
        }
        let camera = UIImagePickerController()
        camera.sourceType = .camera
        camera.delegate = context.coordinator
        return camera
    }
    func updateUIViewController(_ controller: UIViewController, context: Context) {}
    final class Delegate: NSObject, VNDocumentCameraViewControllerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let finish: ([UIImage]?) -> Void
        init(_ finish: @escaping ([UIImage]?) -> Void) { self.finish = finish }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            finish((0..<scan.pageCount).map { scan.imageOfPage(at: $0) })
        }
        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { finish(nil) }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) { finish([]) }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { finish(nil) }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            finish([info[.originalImage] as? UIImage].compactMap { $0 })
        }
    }
}

private struct AdLead: Decodable, Identifiable {
    let id, banner, market, product, pack, terms, source_url, starts, checked: String
    let ends: String?
    let cents: Int
}

private struct WeeklyAds: View {
    let account: AccountViewModel
    @State private var rows: [AdLead] = []
    @State private var offset = 0
    @State private var busy = false
    @State private var failed = false
    @State private var selection: AdLead?

    var body: some View {
        List {
            Text("Private leads only. Verify the store, package, UPC and restrictions before using a price. These offers do not affect comparisons.")
                .font(.footnote)
            if failed { Text("Could not load ads. Check your sign-in and refresh.").foregroundStyle(.red) }
            if rows.isEmpty && !busy && !failed { Text("No current ads on this page.") }
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(row.banner) · \(row.market)").font(.subheadline).foregroundStyle(.secondary)
                    Text(row.product).font(.headline)
                    Text("\(Double(row.cents) / 100, format: .currency(code: "USD")) · \(row.pack)").bold()
                    Text(row.terms)
                    Text(row.ends.map { "\(row.starts) through \($0)" } ?? "Dates unconfirmed · checked \(row.checked)")
                        .font(.caption)
                    HStack {
                        if let url = URL(string: row.source_url), url.scheme == "https" {
                            Link("Check source", destination: url)
                        }
                        Spacer()
                        Button("Dismiss", role: .destructive) { selection = row }
                    }.buttonStyle(.borderless)
                }
            }
            HStack {
                Button("Previous") { offset -= 50 }.disabled(offset == 0)
                Spacer()
                Button("Next") { offset += 50 }.disabled(rows.count < 50)
            }.buttonStyle(.borderless)
        }
        .navigationTitle("Weekly ads")
        .toolbar { Button("Refresh") { Task { await load() } } }
        .disabled(busy)
        .overlay { if busy { ProgressView() } }
        .task(id: offset) { await load() }
        .alert(item: $selection) { item in
            Alert(title: Text("Dismiss \(item.product)?"),
                  primaryButton: .destructive(Text("Dismiss")) { Task { await load(item.id) } },
                  secondaryButton: .cancel())
        }
    }

    private func load(_ id: String? = nil) async {
        busy = true
        failed = false
        rows = []
        defer { busy = false }
        do {
            if let id { let _: Bool = try await account.scanRPC("dismiss", ["id": id], ads: true) }
            rows = try await account.scanRPC("list", ["offset": offset], ads: true)
        } catch { failed = true }
    }
}

private struct ReviewPrices: View {
    let account: AccountViewModel
    let setup: ScanSetup
    @State private var published = false
    @State private var rows: [PriceRow] = []
    @State private var offset = 0
    @State private var error = ""
    @State private var busy = false
    @State private var pending: PriceRow?
    @State private var action = ""

    var body: some View {
        List {
            NavigationLink("Receipt matching") { ReceiptInbox(account: account, setup: setup) }
            NavigationLink("Weekly ad leads") { WeeklyAds(account: account) }
            Picker("Prices", selection: $published) {
                Text("Pending").tag(false)
                Text("Published").tag(true)
            }.pickerStyle(.segmented)
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
            if rows.isEmpty && !busy && error.isEmpty {
                ContentUnavailableView("No prices on this page", systemImage: "checkmark.circle")
            }
            ForEach(rows, id: \.id) { row in
                VStack(alignment: .leading, spacing: 12) {
                    row.summary(setup)
                    HStack {
                        if !published && row.conditions == nil {
                            Button("Approve") { action = "approve"; pending = row }
                        }
                        Spacer()
                        Button(published ? "Withdraw" : "Reject", role: .destructive) {
                            action = published ? "withdraw" : "reject"
                            pending = row
                        }
                    }.buttonStyle(.bordered)
                }
            }
            HStack {
                Button("Previous") { offset -= 50 }.disabled(offset == 0)
                Spacer()
                Button("Next") { offset += 50 }.disabled(rows.count < 50)
            }.buttonStyle(.borderless)
        }
        .navigationTitle("Manage prices")
        .toolbar { Button("Refresh") { Task { await reload() } } }
        .disabled(busy)
        .overlay { if busy { ProgressView() } }
        .task(id: "\(published)-\(offset)") { await reload() }
        .onChange(of: published) { offset = 0 }
        .confirmationDialog("\(action.capitalized) \(pending?.product ?? "")?",
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible, presenting: pending) { row in
            Button(action.capitalized, role: action == "approve" ? nil : .destructive) {
                Task { await reload(change: row.id) }
            }
        }
    }

    private func reload(change: String? = nil) async {
        busy = true
        rows = []
        error = ""
        defer { busy = false }
        do {
            if let change { let _: Bool = try await account.scanRPC(action, ["id": change]) }
            rows = try await account.scanRPC(published ? "published" : "queue", ["offset": offset])
        } catch { self.error = "Could not verify prices. Refresh and check access, expiry or package conflicts." }
    }
}

private struct ReceiptInbox: View {
    struct Entry: Decodable, Identifiable {
        let id, store, product, day, barcode, hint: String
        let cents: Int
        let suggestion, deal, companion: String?
        let confirmed_pair: Bool?
        let conditional: Bool
        let upc, title, size, unit: String?
    }
    let account: AccountViewModel
    let setup: ScanSetup
    @State private var rows: [Entry] = []
    @State private var offset = 0
    @State private var error = ""
    @State private var busy = false
    @State private var selection: Entry?
    @State private var draft = ScanDraft()
    @State private var verified = false

    var body: some View {
        List {
            if !error.isEmpty { Text(error) }
            if rows.isEmpty && !busy { Text("No items on this page.") }
            ForEach(rows) { row in
                Button {
                    draft = ScanDraft(product: row.title ?? row.suggestion ?? row.product, barcode: row.upc ?? row.barcode,
                                      size: row.size ?? "", unit: row.unit ?? "ct")
                    verified = false
                    selection = row
                } label: {
                    VStack(alignment: .leading) {
                        Text(row.product + String(format: " $%.2f", Double(row.cents)/100))
                        Text(setup.label(row.store)).font(.caption)
                        if let other = row.companion, !other.isEmpty {
                            Text((row.confirmed_pair == true ? "Confirmed BOGO: " : "BOGO candidate: ") + other + " free").font(.caption)
                        } else if row.cents == 0 { Text("Free item").font(.caption) }
                        Text(row.title ?? row.suggestion.map { "Suggested: " + $0 } ?? "Needs a match").font(.subheadline)
                    }
                }
            }
            if offset > 0 { Button("Previous") { offset -= 50 } }
            if rows.count == 50 { Button("Next") { offset += 50 } }
        }
        .disabled(busy)
        .navigationTitle("Receipt matching")
        .task(id: offset) { await reload() }
        .refreshable { await reload() }
        .sheet(item: $selection) { row in
            NavigationStack {
                Form {
                    Text(setup.label(row.store) + " " + row.day)
                    Text(row.product + " " + row.hint + String(format: " $%.2f", Double(row.cents)/100))
                    if row.conditional { Text(row.deal == "free" || row.deal == "bogo" ? "Promotion only. Excluded from regular prices." : "Possible discount or multi-buy. Dismiss unless verified.").foregroundStyle(.orange) }
                    TextField("Product", text: $draft.product)
                    TextField("UPC", text: $draft.barcode).keyboardType(.numberPad)
                    TextField("Package size", text: $draft.size).keyboardType(.decimalPad)
                    Picker("Unit", selection: $draft.unit) {
                        ForEach(["ct","oz","fl oz","lb","g","kg","ml","l","gal"], id: \.self) { Text($0) }
                    }
                    Toggle("Verified product, package and regular single-item price", isOn: $verified)
                    Button("Confirm match and submit price") { Task { await decide(row, true) } }
                        .disabled(row.cents == 0 || row.deal == "bogo" || !verified || ScanDraft.upc(draft.barcode) == nil || draft.product.isEmpty || draft.size.isEmpty)
                    Button("Dismiss item", role: .destructive) { Task { await decide(row, false) } }
                    Button("Cancel") { selection = nil }
                    Text(error)
                }.disabled(busy).navigationTitle("Check match")
            }.interactiveDismissDisabled(busy)
        }
    }
    private func reload() async {
        busy = true
        defer { busy = false }
        do {
            rows = try await account.scanRPC("inbox", ["offset": offset], inbox: true)
            error = ""
        } catch { self.error = "Unable to load receipt matching." }
    }
    private func decide(_ row: Entry, _ resolve: Bool) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let _: Bool = try await account.scanRPC(resolve ? "resolve" : "dismiss", [
                "id": row.id, "product": draft.product, "upc": ScanDraft.upc(draft.barcode) ?? "",
                "size": draft.size, "unit": draft.unit, "verified": verified
            ], inbox: true)
            selection = nil
            await reload()
        } catch { self.error = "Could not save. Check package, date and duplicate prices." }
    }
}
