import AuthenticationServices
import CryptoKit
import Foundation
import InstantCore
import Security
import SwiftUI

/// The account with Instant's cloud (cloud/ in this repository), for cloud recognition.
/// Redeeming a code makes this device one, with no name or email; signing in with Apple or
/// Google makes it the person's, the same on their Mac and iPhone, with only the provider's id
/// for them. Either way the app holds a session token, in the keychain, and without one never
/// talks to the cloud.
///
/// The iPhone signs in with the system's Sign in with Apple. The Mac can't: Apple allows that
/// only in apps from the App Store, and this one is a download. It signs in on Apple's web page
/// instead, in the system's sign-in window, and ends up with the same account. Google is on
/// its web page everywhere. An Apple account and a Google account are two accounts.
@MainActor
@Observable
final class CloudAccount {
    /// What the account has, as the cloud last said; kept so it's known at launch.
    private(set) var summary: CloudAPI.Summary? {
        didSet {
            guard CloudToken.inKeychain else { return }
            UserDefaults.standard.set(summary.flatMap { try? JSONEncoder().encode($0) }, forKey: Pref.cloudAccount)
        }
    }
    /// Redeeming or signing in, for the buttons.
    private(set) var busy = false
    /// Why the last redeem or sign-in failed.
    private(set) var problem: String?
    /// The nonce of the sign-in under way: Apple's token carries its hash, and the cloud checks
    /// the two match.
    private var nonce = ""

    private let api = CloudAPI()

    init() {
        // Only with the token it came with: without one there's no account.
        guard CloudToken.inKeychain, CloudToken.load() != nil else { return }
        summary = UserDefaults.standard.data(forKey: Pref.cloudAccount).flatMap { try? JSONDecoder().decode(CloudAPI.Summary.self, from: $0) }
    }

    /// The plan covers cloud recognition now.
    var isActive: Bool {
        guard let summary, summary.plan != nil else { return false }
        return summary.expiresAt.map { Date(timeIntervalSince1970: TimeInterval($0)) > .now } ?? true
    }

    /// Cloud recognition can be chosen: with a plan, or in development with a key in the environment.
    var offersCloud: Bool {
        #if DEBUG
        if SpeechEngine.soniox.environmentKey != nil { return true }
        #endif
        return isActive
    }

    /// Asks the cloud what the account has now: at launch, when Settings shows it, and after
    /// listening with it.
    func refresh() async {
        guard CloudToken.load() != nil else { return }
        do {
            summary = try await api.account()
        } catch CloudAPI.Failure.signedOut {
            // The session is gone (unused for over a year): the code makes a new account.
            CloudToken.save(nil)
            summary = nil
        } catch {}
    }

    /// Signed in: the account is the person's, not just this device's.
    var isSignedIn: Bool { summary?.signedIn == true }

    /// Who it's signed in with, in words.
    var signedInWith: String {
        summary?.provider == "google" ? String(localized: "已用 Google 登入") : String(localized: "已用 Apple 登入")
    }

    func redeem(_ code: String) async {
        await change { try await self.api.redeem(code) }
    }

    /// Asks Apple only who this is: no name, no email.
    func prepare(_ request: ASAuthorizationAppleIDRequest) {
        nonce = UUID().uuidString + UUID().uuidString
        request.requestedScopes = []
        request.nonce = SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func signIn(_ result: Result<ASAuthorization, any Error>) async {
        switch result {
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let token = credential.identityToken.map({ String(decoding: $0, as: UTF8.self) }) else { return }
            let nonce = nonce
            await change { try await self.api.signInWithApple(identityToken: token, nonce: nonce) }
        case .failure(let error):
            // Closing Apple's sheet isn't a problem to report.
            problem = (error as? ASAuthorizationError)?.code == .canceled ? nil : error.localizedDescription
        }
    }

    /// Signs in on the provider's web page. The cloud sends the page back to the app with a
    /// code, and the app collects its session with it and a secret only it has.
    func signIn(with provider: CloudAPI.Provider, in browser: WebAuthenticationSession) async {
        let verifier = UUID().uuidString + UUID().uuidString
        let challenge = SHA256.hash(data: Data(verifier.utf8)).map { String(format: "%02x", $0) }.joined()
        let back: URL
        do {
            back = try await browser.authenticate(using: api.signInPage(provider, challenge: challenge), callback: .customScheme("instant"), additionalHeaderFields: [:])
        } catch {
            // Closing the window isn't a problem to report.
            problem = (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin ? nil : error.localizedDescription
            return
        }
        let code = URLComponents(url: back, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "code" }?.value
        await change { try await self.api.signIn(code: code ?? "", verifier: verifier) }
    }

    /// This device forgets the account; it's still there to sign in to.
    func signOut() async {
        await api.signOut()
        summary = nil
    }

    /// Deletes the account, on every device, with its plan.
    func delete() async {
        busy = true
        defer { busy = false }
        do {
            try await api.deleteAccount()
            summary = nil
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    private func change(_ request: @escaping () async throws -> CloudAPI.Summary) async {
        busy = true
        defer { busy = false }
        do {
            summary = try await request()
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    /// `refresh`, and back to recognizing on device if the plan is over.
    func refresh(for session: LiveSession) async {
        await refresh()
        if !offersCloud, session.engine.isCloud, !session.status.isActive { session.engine = .apple }
    }
}

/// Instant's cloud, over HTTPS. Errors come as `KeyError`s, worded for the person.
struct CloudAPI: Sendable {
    struct Summary: Codable, Equatable {
        /// Signed in, and with whom ("apple", "google").
        var signedIn: Bool?
        var provider: String?
        /// Nil: no plan (or it ended).
        var plan: String?
        /// Cloud recognition a month, and how much of it is used.
        var monthlySeconds: Int
        var usedSeconds: Int
        /// When the plan ends (Unix seconds), if it does.
        var expiresAt: Int?
        /// When the month's use starts over.
        var periodEnd: Int
    }

    enum Failure: Error { case signedOut }

    private var base: URL {
        #if DEBUG
        if let url = ProcessInfo.processInfo.environment["INSTANT_CLOUD_URL"].flatMap(URL.init(string:)) { return url }
        #endif
        return URL(string: "https://api.instantcaptions.app")!
    }

    func account() async throws -> Summary {
        try await send("GET", "v1/account")
    }

    /// A reply that comes with a session: a new account's, or the one signed in to.
    private struct Session: Decodable {
        let token: String?
        let account: Summary
    }

    func redeem(_ code: String) async throws -> Summary {
        try await begin("v1/redeem", ["code": code])
    }

    func signInWithApple(identityToken: String, nonce: String) async throws -> Summary {
        try await begin("v1/signin/apple", ["identityToken": identityToken, "nonce": nonce])
    }

    /// Who an account can sign in with, on their web page.
    enum Provider: String { case apple, google }

    /// Where signing in on the web starts. `challenge` is the SHA-256 of the secret `signIn`
    /// then proves it has.
    func signInPage(_ provider: Provider, challenge: String) -> URL {
        base.appending(path: "v1/signin/\(provider.rawValue)").appending(queryItems: [URLQueryItem(name: "challenge", value: challenge)])
    }

    func signIn(code: String, verifier: String) async throws -> Summary {
        try await begin("v1/signin/exchange", ["code": code, "verifier": verifier])
    }

    private func begin(_ path: String, _ body: [String: String]) async throws -> Summary {
        let session: Session = try await send("POST", path, body: body)
        if let token = session.token { CloudToken.save(token) }
        return session.account
    }

    func signOut() async {
        struct Done: Decodable {}
        let _: Done? = try? await send("POST", "v1/signout")
        CloudToken.save(nil)
    }

    func deleteAccount() async throws {
        struct Done: Decodable {}
        do {
            let _: Done = try await send("POST", "v1/account/delete")
        } catch Failure.signedOut {}
        CloudToken.save(nil)
    }

    /// A key for one connection to Soniox.
    func speechKey() async throws -> String {
        struct Key: Decodable { let key: String }
        guard CloudToken.load() != nil else { throw KeyError(Self.message("no_plan")) }
        do {
            let key: Key = try await send("POST", "v1/speech/key")
            return key.key
        } catch Failure.signedOut {
            throw KeyError(Self.message("no_plan"))
        }
    }

    private func send<Reply: Decodable>(_ method: String, _ path: String, body: [String: String]? = nil) async throws -> Reply {
        var request = URLRequest(url: base.appending(path: path))
        request.httpMethod = method
        request.timeoutInterval = 15
        if let token = CloudToken.load() { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpBody = try JSONEncoder().encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw KeyError(String(localized: "連不上 Instant 雲端，請檢查網路。"), transient: true)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let code = (try? JSONDecoder().decode([String: String].self, from: data))?["error"] ?? ""
            if code == "signed_out" { throw Failure.signedOut }
            throw KeyError(Self.message(code), transient: status >= 500)
        }
        return try JSONDecoder().decode(Reply.self, from: data)
    }

    /// The cloud's error codes (cloud/src/index.ts), in words.
    private static func message(_ code: String) -> String {
        switch code {
        case "bad_code": String(localized: "兌換碼不正確。")
        case "code_used": String(localized: "這組兌換碼已經用完了。")
        case "too_many": String(localized: "試太多次了，請稍後再試。")
        case "apple": String(localized: "無法用 Apple 登入，請再試一次。")
        case "signin": String(localized: "登入沒有完成，請再試一次。")
        case "no_plan": String(localized: "這台裝置沒有雲端方案。請到設定輸入兌換碼，或關掉雲端辨識。")
        case "quota": String(localized: "這個月的雲端辨識時數用完了。請到設定關掉雲端辨識，改用裝置上辨識。")
        default: String(localized: "雲端辨識暫時無法使用，請稍後再試。")
        }
    }
}

/// The account's session token, in the keychain. Debug builds keep their own: a keychain item
/// is its maker's, and macOS asks for the login password when a build signed otherwise reads it.
enum CloudToken {
    private static var query: [String: Any] {
        #if DEBUG
        let service = "app.instantcaptions.instant.cloud.debug"
        #else
        let service = "app.instantcaptions.instant.cloud"
        #endif
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "session",
        ]
    }

    #if DEBUG
    /// INSTANT_CLOUD_TOKEN_FILE=<file> keeps a test copy's token there, not in the keychain, and
    /// what its account has isn't kept in the settings, which a copy shares with the installed app.
    private static let file = ProcessInfo.processInfo.environment["INSTANT_CLOUD_TOKEN_FILE"].map(URL.init(fileURLWithPath:))
    static var inKeychain: Bool { file == nil }
    #else
    static let inKeychain = true
    #endif

    static func load() -> String? {
        #if DEBUG
        if let file { return try? String(contentsOf: file, encoding: .utf8) }
        #endif
        var query = query
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    static func save(_ token: String?) {
        #if DEBUG
        if let file {
            if let token { try? token.write(to: file, atomically: true, encoding: .utf8) } else { try? FileManager.default.removeItem(at: file) }
            return
        }
        #endif
        SecItemDelete(query as CFDictionary)
        guard let token else { return }
        var item = query
        item[kSecValueData as String] = Data(token.utf8)
        // Read while the phone is locked too: listening goes on in the background.
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(item as CFDictionary, nil)
    }
}
