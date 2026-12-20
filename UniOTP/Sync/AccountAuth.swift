import Foundation
import CommonCrypto

nonisolated enum AccountAuth {
    enum Mode: String, Sendable {
        case login, signup, reset
        var label: String {
            switch self {
            case .login: "로그인"
            case .signup: "회원가입"
            case .reset: "비밀번호 재설정"
            }
        }
    }
    struct Flow: Decodable, Sendable { let proof: String }
    struct Grant: Decodable, Sendable { let pin: String }
    struct Failure: Decodable, LocalizedError, Sendable {
        let error: String
        var errorDescription: String? {
            switch error {
            case "mail_unavailable": "인증 메일을 보내지 못했어요. 잠시 후 다시 시도해 주세요."
            case "email_code": "이메일 인증 번호를 확인해 주세요."
            case "expired": "인증 시간이 지났어요. 다시 시작해 주세요."
            case "registered": "이미 가입한 이메일이에요. 로그인해 주세요."
            case "no_account": "가입된 이메일이 아니에요."
            case "wait", "rate_limited": "1분 뒤 다시 시도해 주세요."
            case "unauthorized": "로그인 정보를 확인해 주세요."
            case "invalid_email": "이메일 주소를 확인해 주세요."
            default: "요청을 완료하지 못했어요. 다시 시도해 주세요."
            }
        }
    }

    static func post<T: Decodable & Sendable>(_ action: String, _ data: [String:String]) async throws -> T {
        var request = URLRequest(url:AccountLogin.base.appendingPathComponent(action))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField:"Content-Type")
        request.httpBody = try JSONEncoder().encode(data)
        let (body, reply) = try await VaultClient.session.data(for:request)
        guard let http = reply as? HTTPURLResponse else { throw VaultClient.Failure.invalidResponse }
        if http.statusCode == 429 { throw Failure(error:"wait") }
        if http.statusCode == 400 && (action == "mail" || action == "password") { throw Failure(error:"invalid_email") }
        guard http.statusCode == 200 else {
            throw (try? JSONDecoder().decode(Failure.self, from:body)) ?? Failure(error:"unknown")
        }
        return try JSONDecoder().decode(T.self, from:body)
    }

    static func begin() async throws -> String {
        #if os(macOS)
        let platform = "macOS"
        #else
        let platform = "iOS"
        #endif
        let flow: Flow = try await post("begin", ["platform":platform])
        return flow.proof
    }

    // Must match the Web Crypto credential format already used by existing accounts.
    @concurrent static func credential(_ password: String, email: String) async throws -> String {
        let salt = Array(("UniOTP/password/v1/" + email).utf8)
        var output = [UInt8](repeating:0, count:32)
        let status = password.withCString { pointer in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pointer, password.utf8.count,
                                 salt, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                                 600_000, &output, 32)
        }
        guard status == kCCSuccess else { throw VaultClient.Failure.invalidResponse }
        return output.map { String(format:"%02x", $0) }.joined()
    }
}
