@preconcurrency import AVFoundation

/// Captures the default input device (Mac microphone, iPhone microphone, AirPods, USB mic…).
@MainActor
public final class MicrophoneSource: AudioSource {
    private let engine = AVAudioEngine()
    private var continuation: AsyncStream<AudioChunk>.Continuation?

    public init() {}

    /// Why listening to the microphone can't start, when that's known before trying: there's no
    /// microphone at all (a Mac mini with nothing plugged in).
    public static var unavailable: AudioSourceError? {
        #if os(macOS)
        AVCaptureDevice.default(for: .audio) == nil ? .unavailable(noMicrophone) : nil
        #else
        nil
        #endif
    }

    private static let noMicrophone = String(localized: "找不到麥克風。Mac mini 沒有內建麥克風，請接上外接麥克風、AirPods，或在「系統設定 › 聲音 › 輸入」選 iPhone。", bundle: .module)

    public func start() async throws -> AsyncStream<AudioChunk> {
        guard await AVAudioApplication.requestRecordPermission() else {
            throw AudioSourceError.permissionDenied(String(localized: "麥克風", bundle: .module))
        }
        #if os(iOS)
        let audioSession = AVAudioSession.sharedInstance()
        try audioSession.setCategory(.record, mode: .default)
        try audioSession.setActive(true)
        #endif

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        // The input format is the device's: empty with no input device at all (a Mac mini with
        // nothing plugged in). The output format looks fine regardless, and a tap on it then
        // throws an Objective-C exception that AppKit catches, abandoning this task halfway and
        // leaving the main thread marked as running it: the next main-actor check crashes.
        let device = input.inputFormat(forBus: 0)
        guard device.sampleRate > 0, device.channelCount > 0, format.sampleRate > 0, format.channelCount > 0 else {
            throw AudioSourceError.unavailable(Self.noMicrophone)
        }

        let (stream, continuation) = AsyncStream<AudioChunk>.makeStream(bufferingPolicy: .bufferingNewest(64))
        self.continuation = continuation
        // @Sendable: the tap runs on AVAudioEngine's realtime queue. Without it the closure would
        // inherit this class's main-actor isolation and trap on that queue's isolation check.
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { @Sendable buffer, _ in
            continuation.yield(AudioChunk(buffer))
        }
        engine.prepare()
        try engine.start()
        return stream
    }

    public func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        continuation?.finish()
        continuation = nil
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
}
