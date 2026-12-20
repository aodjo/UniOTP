#if os(iOS)
import SwiftUI

struct AccountDeletionView: View {
    let login: AccountSession
    var onDeleted: () -> Void = {}
    private let vault = AccountVault.shared
    @State private var code = ""
    @State private var notice = ""
    @State private var busy = false
    @State private var confirming = false
    @FocusState private var typing: Bool

    private var validCode: Bool {
        code.utf8.count == 8 && code.utf8.allSatisfy { (48...57).contains($0) }
    }

    var body: some View {
        Form {
            Section {
                Text(verbatim: login.email ?? "").privacySensitive()
            } footer: {
                Text("탈퇴하면 UniOTP 계정, 서버의 보관함과 이 기기의 동기화된 인증 코드가 영구 삭제돼요. 다른 기기의 로그인도 해제돼요. 다른 기기에 저장된 오프라인 사본은 남을 수 있어요.")
            }
            Section {
                Button("이메일로 탈퇴 인증 번호 받기") { submit(deleting: false) }
                TextField("인증 번호 8자리", text: $code)
                    .textContentType(.oneTimeCode)
                    .keyboardType(.numberPad)
                    .focused($typing)
                    .privacySensitive()
            } footer: {
                Text(notice.isEmpty ? "탈퇴 인증 번호는 10분 동안 유효해요." : notice)
            }
            Section {
                Button("회원 탈퇴", role: .destructive) {
                    typing = false
                    confirming = true
                }
                .disabled(!validCode || vault.unsent)
            } footer: {
                if vault.unsent {
                    Text("동기화되지 않은 변경 사항이 있어요. 동기화를 마친 후 다시 시도해 주세요.")
                } else {
                    Text("탈퇴 전에 각 서비스에서 다른 인증 방법을 설정하세요. 탈퇴 후에는 복구 키로도 보관함을 되돌릴 수 없어요.")
                }
            }
            if busy { ProgressView().frame(maxWidth: .infinity) }
        }
        .disabled(busy)
        .navigationTitle("회원 탈퇴")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(busy)
        .interactiveDismissDisabled(busy)
        .alert("계정과 보관함을 영구 삭제할까요?", isPresented: $confirming) {
            Button("취소", role: .cancel) {}
            Button("영구 삭제", role: .destructive) { submit(deleting: true) }
        } message: {
            Text("이 작업은 취소할 수 없어요. 다른 인증 방법을 준비했는지 확인하세요.")
        }
    }

    private func submit(deleting: Bool) {
        guard !busy, !deleting || validCode else { return }
        busy = true
        notice = ""
        Task {
            defer { busy = false }
            do {
                if deleting {
                    try await vault.deleteAccount(login, code: code)
                    code = ""
                    onDeleted()
                } else {
                    let _: AccountLogin.Empty = try await AccountLogin.post("deletioncode", [:], session: login.session)
                    code = ""
                    notice = "메일로 보낸 8자리 번호를 10분 안에 입력하세요."
                    typing = true
                }
            } catch VaultClient.Failure.http(410) {
                notice = "번호가 일치하지 않거나 만료됐어요. 확인 후 다시 시도해 주세요."
            } catch VaultClient.Failure.http(429) {
                notice = "1분 후 다시 시도해 주세요."
            } catch VaultClient.Failure.http(401) {
                notice = "다시 로그인한 후 시도해 주세요."
            } catch {
                notice = "요청 결과를 확인할 수 없어요. 네트워크 연결을 확인해 주세요."
            }
        }
    }
}
#endif
