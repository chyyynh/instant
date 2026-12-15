import Foundation

/// Who turns speech into text (and, for some, translates it): Apple's on-device recognizer, or a
/// cloud service. Cloud engines upload the audio.
///
/// The app offers Apple alone. Soniox is for development, with its key in the environment, until
/// Instant has a cloud plan of its own (github.com/chyyynh/instant/issues/1).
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
        /// Where the audio goes and what it costs, for settings.
        public let summary: String
        /// Spoken languages, as language codes. Nil: ask the system (Apple).
        let languages: [String]?
    }

    public struct Key: Sendable {
        /// The environment variable it's read from.
        public let environment: String
    }

    public var info: Info {
        switch self {
        case .apple: Info(
            name: "Apple", translates: false, key: nil,
            summary: String(localized: "在這台裝置上辨識，不需要網路，聲音不會離開裝置。", bundle: .module),
            languages: nil)
        case .soniox: Info(
            name: "Soniox", translates: true,
            key: Key(environment: "SONIOX_API_KEY"),
            summary: String(localized: "聲音會即時上傳到 Soniox，辨識和翻譯都由 Soniox 處理。約 US$0.18／小時，翻譯不另外收費。", bundle: .module),
            // docs.soniox.com/stt/concepts/supported-languages, real-time and async alike.
            languages: """
                af sq ar az eu be bn bs bg ca zh hr cs da nl en et fi fr gl de el gu he hi hu is id it ja \
                kn kk ko lv lt mk ms ml mr no fa pl pt pa ro ru sr sk sl es su sw sv tl ta te th tr uk ur \
                uz vi cy
                """.split(separator: " ").map(String.init))
        }
    }

    public var name: String { info.name }
    public var isCloud: Bool { info.key != nil }
    public var translates: Bool { info.translates }

    /// Languages this engine recognizes. Apple's come with regions ("ja-JP"); a cloud service's
    /// are languages alone ("ja").
    public func supportedLocales() async -> [Locale] {
        guard let languages = info.languages else { return await AppleProvider.supportedLocales() }
        return languages.map(Locale.init(identifier:))
    }

    /// A provider for one session. `options.apiKey` must be set for cloud engines.
    @MainActor
    public func makeProvider(_ options: ProviderOptions) -> SpeechProvider {
        switch self {
        case .apple: AppleProvider(locale: options.source)
        case .soniox: CloudProvider(Soniox(options))
        }
    }
}
