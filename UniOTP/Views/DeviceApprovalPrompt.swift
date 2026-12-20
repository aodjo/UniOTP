import SwiftUI

/// Only unlocked, visible windows host this modifier.
struct DeviceApprovalPrompt: ViewModifier {
    @Environment(\.scenePhase) private var phase
    #if os(macOS)
    @Environment(\.appearsActive) private var keyWindow
    #endif
    var enabled = true
    var checkUpdates = false
    @State private var showingUpdate = false
    @State private var checkedApproval = false
    private let vault = AccountVault.shared
    @State private var incoming: AccountLogin.Approval?
    @State private var failed = false
    private static var dismissedID: String?

    private var foreground: Bool {
        #if os(macOS)
        guard keyWindow else { return false }
        #endif
        return enabled && phase == .active
    }

    private var watching: Bool {
        foreground && vault.active && !vault.needsLogin && !vault.expired
    }

    func body(content: Content) -> some View {
        content
            .task(id: watching) {
                checkedApproval = false
                guard watching else { incoming = nil; return }
                while !Task.isCancelled {
                    do {
                        let request = try await vault.pendingRequest()
                        try Task.checkCancellation()
                        if let incoming, incoming.id != request?.id {
                            self.incoming = nil
                        } else if let request, incoming == nil, !failed, !showingUpdate, request.id != Self.dismissedID {
                            incoming = request
                        }
                    } catch {
                        if Task.isCancelled { return }
                        // Leave normal sync and its retry messages independent of approval polling.
                    }
                    checkedApproval = true
                    do { try await Task.sleep(for: .seconds(5)) } catch { return }
                }
            }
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
            .alert("승인하지 못했어요", isPresented: $failed) {
                Button("확인") {}
            } message: {
                Text("새 기기에서 다시 요청해 주세요.")
            }
            .modifier(ReleasePrompt(check: checkUpdates && foreground,
                                    canPresent: (!watching || checkedApproval) && incoming == nil && !failed,
                                    showing: $showingUpdate))
    }
}
