@preconcurrency import AVFoundation

/// Where speech last ended, and where it began again after each silence, from loudness alone:
/// 20ms frames well above the running noise floor count as voice. Times are seconds of audio
/// since the session began, like recognizer tokens'.
///
/// The floor drops at once to a quieter frame and rises slowly (over ~10s), so it follows a
/// room's hum or a video's background but not the speech itself. Continuous loud background
/// (music) can keep it from ever seeing silence; the session then falls back to its timer.
final class SilenceDetector: @unchecked Sendable {
    /// Voice is at least this far above the floor…
    private let margin = 12.0
    /// …and above this, so near-digital silence with a tiny floor isn't "voice".
    private let minimumVoice = -55.0
    private let frameSeconds = 0.02

    private let lock = NSLock()
    private var heard = 0.0
    private var lastVoice = 0.0
    private var floor = -60.0
    /// Where voice began after at least `quiet` without any, and since when it had been quiet,
    /// oldest first: the last few minutes'.
    private var onsets: [(quietFrom: TimeInterval, at: TimeInterval)] = []
    private let quiet = 0.2

    /// Seconds of audio heard, and where the last voiced frame ended (0 before any).
    var state: (heard: TimeInterval, lastVoice: TimeInterval) {
        lock.withLock { (heard, lastVoice) }
    }

    /// Where voice began again within `range`, after a silence that had lasted since `start` or
    /// before: nil if there was sound in between, which a word with a stop in it has.
    func onset(in range: ClosedRange<TimeInterval>, quietFrom start: TimeInterval) -> TimeInterval? {
        lock.withLock { onsets.last { range.contains($0.at) && $0.quietFrom <= start }?.at }
    }

    func feed(_ buffer: AVAudioPCMBuffer) {
        let rate = buffer.format.sampleRate
        let frames = Int(buffer.frameLength)
        guard rate > 0, frames > 0 else { return }
        let step = max(Int(rate * frameSeconds), 1)
        var levels: [Double] = []
        levels.reserveCapacity(frames / step + 1)
        var offset = 0
        while offset < frames {
            let count = min(step, frames - offset)
            levels.append(Self.rmsDB(buffer, from: offset, count: count))
            offset += count
        }
        lock.withLock {
            var time = heard
            for (index, level) in levels.enumerated() {
                let duration = Double(min(step, frames - index * step)) / rate
                time += duration
                if level < floor { floor = level } else { floor += (level - floor) * 0.002 }
                if level > max(floor + margin, minimumVoice) {
                    if time - duration - lastVoice >= quiet { onsets.append((lastVoice, time - duration)) }
                    lastVoice = time
                }
            }
            if onsets.count > 2048 { onsets.removeFirst(1024) }
            heard = time
        }
    }

    /// RMS of the first channel over a range of frames, in dBFS.
    private static func rmsDB(_ buffer: AVAudioPCMBuffer, from start: Int, count: Int) -> Double {
        var sum = 0.0
        if let channel = buffer.floatChannelData?[0] {
            for i in start..<start + count { sum += Double(channel[i] * channel[i]) }
        } else if let channel = buffer.int16ChannelData?[0] {
            for i in start..<start + count {
                let sample = Double(channel[i]) / Double(Int16.max)
                sum += sample * sample
            }
        } else {
            return 0 // Unknown format: call it voice, so silence never settles early.
        }
        return 10 * log10(max(sum / Double(count), 1e-12))
    }
}
