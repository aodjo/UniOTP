import SwiftUI

@MainActor @Observable
private final class ReleaseUpdates {
    static let shared = ReleaseUpdates()
    let installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
    private(set) var tag: String?
    private(set) var checking = false
    private(set) var result: String?
    private var nextCheck = Date.distantPast

    var page: URL? {
        guard let tag else { return nil }
        return URL(string: "https://github.com/aodjo/UniOTP/releases/tag/" + tag)
    }

    private struct Release: Decodable {
        struct Asset: Decodable { let name, state: String }
        let tag_name: String
        let draft, prerelease: Bool
        let assets: [Asset]
        let body: String?

        var available: Bool {
            guard !draft, !prerelease,
                  tag_name.wholeMatch(of: /^v?[0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9}$/) != nil else { return false }
            #if os(macOS)
            return assets.contains {
                $0.state == "uploaded" && $0.name.wholeMatch(of: /^UniOTP-macOS(?:-v?[0-9.]+)?\.(?:zip|dmg|pkg)$/) != nil
            }
            #else
            return body?.contains("https://apps.apple.com/") == true ||
                body?.contains("https://testflight.apple.com/join/") == true
            #endif
        }
    }

    func check(manual: Bool = false) async {
        guard !checking, manual || Date() >= nextCheck else { return }
        checking = true
        defer { checking = false }
        do {
            var request = URLRequest(url: URL(string: "https://api.github.com/repos/aodjo/UniOTP/releases?per_page=20")!)
            request.setValue("UniOTP/" + installed, forHTTPHeaderField: "User-Agent")
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.timeoutInterval = 10
            let (data, response) = try await VaultClient.session.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 2_097_152 else {
                throw URLError(.badServerResponse)
            }
            let releases = try JSONDecoder().decode([Release].self, from: data)
            let latest = releases.filter(\.available).map(\.tag_name).max {
                version($0).compare(version($1), options: .numeric) == .orderedAscending
            }
            tag = latest.flatMap { version($0).compare(installed, options: .numeric) == .orderedDescending ? $0 : nil }
            result = manual ? (latest == nil ? "이 기기용으로 배포된 버전이 없어요." : "최신 버전입니다.") : nil
            nextCheck = Date().addingTimeInterval(12 * 3600)
        } catch {
            if Task.isCancelled { return }
            nextCheck = Date().addingTimeInterval(3600)
            if manual { result = "업데이트를 확인하지 못했어요. 잠시 후 다시 시도해 주세요." }
        }
    }

    func version(_ tag: String) -> String {
        tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
    }
}

private struct ReleaseAlert: ViewModifier {
    @Environment(\.openURL) private var openURL
    @AppStorage("dismissedReleaseVersion") private var dismissed = ""
    @Binding var showing: Bool
    private let updates = ReleaseUpdates.shared

    func body(content: Content) -> some View {
        content.alert("새 버전이 있어요", isPresented: $showing, presenting: updates.tag) { tag in
            Button("업데이트 보기") {
                dismissed = updates.version(tag)
                if let url = updates.page { openURL(url) }
            }
            Button("닫기", role: .cancel) { dismissed = updates.version(tag) }
        } message: { tag in
            Text("UniOTP \(updates.version(tag)) 버전이 출시됐어요. GitHub에서 변경 사항과 설치 방법을 확인하세요.")
        }
    }
}

struct ReleaseSettings: View {
    private let updates = ReleaseUpdates.shared
    @State private var showing = false

    var body: some View {
        HStack(spacing: 10) {
            Text("Version")
            Spacer(minLength: 4)
            Text(verbatim: updates.installed)
                .foregroundStyle(.secondary)
            Button(updates.checking ? "확인 중…" : updates.tag == nil ? "업데이트 확인" : "업데이트 보기") {
                Task {
                    if updates.tag == nil { await updates.check(manual: true) }
                    showing = updates.tag != nil
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(updates.checking)
        }
        .modifier(ReleaseAlert(showing: $showing))
        if let message = updates.result, !updates.checking, updates.tag == nil {
            Text(message).font(.footnote).foregroundStyle(.secondary)
        }
    }
}

struct ReleasePrompt: ViewModifier {
    let check: Bool
    let canPresent: Bool
    @Binding var showing: Bool
    @AppStorage("dismissedReleaseVersion") private var dismissed = ""
    private let updates = ReleaseUpdates.shared

    private var pending: String? {
        guard check, canPresent, let tag = updates.tag, updates.version(tag) != dismissed else { return nil }
        return tag
    }

    func body(content: Content) -> some View {
        content
            .task(id: check) {
                guard check else { return }
                while !Task.isCancelled {
                    await updates.check()
                    do { try await Task.sleep(for: .seconds(3600)) } catch { return }
                }
            }
            .task(id: pending) {
                guard pending != nil, !showing else { return }
                // Let the previous sheet or approval alert finish dismissing.
                do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
                if pending != nil { showing = true }
            }
            .modifier(ReleaseAlert(showing: $showing))
    }
}
