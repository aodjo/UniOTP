import SwiftUI
import OSLog

/// Only unlocked, visible windows host this modifier.
struct DeviceApprovalPrompt: ViewModifier {
    @Environment(\.scenePhase) private var phase
    #if os(macOS)
    @Environment(\.appearsActive) private var keyWindow
    private enum Review { case confirm, recommend }
    @State private var review: Review?
    @State private var declineMessage = ""
    @State private var responding = false
    @State private var changingPassword = false
    #else
    private static var dismissedID: String?
    #endif
    var enabled = true
    var checkUpdates = false
    @State private var showingUpdate = false
    @State private var checkedApproval = false
    private let vault = AccountVault.shared
    @State private var incoming: AccountLogin.Approval?
    @State private var failed = false
    @State private var retry = 0
    @State private var lookupFailed = false
    private static let logger = Logger(subsystem: "dev.junx.UniOTP", category: "DeviceApproval")

    private var foreground: Bool {
        #if os(macOS)
        guard keyWindow else { return false }
        #endif
        return enabled && phase == .active
    }

    private var watching: Bool {
        guard vault.linked, !vault.needsLogin, !vault.expired else { return false }
        #if os(macOS)
        // Changing the key window must not dismiss an outstanding request.
        return enabled && phase != .background
        #else
        return foreground
        #endif
    }

    private var reviewing: Bool {
        #if os(macOS)
        review != nil || changingPassword
        #else
        false
        #endif
    }

    func body(content: Content) -> some View {
        content
            #if os(macOS)
            .safeAreaInset(edge: .top, spacing: 0) {
                if watching && !showingUpdate && (review != nil || incoming != nil || lookupFailed) {
                    VStack(spacing: 0) {
                        approvalPanel
                        Divider()
                    }
                }
            }
            .sheet(isPresented: $changingPassword) {
                if let email = vault.email {
                    Form {
                        AccountSignInView(heading: EmptyView(), resetEmail: email) { login in
                            guard vault.linked, vault.email == email, try await vault.resume(login) else {
                                throw VaultClient.Failure.invalidKey
                            }
                        }
                    }
                    .formStyle(.grouped)
                    .frame(width: 420, height: 420)
                    .interactiveDismissDisabled()
                }
            }
            .onChange(of: vault.email) {
                review = nil
                changingPassword = false
                incoming = nil
            }
            #endif
            .task(id: watching && !reviewing ? retry : -1) {
                checkedApproval = false
                guard watching && !reviewing else { incoming = nil; lookupFailed = false; return }
                while !Task.isCancelled {
                    do {
                        let request = try await vault.pendingRequest()
                        try Task.checkCancellation()
                        lookupFailed = false
                        #if os(macOS)
                        if incoming?.id != request?.id {
                            if request != nil { Self.logger.notice("Pending approval received") }
                            incoming = request
                        }
                        #else
                        if let incoming, incoming.id != request?.id {
                            self.incoming = nil
                        } else if let request, incoming == nil, !failed, !showingUpdate, request.id != Self.dismissedID {
                            incoming = request
                        }
                        #endif
                    } catch {
                        if Task.isCancelled { return }
                        if !lookupFailed {
                            if case VaultClient.Failure.http(let status) = error {
                                Self.logger.error("Approval lookup HTTP \(status, privacy: .public)")
                            } else {
                                Self.logger.error("Approval lookup failed: \(String(describing: type(of: error)), privacy: .public)")
                            }
                        }
                        lookupFailed = true
                    }
                    checkedApproval = true
                    do { try await Task.sleep(for: .seconds(5)) } catch { return }
                }
            }
            #if os(iOS)
            .alert("새 기기를 연결할까요?", isPresented: Binding(
                get: { incoming != nil }, set: { if !$0 { incoming = nil } }
            ), presenting: incoming) { request in
                Button("승인") {
                    Self.dismissedID = request.id
                    Task {
                        do { try await vault.approve(request) }
                        catch { failed = true }
                    }
                }
                Button("취소", role: .cancel) { Self.dismissedID = request.id }
            } message: { request in
                Text("\(request.code)\n직접 연결하는 기기의 번호와 같을 때만 승인하세요. 승인한 기기에서는 보관함의 모든 인증 코드를 보고 수정할 수 있어요.")
            }
            #endif
            .alert("승인하지 못했어요", isPresented: $failed) {
                Button("확인") {}
            } message: {
                Text("새 기기에서 다시 요청해 주세요.")
            }
            .modifier(ReleasePrompt(check: checkUpdates && foreground,
                                    canPresent: !reviewing && (!watching || checkedApproval) && incoming == nil && !failed,
                                    showing: $showingUpdate))
    }

    #if os(macOS)
    private func decline(_ request: AccountLogin.Approval) {
        guard !responding, incoming?.id == request.id else { return }
        responding = true
        incoming = nil
        review = .confirm
        declineMessage = "승인 요청을 거절하고 있어요."
        Task {
            defer { responding = false }
            do {
                try await vault.decline(request)
                declineMessage = "요청을 거절했어요. 연결하려면 새 기기에서 다시 요청해 주세요."
            } catch VaultClient.Failure.http(409) {
                declineMessage = "이미 처리됐거나 만료된 요청이에요."
            } catch {
                declineMessage = "서버에 거절을 전달하지 못했어요. 이 기기에서는 승인하지 않았어요."
            }
        }
    }

    @ViewBuilder private var approvalPanel: some View {
        if let review {
            VStack(alignment: .leading, spacing: 8) {
                switch review {
                case .confirm:
                    Text("새 기기 연결을 직접 요청하셨나요?").font(.headline)
                    Text(declineMessage)
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Spacer()
                        Button("제가 요청했어요") { self.review = nil }
                        Button("요청하지 않았어요") { self.review = .recommend }
                    }
                    .disabled(responding)
                case .recommend:
                    Text("다른 사람이 로그인했을 수 있어요.").font(.headline)
                    Text("비밀번호를 변경하면 다른 기기에서 로그아웃돼요.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Spacer()
                        Button("나중에") { self.review = nil }
                        Button("비밀번호 변경 (권장)") {
                            self.review = nil
                            changingPassword = true
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
            .padding(16)
            .background(.regularMaterial)
        } else if lookupFailed {
            HStack {
                Text("기기 승인 요청을 확인하지 못했어요.").font(.callout)
                Spacer()
                Button("다시 시도") { retry += 1 }
            }
            .padding(12)
        } else if let request = incoming {
            VStack(alignment: .leading, spacing: 8) {
                Label("새 기기 승인 요청", systemImage: "laptopcomputer.and.iphone")
                    .font(.headline)
                Text("두 기기의 번호가 같을 때만 승인하세요.")
                    .font(.callout).foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack {
                    Text(verbatim: request.code)
                        .font(.title3.monospaced().bold()).lineLimit(1).minimumScaleFactor(0.8)
                        .privacySensitive()
                    Spacer()
                    Button("일치하지 않음") { decline(request) }
                        .help("이 기기 연결 요청을 거절해요.")
                    Button("승인") {
                        guard !responding, incoming?.id == request.id else { return }
                        responding = true
                        Task {
                            defer { responding = false }
                            do {
                                try await vault.approve(request)
                                if incoming?.id == request.id { incoming = nil }
                            } catch { failed = true }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .help("승인한 기기에서 모든 인증 코드를 보고 수정할 수 있어요.")
                    .accessibilityHint("승인한 기기에서 모든 인증 코드를 보고 수정할 수 있어요.")
                }
                .disabled(responding)
            }
            .padding(16)
            .background(.regularMaterial)
            .id(request.id)
        }
    }
    #endif
}
