import SwiftUI
import Vision
import VisionKit
import PhotosUI
import PDFKit
import ImageIO
import UniformTypeIdentifiers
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
    @State private var importingPDF = false
    @State private var photo: PhotosPickerItem?
    @State private var privateScan = false
    @State private var summary = ""
    @State private var retryRows: [ScanDraft] = []
    @State private var retryConditional = false
    @State private var retryDay = ""

    private var owner: String { account.activeSession.map { String(describing: $0.userID) } ?? "" }
    private var isCurrentUser: Bool { !scanOwner.isEmpty && owner == scanOwner }
    private var intent: ScanAuthorization { ScanAuthorization(user: scanOwner, automatic: receiptMode && !privateScan) }

    var body: some View {
        Form {
            if receiptMode && !summary.isEmpty {
                Section {
                    Label(summary, systemImage: "checkmark.circle.fill")
                        .font(.headline).foregroundStyle(.green)
                        .accessibilityAddTraits(.isHeader)
                }
            }
            capture
            if !receiptMode {
                editor
                if !results.isEmpty {
                    Section("Reviewed prices") {
                        ForEach(results, id: \.store) { $0.summary(setup) }
                    }
                }
                sharing
                Button("Clear barcode", role: .destructive) { draft = ScanDraft(); results = []; store = ""; consent = false }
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
        }
        .onChange(of: store) { consent = false }
        .onChange(of: date) { consent = false }
        .onChange(of: receiptMode) { _, _ in
            summary = ""
            draft = ScanDraft()
            results = []
            store = ""
            date = Date()
            consent = false
            privateScan = false
        }
        .alert("PantryCents", isPresented: Binding(get: { !message.isEmpty }, set: { if !$0 { message = "" } })) {
            if !retryRows.isEmpty {
                Button("Retry upload") {
                    let rows = retryRows
                    Task { await upload(rows, day: retryDay, conditional: retryConditional) }
                }
            }
            Button("OK", role: .cancel) { message = ""; retryRows = [] }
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
        .fileImporter(isPresented: $importingPDF, allowedContentTypes: [.pdf, .plainText, .image]) { result in
            guard case let .success(url) = result, isCurrentUser, receiptMode, !busy else { return }
            let capture = intent
            Task {
                busy = true
                defer { busy = false }
                guard url.startAccessingSecurityScopedResource() else {
                    message = "Could not access that file."
                    return
                }
                defer { url.stopAccessingSecurityScopedResource() }
                guard let bytes = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                      bytes > 0, bytes <= 15000000 else { message = "Choose a receipt under 15 MB."; return }
                summary = ""
                retryRows = []
                let kind = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType
                if kind?.conforms(to: .plainText) == true {
                    guard bytes <= 100000, let text = try? String(contentsOf: url, encoding: .utf8),
                          let receipt = ScanDraft.digitalText(text) else {
                        message = "Choose a plain-text receipt with item prices and a subtotal."
                        return
                    }
                    await parse(receipt, capture: capture)
                    return
                }
                if kind?.conforms(to: .image) == true {
                    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                            kCGImageSourceCreateThumbnailFromImageAlways: true,
                            kCGImageSourceCreateThumbnailWithTransform: true,
                            kCGImageSourceThumbnailMaxPixelSize: 2400
                          ] as CFDictionary) else { message = "Could not read that image."; return }
                    await read([UIImage(cgImage:image)], capture:capture)
                    return
                }
                guard let pdf = PDFDocument(url:url), !pdf.isLocked,
                      (1...8).contains(pdf.pageCount) else {
                    message = "Choose an unlocked receipt PDF up to 8 pages and 15 MB."
                    return
                }
                var images: [UIImage] = []
                for index in 0..<pdf.pageCount {
                    guard let page = pdf.page(at: index) else {
                        message = "Could not read every page."
                        return
                    }
                    images.append(page.thumbnail(of: CGSize(width: 1400, height: 2000), for: .cropBox))
                }
                await read(images, capture: capture)
            }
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

    private var capture: some View {
        Section {
            Picker("Capture", selection: $receiptMode) {
                Text("Receipt").tag(true)
                Text("Barcode").tag(false)
            }.pickerStyle(.segmented)
            if receiptMode {
                VStack(alignment: .leading, spacing: 9) {
                    Image(systemName: "receipt.fill").font(.largeTitle).foregroundStyle(.tint)
                    Text(privateScan ? "Add groceries privately" : "Help PantryCents grow")
                        .font(.title2.bold())
                    Text(privateScan ? "Add recognized items to your grocery list without sharing prices." : "Upload a receipt to help others find local prices and add your favorites to your grocery list automatically.")
                        .font(.subheadline)
                    Text("Include the store, date and prices. Your photo stays on this phone.")
                        .font(.footnote).foregroundStyle(.secondary)
                }.padding(.vertical, 6)
                if !privateScan {
                    Text("Uploading shares eligible item names, prices, store, date, deals and package details for review. Approved prices may be public and remain after account deletion.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Button {
                Task {
                    let capture = intent
                    guard UIImagePickerController.isSourceTypeAvailable(.camera),
                          !receiptMode || VNDocumentCameraViewController.isSupported,
                          await AVCaptureDevice.requestAccess(for: .video) else {
                        message = "Allow camera access in Settings or choose a photo."
                        return
                    }
                    guard isCurrentUser else { return }
                    cameraIntent = capture
                    camera = true
                }
            } label: {
                Label(receiptMode ? (privateScan ? "Scan for my list" : "Scan & upload receipt") : "Photograph barcode", systemImage: "camera.fill")
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.borderedProminent)
            PhotosPicker(selection: $photo, matching: .images) {
                Label(receiptMode && !privateScan ? "Upload from photos" : "Choose a photo", systemImage: "photo")
            }
            if receiptMode {
                Button { importingPDF = true } label: {
                    Label("Import PDF, image or text receipt", systemImage: "doc.text")
                }
                Button(privateScan ? "Switch to price sharing" : "Scan privately instead") { privateScan.toggle() }
                    .font(.footnote)
            }
        }
    }

    private var editor: some View {
        Section {
            Button("Start new item") { draft = ScanDraft() }
            TextField("Product name", text: $draft.product)
            TextField("Barcode (optional)", text: $draft.barcode).keyboardType(.numberPad)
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
                Text("Check the product, package size, date, store and regular price. Exclude coupons, member deals, personal details and multi-item totals.").font(.footnote)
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
        if !draft.barcode.isEmpty && ScanDraft.upc(draft.barcode) == nil { fields.append("correct or clear the optional barcode") }
        if draft.cents == nil { fields.append("price") }
        if (Double(draft.size.replacingOccurrences(of: ",", with: ".")) ?? 0) <= 0 { fields.append("package size") }
        if !fields.isEmpty { return "Needed to submit: " + fields.joined(separator: ", ") + "." }
        return consent ? "Check the product name and package size for invalid characters." : "Turn on sharing below to submit this price."
    }

    private var payload: [String: Any]? {
        draft.contribution(store: store, day: dayString, consent: consent)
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
        guard isCurrentUser, capture.user == scanOwner, !Task.isCancelled,
              let session = account.activeSession else { return }
        let isOrder = DeliveryLine.recognizes(text)
        let orders = isOrder ? DeliveryLine.parse(text) : []
        if isOrder && orders.isEmpty {
            message = "Couldn’t verify this order. Include every page with the item count and subtotal."
            return
        }
        let rows = (isOrder ? orders.map { $0.draft } : ScanDraft.lines(text)).filter { $0.matchingItem != nil }
        guard !rows.isEmpty else { message = "No groceries found. Try a clearer photo."; return }
        let next = ScanDraft.shoppingList(model.listEntries, adding: rows)
        guard next.count <= PantryInput.maxGroceryListItems else {
            message = "Your list is full. Clear checked items and scan again."
            return
        }
        if next != model.listEntries { model.listEntries = next; model.analyze() }
        let synced = await model.syncCloud(session, account.configuration)
        guard isCurrentUser, !Task.isCancelled else { return }
        guard capture.permitsSharing(activeUser: owner, enabled: !privateScan) else {
            summary = synced ? "List updated" : "List saved on device. Sync pending."
            return
        }
        if isOrder {
            guard let root = account.configuration.supabaseURL, account.activeSession?.userID == session.userID else { return }
            var request = URLRequest(url:root.appendingPathComponent("rest/v1/personal_grocery_history"))
            request.httpMethod = "POST"
            request.setValue("application/json",forHTTPHeaderField:"Content-Type")
            request.setValue("Bearer " + session.accessToken,forHTTPHeaderField:"Authorization")
            request.setValue(account.configuration.supabaseAnonKey,forHTTPHeaderField:"apikey")
            request.setValue("resolution=ignore-duplicates,return=minimal",forHTTPHeaderField:"Prefer")
            do {
                request.httpBody = try JSONEncoder().encode(orders)
                let (_,result) = try await URLSession.shared.data(for:request)
                guard (result as? HTTPURLResponse)?.statusCode == 201 else { throw URLError(.badServerResponse) }
                summary = "Upload complete"
            } catch { message = "List updated. Couldn’t save private history. Try importing again." }
            return
        }
        if setup.stores.isEmpty { await connect() }
        guard isCurrentUser, !Task.isCancelled else { return }
        store = ScanDraft.branch(text, labels: Dictionary(uniqueKeysWithValues: setup.stores.map { ($0.id, $0.label) }))
        guard !store.isEmpty, let detected = ScanDraft.receiptDay(text) else {
            message = "Groceries added. Prices weren’t shared because the store or date couldn’t be verified."
            return
        }
        date = detected
        await upload(rows, day: dayString, conditional: ScanDraft.requiresBatchReview(text, rows: rows))
    }

    private func upload(_ rows: [ScanDraft], day: String, conditional: Bool) async {
        guard isCurrentUser, !privateScan, receiptMode, !Task.isCancelled, !rows.isEmpty else { return }
        busy = true
        message = ""
        defer { busy = false }
        do {
            struct Report: Decodable { let accepted: Int }
            let data = rows.compactMap { $0.matchingItem }
            let batch = Array(data.prefix(50))
            let report: Report = try await account.scanRPC("stage", [
                "counts": true, "store": store, "day": day, "consent": true,
                "conditional": conditional, "items": batch
            ], inbox: true)
            guard isCurrentUser, !Task.isCancelled else { return }
            retryRows = []
            guard report.accepted == data.count else {
                message = "Groceries added. Only some prices could be confirmed."
                return
            }
            summary = "Upload complete"
        } catch {
            guard isCurrentUser else { return }
            retryRows = rows
            retryDay = day
            retryConditional = conditional
            message = "Groceries added. Price upload wasn’t confirmed. Check your connection or try again later."
        }
    }

    private func read(_ images: [UIImage], capture: ScanAuthorization) async {
        guard isCurrentUser else { return }
        busy = true
        defer { busy = false }
        let receipt = receiptMode
        summary = ""
        retryRows = []
        do {
            let text = try await Task.detached(priority: .userInitiated) {
                try ScanReader.recognize(images, receipt: receipt)
            }.value
            guard isCurrentUser, !Task.isCancelled else { return }
            if receipt { await parse(text, capture: capture) }
            else if let code = ScanDraft.upc(text) { draft.barcode = code; consent = false }
            else { message = "Center one UPC-A barcode in the photo or type the digits manually." }
        } catch { message = "Could not read the image. Try a clearer photo." }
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
            Text("Private leads only. Verify the store, package and restrictions before using a price. These offers do not affect comparisons.")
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
                    TextField("UPC (optional)", text: $draft.barcode).keyboardType(.numberPad)
                    TextField("Package size", text: $draft.size).keyboardType(.decimalPad)
                    Picker("Unit", selection: $draft.unit) {
                        ForEach(["ct","oz","fl oz","lb","g","kg","ml","l","gal"], id: \.self) { Text($0) }
                    }
                    Toggle("Verified product, package and regular single-item price", isOn: $verified)
                    Button("Confirm match and submit price") { Task { await decide(row, true) } }
                        .disabled(row.cents == 0 || row.deal == "bogo" || !verified || (!draft.barcode.isEmpty && ScanDraft.upc(draft.barcode) == nil) || draft.product.isEmpty || draft.size.isEmpty)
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
