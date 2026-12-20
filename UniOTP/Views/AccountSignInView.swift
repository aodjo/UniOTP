import SwiftUI
#if os(macOS)
import AppKit
#endif

// Keep only the pending flow in memory if iOS locks the app while checking mail.
@MainActor private struct PendingMail {
    static var current: PendingMail?
    let mode: AccountAuth.Mode
    let email, proof: String
    let until: Date
}

struct AccountSignInView<Heading: View>: View {
    let heading: Heading
    let resetEmail: String?
    let complete: (AccountSession) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var mode: AccountAuth.Mode
    @State private var email: String
    @State private var changeResult: String?
    @State private var password = ""
    @State private var confirmation = ""
    @State private var checkedConfirmation = false
    @State private var code = ""
    @State private var proof = ""
    @State private var destination = ""
    @State private var notice = ""
    @State private var failed = false
    @State private var operation: Task<Void,Never>?
    #if os(macOS)
    @State private var passwordFocusRequest = 0
    @State private var confirmationFocusRequest = 0
    #endif
    @FocusState private var focus: Field?
    private enum Field { case email, code, password, confirmation }
    private var address: String { email.trimmingCharacters(in:.whitespacesAndNewlines).lowercased() }
    private var verifying: Bool { mode != .login }
    private var passwordsMatch: Bool { password.utf8.elementsEqual(confirmation.utf8) }
    private var sent: Bool { !proof.isEmpty && destination == address }
    private var actionLabel: String { resetEmail == nil ? mode.label : "비밀번호 변경" }

    init(heading: Heading, resetEmail: String? = nil, complete: @escaping (AccountSession) async throws -> Void) {
        self.heading = heading
        self.resetEmail = resetEmail
        self.complete = complete
        _mode = State(initialValue: resetEmail == nil ? .login : .reset)
        _email = State(initialValue: resetEmail ?? "")
    }

    var body: some View {
        if let changeResult {
            Section {
                Text(changeResult)
                Button("닫기") { dismiss() }
            }
        } else {
            credentials
        }
    }

    private var credentials: some View {
        Section {
            TextField("이메일", text:$email)
                .textContentType(.emailAddress)
                .autocorrectionDisabled()
                #if os(iOS)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                #endif
                .focused($focus, equals:.email)
                .disabled(resetEmail != nil)
                .onSubmit { if verifying && !sent { sendMail() } else { focusPassword() } }
            if verifying {
                HStack {
                    TextField("인증 번호 8자리", text:$code)
                        .textContentType(.oneTimeCode)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                        .focused($focus, equals:.code)
                        .onSubmit { focusPassword() }
                    Button(sent ? "다시 받기" : "인증 번호 받기", action:sendMail)
                        .disabled(address.isEmpty)
                        .buttonStyle(.borderless)
                }
            }
            #if os(macOS)
            LabeledContent(verifying ? "새 비밀번호" : "비밀번호") {
                MacPasswordField(text:$password, label:verifying ? "새 비밀번호" : "비밀번호",
                                 prompt:verifying ? "12자 이상" : "",
                                 focusRequest:passwordFocusRequest, submit:advancePassword)
                    .fixedSize(horizontal:false, vertical:true)
                    .frame(minWidth:120, maxWidth:.infinity, alignment:.trailing)
                    .privacySensitive()
            }
            if verifying {
                LabeledContent("새 비밀번호 확인") {
                    MacPasswordField(text:$confirmation, label:"새 비밀번호 확인", prompt:"",
                                     focusRequest:confirmationFocusRequest, submit:submit)
                        .fixedSize(horizontal:false, vertical:true)
                        .frame(minWidth:120, maxWidth:.infinity, alignment:.trailing)
                        .privacySensitive()
                }
            }
            #else
            SecureField(verifying ? "새 비밀번호 (12자 이상)" : "비밀번호", text:$password)
                .textContentType(verifying ? .newPassword : .password)
                .focused($focus, equals:.password)
                .submitLabel(verifying ? .next : .done)
                .onSubmit(advancePassword)
            if verifying {
                SecureField("새 비밀번호 확인", text:$confirmation)
                    .textContentType(.newPassword)
                    .focused($focus, equals:.confirmation)
                    .submitLabel(.done)
                    .onSubmit(submit)
            }
            #endif
            if operation != nil {
                ProgressView().frame(maxWidth:.infinity)
            } else {
                Button(action:submit) { Text(actionLabel).frame(maxWidth:.infinity) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }
        } header: {
            #if os(macOS)
            VStack(alignment:.leading,spacing:18) {
                heading
                Text(actionLabel)
            }
            #else
            Text(actionLabel)
            #endif
        } footer: {
            VStack(alignment:.leading, spacing:10) {
                if verifying && checkedConfirmation && (confirmation.isEmpty || !passwordsMatch) {
                    Text(confirmation.isEmpty ? "새 비밀번호를 한 번 더 입력해 주세요." : "비밀번호가 일치하지 않아요.")
                        .foregroundStyle(.red)
                }
                if !notice.isEmpty {
                    Text(notice).font(.callout).foregroundStyle(failed ? Color.orange : Color.secondary)
                }
                if resetEmail != nil {
                    Text("비밀번호를 변경하면 다른 기기에서 다시 로그인해야 해요. 기존 OTP는 유지돼요.")
                } else if mode == .reset {
                    Text("모든 기기에서 로그아웃되지만 기존 OTP는 유지돼요. 보관함을 열려면 연결된 기기나 복구 키가 필요할 수 있어요.")
                }
                HStack {
                    if resetEmail != nil {
                        Button("취소", role: .cancel) { dismiss() }
                            .keyboardShortcut(.cancelAction)
                    } else if verifying {
                        Button("로그인으로 돌아가기") { change(.login) }
                    } else {
                        Button("회원가입") { change(.signup) }
                        Spacer()
                        Button("비밀번호 찾기") { change(.reset) }
                    }
                }
                .buttonStyle(.borderless)
                .font(.body)
                .frame(maxWidth:.infinity)
                .padding(.vertical, 4)
                #if os(iOS)
                if resetEmail == nil {
                    PrivacyPolicyLink()
                }
                #endif
            }
        }
        .disabled(operation != nil)
        .onAppear {
            guard resetEmail == nil, let pending = PendingMail.current, pending.until > Date(), proof.isEmpty else { return }
            mode = pending.mode
            destination = pending.email
            email = pending.email
            proof = pending.proof
        }
        .onDisappear { operation?.cancel() }
    }

    private func focusPassword() {
        #if os(macOS)
        focus = nil
        passwordFocusRequest &+= 1
        #else
        focus = .password
        #endif
    }

    private func advancePassword() {
        guard verifying else { submit(); return }
        #if os(macOS)
        confirmationFocusRequest &+= 1
        #else
        focus = .confirmation
        #endif
    }

    private func change(_ next: AccountAuth.Mode) {
        PendingMail.current = nil
        mode = next
        code = ""
        password = ""
        confirmation = ""
        checkedConfirmation = false
        proof = ""
        notice = ""
    }

    private func perform(_ work: @escaping @MainActor () async throws -> Void) {
        guard operation == nil else { return }
        notice = ""
        failed = false
        operation = Task { @MainActor in
            defer { operation = nil }
            do { try await work() }
            catch is CancellationError { }
            catch {
                failed = true
                if let reason = error as? AccountAuth.Failure {
                    notice = reason.localizedDescription
                    if reason.error == "expired" { PendingMail.current = nil; proof = ""; code = "" }
                } else { notice = "인증이 취소되었거나 연결할 수 없어요. 다시 시도해 주세요." }
            }
        }
    }
    private func sendMail() {
        perform {
            let target = address
            let flow = try await AccountAuth.begin()
            try Task.checkCancellation()
            let _: AccountLogin.Empty = try await AccountAuth.post("mail", ["proof":flow,"email":target,"mode":mode.rawValue])
            if resetEmail == nil {
                PendingMail.current = PendingMail(mode:mode,email:target,proof:flow,until:Date().addingTimeInterval(600))
            }
            proof = flow
            destination = target
            code = ""
            notice = "이메일로 보낸 8자리 인증 번호를 입력해 주세요."
            focus = .code
        }
    }
    private func submit() {
        guard operation == nil else { return }
        if verifying && (confirmation.isEmpty || !passwordsMatch) {
            checkedConfirmation = true
            notice = ""
            advancePassword()
            return
        }
        checkedConfirmation = false
        perform {
            if address.isEmpty || password.utf16.count < 12 || password.utf16.count > 256 {
                failed = true
                notice = "이메일과 12~256자의 비밀번호를 입력해 주세요."
                return
            }
            if verifying && (!sent || code.count != 8) {
                failed = true
                notice = "이메일 인증 번호 8자리를 확인해 주세요."
                return
            }
            let flow = verifying ? proof : try await AccountAuth.begin()
            try Task.checkCancellation()
            let credential = try await AccountAuth.credential(password, email:address)
            try Task.checkCancellation()
            let grant: AccountAuth.Grant = try await AccountAuth.post("password", ["proof":flow,"email":address,
                "credential":credential,"mode":mode.rawValue,"code":code])
            PendingMail.current = nil
            password = ""
            confirmation = ""
            code = ""
            try Task.checkCancellation()
            do {
                let login: AccountSession = try await AccountAuth.post("redeem", ["proof":flow,"pin":grant.pin])
                if Task.isCancelled {
                    let _: AccountLogin.Empty? = try? await AccountLogin.post("logout", [:], session:login.session)
                    return
                }
                try await complete(login)
                if resetEmail != nil { changeResult = "비밀번호를 변경했어요." }
            } catch {
                // The password was already changed before redeeming the new session.
                guard resetEmail != nil else { throw error }
                changeResult = "비밀번호를 변경했어요. 새 비밀번호로 다시 로그인해 주세요."
            }
        }
    }
}

#if os(macOS)
/// AppKit owns the field editor and selection throughout an editing session.
private struct MacPasswordField: NSViewRepresentable {
    @Binding var text: String
    let label: String
    let prompt: String
    let focusRequest: Int
    let submit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSSecureTextField {
        let field = NSSecureTextField(frame: .zero)
        field.isEditable = true
        field.isSelectable = true
        field.isBezeled = false
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.alignment = .right
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.setContentHuggingPriority(.defaultLow, for:.horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for:.horizontal)
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.returnPressed(_:))
        field.cell?.sendsActionOnEndEditing = false
        field.stringValue = text
        return field
    }

    func updateNSView(_ field: NSSecureTextField, context: Context) {
        let coordinator = context.coordinator
        let requestFocus = coordinator.parent.focusRequest != focusRequest
        coordinator.parent = self
        if field.isEnabled != context.environment.isEnabled {
            field.isEnabled = context.environment.isEnabled
        }
        if field.placeholderString != prompt {
            field.placeholderString = prompt
            field.setAccessibilityLabel(label)
        }
        // Only apply external changes, such as clearing the field on a mode switch.
        // Reassigning stringValue for every keystroke resets the field editor.
        if coordinator.lastValue != text {
            coordinator.lastValue = text
            field.stringValue = text
        }
        if requestFocus && field.isEnabled {
            DispatchQueue.main.async { [weak field] in
                guard let field, field.isEnabled else { return }
                field.window?.makeFirstResponder(field)
            }
        }
    }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: MacPasswordField
        var lastValue: String

        init(_ parent: MacPasswordField) {
            self.parent = parent
            lastValue = parent.text
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSecureTextField else { return }
            sync(field)
        }

        @objc func returnPressed(_ field: NSSecureTextField) {
            sync(field)
            parent.submit()
        }

        private func sync(_ field: NSSecureTextField) {
            let value = field.stringValue
            guard value != lastValue else { return }
            lastValue = value
            parent.text = value
        }
    }
}
#endif
