import SwiftUI
import Vision
import VisionKit
import PhotosUI
import AVFoundation

private struct ScanSetup: Decodable {
    struct Store: Decodable, Identifiable { let id, label: String }
    var admin = false
    var stores: [Store] = []
    func label(_ key: String) -> String { stores.first { $0.id == key }?.label ?? key }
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
    func scanRPC<T: Decodable>(_ action: String, _ payload: [String: Any] = [:], ads: Bool = false) async throws -> T {
        guard let session = activeSession, let root = configuration.supabaseURL else {
            throw URLError(.userAuthenticationRequired)
        }
        var request = URLRequest(url: root.appendingPathComponent(ads ? "rest/v1/rpc/weekly_ads" : "rest/v1/rpc/community_scan"),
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
    @State private var camera = false
    @State private var receiptMode = true
    @State private var photo: PhotosPickerItem?
    @State private var pasted = ""

    var body: some View {
        Form {
            capture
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
            if setup.admin {
                NavigationLink("Manage prices") { ReviewPrices(account: account, setup: setup) }
            }
            Button("Clear scans", role: .destructive) {
                draft = ScanDraft()
                items = []
                pasted = ""
                store = ""
                date = Date()
                message = ""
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
        .onChange(of: store) { consent = false }
        .onChange(of: date) { consent = false }
        .alert("PantryCents", isPresented: Binding(get: { !message.isEmpty }, set: { if !$0 { message = "" } })) {
            Button("OK") { message = "" }
        } message: { Text(message) }
        .fullScreenCover(isPresented: $camera) {
            ScanCamera(receipt: receiptMode) { images in
                camera = false
                if let images { Task { await read(images) } }
            }.ignoresSafeArea()
        }
        .onChange(of: photo) { _, choice in
            guard let choice else { return }
            Task {
                busy = true
                defer { photo = nil; busy = false }
                guard let data = try? await choice.loadTransferable(type: Data.self),
                      let image = UIImage(data: data) else { message = "Could not open photo."; return }
                await read([image])
            }
        }
    }

    private var capture: some View {
        Section {
            Picker("Capture", selection: $receiptMode) {
                Text("Receipt").tag(true)
                Text("Barcode").tag(false)
            }.pickerStyle(.segmented)
            Button {
                Task {
                    guard UIImagePickerController.isSourceTypeAvailable(.camera),
                          !receiptMode || VNDocumentCameraViewController.isSupported,
                          await AVCaptureDevice.requestAccess(for: .video) else {
                        message = "Camera unavailable. Allow camera access in Settings, choose a photo or enter items below."
                        return
                    }
                    camera = true
                }
            } label: {
                Label(receiptMode ? "Scan receipt" : "Photograph barcode", systemImage: "camera")
            }
            PhotosPicker(selection: $photo, matching: .images) {
                Label("Choose a photo", systemImage: "photo")
            }
            if receiptMode {
                DisclosureGroup("Enter receipt text") {
                    TextField("One item and price per line", text: $pasted, axis: .vertical)
                    Button("Read items") { parse(pasted); pasted = "" }
                }
            }
        } footer: {
            Text("Images stay on this device. Verify each item. A barcode fills the current item. Start a new item for another product.")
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
                    ForEach(setup.stores) { Text($0.label).tag($0.id) }
                }.pickerStyle(.navigationLink)
                DatePicker("Observed", selection: $date, in: Calendar.current.date(byAdding: .day, value: -6, to: Date())!...Date(), displayedComponents: .date)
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
                if consent && payload == nil { Text("Choose a store and enter a product name, valid UPC-A, price and package size.").foregroundStyle(.orange) }
                Text("Check the product, UPC, package size, date, store and regular price. Exclude coupons, member deals, personal details and multi-item totals.").font(.footnote)
                Toggle("Share this one price for review", isOn: $consent)
                Text("Supabase receives these fields and source. Approved prices are visible to other users. Price records remain separate from your account after deletion.").font(.caption)
                Button("Submit price") { Task { await submit() } }
                    .disabled(payload == nil)
            }
        }
    }

    private var payload: [String: Any]? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return draft.contribution(store: store, day: formatter.string(from: date), consent: consent)
    }

    private func connect() async {
        do { setup = try await account.scanRPC("setup") }
        catch { setup = ScanSetup() }
    }

    private func submit() async {
        guard let payload else { return }
        busy = true
        defer { busy = false; consent = false }
        do {
            let _: Bool = try await account.scanRPC("share", payload)
            message = "Submitted for review."
            items.removeAll { $0.id == draft.id }
            draft = ScanDraft()
        } catch { message = "Could not confirm submission. Check the date, duplicate prices, daily limit (50) and connection." }
    }

    private func lookup() async {
        guard let code = ScanDraft.upc(draft.barcode) else { return }
        busy = true
        defer { busy = false }
        do {
            results = try await account.scanRPC("lookup", ["upc": code])
            if let first = results.first {
                if draft.product.isEmpty { draft.product = first.product }
                draft.size = first.size
                draft.unit = first.unit
            } else { message = "No current price for this UPC. You can enter the product manually." }
        } catch { message = "Lookup unavailable. Check your connection and sign-in." }
    }

    private func parse(_ text: String) {
        let rows = ScanDraft.lines(text)
        guard let first = rows.first else { message = "No priced items found. Try a clearer photo or type the product and price manually."; return }
        items = rows
        draft = first
        store = ""
        date = Date()
    }

    private func read(_ images: [UIImage]) async {
        busy = true
        defer { busy = false }
        let receipt = receiptMode
        do {
            let text = try await Task.detached(priority: .userInitiated) {
                try ScanReader.recognize(images, receipt: receipt)
            }.value
            if receipt { parse(text) }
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
