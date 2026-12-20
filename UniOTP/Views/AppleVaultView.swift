import AuthenticationServices
import SwiftUI
import SwiftData

struct AppleVaultView: View {
    @Environment(\.colorScheme) private var scheme
    @Query(sort: \OTPAccount.sortIndex) private var accounts: [OTPAccount]
    private let vault = AppleVault.shared
    @State private var challenge: AppleLogin.Challenge?
    @State private var login: AppleSession?
    @State private var recovery = ""
    @State private var reveal = false
    @State private var busy = false
    @State private var message: String?
    @State private var requesting: AppleLogin.Device?
    @State private var incoming: AppleLogin.Approval?
    @State private var confirmDisconnect = false
    @State private var confirmCopy = false
    @State private var confirmImport = false

    var body: some View {
        Form {
            if let failure = vault.failure {
                Section { Text(failure).foregroundStyle(.orange) }
            }
            if let message {
                Section { Text(message) }
            }
            if busy { ProgressView() }
            if !vault.unreadable {
                if vault.active { connected }
                else if let login {
                    if login.existing { join(login) }
                    else { create(login) }
                }
                if login == nil {
                    Section {
                        if let challenge {
                            SignInWithAppleButton(.signIn) { request in
                                request.nonce = challenge.nonce
                            } onCompletion: { result in
                                self.challenge = nil
                                run {
                                    let auth = try result.get()
                                    guard let credential = auth.credential as? ASAuthorizationAppleIDCredential,
                                          let data = credential.identityToken,
                                          let jwt = String(data:data, encoding:.utf8) else {
                                        throw VaultClient.Failure.invalidResponse
                                    }
                                    let identity: AppleSession = try await AppleLogin.post(
                                        "finish", ["proof":challenge.proof, "token":jwt])
                                    let resumed = try await vault.resume(identity)
                                    if !resumed { login = identity }
                                    else { message = "Apple 계정을 확인했어요." }
                                }
                            }
                            .signInWithAppleButtonStyle(scheme == .dark ? .white : .black)
                            .frame(height:44)
                        } else if !busy {
                            Button(vault.active ? "Apple 계정 다시 인증" : "Apple 로그인 준비") {
                                prepare()
                            }
                        }
                    } footer: {
                        if vault.pending {
                            Text("같은 Apple 계정으로 다시 로그인하면 이전 등록 결과를 확인해요.")
                        } else if !vault.active {
                            Text("Apple로 로그인하면 Windows와 Android에서도 같은 UniOTP 보관함을 사용할 수 있어요. 로그인만으로 기존 계정을 전송하지 않아요.")
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .disabled(busy)
        .navigationTitle("UniOTP 보관함")
        .onAppear { if !vault.unreadable && (!vault.active || vault.expired) { prepare() } }
        .onDisappear {
            reveal = false
            recovery = ""
            requesting = nil
        }
        .task(id: requesting?.id) {
            guard let request = requesting, let login else { return }
            do {
                while !Task.isCancelled {
                    try await Task.sleep(for:.seconds(3))
                    if let key = try await request.receive(session:login.session) {
                        try Task.checkCancellation()
                        guard requesting?.id == request.id else { return }
                        try await vault.join(login, recovery:key)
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
        .alert("다른 기기를 승인할까요?", isPresented: Binding(
            get: { incoming != nil }, set: { if !$0 { incoming = nil } }
        ), presenting: incoming) { request in
            Button("승인") {
                run {
                    try await vault.approve(request)
                    message = "기기 연결을 승인했어요."
                }
            }
            Button("취소", role:.cancel) {}
        } message: { request in
            Text("\(request.code)\n새 기기에서 직접 요청했고 두 번호가 일치할 때만 승인하세요. 승인한 기기는 모든 계정을 읽고 수정할 수 있어요.")
        }
        .alert("이 기기의 연결을 해제할까요?", isPresented:$confirmDisconnect) {
            Button("연결 해제", role:.destructive) {
                run {
                    try vault.disconnect()
                    reveal = false
                    login = nil
                    message = "기존 iCloud 목록으로 돌아왔어요."
                }
            }
            Button("취소",role:.cancel) {}
        } message: {
            Text("보관함은 서버에 유지돼요. 다시 연결하려면 다른 기기 승인이나 복구 키가 필요해요.")
        }
    }

    @ViewBuilder private var connected: some View {
        Section {
            LabeledContent("계정", value:"\(vault.rows.count)개")
            Button(vault.unsent ? "변경 사항 동기화" : "지금 동기화") {
                run { await vault.refresh() }
            }
            if !accounts.isEmpty {
                Button("iCloud 목록에서 추가로 가져오기") { confirmImport = true }
                    .alert("기존 목록에서 가져올까요?", isPresented:$confirmImport) {
                        Button("가져오기") {
                            run {
                                let count = try vault.importOriginal(accounts)
                                message = "새 계정 \(count)개를 가져왔어요."
                            }
                        }
                        Button("취소",role:.cancel) {}
                    } message: {
                        Text("이 기기의 기존 계정과 비밀 키를 암호화해 추가해요. 보관함에 이미 있거나 삭제된 항목은 건너뛰어요.")
                    }
            }
            Button("다른 기기 연결 요청 확인") {
                run {
                    incoming = try await vault.pendingRequest()
                    if incoming == nil { message = "대기 중인 요청이 없어요." }
                }
            }
        } header: { Text("Apple 계정 연결됨") }
        Section {
            Button(reveal ? "복구 키 가리기" : "복구 키 표시") { reveal.toggle() }
            if reveal, let key = vault.recovery {
                Text(verbatim:key).font(.system(.footnote, design:.monospaced))
                    .textSelection(.enabled).privacySensitive()
            }
        } footer: {
            Text("다른 기기를 모두 잃어버리면 이 키가 필요해요. 안전한 장소에 별도로 보관하세요.")
        }
        Section {
            Button("연결 해제", role:.destructive) { confirmDisconnect = true }
                .disabled(vault.refreshing || vault.unsent)
        } footer: { Text("연결된 동안 새 변경은 UniOTP 보관함에만 저장돼요. 원래 iCloud 목록은 별도로 남아요.") }
    }

    private func create(_ identity: AppleSession) -> some View {
        Section {
            Button("기존 계정 \(accounts.count)개 복사") { confirmCopy = true }
                .disabled(accounts.isEmpty)
                .alert("기존 계정을 복사할까요?", isPresented:$confirmCopy) {
                    Button("암호화해서 복사") { createVault(identity, entries:accounts) }
                    Button("취소",role:.cancel) {}
                } message: {
                    Text("이 기기에 저장된 계정과 비밀 키를 암호화해 UniOTP 서버에 저장해요. 원래 iCloud 목록은 유지돼요.")
                }
            Button("빈 보관함 만들기") { createVault(identity,entries:[]) }
        } header: { Text("처음 연결하는 계정이에요") }
        footer: { Text("연결하면 앱에서 새 보관함이 열려요. 연결을 해제하면 기존 iCloud 목록이 다시 표시돼요.") }
    }

    private func createVault(_ identity: AppleSession, entries:[OTPAccount]) {
        run {
            defer { login = nil }
            try await vault.create(identity, accounts:entries)
            message = "연결했어요. 복구 키를 별도로 보관해 주세요."
        }
    }

    @ViewBuilder private func join(_ identity: AppleSession) -> some View {
        Section {
            if let requesting {
                Text(verbatim:requesting.code).font(.title3.monospaced().bold())
                ProgressView("승인 대기 중")
                Button("대기 중단") { self.requesting = nil }
            } else {
                Button("기기 승인 요청") {
                    run { requesting = try await AppleLogin.Device(session:identity.session) }
                }
            }
        } footer: {
            Text("기존 기기에서 설정 → UniOTP 보관함 → 다른 기기 연결 요청 확인을 누르고 두 기기의 번호를 대조하세요. 요청은 5분 동안 유효해요.")
        }
        Section {
            SecureField("복구 키", text:$recovery)
            Button("복구 키로 연결") {
                run {
                    try await vault.join(identity, recovery:recovery.trimmingCharacters(in:.whitespacesAndNewlines))
                    recovery = ""
                    login = nil
                }
            }.disabled(requesting != nil || recovery.isEmpty)
        } footer: { Text("연결하면 새 목록으로 전환해요. 기존 iCloud 계정은 업로드하지 않아요.") }
    }

    private func prepare() {
        run { challenge = try await AppleLogin.post("start", ["kind":"native"]) }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        message = nil
        Task {
            defer { busy = false }
            do { try await operation() }
            catch VaultClient.Failure.http(401) { message = "Apple 인증을 다시 진행해 주세요." }
            catch VaultClient.Failure.tooLarge { message = "보관함 용량을 초과했어요." }
            catch VaultClient.Failure.invalidDocument { message = "읽을 수 없는 계정이 있어요. 키체인 동기화를 확인해 주세요." }
            catch VaultClient.Failure.invalidKey { message = "연결된 Apple 계정이나 복구 키를 확인해 주세요." }
            catch { message = "연결을 완료하지 못했어요. Apple 계정과 네트워크를 확인한 뒤 다시 시도해 주세요." }
        }
    }
}
