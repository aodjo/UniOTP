//
//  AddAccountView.swift
//  UniOTP
//
//  Form for adding an account manually, by pasting an otpauth:// link,
//  or (on iOS) by scanning a QR code.
//

import SwiftUI
import SwiftData
#if os(macOS)
import UniformTypeIdentifiers
#endif

struct AddAccountView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \OTPAccount.sortIndex) private var accounts: [OTPAccount]

    @State private var issuer = ""
    @State private var account = ""
    @State private var secret = ""
    @State private var algorithm: OTPAlgorithm = .sha1
    @State private var digits = 6
    @State private var period = 30

    @State private var errorMessage: String?
    @State private var showingScanner = true
    #if os(macOS)
    @State private var showingQRImporter = false
    @State private var isDropTargeted = false
    #endif

    private var trimmedIssuer: String {
        issuer.trimmingCharacters(in: .whitespaces)
    }

    private var trimmedAccount: String {
        account.trimmingCharacters(in: .whitespaces)
    }

    private var trimmedSecret: String {
        secret.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var hasDisplayName: Bool {
        containsDisplayName(issuer: trimmedIssuer, account: trimmedAccount)
    }

    private var isSecretValid: Bool {
        !trimmedSecret.isEmpty
            && Base32.decode(trimmedSecret)?.isEmpty == false
    }

    private var canSave: Bool {
        hasDisplayName && isSecretValid
    }

    var body: some View {
        #if os(iOS)
        ZStack {
            if showingScanner {
                QRScannerView(
                    onScan: handleScanned,
                    onManualEntry: {
                        showManualEntry()
                    }
                )
                .transition(
                    .asymmetric(
                        insertion: .move(edge: .leading).combined(with: .opacity),
                        removal: .move(edge: .leading).combined(with: .opacity)
                    )
                )
            } else {
                manualEntryView
                    .transition(
                        .asymmetric(
                            insertion: .move(edge: .trailing).combined(with: .opacity),
                            removal: .move(edge: .trailing).combined(with: .opacity)
                        )
                    )
            }
        }
        #else
        manualEntryView
        #endif
    }

    private var manualEntryView: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Issuer (e.g. GitHub)", text: $issuer)
                        .textFieldAutocapitalizationWords()
                    TextField("Account (e.g. you@example.com)", text: $account)
                        .textInputAutocapitalizationNever()
                    if !hasDisplayName && !trimmedSecret.isEmpty {
                        Label("Enter an issuer or account name.", systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("Account")
                }

                Section {
                    TextField("Base32 secret", text: $secret)
                        .textInputAutocapitalizationNever()
                        .disableAutocorrection(true)
                        .font(.system(.body, design: .monospaced))
                    if !trimmedSecret.isEmpty && !isSecretValid {
                        Label("Not a valid Base32 secret", systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("Secret")
                } footer: {
                    Text("The secret is the Base32 string provided by the service when setting up two-factor authentication.")
                }

                Section("Advanced") {
                    Picker("Algorithm", selection: $algorithm) {
                        ForEach(OTPAlgorithm.allCases) { algo in
                            Text(algo.rawValue).tag(algo)
                        }
                    }
                    Stepper("Digits: \(digits)", value: $digits, in: 6...8)
                    Stepper("Period: \(period)s", value: $period, in: 15...60, step: 15)
                }

                Section {
                    Button {
                        pasteFromClipboard()
                    } label: {
                        Label("Paste otpauth:// link", systemImage: "doc.on.clipboard")
                    }
                    #if os(iOS)
                    Button {
                        showScanner()
                    } label: {
                        Label("Scan QR code", systemImage: "qrcode.viewfinder")
                    }
                    #else
                    Button {
                        showingQRImporter = true
                    } label: {
                        Label("Open QR code image…", systemImage: "qrcode.viewfinder")
                    }
                    Button {
                        pasteQRImage()
                    } label: {
                        Label("Paste QR code image", systemImage: "photo.on.rectangle")
                    }
                    #endif
                } footer: {
                    #if os(macOS)
                    Text("You can also drag a QR code image onto this window.")
                    #endif
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "xmark.octagon")
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Add Account")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #else
            .formStyle(.grouped)
            .fileImporter(
                isPresented: $showingQRImporter,
                allowedContentTypes: QRImageDecoder.supportedTypes
            ) { result in
                handleQRImport(result)
            }
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first else { return false }
                return importQRImage(at: url)
            } isTargeted: { isDropTargeted = $0 }
            .overlay {
                if isDropTargeted {
                    dropHighlight
                }
            }
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    #if os(iOS)
                    Button {
                        showScanner()
                    } label: {
                        Label("Back", systemImage: "chevron.left")
                    }
                    #else
                    Button("Cancel") { dismiss() }
                    #endif
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(!canSave)
                }
            }
        }
    }

    private func nextSortIndex() -> Int {
        (accounts.map(\.sortIndex).max() ?? -1) + 1
    }

    private func save() {
        guard hasDisplayName else {
            errorMessage = String(localized: "Enter an issuer or account name.")
            return
        }
        guard let secretData = Base32.decode(trimmedSecret), !secretData.isEmpty else {
            errorMessage = String(localized: "The secret could not be decoded.")
            return
        }
        do {
            if AppleVault.shared.active {
                try AppleVault.shared.add(secret: secretData, issuer: trimmedIssuer, account: trimmedAccount,
                                          algorithm: algorithm, digits: digits, period: period)
                dismiss()
                return
            }
            try OTPAccount.create(
                secret: secretData,
                issuer: trimmedIssuer,
                account: trimmedAccount,
                algorithm: algorithm,
                digits: digits,
                period: period,
                sortIndex: nextSortIndex(),
                in: modelContext
            )
            dismiss()
        } catch {
            errorMessage = String(localized: "Couldn't securely store the secret. \(error.localizedDescription)")
        }
    }

    private func pasteFromClipboard() {
        guard let pasted = Clipboard.paste() else {
            errorMessage = String(localized: "Clipboard is empty.")
            return
        }
        applyURI(from: pasted)
    }

    private func handleScanned(_ scanned: String) {
        showManualEntry()
        applyURI(from: scanned)
    }

    private func showManualEntry() {
        withAnimation(.smooth(duration: 0.35)) {
            showingScanner = false
        }
    }

    private func showScanner() {
        withAnimation(.smooth(duration: 0.35)) {
            showingScanner = true
        }
    }

    #if os(macOS)
    private var dropHighlight: some View {
        RoundedRectangle(cornerRadius: 12)
            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8]))
            .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                Label("Drop a QR code image", systemImage: "qrcode.viewfinder")
                    .font(.headline)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(.thinMaterial, in: Capsule())
            }
            .padding(8)
            .allowsHitTesting(false)
    }

    private func pasteQRImage() {
        guard QRImageDecoder.pasteboardHasImage else {
            errorMessage = String(localized: "There is no image on the clipboard.")
            return
        }
        guard let payload = QRImageDecoder.decodeFromPasteboard() else {
            errorMessage = String(localized: "No QR code was found in that image.")
            return
        }
        applyURI(from: payload)
    }

    private func handleQRImport(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            _ = importQRImage(at: url)
        case .failure(let error):
            errorMessage = error.localizedDescription
        }
    }

    @discardableResult
    private func importQRImage(at url: URL) -> Bool {
        guard let payload = QRImageDecoder.decode(contentsOf: url) else {
            errorMessage = String(localized: "No QR code was found in that image.")
            return false
        }
        applyURI(from: payload)
        return true
    }
    #endif

    private func applyURI(from string: String) {
        guard let uri = OTPAuthURI(string: string) else {
            errorMessage = String(localized: "That is not a valid otpauth:// link.")
            return
        }
        guard containsDisplayName(issuer: uri.issuer, account: uri.account) else {
            errorMessage = String(localized: "Enter an issuer or account name.")
            return
        }
        // Import directly rather than pre-filling, since scanned/pasted URIs are complete.
        do {
            if AppleVault.shared.active {
                guard uri.type == .totp else {
                    errorMessage = "시간 기반 OTP 주소만 사용할 수 있어요."
                    return
                }
                try AppleVault.shared.add(secret: uri.secret, issuer: uri.issuer, account: uri.account,
                                          algorithm: uri.algorithm, digits: uri.digits, period: uri.period)
            } else {
                try OTPAccount.create(uri: uri, sortIndex: nextSortIndex(), in: modelContext)
            }
            dismiss()
        } catch {
            errorMessage = String(localized: "Couldn't securely store the secret. \(error.localizedDescription)")
        }
    }

    private func containsDisplayName(issuer: String, account: String) -> Bool {
        !issuer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !account.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

// MARK: - Platform-neutral text field modifiers

private extension View {
    func textInputAutocapitalizationNever() -> some View {
        #if os(iOS)
        return self.textInputAutocapitalization(.never)
        #else
        return self
        #endif
    }

    func textFieldAutocapitalizationWords() -> some View {
        #if os(iOS)
        return self.textInputAutocapitalization(.words)
        #else
        return self
        #endif
    }
}

#Preview {
    AddAccountView()
        .modelContainer(for: OTPAccount.self, inMemory: true)
}
