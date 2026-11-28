import SwiftUI
import WebKit

/// Signs in to PSN (the same flow Sony's Remote Play app and chiaki-ng use)
/// to look up the account ID the PS5 needs for pairing.
enum PSNAuth {
    static let clientID = "ba495a24-818c-472b-b12d-ff231c1b5745"
    static let clientSecret = "mvaiZkRsAsI1IBkY"
    static let redirect = "https://remoteplay.dl.playstation.net/remoteplay/redirect"
    static let scope = "psn:clientapp referenceDataService:countryConfig.read pushNotification:webSocket.desktop.connect sessionManager:remotePlaySession.system.update"
    static let tokenURL = URL(string: "https://auth.api.sonyentertainmentnetwork.com/2.0/oauth/token")!

    static var loginURL: URL {
        var c = URLComponents(string: "https://auth.api.sonyentertainmentnetwork.com/2.0/oauth/authorize")!
        c.queryItems = [
            .init(name: "service_entity", value: "urn:service-entity:psn"),
            .init(name: "response_type", value: "code"),
            .init(name: "client_id", value: clientID),
            .init(name: "redirect_uri", value: redirect),
            .init(name: "scope", value: scope),
            .init(name: "request_locale", value: "en_US"),
            .init(name: "ui", value: "pr"),
            .init(name: "service_logo", value: "ps"),
            .init(name: "layout_type", value: "popup"),
            .init(name: "smcid", value: "remoteplay"),
            .init(name: "prompt", value: "always"),
            .init(name: "PlatformPrivacyWs1", value: "minimal"),
        ]
        return c.url!
    }

    enum AuthError: LocalizedError {
        case badResponse(String)
        var errorDescription: String? {
            switch self {
            case .badResponse(let text): return "PSN sign-in failed: \(text)"
            }
        }
    }

    private static var basicAuth: String {
        "Basic " + Data("\(clientID):\(clientSecret)".utf8).base64EncodedString()
    }

    /// Exchanges the sign-in code for the 8-byte account ID.
    static func accountID(fromCode code: String) async throws -> Data {
        var form = URLComponents()
        form.queryItems = [
            .init(name: "grant_type", value: "authorization_code"),
            .init(name: "code", value: code),
            .init(name: "scope", value: scope),
            .init(name: "redirect_uri", value: redirect),
        ]
        var request = URLRequest(url: tokenURL)
        request.httpMethod = "POST"
        request.setValue(basicAuth, forHTTPHeaderField: "Authorization")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data((form.percentEncodedQuery ?? "").utf8)

        let (tokenData, _) = try await URLSession.shared.data(for: request)
        guard let tokenJSON = try JSONSerialization.jsonObject(with: tokenData) as? [String: Any],
              let accessToken = tokenJSON["access_token"] as? String else {
            throw AuthError.badResponse(String(decoding: tokenData.prefix(200), as: UTF8.self))
        }

        var infoRequest = URLRequest(url: tokenURL.appendingPathComponent(accessToken))
        infoRequest.setValue(basicAuth, forHTTPHeaderField: "Authorization")
        let (infoData, _) = try await URLSession.shared.data(for: infoRequest)
        guard let infoJSON = try JSONSerialization.jsonObject(with: infoData) as? [String: Any] else {
            throw AuthError.badResponse(String(decoding: infoData.prefix(200), as: UTF8.self))
        }
        let userIDString: String
        if let s = infoJSON["user_id"] as? String {
            userIDString = s
        } else if let n = infoJSON["user_id"] as? NSNumber {
            userIDString = n.stringValue
        } else {
            throw AuthError.badResponse("no user_id")
        }
        guard let userID = UInt64(userIDString) else { throw AuthError.badResponse("bad user_id") }
        return withUnsafeBytes(of: userID.littleEndian) { Data($0) }
    }
}

/// Sheet that shows Sony's sign-in page and captures the result.
struct PSNSignInView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = Store.shared
    @State private var status: String?
    @State private var manualID = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let status {
                    Text(status)
                        .font(.callout)
                        .padding(8)
                        .frame(maxWidth: .infinity)
                        .background(.thinMaterial)
                }
                PSNWebView(url: PSNAuth.loginURL) { code in
                    status = "Signed in. Getting your account ID…"
                    Task {
                        do {
                            let id = try await PSNAuth.accountID(fromCode: code)
                            store.accountID = id
                            LogStore.shared.add("PSN account ID saved")
                            dismiss()
                        } catch {
                            status = error.localizedDescription
                            LogStore.shared.add(error.localizedDescription, level: 1)
                        }
                    }
                }
                Form {
                    Section {
                        TextField("Account ID (base64)", text: $manualID)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        Button("Save account ID") {
                            if let data = Data(base64Encoded: manualID.trimmingCharacters(in: .whitespaces)), data.count == 8 {
                                store.accountID = data
                                dismiss()
                            } else {
                                status = "That doesn't look like an 8-byte base64 account ID."
                            }
                        }
                        .disabled(manualID.isEmpty)
                    } header: {
                        Text("Or enter it manually")
                    }
                }
                .frame(height: 170)
            }
            .navigationTitle("Sign in to PSN")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

struct PSNWebView: UIViewRepresentable {
    let url: URL
    let onCode: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url: url))
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        let onCode: (String) -> Void
        private var handled = false

        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = navigationAction.request.url, url.absoluteString.hasPrefix(PSNAuth.redirect) else {
                return .allow
            }
            if !handled,
               let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                   .queryItems?.first(where: { $0.name == "code" })?.value {
                handled = true
                onCode(code)
            }
            return .cancel
        }
    }
}
