import Foundation

/// Who turns speech into text (and, for some, translates it): Apple's on-device recognizer, or a
/// cloud service the user has a key for. Cloud engines upload the audio.
///
/// Everything the app shows or needs about an engine is in its `info`. Adding one takes a case,
/// its `info`, and its provider in `makeProvider`.
public enum SpeechEngine: String, CaseIterable, Identifiable, Sendable {
    case apple
    case soniox
    case elevenLabs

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
        /// Keychain account the key is saved under.
        public let account: String
        /// Environment variable that stands in for it in development.
        public let environment: String
        /// Where to get one.
        public let url: URL
    }

    public var info: Info {
        switch self {
        case .apple: Info(
            name: "Apple", translates: false, key: nil,
            summary: String(localized: "在這台裝置上辨識，不需要網路，聲音不會離開裝置。", bundle: .module),
            languages: nil)
        case .soniox: Info(
            name: "Soniox", translates: true,
            key: Key(account: "soniox-api-key", environment: "SONIOX_API_KEY",
                     url: URL(string: "https://console.soniox.com")!),
            summary: String(localized: "聲音會即時上傳到 Soniox，辨識和翻譯都由 Soniox 處理。約 US$0.18／小時，翻譯不另外收費。", bundle: .module),
            // docs.soniox.com/stt/concepts/supported-languages, real-time and async alike.
            languages: """
                af sq ar az eu be bn bs bg ca zh hr cs da nl en et fi fr gl de el gu he hi hu is id it ja \
                kn kk ko lv lt mk ms ml mr no fa pl pt pa ro ru sr sk sl es su sw sv tl ta te th tr uk ur \
                uz vi cy
                """.split(separator: " ").map(String.init))
        case .elevenLabs: Info(
            name: "ElevenLabs", translates: false,
            key: Key(account: "elevenlabs-api-key", environment: "ELEVENLABS_API_KEY",
                     url: URL(string: "https://elevenlabs.io/app/settings/api-keys")!),
            summary: String(localized: "聲音會即時上傳到 ElevenLabs（Scribe v2 Realtime）辨識，在這台裝置上翻譯。約 US$0.39／小時。", bundle: .module),
            // The Scribe list on elevenlabs.io/docs/overview/capabilities/speech-to-text, in ISO
            // 639-1 where there is one (the service takes either).
            languages: """
                af am ar hy as ast az be bn bs bg my yue ca ceb ny hr cs da nl en et fil fi fr ff gl lg \
                ka de el gu ha he hi hu is ig id ga it ja jv kea kn kk km ko ku ky lo lv ln lt luo lb mk \
                ms ml mt zh mi mr mn ne nso no oc or ps fa pl pt pa ro ru sr sn sd si sk sl so es sw sv \
                ta tg te th tr uk umb ur uz vi cy wo xh zu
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
        case .elevenLabs: CloudProvider(ElevenLabs(options))
        }
    }
}
