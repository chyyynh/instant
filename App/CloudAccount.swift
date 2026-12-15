import Foundation
import InstantCore
import Security
import SwiftUI

/// This device's account with Instant's cloud (cloud/ in this repository), for cloud
/// recognition. Redeeming a code makes the account, which has no name or email: only a session
/// token, kept in the keychain. Without one the app never talks to the cloud.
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
    /// Redeeming, for the button.
    private(set) var busy = false
    /// Why the last redeem failed.
    private(set) var problem: String?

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

    func redeem(_ code: String) async {
        busy = true
        defer { busy = false }
        do {
            summary = try await api.redeem(code)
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

    func redeem(_ code: String) async throws -> Summary {
        struct Redeemed: Decodable {
            let token: String?
            let account: Summary
        }
        let redeemed: Redeemed = try await send("POST", "v1/redeem", body: ["code": code])
        if let token = redeemed.token { CloudToken.save(token) }
        return redeemed.account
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
