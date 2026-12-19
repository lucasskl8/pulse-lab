import Foundation
import Security
import UIKit
import AuthenticationServices

// MARK: - Send to Strava (Pulse Lab)
//
// Direct upload through Strava's API, using the wearer's OWN Strava API application (client id and
// secret from strava.com/settings/api). Pulse Lab ships no shared credential and runs no server: the
// OAuth consent runs in ASWebAuthenticationSession, tokens stay in the Keychain, and the only network
// calls are the wearer-initiated token exchange and upload to strava.com. Since June 2026 Strava only
// grants API access to accounts with a paid subscription, which the UI states next to the button. The
// free path is the "Share for Strava" TCX file uploaded on strava.com.

@MainActor
final class StravaUploader: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = StravaUploader()

    /// Strava's "Authorization Callback Domain" for the wearer's app must be set to `localhost`.
    static let redirectURI = "pulselab://localhost/strava"
    private static let clientIdKey = "pulselab.strava.clientId"

    @Published var clientId: String = UserDefaults.standard.string(forKey: StravaUploader.clientIdKey) ?? ""
    @Published private(set) var isConnected: Bool = StravaKeychain.read("refreshToken") != nil

    enum UploadError: LocalizedError {
        case notConfigured, authFailed(String), http(Int, String)
        var errorDescription: String? {
            switch self {
            case .notConfigured: return String(localized: "Add your Strava client ID and secret first.")
            case .authFailed(let m): return String(localized: "Strava sign-in failed: \(m)")
            case .http(let code, let body): return "Strava HTTP \(code): \(body.prefix(200))"
            }
        }
    }

    func saveCredentials(clientId: String, clientSecret: String) {
        self.clientId = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.set(self.clientId, forKey: Self.clientIdKey)
        let secret = clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        if !secret.isEmpty { StravaKeychain.write("clientSecret", secret) }
    }

    var hasCredentials: Bool { !clientId.isEmpty && StravaKeychain.read("clientSecret") != nil }

    func disconnect() {
        for k in ["accessToken", "refreshToken", "expiresAt"] { StravaKeychain.delete(k) }
        isConnected = false
    }

    // MARK: OAuth

    func connect() async throws {
        guard hasCredentials else { throw UploadError.notConfigured }
        var c = URLComponents(string: "https://www.strava.com/oauth/mobile/authorize")!
        let state = UUID().uuidString
        c.queryItems = [
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "approval_prompt", value: "auto"),
            URLQueryItem(name: "scope", value: "activity:write"),
            URLQueryItem(name: "state", value: state),
        ]
        let callback: URL = try await withCheckedThrowingContinuation { cont in
            let session = ASWebAuthenticationSession(url: c.url!, callbackURLScheme: "pulselab") { url, err in
                if let url { cont.resume(returning: url) }
                else { cont.resume(throwing: UploadError.authFailed(err?.localizedDescription ?? "cancelled")) }
            }
            session.presentationContextProvider = self
            if !session.start() { cont.resume(throwing: UploadError.authFailed("could not start")) }
        }
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let q = Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        guard q["state"] == state else { throw UploadError.authFailed("state mismatch") }
        guard let code = q["code"], !code.isEmpty else { throw UploadError.authFailed(q["error"] ?? "no code") }
        try await token(["grant_type": "authorization_code", "code": code])
        isConnected = true
    }

    private func token(_ extra: [String: String]) async throws {
        guard let secret = StravaKeychain.read("clientSecret") else { throw UploadError.notConfigured }
        var req = URLRequest(url: URL(string: "https://www.strava.com/oauth/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = extra
        form["client_id"] = clientId
        form["client_secret"] = secret
        req.httpBody = Self.formEncode(form)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status),
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = json["access_token"] as? String,
              let refresh = json["refresh_token"] as? String,
              let expires = json["expires_at"] as? Int else {
            throw UploadError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        StravaKeychain.write("accessToken", access)
        StravaKeychain.write("refreshToken", refresh)
        StravaKeychain.write("expiresAt", String(expires))
    }

    private func validAccessToken() async throws -> String {
        let expires = Int(StravaKeychain.read("expiresAt") ?? "") ?? 0
        if let access = StravaKeychain.read("accessToken"), expires > Int(Date().timeIntervalSince1970) + 60 {
            return access
        }
        guard let refresh = StravaKeychain.read("refreshToken") else { throw UploadError.notConfigured }
        try await token(["grant_type": "refresh_token", "refresh_token": refresh])
        guard let access = StravaKeychain.read("accessToken") else { throw UploadError.notConfigured }
        return access
    }

    // MARK: Upload

    /// Upload one TCX file. Strava processes uploads asynchronously; a 201 means it was accepted.
    func upload(tcx: Data, fileName: String, name: String) async throws {
        let access = try await validAccessToken()
        let boundary = "PulseLab-\(UUID().uuidString)"
        var body = Data()
        func field(_ key: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(key)\"\r\n\r\n\(value)\r\n".utf8))
        }
        field("data_type", "tcx")
        field("name", name)
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(fileName)\"\r\nContent-Type: application/xml\r\n\r\n".utf8))
        body.append(tcx)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var req = URLRequest(url: URL(string: "https://www.strava.com/api/v3/uploads")!)
        req.httpMethod = "POST"
        req.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw UploadError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
    }

    static func formEncode(_ form: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let s = form.sorted { $0.key < $1.key }.map { k, v in
            "\(k)=\(v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v)"
        }.joined(separator: "&")
        return Data(s.utf8)
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            UIApplication.shared.connectedScenes
                .compactMap { ($0 as? UIWindowScene)?.keyWindow }
                .first ?? ASPresentationAnchor()
        }
    }
}

/// Minimal generic-password Keychain wrapper for the Strava secret and tokens (this device only).
enum StravaKeychain {
    private static let service = "app.pulselab.strava"

    static func write(_ key: String, _ value: String) {
        delete(key)
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: key,
                                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
                                kSecValueData as String: Data(value.utf8)]
        SecItemAdd(q as CFDictionary, nil)
    }

    static func read(_ key: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: key,
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func delete(_ key: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: key]
        SecItemDelete(q as CFDictionary)
    }
}
