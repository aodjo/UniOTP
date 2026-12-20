import SwiftUI
import SwiftData

#if os(macOS)
private struct VaultBackHeading: View {
    let title: LocalizedStringKey
    let backLabel: LocalizedStringKey
    let dismiss: DismissAction

    var body: some View {
        Button { dismiss() } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.backward")
                Text(title)
            }
            .font(.headline)
            .foregroundStyle(.primary)
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(backLabel)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif

struct AccountVaultView: View {
    var initialSetup = false
    @State private var authenticating = false
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \OTPAccount.sortIndex) private var accounts: [OTPAccount]
    private let vault = AccountVault.shared
    @State private var started = false
    @State private var usingKey = false
    @State private var login: AccountSession?
    @State private var recovery = ""
    @State private var reveal = false
    @State private var busy = false
    @State private var message: String?
    @State private var requesting: AccountLogin.Device?
    @State private var confirmDisconnect = false
    @State private var transferLogin: AccountSession?
    @State private var originals: [OTPAccount] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var manualRefresh = false

    @ViewBuilder private var vaultHeading: some View {
        #if os(macOS)
        if initialSetup {
            Label("UniOTP", systemImage:"lock.shield").font(.title2.bold()).foregroundStyle(.primary)
        } else {
            VaultBackHeading(title:"UniOTP 보관함", backLabel:"설정으로 돌아가기", dismiss:dismiss)
        }
        #endif
    }

    private var showsNotice: Bool { vault.failure != nil || message != nil || busy }

    @ViewBuilder private var contentHeading: some View {
        if !showsNotice { vaultHeading }
    }

    var body: some View {
        Form {
            if showsNotice && !authenticating {
                Section {
                    if let failure = vault.failure { Text(failure).foregroundStyle(.orange) }
                    if let message { Text(message) }
                    if busy { ProgressView() }
                } header: { vaultHeading }
            }
            if authenticating {
                AccountSignInView(heading:vaultHeading) { identity in
                    authenticating = false
                    run { try await accept(identity) }
                }
                if vault.legacy { recoverySection }
            } else if !vault.unreadable {
                if vault.active && !vault.legacy { connected }
                else if let login, login.existing { join(login) }
                if !busy && login == nil && (vault.legacy || (!vault.active && started) || vault.expired || vault.needsLogin) {
                    Button("다시 로그인") { authenticating = true }
                }
            }
        }
        .formStyle(.grouped)
        .disabled(busy)
        #if os(macOS)
        .navigationTitle(initialSetup ? "UniOTP" : "Settings")
        .navigationBarBackButtonHidden(true)
        #else
        .navigationTitle(initialSetup ? "UniOTP" : "UniOTP 보관함")
        #endif
        .task {
            guard !started, !vault.unreadable, !vault.active || vault.legacy || vault.expired || vault.needsLogin else { return }
            started = true
            authenticating = true
        }
        .onDisappear {
            reveal = false
            recovery = ""
            requesting = nil
            if let login, !vault.active, !vault.pending, !busy {
                self.login = nil
                Task {
                    let _: AccountLogin.Empty? = try? await AccountLogin.post("logout", [:], session:login.session)
                }
            }
        }
        .task(id: requesting?.id) {
            guard let request = requesting, let login else { return }
            do {
                while !Task.isCancelled {
                    try await Task.sleep(for:.seconds(3))
                    if let key = try await request.receive(session:login.session) {
                        try Task.checkCancellation()
                        guard requesting?.id == request.id else { return }
                        busy = true
                        defer { busy = false }
                        try await vault.join(login, recovery:key, originals:originals)
                        self.login = nil
                        requesting = nil
                        message = "기기 연결을 완료했어요."
                        return
                    }
                }
            } catch {
                if !Task.isCancelled {
                    requesting = nil
                    message = "승인 요청이 만료됐거나 연결할 수 없어요. 다시 요청해 주세요."
                }
            }
        }
        .alert("이 계정에 보관함을 연결할까요?", isPresented: Binding(
            get: { transferLogin != nil }, set: { if !$0 { transferLogin = nil } }
        ), presenting: transferLogin) { identity in
            Button("연결") {
                run {
                    if vault.legacy {
                        try await vault.transfer(to:identity)
                        message = "기존 계정과 순서를 유지하고 연결했어요."
                    } else {
                        try await connect(identity, originals:accounts)
                    }
                }
            }
            Button("취소",role:.cancel) {
                authenticating = true
                Task { let _: AccountLogin.Empty? = try? await AccountLogin.post("logout", [:], session:identity.session) }
            }
        } message: { identity in
            if vault.legacy {
                Text("\(identity.email ?? "") 계정에 연결해요. 기존 OTP와 순서는 그대로 유지돼요.")
            } else {
                Text("이 기기에 저장된 기존 OTP를 암호화해 \(identity.email ?? "") 계정에 연결해요. 원본은 그대로 남아요.")
            }
        }
        .alert("이 기기에서 로그아웃할까요?", isPresented:$confirmDisconnect) {
            Button("로그아웃", role:.destructive) {
                run {
                    try vault.disconnect()
                    reveal = false
                    login = nil
                    dismiss()
                }
            }
            Button("취소",role:.cancel) {}
        } message: {
            Text("보관함은 서버에 남아요. 다시 로그인할 때 다른 기기의 승인이나 복구 키가 필요해요.")
        }
    }

    private var syncStatus: String {
        if vault.expired || vault.needsLogin { return "로그인 필요" }
        if vault.failure != nil { return "대기 중" }
        return vault.unsent ? "저장 중" : "연결됨"
    }

    private var connected: some View {
        Group {
            Section {
                if let email = vault.email {
                    Label {
                        Text(verbatim:email).lineLimit(1).truncationMode(.middle).privacySensitive()
                    } icon: { Image(systemName:"person.crop.circle") }
                }
                LabeledContent {
                    HStack(spacing:10) {
                        Text(syncStatus).foregroundStyle(.secondary)
                        Button("지금 동기화") {
                            manualRefresh = true
                            Task {
                                let end = ContinuousClock.now + .milliseconds(650)
                                await vault.refresh()
                                try? await Task.sleep(until:end,clock:.continuous)
                                manualRefresh = false
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(manualRefresh || vault.refreshing || vault.expired || vault.needsLogin)
                    }
                } label: {
                    Label {
                        Text("동기화")
                    } icon: {
                        Image(systemName:"arrow.triangle.2.circlepath")
                            .symbolEffect(.rotate, isActive: !reduceMotion && (manualRefresh || vault.refreshing))
                    }
                }
            } header: { contentHeading }
            Section {
                NavigationLink { AccountDevicesView() } label: {
                    Label("로그인 기기 관리", systemImage:"laptopcomputer.and.iphone")
                }
                .disabled(vault.expired || vault.needsLogin)
            }
            recoverySection
            #if os(iOS)
            Section { disconnectButton }
            #endif
        }
    }

    @ViewBuilder private var disconnectFooter: some View {
        #if os(macOS)
        disconnectButton.buttonStyle(.bordered).controlSize(.regular).font(.body)
            .frame(maxWidth:.infinity,alignment:.trailing)
            .padding(.top, 6)
        #endif
    }

    private var recoverySection: some View {
        Section {
            LabeledContent {
                Button(reveal ? "가리기" : "표시") { reveal.toggle() }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(reveal ? "복구 키 가리기" : "복구 키 표시")
            } label: { Label("복구 키",systemImage:"key") }
            recoveryKey
        } footer: {
            VStack(alignment:.leading, spacing:10) {
                if reveal { recoveryHint }
                if vault.linked { disconnectFooter }
            }
        }
    }

    @ViewBuilder private var recoveryKey: some View {
        if reveal, let key = vault.recovery {
            Text(verbatim:key).font(.system(.footnote, design:.monospaced))
                .textSelection(.enabled).privacySensitive()
        }
    }

    private var recoveryHint: some View {
        Text("다른 기기를 모두 잃어버리면 이 키가 필요해요. 안전한 장소에 별도로 보관하세요.")
    }

    private var disconnectButton: some View {
        #if os(macOS)
        let role: ButtonRole? = nil
        #else
        let role: ButtonRole? = .destructive
        #endif
        return Button("로그아웃", role:role) { confirmDisconnect = true }
            .disabled(vault.legacy || vault.refreshing || vault.unsent)
    }

    @ViewBuilder private func join(_ identity: AccountSession) -> some View {
        if !usingKey {
            Section {
                if let requesting {
                    VStack(spacing: 16) {
                        Text("기기 승인 대기 중").font(.headline)
                        Text(verbatim: requesting.code).font(.title2.monospaced().bold())
                        Text("이미 연결된 기기에서 UniOTP를 열고 번호가 같으면 승인하세요.").foregroundStyle(.secondary)
                        Text("요청은 5분 동안 유효해요.").font(.footnote).foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity).padding(.vertical)
                } else if !busy {
                    Button("다시 요청") { run { try await requestApproval(identity) } }
                }
                Button("복구 키로 연결") {
                    requesting = nil
                    message = nil
                    usingKey = true
                }
                Button("취소", role: .cancel) {
                    requesting = nil
                    if initialSetup {
                        login = nil
                        originals = []
                        message = nil
                        authenticating = true
                        Task { let _: AccountLogin.Empty? = try? await AccountLogin.post("logout", [:], session:identity.session) }
                    } else { dismiss() }
                }
            } header: { contentHeading }
        } else {
            Section {
                SecureField("복구 키", text:$recovery)
                Button("연결") {
                    run {
                        try await vault.join(identity, recovery:recovery.trimmingCharacters(in:.whitespacesAndNewlines), originals:originals)
                        recovery = ""
                        login = nil
                    }
                }.disabled(recovery.isEmpty)
                Button("기기 승인으로 연결") {
                    usingKey = false
                    recovery = ""
                    run { try await requestApproval(identity) }
                }
            } header: { contentHeading }
        }
    }

    private func requestApproval(_ identity: AccountSession) async throws {
        let device = try await AccountLogin.Device(session:identity.session)
        try Task.checkCancellation()
        requesting = device
    }

    private func accept(_ identity: AccountSession) async throws {
        if vault.active && vault.legacy {
            transferLogin = identity
            return
        }
        if try await vault.resume(identity) { return }
        // Only pre-account installations can have local-only rows. Confirm the
        // destination once, and never attach these rows to a later account.
        if !vault.linkedBefore && !accounts.isEmpty {
            transferLogin = identity
            return
        }
        try await connect(identity, originals:[])
    }

    private func connect(_ identity: AccountSession, originals: [OTPAccount]) async throws {
        if identity.existing {
            self.originals = originals
            login = identity
            try await requestApproval(identity)
        } else {
            try await vault.create(identity, accounts:originals)
        }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        Task { await perform(operation) }
    }

    private func perform(_ operation: @MainActor () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        message = nil
        defer { busy = false }
        do { try await operation() }
        catch is CancellationError { return }
        catch VaultClient.Failure.http(401) { message = "UniOTP 계정으로 다시 로그인해 주세요." }
        catch VaultClient.Failure.http(409) { message = "이전 권한을 확인하지 못했어요. 원래 보관함은 유지됩니다." }
        catch VaultClient.Failure.tooLarge { message = "보관함 용량을 초과했어요." }
        catch VaultClient.Failure.invalidDocument { message = "읽을 수 없는 계정이 있어요. 키체인 동기화를 확인해 주세요." }
        catch VaultClient.Failure.invalidKey { message = "연결된 UniOTP 계정이나 복구 키를 확인해 주세요." }
        catch { message = "연결을 완료하지 못했어요. UniOTP 계정과 네트워크를 확인한 뒤 다시 시도해 주세요." }
    }
}

private struct AccountDevicesView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var list: AccountLogin.DeviceList?
    @State private var loadFailed = false
    @State private var selected: AccountLogin.Client?

    var body: some View {
        Form {
            Section {
                if loadFailed {
                    Button("기기를 불러오지 못했어요. 다시 시도") { Task { await reload() } }
                } else if let list, list.devices.isEmpty {
                    Text("로그인한 기기가 없어요.").foregroundStyle(.secondary)
                } else if let list {
                    ForEach(list.devices) { device in
                        HStack {
                            VStack(alignment:.leading) {
                                Text(verbatim:device.platform)
                                Text(Date(timeIntervalSince1970:Double(device.created)).formatted())
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if device.id == list.current { Text("이 기기").foregroundStyle(.secondary) }
                            else { Button("로그아웃",role:.destructive) { selected = device } }
                        }
                    }
                } else { ProgressView() }
            } header: {
                #if os(macOS)
                VaultBackHeading(title:"로그인 기기 관리", backLabel:"UniOTP 보관함으로 돌아가기", dismiss:dismiss)
                #endif
            }
        }
        .formStyle(.grouped)
        #if os(macOS)
        .navigationTitle("Settings")
        .navigationBarBackButtonHidden(true)
        #else
        .navigationTitle("로그인 기기 관리")
        #endif
        .task { await reload() }
        .alert("이 기기를 로그아웃할까요?", isPresented: Binding(
            get: { selected != nil }, set: { if !$0 { selected = nil } }
        ), presenting:selected) { device in
            Button("로그아웃",role:.destructive) {
                Task {
                    do { try await AccountVault.shared.revoke(device.id); await reload() }
                    catch { loadFailed = true }
                }
            }
            Button("취소",role:.cancel) {}
        } message: { _ in Text("서버 연결을 차단합니다. 기기에 이미 저장된 코드는 지워지지 않아요.") }
    }

    private func reload() async {
        do { list = try await AccountVault.shared.devices(); loadFailed = false }
        catch { loadFailed = true }
    }
}
