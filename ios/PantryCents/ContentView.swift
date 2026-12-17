import AuthenticationServices
import GoogleSignIn
import SwiftUI
import UIKit

struct ContentView: View {
    @State private var model = PantryViewModel()
    @State private var account = AccountViewModel()
    @State private var selectedTab: PantryTab = .list
    @State private var restoredUserID: String?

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
        .onOpenURL { url in
            if GIDSignIn.sharedInstance.handle(url) {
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

        guard account.activeSession?.userID == session.userID else { return }
        await model.pushCloudList(authSession: session, configuration: account.configuration)
    }
}

private enum PantryTab {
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
                        .font(.system(size: 46, weight: .semibold))
                        .foregroundStyle(Color.pantryGreen)
                        .accessibilityHidden(true)

                    VStack(spacing: 8) {
                        Text("PantryCents")
                            .font(.largeTitle.weight(.bold))
                        Text("Sign in to keep your grocery list private and available on your devices.")
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }

                    VStack(spacing: 12) {
                        if account.configuration.isGoogleSignInConfigured {
                            GoogleSignInControl(action: account.startGoogleSignIn)
                                .disabled(account.isWorking)
                                .opacity(account.isWorking ? 0.55 : 1)
                                .accessibilityLabel("Sign in with Google")
                        }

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
                    } else if !account.canStartGoogleSignIn && !account.configuration.isAppleSignInConfigured && !account.canStartEmailSignIn {
                        Label("Sign-in setup is incomplete.", systemImage: "exclamationmark.triangle")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }

                    AppInformationFooter()
                }
                .frame(maxWidth: 420)
                .padding(.horizontal, 24)
                .padding(.vertical, 72)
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
                    .tint(.pantryGreen)
                    .disabled(account.isWorking || verificationCode.count != 8)
                    Button {
                        Task { await account.resendEmailVerification() }
                    } label: {
                        Label("Resend verification email", systemImage: "arrow.clockwise")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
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
                        .tint(.pantryGreen)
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
                        .tint(.pantryGreen)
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
                .tint(.pantryGreen)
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
    @State private var newItemText = ""
    @State private var editingEntry: GroceryListEntry?
    @State private var editingText = ""

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                SummaryStrip(analysis: model.analysis, demo: model.isDemoPricing)

                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Label("Grocery List", systemImage: "checklist")
                            .font(.headline)
                        Spacer()
                        Button {
                            model.resetSampleList()
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Reset sample list")
                    }

                    HStack(spacing: 8) {
                        ListCountBadge(title: "Need", count: model.listEntries.activeCount, tint: .pantryGreen)
                        ListCountBadge(title: "Checked", count: model.listEntries.checkedCount, tint: .secondary)
                    }

                    LocationInputRow(zipCode: $model.zipCode)

                    if let importStatus = model.importStatus {
                        Label(importStatus, systemImage: "square.and.arrow.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.pantryGreen)
                    }

                    AddItemRow(text: $newItemText, onAdd: addNewItem)

                    if !newItemText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        ProductSearchChoices(
                            query: newItemText,
                            matches: model.productSearchResults(for: newItemText),
                            isLoading: model.isSearchingProducts,
                            onAddGeneric: addNewItem,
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

                    Text("Updated \(model.lastAnalyzedAt.formatted(date: .omitted, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .panelStyle()

                StoreTogglePanel(model: model)
            }
            .padding()
        }
        .navigationTitle("PantryCents")
        .navigationBarTitleDisplayMode(.inline)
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
    }

    private func addSpecificProduct(_ result: ProductSearchResult) {
        model.addListItem(result.listItemText)
        newItemText = ""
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
    let onAdd: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            TextField("Add item", text: $text)
                .submitLabel(.done)
                .onSubmit(onAdd)
                .textInputAutocapitalization(.words)
                .onChange(of: text) { _, value in
                    text = PantryInput.limited(value, to: PantryInput.maxGroceryItemLength)
                }

            Button(action: onAdd) {
                Image(systemName: "plus.circle.fill")
                    .font(.title2)
                    .frame(width: 38, height: 38)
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
    let onSelect: (ProductSearchResult) -> Void

    private var cleanedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(spacing: 0) {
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
            return [match.store, price.formatted(.currency(code: "USD"))]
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

private struct ListCountBadge: View {
    let title: String
    let count: Int
    let tint: Color

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(tint)
                .frame(width: 6, height: 6)
            Text("\(count) \(title)")
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(tint)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(tint.opacity(0.10), in: Capsule())
    }
}

private struct LocationInputRow: View {
    @Binding var zipCode: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "mappin.and.ellipse")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(width: 24)

            Text("ZIP")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            TextField("ZIP", text: $zipCode)
                .textInputAutocapitalization(.never)
                .keyboardType(.numbersAndPunctuation)
                .submitLabel(.done)
                .multilineTextAlignment(.trailing)
                .onChange(of: zipCode) { _, value in
                    zipCode = PantryInput.zipCode(value)
                }
        }
        .padding(10)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(.separator.opacity(0.45), lineWidth: 1)
        )
    }
}

private struct GroceryChecklist: View {
    let title: String
    let entries: [GroceryListEntry]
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
                            GroceryChecklistRow(entry: entry) {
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
    let onToggle: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onToggle) {
                Image(systemName: entry.isChecked ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(entry.isChecked ? Color.pantryGreen : .secondary)
                    .frame(width: 34, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(entry.isChecked ? "Mark item needed" : "Mark item checked")

            Text(entry.text)
                .font(.body)
                .foregroundStyle(entry.isChecked ? .secondary : .primary)
                .strikethrough(entry.isChecked, color: .secondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(perform: onToggle)

            Button(action: onEdit) {
                Image(systemName: "pencil")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Edit item")

            Button(action: onDelete) {
                Image(systemName: "trash")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(width: 34, height: 34)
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

private struct CompareView: View {
    @Bindable var model: PantryViewModel
    let account: AccountViewModel

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                LivePricePanel(model: model)
                Button(model.comparingBasket ? "Comparing…" : "Compare with Supabase") {
                    Task {
                        await model.compareBasket(session: account.activeSession, configuration: account.configuration)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.comparingBasket || model.isRefreshingLivePrices || model.analysis.matchedCount == 0)
                if let message = model.comparisonMessage {
                    Text(message).font(.footnote)
                } else if model.analysis.cloudCompared {
                    Text("Compared in Supabase using loaded prices. Travel and taxes excluded.").font(.footnote)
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

                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(title: "Cloud List", systemImage: "icloud")

                    SettingStatusRow(
                        title: "Status",
                        value: account.canUseCloudLists ? "Ready" : "Waiting for login"
                    )

                    HStack(spacing: 10) {
                        Button {
                            Task {
                                await model.pullCloudList(
                                    authSession: account.session,
                                    configuration: account.configuration
                                )
                            }
                        } label: {
                            Label("Load", systemImage: "icloud.and.arrow.down")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(!account.canUseCloudLists || model.isSyncing)

                        Button {
                            Task {
                                await model.pushCloudList(
                                    authSession: account.session,
                                    configuration: account.configuration
                                )
                            }
                        } label: {
                            Label("Save", systemImage: "icloud.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!account.canUseCloudLists || model.isSyncing)
                    }
                    .controlSize(.large)

                    if !account.canUseCloudLists {
                        Label(account.cloudListStatus, systemImage: "lock")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .panelStyle()

                VStack(alignment: .leading, spacing: 14) {
                    SectionHeader(title: "Connection", systemImage: "point.3.connected.trianglepath.dotted")

                    Picker("Mode", selection: $model.backendConfiguration.mode) {
                        ForEach(ConnectionMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Backend URL")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        TextField("http://127.0.0.1:8787", text: $model.backendConfiguration.baseURL)
                            .textInputAutocapitalization(.never)
                            .keyboardType(.URL)
                            .autocorrectionDisabled()
                            .onChange(of: model.backendConfiguration.baseURL) { _, value in
                                model.backendConfiguration.baseURL = PantryInput.limited(
                                    value,
                                    to: PantryInput.maxBackendURLLength
                                )
                            }
                            .padding(10)
                            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(.separator.opacity(0.55), lineWidth: 1)
                            )
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Server Token")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        SecureField("Optional", text: $model.backendConfiguration.token)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onChange(of: model.backendConfiguration.token) { _, value in
                                model.backendConfiguration.token = PantryInput.limited(
                                    value,
                                    to: PantryInput.maxBackendTokenLength
                                )
                            }
                            .padding(10)
                            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(.separator.opacity(0.55), lineWidth: 1)
                            )
                    }

                    if let latestListURL = model.backendConfiguration.latestListURL {
                        EndpointRow(title: "Latest List", url: latestListURL)
                    }
                    if let appleNoteURL = model.backendConfiguration.appleNoteURL {
                        EndpointRow(title: "Push List", url: appleNoteURL)
                    }
                }
                .panelStyle()

                VStack(alignment: .leading, spacing: 14) {
                    SectionHeader(title: "Sync", systemImage: "arrow.triangle.2.circlepath")

                    HStack(spacing: 10) {
                        Button {
                            Task { await model.pullLatestListFromBackend() }
                        } label: {
                            Label("Pull", systemImage: "arrow.down.circle")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(!model.backendConfiguration.isBackendReady || model.isSyncing)

                        Button {
                            Task { await model.pushCurrentListToBackend() }
                        } label: {
                            Label("Push", systemImage: "arrow.up.circle")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!model.backendConfiguration.isBackendReady || model.isSyncing)
                    }
                    .controlSize(.large)

                    if model.isSyncing {
                        ProgressView()
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    if let syncStatus = model.syncStatus {
                        Label(syncStatus, systemImage: "info.circle")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .panelStyle()

                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(title: "Catalog", systemImage: "shippingbox")
                    SettingStatusRow(title: "Products", value: "\(model.catalog.count)")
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
                    Text("BUDGETPILOTLLC")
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

                if let draftNotice = page.draftNotice {
                    Label(draftNotice, systemImage: "doc.badge.clock")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                        .overlay {
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(Color.orange.opacity(0.3), lineWidth: 1)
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

                Link(destination: URL(string: "https://github.com/BudgetPilotLLC")!) {
                    Label("BudgetPilotLLC on GitHub", systemImage: "arrow.up.right.square")
                        .font(.subheadline.weight(.semibold))
                }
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
            "This starter policy explains the information PantryCents uses and the choices available to account holders."
        case .support:
            "These steps cover the most common account, list sync, and product search questions during development."
        case .terms:
            "These starter terms outline the expected rules for using PantryCents."
        }
    }

    var updated: String? {
        switch self {
        case .privacy: "Starter policy last updated August 26, 2026"
        case .terms: "Working draft last updated August 26, 2026"
        default: nil
        }
    }

    var draftNotice: String? {
        switch self {
        case .privacy:
            "Draft for legal review. This policy describes the current product design and must be finalized before public release."
        case .terms:
            "Draft for legal review. These are not final attorney-approved terms. Effective date, governing law, dispute terms, and regional provisions still need review."
        default: nil
        }
    }

    var sections: [AppInformationSection] {
        switch self {
        case .about:
            [
                .init(title: "What It Does", body: "Your grocery list can stay synchronized across supported devices. When provider data is available, PantryCents can use your item names, selected stores, and shopping ZIP code to find relevant products and estimate basket totals."),
                .init(title: "What It Is Not", body: "PantryCents is not a grocery store, delivery service, nutrition provider, or checkout provider. Confirm prices, package sizes, inventory, and availability with the retailer before purchasing."),
                .init(title: "Company", body: "PantryCents is developed by BudgetPilotLLC and is currently in active development.")
            ]
        case .privacy:
            [
                .init(title: "Information We Use", body: "PantryCents uses account information such as email and authentication identifiers; grocery item names, checked status, and list order; selected stores and shopping ZIP; and product search details needed to return results."),
                .init(title: "How We Use It", body: "Information is used to authenticate users, synchronize private lists, search approved grocery providers, calculate comparisons, protect the service, and troubleshoot errors. PantryCents does not sell personal information."),
                .init(title: "Service Providers", body: "Supabase supports authentication and cloud list storage. Google may process information when Google Sign-In is used. Retailers and approved product data providers receive the search details needed to return results under their own policies."),
                .init(title: "Affiliate Links", body: "As an Amazon Associate, BudgetPilotLLC may earn from qualifying purchases when affiliate links are present. External retailer policies apply after a link is opened. PantryCents does not request or store retailer account passwords."),
                .init(title: "Security and Retention", body: "Cloud lists use account-based database access controls. Private provider credentials remain on the server, and production traffic should use HTTPS. Information is retained while needed to provide and protect the service or comply with law."),
                .init(title: "Your Choices", body: "You can edit or clear your list, change shopping preferences, sign out, or request access, correction or export. In Settings, open Account to change your password or permanently delete your account and the lists you own."),
                .init(title: "Children", body: "PantryCents is not directed to children under 13, and we do not knowingly collect personal information from children under 13."),
                .init(title: "Contact", body: "Until a branded support address is published, use the BudgetPilotLLC GitHub profile. Never post passwords, verification codes, API keys, access tokens, or private grocery details publicly.")
            ]
        case .support:
            [
                .init(title: "Account Codes", body: "Use the newest 8-digit code sent to your email. Check spam and grouped email threads before requesting a fresh code. Older codes stop working after a newer one is issued."),
                .init(title: "List Is Not Syncing", body: "Confirm both devices use the same PantryCents account. Check the sync status, keep the app online long enough to save, and use the cloud load control in Settings to fetch the current copy."),
                .init(title: "Product or Price Is Missing", body: "Add a shopping ZIP and select the stores to compare. Results depend on provider access, location coverage, inventory, and service availability. Missing results do not prove the product is unavailable in the store."),
                .init(title: "Report a Problem", body: "Use the BudgetPilotLLC GitHub profile for the current contact route. Include device type, the action attempted, and exact error text. Never send a password, verification code, API key, or access token.")
            ]
        case .terms:
            [
                .init(title: "1. The Service", body: "PantryCents is a grocery planning service developed by BudgetPilotLLC. It helps users maintain grocery lists and compare information supplied by PantryCents, retailers, and third-party data providers."),
                .init(title: "2. Accounts", body: "Users are responsible for accurate account information and for protecting access to their email and devices. Users may not access another person's account or bypass account security."),
                .init(title: "3. Product Information", body: "Prices, matches, package sizes, serving estimates, inventory, promotions, taxes, fees, and availability may be delayed, incomplete, or inaccurate. Confirm important details with the retailer. PantryCents does not guarantee savings or availability."),
                .init(title: "4. Third Parties", body: "PantryCents is not a store, seller, delivery service, nutrition provider, or checkout provider. External services are governed by their own terms. BudgetPilotLLC is not responsible for third-party products, transactions, or fulfillment."),
                .init(title: "5. Affiliate Disclosure", body: "Some links may be affiliate links. As an Amazon Associate, BudgetPilotLLC may earn from qualifying purchases."),
                .init(title: "6. Acceptable Use", body: "Users may not interfere with the service, bypass security, scrape restricted provider data, upload unlawful content, impersonate others, or violate law or third-party rights."),
                .init(title: "7. Ownership", body: "PantryCents software, branding, and original content belong to BudgetPilotLLC or its licensors. Users retain rights in the grocery list content they provide."),
                .init(title: "8. Availability", body: "The development-preview service may change, pause, or end. Access may be restricted to protect users, comply with law, address misuse, or maintain the service."),
                .init(title: "9. Legal Review Needed", body: "Final warranty disclaimers, liability limits, indemnity language, governing law, dispute terms, account deletion procedures, and legally required exceptions must be supplied or approved by counsel before these terms become effective.")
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

            SettingStatusRow(
                title: "Project",
                value: PantryAuthConfiguration.projectRef
            )
            SettingStatusRow(
                title: "Supabase",
                value: account.configuration.isSupabaseClientConfigured ? "Ready" : "Needs public key"
            )
            SettingStatusRow(title: "Apple", value: account.appleStatus)
            SettingStatusRow(title: "Google", value: account.googleStatus)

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
        if demo {
            Label("Demo prices only · Sample catalog", systemImage: "info.circle")
        } else if analysis.matchedCount == 0 {
            Text("No provider prices yet. Refresh prices in Compare.")
        }
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            MetricTile(title: analysis.matchedCount < analysis.itemCount ? "Partial subtotal" : "Split Basket",
                       value: analysis.matchedCount == 0 ? "—" : analysis.splitTotal.formattedCurrency)
            MetricTile(
                title: "Single Store",
                value: analysis.cheapestSingleStore.map { "\($0.total.formattedCurrency) \($0.store)" } ?? "Missing"
            )
            MetricTile(title: "Matched", value: "\(analysis.matchedCount) / \(analysis.itemCount)")
            MetricTile(
                title: "Avg Serving",
                value: analysis.averagePricePerServing?.formattedCurrency ?? "n/a"
            )
        }
        if let savings = analysis.splitSavings {
            Text(savings > 0 ? "Save \(savings.formattedCurrency) by splitting the basket" : "One store matches the split price")
                .font(.subheadline.weight(.semibold))
        } else if analysis.itemCount > 0 {
            Text("Savings need a complete single-store price.").font(.footnote)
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
            SectionHeader(title: "Stores", systemImage: "slider.horizontal.3")

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(model.availableStores, id: \.self) { store in
                    Button {
                        model.toggleStore(store)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: model.selectedStores.contains(store) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(model.selectedStores.contains(store) ? Color.pantryGreen : .secondary)
                            Circle()
                                .fill(store.color)
                                .frame(width: 9, height: 9)
                            Text(store)
                                .font(.subheadline)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, minHeight: 38)
                    }
                    .buttonStyle(.bordered)
                    .tint(model.selectedStores.contains(store) ? .pantryGreen : .secondary)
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
                            .foregroundStyle(bestOffer.offer.store.color)
                    }
                } else {
                    Text("Missing")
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
                        if bestOffer.packageCount > 1 {
                            Text("\(bestOffer.packageCount) packages")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Spacer(minLength: 8)

                    VStack(alignment: .trailing, spacing: 8) {
                        Text(bestOffer.pricePerServing?.formattedCurrency ?? "n/a")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        PurchaseLinkButton(link: bestOffer.purchaseLink)
                    }
                }
            } else {
                Text("No catalog match yet. Add a matching alias or product row to the bundled catalog.")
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

                Text(plan.total.formattedCurrency)
                    .font(.title3.weight(.semibold))
            }

            Divider()

            if plan.items.isEmpty {
                Text("No matches")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(plan.items.prefix(6)) { item in
                    HStack(spacing: 8) {
                        Text(item.itemName.capitalized)
                            .font(.subheadline)
                            .lineLimit(1)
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
            .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(.separator.opacity(0.45), lineWidth: 1)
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
            return .red
        default:
            return .secondary
        }
    }
}

private extension Color {
    static let pantryGreen = Color(red: 0.18, green: 0.42, blue: 0.25)
    static let pantryAmber = Color(red: 0.71, green: 0.42, blue: 0.13)
    static let pantryBlue = Color(red: 0.19, green: 0.37, blue: 0.53)
    static let pantryIndigo = Color(red: 0.42, green: 0.31, blue: 0.64)
}

#Preview {
    ContentView()
}
