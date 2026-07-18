//
//  AddAccountView.swift
//  UniOTP
//
//  Form for adding an account manually, by pasting an otpauth:// link,
//  or (on iOS) by scanning a QR code.
//

import SwiftUI
import SwiftData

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
    @State private var showingScanner = false

    private var trimmedSecret: String {
        secret.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool {
        !trimmedSecret.isEmpty && Base32.decode(trimmedSecret) != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Issuer (e.g. GitHub)", text: $issuer)
                        .textFieldAutocapitalizationWords()
                    TextField("Account (e.g. you@example.com)", text: $account)
                        .textInputAutocapitalizationNever()
                } header: {
                    Text("Account")
                }

                Section {
                    TextField("Base32 secret", text: $secret)
                        .textInputAutocapitalizationNever()
                        .disableAutocorrection(true)
                        .font(.system(.body, design: .monospaced))
                    if !trimmedSecret.isEmpty && !canSave {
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
                        showingScanner = true
                    } label: {
                        Label("Scan QR code", systemImage: "qrcode.viewfinder")
                    }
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
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(!canSave)
                }
            }
            #if os(iOS)
            .sheet(isPresented: $showingScanner) {
                QRScannerView { result in
                    showingScanner = false
                    handleScanned(result)
                }
            }
            #endif
        }
    }

    private func nextSortIndex() -> Int {
        (accounts.map(\.sortIndex).max() ?? -1) + 1
    }

    private func save() {
        guard let secretData = Base32.decode(trimmedSecret), !secretData.isEmpty else {
            errorMessage = "The secret could not be decoded."
            return
        }
        let newAccount = OTPAccount(
            issuer: issuer.trimmingCharacters(in: .whitespaces),
            account: account.trimmingCharacters(in: .whitespaces),
            secret: secretData,
            algorithm: algorithm,
            digits: digits,
            period: period,
            sortIndex: nextSortIndex()
        )
        modelContext.insert(newAccount)
        dismiss()
    }

    private func pasteFromClipboard() {
        guard let pasted = Clipboard.paste() else {
            errorMessage = "Clipboard is empty."
            return
        }
        applyURI(from: pasted)
    }

    private func handleScanned(_ scanned: String) {
        applyURI(from: scanned)
    }

    private func applyURI(from string: String) {
        guard let uri = OTPAuthURI(string: string) else {
            errorMessage = "That is not a valid otpauth:// link."
            return
        }
        // Import directly rather than pre-filling, since scanned/pasted URIs are complete.
        let newAccount = OTPAccount(uri: uri, sortIndex: nextSortIndex())
        modelContext.insert(newAccount)
        dismiss()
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
