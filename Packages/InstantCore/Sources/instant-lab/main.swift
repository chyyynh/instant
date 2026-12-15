import Foundation
import InstantCore
import InstantRelisten

// End-to-end runs of the live pipeline on real audio, played at real-time speed.
//
//   instant-lab run <audio> [--start s] [--duration s] [--source ja-JP] [--target zh-Hant-TW] [--trace file]
//                   [--engine apple|soniox] [--settle ms] [--stable ms] [--silence ms|off]
//   instant-lab report <trace.jsonl>
//   instant-lab relisten <audio> [--source ja-JP] [--models dir]
//
// --json <file>, for `run` and `relisten`, writes the captions with each word's times.
//
// `run` writes a trace (default /tmp/instant-trace.jsonl) and prints the report.
// --engine soniox recognizes in the cloud instead (needs SONIOX_API_KEY).
// The app writes the same trace when launched with INSTANT_TRACE=<file>.

@MainActor
func run(_ args: [String]) async -> Int32 {
    var args = args
    func option(_ name: String, _ fallback: String) -> String {
        guard let i = args.firstIndex(of: name), i + 1 < args.count else { return fallback }
        defer { args.removeSubrange(i...i + 1) }
        return args[i + 1]
    }
    let source = option("--source", "ja-JP")
    let target = option("--target", "zh-Hant-TW")
    let startAt = TimeInterval(option("--start", "0")) ?? 0
    let duration = TimeInterval(option("--duration", "0")) ?? 0
    let tracePath = option("--trace", "/tmp/instant-trace.jsonl")
    let jsonPath = option("--json", "")
    let settle = Int(option("--settle", ""))
    let stable = Int(option("--stable", ""))
    let silence = option("--silence", "")
    guard let engine = SpeechEngine(rawValue: option("--engine", "apple")) else { return usage() }
    guard let path = args.first else { return usage() }

    setenv("INSTANT_TRACE", tracePath, 1)
    let session = LiveSession(sourceLocale: Locale(identifier: source), targetLanguage: Locale.Language(identifier: target))
    session.engine = engine
    if let settle { session.settleDelay = .milliseconds(settle) }
    if let stable { session.stableDelay = .milliseconds(stable) }
    if silence == "off" { session.silenceToSettle = nil } else if let ms = Int(silence) { session.silenceToSettle = .milliseconds(ms) }
    let watchdog = Task { @MainActor in
        while !Task.isCancelled {
            if session.translationDownload != nil {
                print("翻譯語言包未安裝：系統設定 › 一般 › 語言與地區 › 翻譯語言，下載後重試。")
                exit(1)
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    print("▶︎ \(URL(fileURLWithPath: path).lastPathComponent) from \(Int(startAt))s\(duration > 0 ? " for \(Int(duration))s" : "") → \(tracePath)")
    await session.start(audioSource: FileAudioSource(url: URL(fileURLWithPath: path), startTime: startAt))
    if duration > 0 {
        try? await Task.sleep(for: .seconds(duration))
        await session.stop()
    }
    while session.status.isActive { try? await Task.sleep(for: .milliseconds(100)) }
    try? await Task.sleep(for: .seconds(2)) // let trailing translations land
    watchdog.cancel()
    // How many captions know when each of their words was said (playback lights them up).
    let timed = session.captions.filter { $0.words != nil }
    print("word times: \(timed.count) of \(session.captions.count) captions")
    if let sample = timed.dropFirst(timed.count / 2).first, let words = sample.words {
        print("  " + words.map { "\($0.text)[\(String(format: "%.2f", $0.start))–\(String(format: "%.2f", $0.end))]" }.joined(separator: " "))
    }
    if !jsonPath.isEmpty { dump(session.captions, to: jsonPath) }
    Trace.shared.event("lab.done", [
        "status": "\(session.status)",
        "lines": session.transcript.lines.map { ["id": $0.id, "source": $0.source, "translation": $0.translation ?? "", "final": $0.isFinal] as [String: any Sendable] },
    ])
    report(tracePath)
    if case .failed = session.status { return 1 }
    return 0
}

/// Hears a recording whole with the model the app re-recognizes with, and prints its captions.
/// The model is downloaded into `--models` (default: the app's) if it isn't there.
func relisten(_ args: [String]) async -> Int32 {
    var args = args
    func option(_ name: String, _ fallback: String) -> String {
        guard let i = args.firstIndex(of: name), i + 1 < args.count else { return fallback }
        defer { args.removeSubrange(i...i + 1) }
        return args[i + 1]
    }
    let source = option("--source", "ja-JP")
    let jsonPath = option("--json", "")
    let models = URL(fileURLWithPath: option("--models", RelistenModel.standardFolder.path), isDirectory: true)
    guard let path = args.first else { return usage() }
    do {
        if !RelistenModel.isInstalled(in: models) {
            print("downloading \(RelistenModel.name) into \(models.path)…")
            try await RelistenModel.install(in: models) { _ in }
        }
        let started = ContinuousClock.now
        let lines = try await Relistener.lines(of: URL(fileURLWithPath: path), source: Locale(identifier: source), modelFolder: models)
        let took = Trace.seconds(ContinuousClock.now - started)
        if !jsonPath.isEmpty { dump(lines, to: jsonPath) }
        for line in lines {
            print(String(format: "%7.2f–%7.2f  ", line.start, line.end) + line.source + (line.words == nil ? "  (no word times)" : ""))
        }
        let length = lines.map { $0.source.count }
        print("\(lines.count) captions in \(String(format: "%.1f", took)) s; \(lines.filter { $0.words != nil }.count) with word times; longest \(length.max() ?? 0) characters, \(length.filter { $0 <= 5 }.count) of 5 or fewer")
        return 0
    } catch {
        print("failed: \(error)")
        return 1
    }
}

/// Captions with their words' times, as JSON: to check the times against a recording's known ones.
func dump(_ lines: [Line], to path: String) {
    let captions = lines.map { line in
        ["start": line.start, "end": line.end, "source": line.source,
         "words": (line.words ?? []).map { [$0.text, $0.start, $0.end] as [Any] }] as [String: Any]
    }
    try? JSONSerialization.data(withJSONObject: captions, options: [.prettyPrinted]).write(to: URL(fileURLWithPath: path))
}

func usage() -> Int32 {
    print("usage: instant-lab run <audio> [--start s] [--duration s] [--source ja-JP] [--target zh-Hant-TW] [--trace file] [--engine apple|soniox]")
    print("       instant-lab report <trace.jsonl>")
    print("       instant-lab relisten <audio> [--source ja-JP] [--models dir]")
    return 2
}

// MARK: - Report

func report(_ path: String) {
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
        print("cannot read \(path)")
        return
    }
    let events = text.split(separator: "\n").compactMap { line in
        (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
    }
    func stage(_ name: String) -> [[String: Any]] { events.filter { $0["stage"] as? String == name } }
    func t(_ e: [String: Any]) -> Double { e["t"] as? Double ?? 0 }

    let results = stage("asr.result")
    let requests = stage("mt.request")
    let responses = stage("mt.response")
    let segs = stage("seg.update")
    // Lines a provider sent already translated (Soniox).
    let providerTranslated = results.filter { $0["kind"] as? String == "final" && $0["translation"] != nil }
    let finalLines = (events.last { $0["lines"] != nil }?["lines"] as? [[String: Any]]) ?? []
    let finalSources = Set(finalLines.compactMap { $0["source"] as? String })

    // When each line's text first appeared on screen, and when its translation landed.
    var appeared: [String: Double] = [:]
    for seg in segs {
        for key in ["added", "changed"] {
            for line in seg[key] as? [[String: Any]] ?? [] {
                if let source = line["source"] as? String, appeared[source] == nil { appeared[source] = t(seg) }
            }
        }
    }
    var translated: [String: Double] = [:]
    for response in responses {
        if let source = response["source"] as? String, translated[source] == nil { translated[source] = t(response) }
    }
    let firstTranslated = [responses.first, providerTranslated.first].compactMap { $0 }.map(t).min()
    let drafts = stage("mt.draft")
    let settles = segs.compactMap { $0["cause"] as? String }.filter { $0 == "settle" || $0 == "silence" }
    let lineWait = finalSources.compactMap { source in
        appeared[source].flatMap { start in translated[source].map { $0 - start } }
    }

    let audioEnd = stage("audio.end").last?["audio"] as? Double ?? stage("audio.fed").last?["audio"] as? Double ?? 0
    let lengths = finalLines.compactMap { ($0["source"] as? String)?.count }
    let stale = responses.filter { $0["stale"] as? Bool == true }.count
    let unused = requests.filter { !finalSources.contains($0["source"] as? String ?? "") }.count

    print("""

    ── e2e report ─────────────────────────────────────────
    audio played             \(fmt(audioEnd))s
    first recognized text    \(results.first.map { fmt(t($0)) + "s" } ?? "—")
    first translated line    \(firstTranslated.map { fmt($0) + "s" } ?? "—")
    first draft translation  \(drafts.first.map { fmt(t($0)) + "s" } ?? "—") (\(drafts.count) drafts)
    segments settled by      silence \(settles.filter { $0 == "silence" }.count), timer \(settles.filter { $0 == "settle" }.count)
    asr results              \(results.count) (\(results.filter { $0["kind"] as? String == "final" }.count) final)
    asr lag behind audio     \(stats(results.compactMap { $0["lag"] as? Double }))
    asr update interval      \(stats(zip(results.dropFirst(), results).map { t($0) - t($1) }))
    lines                    \(finalLines.count), length \(stats(lengths.map(Double.init), unit: " chars")); \(lengths.filter { $0 <= 2 }.count) of 1–2 chars
    line → translation wait  \(stats(lineWait))
    mt requests              \(requests.count) for \(finalLines.count) lines; \(unused) for text that didn't survive, \(stale) stale on arrival
    mt time                  \(stats(responses.compactMap { ($0["ms"] as? Int).map { Double($0) / 1000 } }))
    provider translations    \(providerTranslated.count); speech end → caption \(stats(providerTranslated.compactMap { $0["lag"] as? Double }))
    shown captions rewritten \(stage("seg.rewrite").count) (revisions under locked captions: \(stage("seg.realign").filter { $0["method"] as? String == "ending" }.count) realigned by ending, \(stage("seg.realign").filter { $0["method"] as? String == "count" }.count) by count)
    main-thread stalls       \(stage("main.stall").count) over 250ms, worst \(stage("main.load").compactMap { $0["worst_ms"] as? Int }.max().map { "\($0)ms" } ?? "—")
    errors                   \(events.filter { ($0["stage"] as? String)?.hasSuffix(".error") == true }.count)
    ───────────────────────────────────────────────────────
    """)
    for line in finalLines {
        print("  \(line["translation"] as? String ?? "")")
        print("    \(line["source"] as? String ?? "")")
    }
}

func fmt(_ value: Double) -> String { String(format: "%.2f", value) }

func stats(_ values: [Double], unit: String = "s") -> String {
    guard !values.isEmpty else { return "—" }
    let sorted = values.sorted()
    func p(_ q: Double) -> Double { sorted[min(sorted.count - 1, Int(Double(sorted.count) * q))] }
    return "median \(fmt(p(0.5)))\(unit), p90 \(fmt(p(0.9)))\(unit), max \(fmt(sorted.last!))\(unit)"
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "run": exit(await run(Array(arguments.dropFirst())))
case "report" where arguments.count > 1: report(arguments[1]); exit(0)
case "relisten": exit(await relisten(Array(arguments.dropFirst())))
default: exit(usage())
}
