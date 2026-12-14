import Foundation
import InstantCore
import NemotronStreamingASR

// nemotron-lab <audio> [--source ja-JP] [--target zh-Hant-TW] [--trace file] [--start s] [--duration s]
// Plays the file at real-time speed through LiveSession with Nemotron recognizing; the trace is
// the same as instant-lab's (read it with `instant-lab report`).

@MainActor
func main() async -> Int32 {
    var args = Array(CommandLine.arguments.dropFirst())
    func option(_ name: String, _ fallback: String) -> String {
        guard let i = args.firstIndex(of: name), i + 1 < args.count else { return fallback }
        defer { args.removeSubrange(i...i + 1) }
        return args[i + 1]
    }
    let source = option("--source", "ja-JP")
    let target = option("--target", "zh-Hant-TW")
    let tracePath = option("--trace", "/tmp/nemotron-trace.jsonl")
    let startAt = TimeInterval(option("--start", "0")) ?? 0
    let duration = TimeInterval(option("--duration", "0")) ?? 0
    guard let path = args.first else {
        print("usage: nemotron-lab <audio> [--source ja-JP] [--target zh-Hant-TW] [--trace file] [--start s] [--duration s]")
        return 2
    }

    let loading = Date()
    let model: NemotronStreamingASRModel
    do {
        model = try await NemotronStreamingASRModel.fromPretrained()
        try model.warmUp()
    } catch {
        print("model: \(error)")
        return 1
    }
    print("model ready in \(String(format: "%.1f", Date().timeIntervalSince(loading)))s")

    setenv("INSTANT_TRACE", tracePath, 1)
    let session = LiveSession(sourceLocale: Locale(identifier: source), targetLanguage: Locale.Language(identifier: target))
    session.makeProvider = { _ in NemotronProvider(model: model, language: source) }
    await session.start(audioSource: FileAudioSource(url: URL(fileURLWithPath: path), startTime: startAt))
    if case .failed(let message) = session.status {
        print("failed: \(message)")
        return 1
    }
    if duration > 0 {
        try? await Task.sleep(for: .seconds(duration))
        await session.stop()
    }
    while session.status.isActive { try? await Task.sleep(for: .milliseconds(100)) }
    try? await Task.sleep(for: .seconds(2))
    Trace.shared.event("lab.done", [
        "status": "\(session.status)",
        "lines": session.transcript.lines.map { ["id": $0.id, "source": $0.source, "translation": $0.translation ?? "", "final": $0.isFinal] as [String: any Sendable] },
    ])
    for line in session.transcript.lines {
        print("  \(line.translation ?? "—")\n    \(line.source)")
    }
    return 0
}

exit(await main())
