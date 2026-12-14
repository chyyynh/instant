import InstantCore
import Security
import SwiftUI

/// A cloud speech service's API key, kept in the keychain. The variable named in `environment`
/// stands in for it in development.
struct APIKey {
    let account: String
    /// Used when the keychain has no key, e.g. in development.
    let environment: String

    static func speech(_ engine: SpeechEngine) -> APIKey {
        APIKey(account: engine.info.key?.account ?? "", environment: engine.info.key?.environment ?? "")
    }

    private var query: [String: Any] {[
        kSecClass as String: kSecClassGenericPassword,
        // The bundle ID before 0.2; kept so keys saved then are still found.
        kSecAttrService as String: "io.github.chyyynh.instant",
        kSecAttrAccount as String: account,
    ]}

    func load() -> String? {
        guard !account.isEmpty else { return nil }
        #if DEBUG
        // A second copy for screenshots (DevAutomation) would ask for the keychain.
        if ProcessInfo.processInfo.environment["INSTANT_NO_KEYCHAIN"] == "1" { return nil }
        #endif
        var query = query
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data {
            return String(decoding: data, as: UTF8.self)
        }
        return ProcessInfo.processInfo.environment[environment].flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Whether there's a key, without reading it: reading asks for the keychain when the key was
    /// saved by another build of Instant (a debug one, or before 0.2), so it waits until a cloud
    /// engine starts.
    var isSet: Bool {
        guard !account.isEmpty else { return false }
        #if DEBUG
        if ProcessInfo.processInfo.environment["INSTANT_NO_KEYCHAIN"] == "1" { return false }
        #endif
        var query = query
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        if SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess { return true }
        return ProcessInfo.processInfo.environment[environment].map { !$0.isEmpty } ?? false
    }

    func save(_ key: String?) {
        SecItemDelete(query as CFDictionary)
        guard let key, !key.isEmpty else { return }
        var item = query
        item[kSecValueData as String] = Data(key.utf8)
        SecItemAdd(item as CFDictionary, nil)
    }
}
