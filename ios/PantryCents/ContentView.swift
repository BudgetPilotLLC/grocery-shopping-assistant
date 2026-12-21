import CoreLocation
import AuthenticationServices
import GoogleSignIn
import SwiftUI
import UIKit

struct ContentView: View {
    @State private var model = PantryViewModel()
    @State private var account = AccountViewModel()
    @State private var selectedTab: PantryTab = .list
    @State private var restoredUserID: String?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if account.isPasswordRecoveryCodeVerified {
                SignInView(account: account)
            } else if let session = account.activeSession {
                if restoredUserID == session.userID {
                    authenticatedTabs
                } else {
                    RestoringAccountView()
                }
            } else {
                SignInView(account: account)
            }
        }
        .tint(.pantryGreen)
        .task(id: account.activeSession?.userID) {
            await restoreCurrentAccount()
        }
        .task(id: phase) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                await account.renewIfNeeded()
                if let session = account.activeSession, restoredUserID == session.userID {
                    _ = await model.syncCloud(session, account.configuration)
                }
                try? await Task.sleep(for: .seconds(model.syncStatus == nil ? 60 : 12))
            }
        }
        .onChange(of: phase) { _, value in
            if value != .active, let session = account.activeSession, model.needsAutomaticSave(for: session.userID) {
                Task { _ = await model.syncCloud(session, account.configuration) }
            }
        }
        .onOpenURL { url in
            if account.configuration.isGoogleSignInConfigured, GIDSignIn.sharedInstance.handle(url) {
                return
            }
            if account.handlesEmailConfirmationRedirect(url) {
                Task { await account.completeEmailConfirmation(from: url) }
                return
            }
            model.importList(from: url)
            selectedTab = .list
        }
    }

    private var authenticatedTabs: some View {
        TabView(selection: $selectedTab) {
            NavigationStack {
                ListEditorView(model: model)
            }
            .tabItem {
                Label("List", systemImage: "list.bullet.clipboard")
            }
            .tag(PantryTab.list)

            NavigationStack {
                CompareView(model: model, account: account)
            }
            .tabItem {
                Label("Compare", systemImage: "cart")
            }
            .tag(PantryTab.compare)

            NavigationStack {
                StorePlansView(model: model)
            }
            .tabItem {
                Label("Stores", systemImage: "building.2")
            }
            .tag(PantryTab.stores)

            NavigationStack {
                ScanView(model: model, account: account, scanOwner: account.activeSession?.userID ?? "")
            }
            .id(account.activeSession?.userID)
            .tabItem { Label("Scan", systemImage: "barcode.viewfinder") }
            .tag(PantryTab.scan)

            NavigationStack {
                SettingsView(model: model, account: account)
            }
            .tabItem {
                Label("Settings", systemImage: "gearshape")
            }
            .tag(PantryTab.settings)
        }
        .onChange(of: model.zipCode) { _, _ in
            model.analyze()
        }
        .task(id: model.automaticPriceKey + (phase == .active ? "|active" : "|away")) {
            guard phase == .active, model.backendConfiguration.mode == .supabase else { return }
            try? await Task.sleep(for: .milliseconds(650))
            while !Task.isCancelled {
                await model.refreshLivePrices(automatic: true)
                try? await Task.sleep(for: .seconds(300))
            }
        }
        .task(id: model.listEntries) {
            await saveCurrentListAfterDelay()
        }
    }

    @MainActor
    private func restoreCurrentAccount() async {
        guard let session = account.activeSession else {
            restoredUserID = nil
            model.endAccountSession()
            return
        }

        guard restoredUserID != session.userID else { return }
        await model.restoreCloudList(authSession: session, configuration: account.configuration)

        guard account.activeSession?.userID == session.userID else { return }
        restoredUserID = session.userID
    }

    @MainActor
    private func saveCurrentListAfterDelay() async {
        guard let session = account.activeSession,
              restoredUserID == session.userID
        else { return }

        do {
            try await Task.sleep(nanoseconds: 700_000_000)
        } catch {
            return
        }

        guard account.activeSession?.userID == session.userID, model.needsAutomaticSave(for: session.userID) else { return }
        _ = await model.syncCloud(session, account.configuration)
    }
}

private enum PantryTab {
    case scan
    case list
    case compare
    case stores
    case settings
}

private struct SignInView: View {
    @Bindable var account: AccountViewModel

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    Image(systemName: "basket.fill")
                        .font(.system(size: 35, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 76, height: 76)
                        .background(Color.pantryButton.gradient, in: RoundedRectangle(cornerRadius: 24))
                        .accessibilityHidden(true)

                    VStack(spacing: 8) {
                        Text("PantryCents")
                            .font(.largeTitle.weight(.bold))
                        Text("One shopping list, synced across your devices.")
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }

                    VStack(spacing: 12) {
                        if account.usesGoogleWeb || account.configuration.isGoogleSignInConfigured {
                            GoogleSignInControl(action: account.startGoogleSignIn)
                                .disabled(account.isWorking)
                                .opacity(account.isWorking ? 0.55 : 1)
                                .accessibilityLabel("Sign in with Google")
                        }

                        if account.configuration.isAppleSignInConfigured {
                            SignInWithAppleButton(.signIn) { request in
                                account.prepareAppleRequest(request)
                            } onCompletion: { result in
                                Task { await account.handleAppleAuthorization(result) }
                            }
                            .signInWithAppleButtonStyle(.black)
                            .frame(height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .disabled(!account.canStartAppleSignIn)
                            .opacity(account.canStartAppleSignIn ? 1 : 0.55)
                            .accessibilityLabel("Sign in with Apple")
                        }

                        if account.isWorking {
                            ProgressView()
                                .padding(.top, 4)
                        }
                    }
                    .frame(maxWidth: 360)

                    EmailPasswordSignInView(account: account)

                    if let status = account.statusMessage {
                        Label(status, systemImage: "info.circle")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    } else if !account.configuration.isSupabaseClientConfigured {
                        Label("Sign-in setup is incomplete.", systemImage: "exclamationmark.triangle")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }

                    AppInformationFooter()
                }
                .frame(maxWidth: 420)
                .padding(.horizontal, 24)
                .padding(.vertical, 32)
                .frame(maxWidth: .infinity)
            }
            .background(Color(.systemGroupedBackground))
        }
    }
}

private struct GoogleSignInControl: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                GoogleSignInLogo()
                Text("Sign in with Google")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color(.separator), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
    }
}

private struct GoogleSignInLogo: View {
    private static let image: UIImage? = {
        let frameworkBundle = Bundle(for: GIDSignIn.self)
        guard let resourceURL = frameworkBundle.url(
            forResource: "GoogleSignIn_GoogleSignIn",
            withExtension: "bundle"
        ), let resourceBundle = Bundle(url: resourceURL),
              let imageURL = resourceBundle.url(forResource: "google", withExtension: "png") else {
            return nil
        }
        return UIImage(contentsOfFile: imageURL.path)
    }()

    var body: some View {
        Group {
            if let image = Self.image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Text("G")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.blue)
            }
        }
        .frame(width: 20, height: 20)
        .accessibilityHidden(true)
    }
}

private struct EmailPasswordSignInView: View {
    @Bindable var account: AccountViewModel
    @State private var mode: EmailAccountMode = .signIn
    @State private var email = ""
    @State private var password = ""
    @State private var isPasswordVisible = false
    @State private var verificationCode = ""
    @State private var recoveryCode = ""
    @State private var newPassword = ""
    @State private var confirmedPassword = ""
    @State private var isNewPasswordVisible = false

    var body: some View {
        VStack(spacing: 12) {
            if account.configuration.isAppleSignInConfigured || account.usesGoogleWeb || account.configuration.isGoogleSignInConfigured {
                HStack(spacing: 10) {
                    Rectangle()
                        .fill(.separator)
                        .frame(height: 1)
                    Text("or use email")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Rectangle()
                        .fill(.separator)
                        .frame(height: 1)
                }
            }

            if let email = account.pendingEmailVerificationEmail {
                VStack(spacing: 8) {
                    Label("Check your email", systemImage: "envelope.badge")
                        .font(.headline)
                    Text(email)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    TextField("8-digit code", text: $verificationCode)
                        .textContentType(.oneTimeCode)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.center)
                        .font(.title3.monospacedDigit())
                        .padding(12)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                        .onChange(of: verificationCode) { _, value in
                            verificationCode = PantryInput.verificationCode(value)
                        }
                    Button {
                        Task { await account.verifyEmail(code: verificationCode) }
                    } label: {
                        Label("Verify Email", systemImage: "checkmark.shield")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.pantryButton)
                    .disabled(account.isWorking || verificationCode.count != 8)
                    Button {
                        Task { await account.resendEmailVerification() }
                    } label: {
                        Label("Resend verification email", systemImage: "arrow.clockwise")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(account.isWorking)
                    Text("Already have an account? You can sign in without a signup code.")
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                    VStack {
                        Button("Sign In") {
                            verificationCode = ""
                            self.email = email
                            mode = .signIn
                            account.cancelEmailVerification()
                        }
                        Button("Forgot Password?") {
                            verificationCode = ""
                            self.email = email
                            mode = .signIn
                            account.cancelEmailVerification()
                            Task { await account.requestPasswordReset(email: email) }
                        }
                    }
                    .buttonStyle(.borderless)
                    .disabled(account.isWorking)
                    Button("Use a different email") {
                        verificationCode = ""
                        account.cancelEmailVerification()
                    }
                    .font(.subheadline)
                    .disabled(account.isWorking)
                }
                .padding(.vertical, 4)
            } else if let email = account.pendingPasswordRecoveryEmail {
                VStack(spacing: 10) {
                    Label("Reset your password", systemImage: "lock.rotation")
                        .font(.headline)
                    Text(email)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    if account.isPasswordRecoveryCodeVerified {
                        Text("Create a new password with at least 8 characters.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)

                        PasswordEntryField(
                            title: "New password",
                            text: $newPassword,
                            isVisible: $isNewPasswordVisible,
                            contentType: .newPassword
                        )
                        PasswordEntryField(
                            title: "Confirm new password",
                            text: $confirmedPassword,
                            isVisible: $isNewPasswordVisible,
                            contentType: .newPassword
                        )

                        if !confirmedPassword.isEmpty, newPassword != confirmedPassword {
                            Label("Passwords do not match", systemImage: "exclamationmark.circle")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.red)
                        }

                        Button {
                            Task { await account.completePasswordReset(newPassword: newPassword) }
                        } label: {
                            Label("Update Password", systemImage: "checkmark.shield")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.pantryButton)
                        .disabled(
                            account.isWorking
                                || newPassword.count < 8
                                || newPassword != confirmedPassword
                        )
                    } else {
                        Text("Enter the 8-digit code from the password reset email.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        TextField("8-digit code", text: $recoveryCode)
                            .textContentType(.oneTimeCode)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.center)
                            .font(.title3.monospacedDigit())
                            .padding(12)
                            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                            .onChange(of: recoveryCode) { _, value in
                                recoveryCode = PantryInput.verificationCode(value)
                            }
                        Button {
                            Task { await account.verifyPasswordRecovery(code: recoveryCode) }
                        } label: {
                            Label("Verify Reset Code", systemImage: "checkmark.shield")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.pantryButton)
                        .disabled(account.isWorking || recoveryCode.count != 8)
                        Button {
                            Task { await account.resendPasswordReset() }
                        } label: {
                            Label("Resend reset code", systemImage: "arrow.clockwise")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(account.isWorking)
                    }

                    Button("Cancel password reset") {
                        recoveryCode = ""
                        newPassword = ""
                        confirmedPassword = ""
                        isNewPasswordVisible = false
                        account.cancelPasswordRecovery()
                    }
                    .font(.subheadline)
                    .disabled(account.isWorking)
                }
                .padding(.vertical, 4)
            } else {
                Picker("Account action", selection: $mode) {
                    ForEach(EmailAccountMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                TextField("Email address", text: $email)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.emailAddress)
                    .autocorrectionDisabled()
                    .padding(12)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                    .onChange(of: email) { _, value in
                        email = PantryInput.limited(value, to: PantryInput.maxEmailLength)
                    }

                PasswordEntryField(
                    title: "Password",
                    text: $password,
                    isVisible: $isPasswordVisible,
                    contentType: mode == .signIn ? .password : .newPassword
                )

                if mode == .signIn {
                    Button("Forgot Password?") {
                        password = ""
                        isPasswordVisible = false
                        Task { await account.requestPasswordReset(email: email) }
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .disabled(
                        account.isWorking
                            || email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                }

                if mode == .createAccount {
                    Text("By creating an account, you agree to the Terms. Review Privacy below to learn how we sync lists and request prices.")
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Button {
                    Task {
                        switch mode {
                        case .signIn:
                            await account.signInWithEmail(email: email, password: password)
                        case .createAccount:
                            await account.signUpWithEmail(email: email, password: password)
                        }
                        password = ""
                        isPasswordVisible = false
                    }
                } label: {
                    Label(mode.buttonLabel, systemImage: mode == .signIn ? "arrow.right.circle" : "person.badge.plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.pantryButton)
                .disabled(!account.canStartEmailSignIn || email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)
            }
        }
        .frame(maxWidth: 360)
    }
}

private struct PasswordEntryField: View {
    let title: String
    @Binding var text: String
    @Binding var isVisible: Bool
    let contentType: UITextContentType

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if isVisible {
                    TextField(title, text: $text)
                } else {
                    SecureField(title, text: $text)
                }
            }
            .textContentType(contentType)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .onChange(of: text) { _, value in
                text = PantryInput.limited(value, to: PantryInput.maxPasswordLength)
            }

            Button {
                isVisible.toggle()
            } label: {
                Image(systemName: isVisible ? "eye.slash" : "eye")
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel(isVisible ? "Hide password" : "Show password")
        }
        .padding(.horizontal, 12)
        .frame(height: 48)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
    }
}

private enum EmailAccountMode: CaseIterable, Identifiable {
    case signIn
    case createAccount

    var id: Self { self }

    var label: String {
        switch self {
        case .signIn:
            return "Sign In"
        case .createAccount:
            return "Create Account"
        }
    }

    var buttonLabel: String {
        switch self {
        case .signIn:
            return "Sign In with Email"
        case .createAccount:
            return "Create Account"
        }
    }
}

private struct RestoringAccountView: View {
    var body: some View {
        VStack(spacing: 14) {
            ProgressView()
            Text("Loading your grocery list")
                .font(.headline)
            Text("Your account is signed in securely.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
    }
}

private struct ListEditorView: View {
    @Bindable var model: PantryViewModel
    @FocusState private var adding: Bool
    @State private var showArea = false
    @State private var showStores = false
    @State private var confirmSample = false
    @State private var newItemText = ""
    @State private var editingEntry: GroceryListEntry?
    @State private var editingText = ""

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                let total = model.listEntries.count
                let done = model.listEntries.checkedCount
                VStack(alignment: .leading, spacing: 13) {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(total == 0 ? "Plan your trip" : done == total ? "All done!" : "\(total - done) left to get")
                                .font(.system(.title, design: .rounded, weight: .bold))
                            Text(total == 0 ? "Add your first grocery below." : "\(done) of \(total) in your cart")
                                .font(.subheadline)
                        }
                        Spacer()
                        Image(systemName: done == total && total > 0 ? "checkmark.seal.fill" : "basket.fill")
                            .font(.title).foregroundStyle(Color(red: 0.82, green: 0.96, blue: 0.67))
                            .padding(13).background(.white.opacity(0.12), in: Circle())
                            .accessibilityHidden(true)
                    }
                    if total > 0 {
                        ProgressView(value: Double(done), total: Double(total))
                            .tint(Color(red: 0.82, green: 0.96, blue: 0.67))
                            .accessibilityLabel("Shopping progress")
                    }
                    if model.analysis.matchedCount > 0 {
                        Divider().overlay(.white.opacity(0.25))
                        Text("\(model.isDemoPricing ? "Sample" : "Estimate") · \(model.analysis.splitTotal.formattedCurrency) for \(model.analysis.matchedCount) of \(model.analysis.itemCount) items")
                            .font(.subheadline.weight(.medium))
                    }
                }
                .foregroundStyle(.white)
                .padding(20)
                .background(LinearGradient(colors: [Color(red: 0.04, green: 0.25, blue: 0.21), Color(red: 0.10, green: 0.40, blue: 0.31)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 24))

                VStack(alignment: .leading, spacing: 14) {
                    if let sync = model.syncStatus, sync != "Syncing…" {
                        Label(sync, systemImage: "icloud.slash").font(.footnote).foregroundStyle(.secondary)
                    }
                    if let importStatus = model.importStatus {
                        Label(importStatus, systemImage: "square.and.arrow.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.pantryGreen)
                    }

                    AddItemRow(text: $newItemText, focused: $adding, onAdd: addNewItem)

                    if !newItemText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        ProductSearchChoices(
                            query: newItemText,
                            matches: model.productSearchResults(for: newItemText),
                            isLoading: model.isSearchingProducts,
                            onAddGeneric: addNewItem,
                            onAddSize: { item in
                                newItemText = item
                                addNewItem()
                            },
                            onSelect: addSpecificProduct
                        )
                        .task(id: productSearchTaskID) {
                            do {
                                try await Task.sleep(nanoseconds: 1_100_000_000)
                            } catch {
                                return
                            }
                            guard !Task.isCancelled else { return }
                            await model.refreshProductSearch(query: newItemText)
                        }
                    }

                    GroceryChecklist(
                        title: "Need",
                        entries: model.activeEntries,
                        pricing: model.isDemoPricing ? nil : model,
                        emptyTitle: "List is clear",
                        emptyDetail: "Add an item above or import one from Shortcuts.",
                        onToggle: model.toggleListItem,
                        onEdit: startEditing,
                        onDelete: model.deleteListItem
                    )

                    if !model.checkedEntries.isEmpty {
                        GroceryChecklist(
                            title: "Checked",
                            entries: model.checkedEntries,
                            emptyTitle: "",
                            emptyDetail: "",
                            onToggle: model.toggleListItem,
                            onEdit: startEditing,
                            onDelete: model.deleteListItem
                        )

                        HStack {
                            Spacer()
                            Button(role: .destructive) {
                                model.clearCheckedItems()
                            } label: {
                                Label("Clear Checked", systemImage: "trash")
                            }
                            .buttonStyle(.bordered)
                        }
                    }

                }
                .panelStyle()
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("My list")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { adding = false; showArea = true } label: {
                    Image(systemName: "location.circle").font(.title2)
                }.accessibilityLabel("Shopping area, ZIP " + model.zipCode)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { showStores = true } label: { Label("Choose stores", systemImage: "storefront") }
                    Button { confirmSample = true } label: { Label("Load sample list", systemImage: "list.clipboard") }
                } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("List options")
            }
        }
        .alert("Replace your list with sample items?", isPresented: $confirmSample) {
            Button("Replace list", role: .destructive) { model.resetSampleList() }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $showArea) { ShoppingArea(zip: $model.zipCode) }
        .sheet(isPresented: $showStores) {
            NavigationStack {
                ScrollView { StoreTogglePanel(model: model).padding() }
                    .navigationTitle("Stores")
                    .toolbar { Button("Done") { showStores = false } }
            }
        }
        .sheet(item: $editingEntry) { entry in
            EditGroceryItemSheet(
                text: $editingText,
                onCancel: {
                    editingEntry = nil
                },
                onSave: {
                    model.updateListItem(entry, text: editingText)
                    editingEntry = nil
                }
            )
        }
    }

    private func startEditing(_ entry: GroceryListEntry) {
        editingText = entry.text
        editingEntry = entry
    }

    private func addNewItem() {
        model.addListItem(newItemText)
        newItemText = ""
        adding = false
    }

    private func addSpecificProduct(_ result: ProductSearchResult) {
        model.addListItem(result.listItemText)
        newItemText = ""
        adding = false
    }

    private var productSearchTaskID: String {
        [
            newItemText,
            model.zipCode,
            model.selectedStoreList.sorted().joined(separator: ","),
            model.backendConfiguration.mode.rawValue,
            model.backendConfiguration.baseURL,
        ]
        .joined(separator: "|")
    }
}

private struct AddItemRow: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    let onAdd: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            TextField("Add groceries", text: $text)
                .focused(focused)
                .submitLabel(.done)
                .onSubmit(onAdd)
                .textInputAutocapitalization(.words)
                .onChange(of: text) { _, value in
                    text = PantryInput.limited(value, to: PantryInput.maxGroceryItemLength)
                }

            Button(action: onAdd) {
                Image(systemName: "plus.circle.fill")
                    .font(.title2)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityLabel("Add grocery item")
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(.separator.opacity(0.45), lineWidth: 1)
        )
    }
}

private struct ProductSearchChoices: View {
    let query: String
    let matches: [ProductSearchResult]
    let isLoading: Bool
    let onAddGeneric: () -> Void
    let onAddSize: (String) -> Void
    let onSelect: (ProductSearchResult) -> Void

    private func sizeButtons(_ sizes: [String]) -> some View {
        ForEach(sizes, id: \.self) { item in
            Button { onAddSize(item) } label: {
                Label(item.replacingOccurrences(of: "1/2", with: "½"), systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 32)
            }
            .buttonStyle(.bordered)
            .tint(.pantryGreen)
            .accessibilityLabel("Add " + item.replacingOccurrences(of: "1/2", with: "half"))
        }
    }

    private var cleanedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(spacing: 0) {
            let sizes = GroceryParser.grocerySuggestions(cleanedQuery, matches: matches)
            if !sizes.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { sizeButtons(sizes) }.fixedSize(horizontal: true, vertical: false)
                    VStack(spacing: 8) { sizeButtons(sizes) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 6)
            }
            ProductSearchGenericRow(query: cleanedQuery, onAdd: onAddGeneric)

            if isLoading {
                Divider()
                    .padding(.leading, 42)
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Searching stores")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 8)
            }

            ForEach(matches) { match in
                Divider()
                    .padding(.leading, 42)
                ProductSearchProductRow(match: match) {
                    onSelect(match)
                }
            }
        }
        .padding(.top, -4)
    }
}

private struct ProductSearchGenericRow: View {
    let query: String
    let onAdd: () -> Void

    var body: some View {
        Button(action: onAdd) {
            HStack(spacing: 10) {
                Image(systemName: "text.badge.plus")
                    .font(.subheadline)
                    .foregroundStyle(Color.pantryGreen)
                    .frame(width: 32, height: 32)

                VStack(alignment: .leading, spacing: 2) {
                    Text(query)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text("Any brand")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Image(systemName: "plus.circle")
                    .foregroundStyle(Color.pantryGreen)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 8)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add \(query)")
    }
}

private struct ProductSearchProductRow: View {
    let match: ProductSearchResult
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 10) {
                Image(systemName: "barcode.viewfinder")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)

                VStack(alignment: .leading, spacing: 2) {
                    Text(match.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(sourceDetail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                if !match.packageDescription.isEmpty {
                    Text(match.packageDescription)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: 92, alignment: .trailing)
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 8)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add \(match.name)")
    }

    private var sourceDetail: String {
        if let price = match.price {
            return [match.store, match.provider == "pantrycents" ? match.dataSource : (match.dataSource == "promotion" ? "Special" : ""), price.formatted(.currency(code: "USD"))]
                .filter { !$0.isEmpty }
                .joined(separator: " - ")
        }
        if match.dataSource == "product_catalog" {
            return [match.brand, "USDA catalog"]
                .filter { !$0.isEmpty }
                .joined(separator: " - ")
        }
        return match.brand.isEmpty ? "Product catalog" : match.brand
    }
}

@MainActor
private final class ShoppingLocator: NSObject, ObservableObject, @MainActor CLLocationManagerDelegate {
    @Published var looking = false
    @Published var note: String?
    @Published var found: String?
    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()
    private var timeout: Task<Void, Never>?

    func find() {
        guard !looking else { return }
        found = nil
        note = nil
        looking = true
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(25))
            if !Task.isCancelled { self?.finish(nil) }
        }
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        else { request() }
    }
    private func request() {
        guard looking else { return }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways: manager.requestLocation()
        case .notDetermined: break
        default: finish(nil)
        }
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { request() }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) { finish(nil) }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard looking, let point = locations.last, point.horizontalAccuracy >= 0 else { finish(nil); return }
        geocoder.reverseGeocodeLocation(point) { [weak self] results, _ in
            let result = results?.first
            let zip = result?.isoCountryCode == "US" ? result?.postalCode : nil
            Task { @MainActor in self?.finish(zip) }
        }
    }
    private func finish(_ value: String?) {
        guard looking else { return }
        stop()
        if let value, value.prefix(5).count == 5, value.prefix(5).allSatisfy({ $0.isASCII && $0.isNumber }) {
            found = String(value.prefix(5))
            note = "Nearby ZIP found. Check it before saving."
        } else { note = "Couldn’t find a nearby ZIP. Enter it below or allow location in Settings." }
    }
    func stop() {
        looking = false
        timeout?.cancel()
        manager.delegate = nil
        manager.stopUpdatingLocation()
        geocoder.cancelGeocode()
    }
}

private struct ShoppingArea: View {
    @Binding var zip: String
    @State private var draft = ""
    @StateObject private var locator = ShoppingLocator()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button { locator.find() } label: {
                        HStack { Label("Use my location", systemImage: "location.fill")
                            if locator.looking { Spacer(); ProgressView() }
                        }
                    }.disabled(locator.looking)
                    if let note = locator.note { Text(note).font(.footnote) }
                } footer: {
                    Text("Apple looks up a nearby ZIP once. PantryCents saves only the ZIP you confirm.")
                }
                Section("Shopping ZIP") {
                    TextField("5-digit ZIP", text: $draft)
                        .keyboardType(.numberPad).textContentType(.postalCode)
                        .disabled(locator.looking)
                        .onChange(of: draft) { _, value in draft = String(PantryInput.zipCode(value).prefix(5)) }
                }
            }
            .navigationTitle("Shopping area").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { zip = draft; dismiss() }.disabled(draft.count != 5 || draft == "00000" || locator.looking)
                }
            }
            .onAppear { draft = String(zip.prefix(5)) }
            .onChange(of: locator.found) { _, value in if let value { draft = value } }
            .onDisappear { locator.stop() }
        }
    }
}

private struct GroceryChecklist: View {
    let title: String
    let entries: [GroceryListEntry]
    var pricing: PantryViewModel? = nil
    let emptyTitle: String
    let emptyDetail: String
    let onToggle: (GroceryListEntry) -> Void
    let onEdit: (GroceryListEntry) -> Void
    let onDelete: (GroceryListEntry) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(entries.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            Group {
                if entries.isEmpty {
                    EmptyChecklistView(title: emptyTitle, detail: emptyDetail)
                } else {
                    VStack(spacing: 0) {
                        ForEach(entries.indices, id: \.self) { index in
                            let entry = entries[index]
                            GroceryChecklistRow(entry: entry, pricing: pricing) {
                                onToggle(entry)
                            } onEdit: {
                                onEdit(entry)
                            } onDelete: {
                                onDelete(entry)
                            }

                            if index != entries.index(before: entries.endIndex) {
                                Divider()
                                    .padding(.leading, 52)
                            }
                        }
                    }
                }
            }
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(.separator.opacity(0.35), lineWidth: 1)
            )
        }
    }
}

private struct GroceryChecklistRow: View {
    let entry: GroceryListEntry
    let pricing: PantryViewModel?
    let onToggle: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onToggle) {
                Image(systemName: entry.isChecked ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(entry.isChecked ? Color.pantryGreen : .secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(entry.isChecked ? "Mark item needed" : "Mark item checked")

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.text)
                .font(.body)
                .foregroundStyle(entry.isChecked ? .secondary : .primary)
                .strikethrough(entry.isChecked, color: .secondary)
                .lineLimit(2)
                if let pricing {
                    if let match = pricing.analysis.items.first(where: { $0.item.line == entry.text })?.bestOffer {
                        Text("\(match.totalPrice.formattedCurrency) · \(match.offer.store)")
                            .font(.caption.bold()).foregroundStyle(Color.pantryGreen)
                        Text(String(match.packageCount) + " × " + match.offer.packageDescription + " · " + match.offer.notes).font(.caption2).foregroundStyle(.secondary)
                    } else {
                        Text(pricing.zipCode.isEmpty ? "Choose a ZIP for prices" :
                            (pricing.isRefreshingLivePrices ? "Checking prices…" : "Price unavailable"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: onToggle)

            Button(action: onEdit) {
                Image(systemName: "pencil")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Edit item")

            Button(action: onDelete) {
                Image(systemName: "trash")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Delete item")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
    }
}

private struct EditGroceryItemSheet: View {
    @Binding var text: String
    let onCancel: () -> Void
    let onSave: () -> Void

    private var canSave: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text("Item")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                TextField("Item", text: $text, axis: .vertical)
                    .lineLimit(1...3)
                    .submitLabel(.done)
                    .onChange(of: text) { _, value in
                        text = PantryInput.limited(value, to: PantryInput.maxGroceryItemLength)
                    }
                    .padding(10)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(.separator.opacity(0.55), lineWidth: 1)
                    )

                Button(action: onSave) {
                    Label("Save Item", systemImage: "checkmark")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.pantryButton)
                .disabled(!canSave)

                Spacer(minLength: 0)
            }
            .padding()
            .navigationTitle("Edit Item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
            }
        }
        .presentationDetents([.height(240)])
    }
}

private struct EmptyChecklistView: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "checkmark.circle")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text(title)
                .font(.subheadline.weight(.semibold))
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
    }
}

private struct ReceiptHistory: View {
    @Bindable var model: PantryViewModel
    @State private var filter = ""

    var body: some View {
        DisclosureGroup("Past receipt prices", isExpanded: $model.showHistory) {
            if model.loadingHistory { ProgressView("Checking prices…") }
            if !model.historyError.isEmpty {
                Text(model.historyError)
                Button("Try again") { Task { await model.loadHistory() } }
            }
            if !model.deliveries.isEmpty {
                Text("My delivery history · " + model.zipCode).font(.headline)
                Text("Private purchases, excluded from comparisons.").font(.caption)
                TextField("Find a previous purchase", text: $filter).textFieldStyle(.roundedBorder)
                LazyVStack(alignment:.leading) {
                    ForEach(Array(model.deliveries.enumerated()),id: \.offset) { _, line in
                        if filter.isEmpty || line.product.localizedCaseInsensitiveContains(filter) {
                            Text(line.product + " · " + line.pack).font(.subheadline)
                            Text(line.banner + " · " + line.purchased).font(.caption)
                            if !line.checkedPrice { Text("Check package or price").font(.caption) }
                            Text((Double(line.unit_cents)/100).formatted(.currency(code:"USD")) + " per " + line.basis).font(.caption.bold())
                            Divider()
                        }
                    }
                }
            }
            Text("Estimates from the last 30 days. Excluded from totals and savings.")
                .font(.footnote)
            if model.history.isEmpty && model.historyError.isEmpty && !model.loadingHistory { Text("No past in-store prices for these stores.") }
            ForEach(Array(model.history.prefix(30).enumerated()), id: \.offset) { _, row in
                VStack(alignment: .leading) {
                    Text(row.product_name + " · " + row.package_qty.formatted() + " " + row.package_unit)
                    Text(row.banner + " · " + String(row.captured_at.prefix(10)) + " · " + row.price.formatted(.currency(code: "USD")))
                        .font(.caption)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task(id: model.zipCode + (model.showHistory ? "open" : "closed")) {
            await model.loadHistory()
        }
    }
}

private struct PlanningPrices: View {
    @Bindable var model: PantryViewModel
    @State private var search = ""
    var body: some View {
        let orders = GroceryBudget.recent(model.deliveries)
        let lines = GroceryBudget.quotes(model.activeEntries, orders: orders, region: model.regional)
        let active = Set(model.activeEntries.map { GroceryBudget.key($0.text) })
        VStack(alignment:.leading, spacing:12) {
            if !lines.isEmpty {
                Text("Planning subtotal").font(.headline)
                Text((Double(lines.reduce(0) { $0 + $1.cents }) / 100).formattedCurrency).font(.title.bold())
                Text(String(lines.count) + " of " + String(model.activeEntries.count) + " items · past purchases or regional averages. Excludes unmatched items, fees and tax.").font(.footnote)
                DisclosureGroup("See price breakdown") {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        HStack {
                            VStack(alignment:.leading) {
                                Text(line.item)
                                Text(line.source).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text((Double(line.cents)/100).formattedCurrency)
                        }.padding(.vertical,4)
                    }
                }
            }
            if !orders.isEmpty {
                Text("Buy again").font(.headline)
                Text("Your last price per package. Today's price may differ.").font(.caption)
                TextField("Search your purchases",text:$search).textFieldStyle(.roundedBorder)
                ForEach(Array(orders.filter { search.isEmpty || $0.product.localizedCaseInsensitiveContains(search) }.prefix(5).enumerated()),id: \.offset) { _, order in
                    let item = order.product + " " + order.pack
                    let added = active.contains(GroceryBudget.key(item))
                    HStack {
                        VStack(alignment:.leading) {
                            Text(item).font(.subheadline)
                            Text(order.banner + " · " + order.purchased).font(.caption)
                        }
                        Spacer()
                        Text((Double(order.unit_cents)/100).formattedCurrency).monospacedDigit()
                        Button { model.addListItem(item) } label: {
                            Image(systemName: added ? "checkmark.circle.fill" : "plus.circle.fill").font(.title2).frame(width:44,height:44)
                        }.disabled(added || model.listEntries.count >= PantryInput.maxGroceryListItems || item.count > PantryInput.maxGroceryItemLength)
                        .accessibilityLabel((added ? "On list " : "Add ") + item)
                    }
                }
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
        .padding().background(.thinMaterial,in:RoundedRectangle(cornerRadius:16))
    }
}

private struct RegionalGuide: View {
    let rows: [RegionEstimate]
    @State private var query = ""
    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 10) {
                Text("USDA Southeast advertised averages · " + (rows.first?.reported ?? ""))
                    .font(.caption.bold())
                Text("Regional estimates only. Excluded from store totals and savings.")
                    .font(.footnote).foregroundStyle(.secondary)
                TextField("Filter produce and groceries", text: $query)
                    .textFieldStyle(.roundedBorder)
                ForEach(rows.filter { query.isEmpty || $0.label.localizedCaseInsensitiveContains(query) }) { row in
                    HStack {
                        Text(row.label).font(.subheadline)
                        Spacer()
                        Text((Double(row.cents)/100).formattedCurrency).monospacedDigit()
                    }
                }
                Link("USDA Market News · Report 3324", destination: URL(string:"https://mymarketnews.ams.usda.gov/viewReport/3324")!)
            }.padding(.top, 8)
        } label: {
            Label("Regional price guide", systemImage:"chart.bar").font(.headline)
        }.padding().background(.thinMaterial, in: RoundedRectangle(cornerRadius:16))
    }
}

private struct CompareView: View {
    @Bindable var model: PantryViewModel
    let account: AccountViewModel

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if !model.isDemoPricing { LivePricePanel(model: model) }
                if !model.isDemoPricing {
                    if !model.deliveries.isEmpty || !GroceryBudget.quotes(model.activeEntries, orders: [], region: model.regional).isEmpty {
                        PlanningPrices(model:model)
                    }
                    ReceiptHistory(model: model)
                }
                if !model.isDemoPricing && !model.regional.isEmpty { RegionalGuide(rows: model.regional) }
                Button(model.comparingBasket ? "Checking…" : "Check basket total") {
                    Task {
                        await model.compareBasket(session: account.activeSession, configuration: account.configuration)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.pantryButton)
                .disabled(model.comparingBasket || model.isRefreshingLivePrices || model.analysis.matchedCount == 0)
                if let message = model.comparisonMessage {
                    Text(message).font(.footnote)
                } else if model.analysis.cloudCompared {
                    Text("Basket checked using loaded prices. Travel and taxes excluded.").font(.footnote)
                }
                SummaryStrip(analysis: model.analysis, demo: model.isDemoPricing)

                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(title: "Cheapest By Item", systemImage: "tag")

                    if model.analysis.items.isEmpty {
                        EmptyStateView(
                            title: "No grocery items yet",
                            detail: "Add a few lines on the List tab, then analyze the basket."
                        )
                    } else {
                        LazyVStack(spacing: 10) {
                            ForEach(model.analysis.items) { item in
                                ItemMatchCard(item: item)
                            }
                        }
                    }
                }
                .panelStyle()

                if !model.analysis.missing.isEmpty {
                    MissingPanel(missing: model.analysis.missing)
                }
            }
            .padding()
        }
        .navigationTitle("Compare")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ShareLink(item: model.shareSummary()) {
                Image(systemName: "square.and.arrow.up")
            }
            .accessibilityLabel("Share grocery plan")
        }
    }
}

private struct LivePricePanel: View {
    @Bindable var model: PantryViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                SectionHeader(title: "Live Prices", systemImage: "antenna.radiowaves.left.and.right")
                Spacer(minLength: 8)
                Button {
                    Task { await model.refreshLivePrices() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderedProminent)
                .tint(.pantryButton)
                .disabled(
                    model.isRefreshingLivePrices
                        || model.activeEntries.isEmpty
                        || !model.backendConfiguration.isBackendReady
                )
            }

            if model.isRefreshingLivePrices {
                ProgressView()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let status = model.livePriceStatus {
                Label(status, systemImage: "info.circle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            } else if let refreshedAt = model.lastLivePriceRefreshAt {
                Text("Updated \(refreshedAt.formatted(date: .omitted, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .panelStyle()
    }
}

private struct StorePlansView: View {
    @Bindable var model: PantryViewModel

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                StoreTogglePanel(model: model)
                if !model.isDemoPricing {
                    if model.branches.isEmpty {
                        Text(model.zipCode.isEmpty ? "Choose a shopping ZIP on your list to find stores." :
                            (model.isRefreshingLivePrices ? "Finding stores…" : "No local branches loaded for this ZIP. Kroger availability varies."))
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Shopping locations").font(.headline)
                            Text("Your ZIP comes first. Tap an address to switch branches in this market.")
                                .font(.footnote).foregroundStyle(.secondary)
                            ForEach(model.selectedStoreList, id: \.self) { banner in
                                if let current = model.chosenBranch(banner) {
                                    Menu {
                                        ForEach(model.branches.filter { $0.banner == banner }) { branch in
                                            Button { model.choose(branch) } label: {
                                                if branch == current { Label(branch.address, systemImage: "checkmark") }
                                                else { Text(branch.address) }
                                            }
                                        }
                                    } label: {
                                        HStack {
                                            VStack(alignment: .leading) {
                                                Text(banner).font(.subheadline.bold())
                                                Text(current.address).font(.caption).foregroundStyle(.secondary)
                                            }
                                            Spacer()
                                            Image(systemName: "chevron.up.chevron.down")
                                        }.multilineTextAlignment(.leading)
                                    }
                                }
                            }
                            if model.selectedStoreList.contains("Kroger") {
                                Text("Kroger checks its own availability by ZIP.").font(.caption)
                            }
                        }.panelStyle()
                    }
                }

                LazyVStack(spacing: 12) {
                    ForEach(model.analysis.storeTotals) { plan in
                        StorePlanCard(plan: plan)
                    }
                }
            }
            .padding()
        }
        .navigationTitle("Store Plans")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ShareLink(item: model.shareSummary()) {
                Image(systemName: "square.and.arrow.up")
            }
            .accessibilityLabel("Share grocery plan")
        }
    }
}

private struct SettingsView: View {
    @Bindable var model: PantryViewModel
    @Bindable var account: AccountViewModel

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                AccountPanel(account: account)

                VStack(alignment: .leading, spacing: 14) {
                    SectionHeader(title: "Pricing", systemImage: "point.3.connected.trianglepath.dotted")

                    Picker("Mode", selection: $model.backendConfiguration.mode) {
                        ForEach(ConnectionMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    Text("Lists sync through Supabase. Local prices update as you edit your list. Coverage varies by store. Demo uses sample prices only.")
                        .font(.footnote)

                }
                .panelStyle()

                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(title: model.isDemoPricing ? "Demo catalog" : "Live pricing", systemImage: "shippingbox")
                    if model.isDemoPricing { SettingStatusRow(title: "Products", value: "\(model.catalog.count)") }
                    else { SettingStatusRow(title: "Local branches", value: String(model.branches.count)) }
                    SettingStatusRow(title: "Stores", value: "\(model.availableStores.count)")
                    SettingStatusRow(title: "Mode", value: model.backendConfiguration.mode.label)
                }
                .panelStyle()

                AppInformationPanel()
            }
            .padding()
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct AppInformationFooter: View {
    var body: some View {
        HStack(spacing: 18) {
            ForEach(AppInformationPage.allCases) { page in
                NavigationLink(page.linkTitle) {
                    AppInformationView(page: page)
                }
            }
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(Color.pantryGreen)
        .padding(.top, 8)
        .accessibilityElement(children: .contain)
    }
}

private struct AppInformationPanel: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "Information", systemImage: "info.circle")
                .padding(.bottom, 6)

            ForEach(Array(AppInformationPage.allCases.enumerated()), id: \.element.id) { index, page in
                NavigationLink {
                    AppInformationView(page: page)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: page.systemImage)
                            .foregroundStyle(Color.pantryGreen)
                            .frame(width: 24)
                        Text(page.title)
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: 46)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if index < AppInformationPage.allCases.count - 1 {
                    Divider()
                        .padding(.leading, 36)
                }
            }
        }
        .panelStyle()
    }
}

private struct AppInformationView: View {
    let page: AppInformationPage

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("EDGE BUSINESS VENTURES LLC")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.pantryGreen)
                    Text(page.lede)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if let updated = page.updated {
                        Text(updated)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                ForEach(page.sections) { section in
                    VStack(alignment: .leading, spacing: 7) {
                        Text(section.title)
                            .font(.headline)
                        Text(section.body)
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Link("Email PantryCents support", destination: URL(string: "mailto:support@edgebusinessventures.com")!)
            }
            .frame(maxWidth: 720, alignment: .leading)
            .padding()
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(page.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct AppInformationSection: Identifiable {
    let title: String
    let body: String

    var id: String { title }
}

private enum AppInformationPage: String, CaseIterable, Identifiable {
    case about
    case privacy
    case support
    case terms

    var id: String { rawValue }

    var linkTitle: String {
        switch self {
        case .about: "About"
        case .privacy: "Privacy"
        case .support: "Support"
        case .terms: "Terms"
        }
    }

    var title: String {
        switch self {
        case .about: "About PantryCents"
        case .privacy: "Privacy Policy"
        case .support: "Support"
        case .terms: "Terms and Conditions"
        }
    }

    var systemImage: String {
        switch self {
        case .about: "info.circle"
        case .privacy: "hand.raised"
        case .support: "questionmark.circle"
        case .terms: "doc.text"
        }
    }

    var lede: String {
        switch self {
        case .about:
            "PantryCents is a grocery planning app for private shopping lists, product comparison, and clearer store-by-store decisions."
        case .privacy:
            "This policy explains the information PantryCents uses and the choices available to account holders."
        case .support:
            "These steps cover the most common account, list sync, and product search questions during development."
        case .terms:
            "These terms apply to the PantryCents beta."
        }
    }

    var updated: String? {
        switch self {
        case .privacy, .terms: "Effective December 18, 2026"
        default: nil
        }
    }

    var sections: [AppInformationSection] {
        switch self {
        case .about:
            [
                .init(title: "What It Does", body: "Your grocery list can stay synchronized across supported devices. When provider data is available, PantryCents can use your item names, selected stores, and shopping ZIP code to find relevant products and estimate basket totals."),
                .init(title: "What It Is Not", body: "PantryCents is not a grocery store, delivery service, nutrition provider, or checkout provider. Confirm prices, package sizes, inventory, and availability with the retailer before purchasing."),
                .init(title: "Company", body: "PantryCents is developed by Edge Business Ventures LLC and is currently in active development.")
            ]
        case .privacy:
            [
                .init(title: "Your account and list", body: "Edge Business Ventures LLC operates PantryCents. When you register or sign in, Supabase processes your email, password or verification code and account ID to authenticate you and recover access. We use your account ID to sync list text, item order, checked status and update times between devices. Keep sensitive details out of grocery entries."),
                .init(title: "Local storage and live prices", body: "Apple and Google can authenticate you through Supabase. If you choose Use my location, Apple resolves your location to a nearby ZIP. We keep only the shopping ZIP you confirm. The app keeps list data, session information and shopping preferences on your device. In live mode, adding items or changing your area or stores automatically checks prices through Supabase. We send the ZIP to Kroger to locate a store and product terms and a store identifier to find offers. We do not send your account email to Kroger for these searches. Supabase can also process basket items and offers to calculate totals."),
                .init(title: "Scans and optional price sharing", body: "Photos and full receipt images stay on your device. Receipt photos are processed locally. Adding a product to your list syncs its name. A UPC lookup sends the code to Supabase, including in Demo. Each receipt upload adds recognized groceries to your synced list and shares eligible prices. Choose Scan privately instead to add groceries without sharing prices. Shared purchase details can include product names, prices, store, date, source, promotion details, barcodes and package sizes. Incomplete items and possible promotions go to a private review queue. Approved prices may be shown to other users. Supabase authenticates submissions and keeps a separate daily submission count until account deletion. Shared price records and product matches are stored separately from your account and can remain after deletion. Keep personal and payment details out of scans. Contact support with the store, date and product to request a correction."),
                .init(title: "Your choices", body: "Choose Demo in Settings to use sample prices. This stops new live price searches but does not turn off account sync. You can change your ZIP, edit your list, sign out and choose whether to share a list or follow a store link. Anyone you share a list with may keep a copy."),
                .init(title: "Security and diagnostics", body: "We use HTTPS and account access controls to protect cloud lists. Supabase may log IP addresses, request URLs including search terms and ZIP codes, timestamps and errors for security and troubleshooting. GitHub Pages logs visitor IP addresses for site security. Apple handles TestFlight distribution and may share tester details, usage, crashes and feedback you submit, including screenshots, with us to improve the beta."),
                .init(title: "Service providers and links", body: "We use providers to run and protect the service and expect them to safeguard the data they handle for us. We do not sell personal information or use it for cross-app advertising. Retailers apply their own privacy policies when you open links. Affiliate links may identify the referral and earn us a commission. We do not ask for retailer passwords."),
                .init(title: "Retention and deletion", body: "We keep your account while active and your synced list until you change it or delete the account. In Settings, under Account, choose Delete account and confirm to permanently delete your account and owned cloud lists. Signing out or removing the app alone leaves cloud data intact. Remove local copies on other devices separately. Logs and backups may persist until they rotate. We retain support records as needed to resolve requests, protect the service or meet legal obligations."),
                .init(title: "Children and changes", body: "PantryCents is intended for people aged 13 and older. If you believe a child under 13 supplied personal information, contact us so we can investigate and remove it. We post updates here with a new date and will give notice of material changes before they take effect."),
                .init(title: "Privacy requests", body: "For access, correction, portability, withdrawal of consent or deletion help, email support@edgebusinessventures.com. We may verify your identity first. Never include passwords, codes or private lists.")
            ]
        case .support:
            [
                .init(title: "Account Codes", body: "Use the newest 8-digit code sent to your email. Check spam and grouped email threads before requesting a fresh code. Older codes stop working after a newer one is issued."),
                .init(title: "List Is Not Syncing", body: "Use the same PantryCents account on both devices. Lists sync automatically while the app is open. Reconnect to retry pending changes."),
                .init(title: "Product or Price Is Missing", body: "Add a shopping ZIP and select the stores to compare. Results depend on provider access, location coverage, inventory, and service availability. Missing results do not prove the product is unavailable in the store."),
                .init(title: "Receipt scanning", body: "Include the store header, purchase date and item prices. Scan and upload to add groceries and share eligible prices. Choose Scan privately instead to add groceries only. Repeated items already on the list are skipped. If you see an unexpected price, tell us the store, date and item without sending your receipt or payment details."),
                .init(title: "Report a Problem", body: "For help with PantryCents, email support@edgebusinessventures.com. Include device type, the action attempted, and exact error text. Never send a password, verification code, API key, or access token.")
            ]
        case .terms:
            [
                .init(title: "Using PantryCents", body: "These terms govern your use of the PantryCents beta provided by Edge Business Ventures LLC. By creating an account, you agree to them. You must be at least 13 and have permission from a parent or guardian if you are below the age of majority. If you disagree, do not use the service."),
                .init(title: "Accounts and conduct", body: "Use an email you control and protect your device and codes. Report suspected unauthorized use promptly. Do not access another person's account, bypass limits, interfere with systems, submit unlawful material or extract restricted retailer data."),
                .init(title: "Price estimates", body: "PantryCents helps plan grocery purchases. Demo uses fictional examples. Live results cover supported stores only. A partial subtotal excludes unmatched items. Product matches, sizes, availability, loyalty offers and prices can change or be incorrect. Estimates may exclude tax, travel, fees and substitutions. Verify the product, allergens and checkout price with the retailer. We cannot guarantee savings."),
                .init(title: "Retailers and commissions", body: "Retailers handle purchases, fulfillment, returns and refunds under their own terms. We may earn a commission from qualifying links. As an Amazon Associate, Edge Business Ventures LLC earns from qualifying purchases."),
                .init(title: "Your content and our software", body: "You keep your rights to your lists and allow us to store, sync and process them to provide the features you use. Only submit content you have permission to use. Edge Business Ventures LLC and its licensors own the app and original materials. You may use the service for personal grocery planning subject to these terms and applicable Apple terms."),
                .init(title: "Community prices", body: "Only share price information you have permission to submit. Keep personal, payment and loyalty account information out of scans. Check that receipts are suitable before choosing to upload. Discounted items can be submitted for private matching. Never report a promotional or multi-item total as a regular single-package price. You allow Edge Business Ventures LLC to review, match, retain and display submitted price facts to operate PantryCents. We may reject or withdraw reports. Verify prices at checkout."),
                .init(title: "Beta availability and ending use", body: "Features may change or stop working, and beta data may be lost. Keep a separate copy of important lists. We may restrict access to address abuse, security risks or legal obligations. You can stop using the service at any time. To remove your cloud account and owned lists, confirm Delete account under Settings, Account. See the Privacy Policy for retention details."),
                .init(title: "Warranties and rights", body: "We provide the beta as available without promising uninterrupted operation, accuracy or fitness for a particular purpose. To the extent permitted by law, we disclaim implied warranties and exclude liability for indirect or consequential losses. These terms preserve all consumer rights, remedies and liabilities that applicable law does not allow us to exclude."),
                .init(title: "Changes and questions", body: "We will post updated terms with a new date and give notice of material changes before they apply. If you disagree, stop using the service. For questions or to resolve an issue, email support@edgebusinessventures.com.")
            ]
        }
    }
}

private struct AccountPanel: View {
    @Bindable var account: AccountViewModel
    @State private var confirmDeletion = false
    @State private var changingPassword = false
    @State private var replacement = ""
    @State private var repeated = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: "Account", systemImage: "person.crop.circle.badge.checkmark")

            HStack(spacing: 10) {
                Image(systemName: account.isSignedIn ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(account.isSignedIn ? Color.pantryGreen : .secondary)
                    .frame(width: 30, height: 30)

                VStack(alignment: .leading, spacing: 2) {
                    Text(account.accountStatus)
                        .font(.subheadline.weight(.semibold))
                    Text(account.accountDetail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                if account.isWorking {
                    ProgressView()
                }
            }



            if account.isSignedIn {
                DisclosureGroup("Change password", isExpanded: $changingPassword) {
                    SecureField("New password", text: $replacement).textContentType(.newPassword)
                    SecureField("Repeat new password", text: $repeated).textContentType(.newPassword)
                    Button("Update password") {
                        let password = replacement
                        replacement = ""
                        repeated = ""
                        Task { await account.changePassword(password) }
                    }
                    .disabled(account.isWorking || !PantryInput.isValidPassword(replacement) || replacement != repeated)
                }
                Button("Delete account", role: .destructive) { confirmDeletion = true }
                    .disabled(account.isWorking)
                    .alert("Permanently delete account?", isPresented: $confirmDeletion) {
                        Button("Cancel", role: .cancel) {}
                        Button("Delete account", role: .destructive) { Task { await account.deleteAccount() } }
                    } message: {
                        Text("This permanently removes \(account.accountDetail) and all lists you own, including shared lists. Sign in again first if more than 10 minutes have passed.")
                    }
                Button(role: .destructive) {
                    account.signOut()
                } label: {
                    Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
                        .frame(maxWidth: .infinity)
                }
                .disabled(account.isWorking)
                .buttonStyle(.bordered)
            }

            if let status = account.statusMessage {
                Label(status, systemImage: "info.circle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .panelStyle()
    }
}

private struct EndpointRow: View {
    let title: String
    let url: URL

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(url.absoluteString)
                .font(.caption.monospaced())
                .lineLimit(2)
                .textSelection(.enabled)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct SettingStatusRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.trailing)
        }
    }
}

private struct SummaryStrip: View {
    let analysis: BasketAnalysis
    let demo: Bool

    var body: some View {
        if analysis.itemCount == 0 {
            Label("Add groceries to start comparing prices.", systemImage: "basket")
                .font(.subheadline)
        } else if demo {
            Label("Demo prices only · Sample catalog", systemImage: "info.circle")
        } else if analysis.matchedCount == 0 {
            Text(analysis.zip.isEmpty ? "Tap the location icon on your list to choose a ZIP." : "Prices update automatically. No matches yet.").font(.footnote)
        }
        if analysis.matchedCount > 0 {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                let partial = analysis.matchedCount < analysis.itemCount
                MetricTile(title: partial ? "Partial subtotal" : (demo ? "Split basket" : "Basket estimate"),
                           value: analysis.splitTotal.formattedCurrency)
                MetricTile(title: "Matched", value: "\(analysis.matchedCount) / \(analysis.itemCount)")
                if demo || analysis.cheapestSingleStore != nil {
                    MetricTile(title: "Single store",
                               value: analysis.cheapestSingleStore.map { "\($0.total.formattedCurrency) \($0.store)" } ?? "—")
                    if let average = analysis.averagePricePerServing {
                        MetricTile(title: "Avg per serving", value: average.formattedCurrency)
                    }
                }
            }
            if !demo {
                Text(analysis.items.contains { GroceryParser.tokenize($0.item.name).contains("milk") && $0.item.unit == "gal" } ? "Milk defaults to a gallon unless you specify a size. Confirm specials at checkout." : "Only matched items are included. Confirm specials at checkout.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let savings = analysis.splitSavings {
                Text(savings > 0 ? "Save \(savings.formattedCurrency) by splitting the basket" : "One store matches the split price")
                    .font(.subheadline.weight(.semibold))
            } else if analysis.matchedCount > 0 {
                Text("Savings need a complete single-store price.").font(.footnote)
            }
        }
    }
}

private struct MetricTile: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline.weight(.semibold))
                .lineLimit(2)
                .minimumScaleFactor(0.72)
        }
        .frame(maxWidth: .infinity, minHeight: 72, alignment: .topLeading)
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct StoreTogglePanel: View {
    @Bindable var model: PantryViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: model.isDemoPricing ? "Demo stores" : "Stores to compare", systemImage: "slider.horizontal.3")

            if model.availableStores.count == 1, let store = model.availableStores.first {
                Label(store, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Color.pantryGreen)
            } else {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(model.availableStores, id: \.self) { store in
                        Button {
                            model.toggleStore(store)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: model.selectedStoreList.contains(store) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(model.selectedStoreList.contains(store) ? Color.pantryGreen : .secondary)
                                Circle()
                                    .fill(store.color)
                                    .frame(width: 9, height: 9)
                                Text(store == "Amazon Fresh" ? "Amazon Fresh · Delivery" : store)
                                    .font(.subheadline)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                Spacer(minLength: 0)
                            }
                            .frame(maxWidth: .infinity, minHeight: 38)
                        }
                        .buttonStyle(.bordered)
                        .disabled(model.availableStores.count > 1 && model.selectedStoreList.count == 1 && model.selectedStoreList.contains(store))
                        .tint(model.selectedStoreList.contains(store) ? .pantryGreen : .secondary)
                    }
                }
            }
        }
        .panelStyle()
    }
}

private struct ItemMatchCard: View {
    let item: ItemAnalysis

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.item.name.capitalized)
                        .font(.headline)
                    Text(item.item.quantityLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                if let bestOffer = item.bestOffer {
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(bestOffer.totalPrice.formattedCurrency)
                            .font(.headline.weight(.semibold))
                        Text(bestOffer.offer.store)
                            .font(.caption)
                            .foregroundStyle(.primary)
                    }
                } else {
                    Text("Price unavailable")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.red)
                }
            }

            if let bestOffer = item.bestOffer {
                Divider()
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(bestOffer.offer.product)
                            .font(.subheadline.weight(.medium))
                        HStack(spacing: 6) {
                            Text(bestOffer.offer.packageDescription)
                                .lineLimit(1)
                            if bestOffer.offer.notes == "Live provider price" {
                                Label("Live", systemImage: "bolt.fill")
                                    .foregroundStyle(Color.pantryGreen)
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        if bestOffer.offer.notes != "Live provider price" && !bestOffer.offer.isSample { Text(bestOffer.offer.notes).font(.caption).foregroundStyle(.secondary) }
                        if bestOffer.packageCount > 1 {
                            Text("\(bestOffer.packageCount) packages")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Spacer(minLength: 8)

                    VStack(alignment: .trailing, spacing: 8) {
                        if let serving = bestOffer.pricePerServing {
                            Text("\(serving.formattedCurrency) / serving")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        PurchaseLinkButton(link: bestOffer.purchaseLink)
                    }
                }
            } else {
                Text("No price available. Try a different name or package size.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(.separator.opacity(0.45), lineWidth: 1)
        )
    }
}

private struct PurchaseLinkButton: View {
    let link: PurchaseLink?

    var body: some View {
        if let link {
            Link(destination: link.url) {
                Label(link.type == .affiliate ? "Shop" : "View", systemImage: "arrow.up.forward")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .buttonStyle(.bordered)
            .tint(.pantryGreen)
        } else {
            Text("No link")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

private struct StorePlanCard: View {
    let plan: StorePlan

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(plan.store.color)
                            .frame(width: 10, height: 10)
                        Text(plan.store)
                            .font(.headline)
                    }
                    Text(plan.missingCount == 0 ? "\(plan.matchedCount) matched" : "\(plan.missingCount) missing")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                Text(plan.matchedCount == 0 ? "—" : (plan.missingCount > 0 ? "Subtotal " : "") + plan.total.formattedCurrency)
                    .font(.title3.weight(.semibold))
            }

            Divider()

            if plan.items.isEmpty {
                Text("No prices available")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(plan.items) { item in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading) {
                            Text(item.itemName.capitalized).font(.subheadline)
                            if !item.match.offer.isSample { Text(item.match.offer.notes).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        Text(item.match.totalPrice.formattedCurrency)
                            .font(.subheadline.weight(.semibold))
                    }
                }
            }
        }
        .padding(14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(.separator.opacity(0.45), lineWidth: 1)
        )
    }
}

private struct MissingPanel: View {
    let missing: [ItemAnalysis]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Missing", systemImage: "exclamationmark.triangle")

            FlowLayout(spacing: 8) {
                ForEach(missing) { item in
                    Text(item.item.name)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .foregroundStyle(.red)
                        .background(Color.red.opacity(0.08), in: Capsule())
                }
            }
        }
        .panelStyle()
    }
}

private struct EmptyStateView: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "basket")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(title)
                .font(.headline)
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }
}

private struct SectionHeader: View {
    let title: String
    let systemImage: String

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(.headline)
    }
}

private struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout Void
    ) -> CGSize {
        let boundsWidth = proposal.width ?? 320
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        return layout(sizes: sizes, boundsWidth: boundsWidth).size
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout Void
    ) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let offsets = layout(sizes: sizes, boundsWidth: bounds.width).offsets
        for index in subviews.indices {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + offsets[index].x, y: bounds.minY + offsets[index].y),
                proposal: ProposedViewSize(sizes[index])
            )
        }
    }

    private func layout(sizes: [CGSize], boundsWidth: CGFloat) -> (offsets: [CGPoint], size: CGSize) {
        var offsets: [CGPoint] = []
        var cursor = CGPoint.zero
        var rowHeight: CGFloat = 0
        var maxWidth: CGFloat = 0

        for size in sizes {
            if cursor.x > 0, cursor.x + size.width > boundsWidth {
                cursor.x = 0
                cursor.y += rowHeight + spacing
                rowHeight = 0
            }
            offsets.append(cursor)
            rowHeight = max(rowHeight, size.height)
            maxWidth = max(maxWidth, cursor.x + size.width)
            cursor.x += size.width + spacing
        }

        return (offsets, CGSize(width: maxWidth, height: cursor.y + rowHeight))
    }
}

private struct PanelModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(14)
            .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 20))
            .overlay(
                RoundedRectangle(cornerRadius: 20)
                    .stroke(.separator.opacity(0.22), lineWidth: 1)
            )
    }
}

private extension View {
    func panelStyle() -> some View {
        modifier(PanelModifier())
    }
}

private extension Double {
    var formattedCurrency: String {
        formatted(.currency(code: "USD"))
    }
}

private extension String {
    var color: Color {
        switch self {
        case "Amazon":
            return .pantryBlue
        case "Amazon Fresh":
            return .teal
        case "Publix":
            return .pantryGreen
        case "Aldi":
            return .pantryAmber
        case "Sam's Club":
            return .pantryIndigo
        case "Kroger":
            return .blue
        default:
            return .secondary
        }
    }
}

private extension Color {
    static let pantryButton = Color(red: 0.06, green: 0.39, blue: 0.30)
    static let pantryGreen = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.42, green: 0.86, blue: 0.60, alpha: 1)
            : UIColor(red: 0.18, green: 0.42, blue: 0.25, alpha: 1)
    })
    static let pantryAmber = Color(red: 0.71, green: 0.42, blue: 0.13)
    static let pantryBlue = Color(red: 0.19, green: 0.37, blue: 0.53)
    static let pantryIndigo = Color(red: 0.42, green: 0.31, blue: 0.64)
}

#Preview {
    ContentView()
}
