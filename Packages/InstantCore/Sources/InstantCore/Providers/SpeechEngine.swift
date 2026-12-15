import Foundation

/// Who turns speech into text (and, for some, translates it): Apple's on-device recognizer, or a
/// cloud service. Cloud engines upload the audio.
///
/// Soniox's keys come from Instant's cloud (cloud/), for an account with a plan: short-lived
/// ones, so the audio goes straight from the app to Soniox. In development a key in the
/// environment does instead.
///
/// Everything the app shows or needs about an engine is in its `info`. Adding one takes a case,
/// its `info`, and its provider in `makeProvider`.
public enum SpeechEngine: String, CaseIterable, Identifiable, Sendable {
    case apple
    case soniox

    public var id: String { rawValue }

    public struct Info: Sendable {
        public let name: String
        /// Translates as it recognizes, so lines aren't translated on device.
        public let translates: Bool
        /// The cloud service's API key. Nil on device.
        public let key: Key?
        /// Spoken languages, as language codes. Nil: ask the system (Apple).
        let languages: [String]?
    }

    public struct Key: Sendable {
        /// The environment variable that holds one, in development.
        public let environment: String
    }

    public var info: Info {
        switch self {
        case .apple: Info(
            name: "Apple", translates: false, key: nil,
            languages: nil)
        case .soniox: Info(
            name: "Soniox", translates: true,
            key: Key(environment: "SONIOX_API_KEY"),
            // docs.soniox.com/stt/concepts/supported-languages, real-time and async alike.
            languages: """
                af sq ar az eu be bn bs bg ca zh hr cs da nl en et fi fr gl de el gu he hi hu is id it ja \
                kn kk ko lv lt mk ms ml mr no fa pl pt pa ro ru sr sk sl es su sw sv tl ta te th tr uk ur \
                uz vi cy
                """.split(separator: " ").map(String.init))
        }
    }

    public var name: String { info.name }
    /// The key in the engine's environment variable, for development.
    public var environmentKey: String? {
        info.key.flatMap { ProcessInfo.processInfo.environment[$0.environment] }.flatMap { $0.isEmpty ? nil : $0 }
    }
    public var isCloud: Bool { info.key != nil }
    public var translates: Bool { info.translates }

    /// Languages this engine recognizes. Apple's come with regions ("ja-JP"); a cloud service's
    /// are languages alone ("ja").
    public func supportedLocales() async -> [Locale] {
        guard let languages = info.languages else { return await AppleProvider.supportedLocales() }
        return languages.map(Locale.init(identifier:))
    }

    /// A provider for one session. Cloud engines ask `options.key` for their key.
    @MainActor
    public func makeProvider(_ options: ProviderOptions) -> SpeechProvider {
        switch self {
        case .apple: AppleProvider(locale: options.source)
        case .soniox: CloudProvider(Soniox(options))
        }
    }
}
