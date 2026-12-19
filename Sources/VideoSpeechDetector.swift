import Accelerate
import Foundation

// Ethan's “Pause video during voice” listens for nearby speech over Mac playback.
// Both streams are reduced to the same speech band. Estimate the acoustic path
// afresh on each window, so an old gain or Bluetooth delay cannot become a
// permanent subtraction. No voiceprint or transcription. — GPT-6.3 Astra
struct VideoSpeechDetector {
    static let rate = 8000
    static let hop = 320
    static let window = 2 * hop
    // Compare the whole Mac mix, including delayed AirPlay playback. Start
    // with a short valid history and grow it without delaying a new call.
    static let minimumHistory = rate / 2
    // Include callback batching, tap skew and the tail of the echo at 3 s.
    static let history = 3 * rate + rate / 4 + window
    private(set) var levels = VideoSpeechLevels()
    private(set) var nearbyFrame = false
    private var recent = 0
    private var closeFrame = false
    private var quiet = 0
    private(set) var speaking = false

    // Restart evidence collection after lost input. A turn already underway
    // must still get a complete endpoint after recovery. — GPT-6.3 Astra
    mutating func discontinuity() {
        recent = 0
        closeFrame = false
        quiet = 0
        nearbyFrame = false
        levels = VideoSpeechLevels()
    }

    // Count only observed audio. A gap in either stream is never evidence
    // of silence. The 1.12 s endpoint spans breaths in the overlap fixtures.
    // — GPT-6.3 Astra
    mutating func observe(_ mic: [Float], left: [Float], right: [Float]) -> Bool {
        guard mic.count == Self.window, right.count == left.count,
              left.isEmpty || (Self.minimumHistory...Self.history).contains(left.count) else { return speaking }
        let power = energy(mic)
        var local = false
        var clean = power
        if power > Float(mic.count) * (speaking ? 0.000006 : 0.000016) {
            var residual = mic
            // Fit the whole short window. Extrapolating an older vowel into
            // the newest samples can manufacture an apparent interruption.
            if !left.isEmpty, let fit = PlaybackProjection.fit(mic, left, second: left == right ? nil : right,
                train: mic.count, search: 0...(left.count - mic.count), back: 1000, ahead: 1000,
                paths: 6, minimum: 0.095, floor: 0.060) {
                residual = fit.rest
                clean = energy(residual)
            }
            // Allow a marginal third vote after two clear voiced frames.
            // Keep the stricter echo test throughout the turn so dialogue
            // cannot as easily extend a pause. — GPT-6.3 Astra
            let fraction: Float = !speaking && recent & 3 == 3 ? 0.23 : 0.29
            if clean > power * fraction, clean > Float(mic.count) * (speaking ? 0.000005 : 0.000012) {
                local = Self.voiced(residual)
            }
        }
        nearbyFrame = local
        levels = VideoSpeechLevels(before: power / Float(mic.count), after: clean / Float(mic.count))
        recent = (recent << 1 | (local ? 1 : 0)) & 15
        quiet = local && recent.nonzeroBitCount >= 2 ? 0 : min(quiet + 1, 28)
        // A strong additional voice close to the mic can interrupt sooner.
        // Require two consecutive pitched frames, most energy unexplained,
        // and the independent word gate in VideoSpeechDecision.
        let close = local && clean > power * 0.68 && clean > Float(mic.count) * 0.000144
        if recent.nonzeroBitCount >= 3 || (close && closeFrame) { speaking = true }
        closeFrame = close
        if quiet == 28 { speaking = false }
        return speaking
    }

    private func energy(_ x: [Float]) -> Float {
        var p: Float = 0
        vDSP_svesq(x, 1, &p, vDSP_Length(x.count))
        return p
    }

    // A periodic fundamental in a sustained, modulated signal. Reject isolated
    // clicks, low rumble, steady pure tones and unvoiced broadband noise.
    // — GPT-6.3 Astra
    private static func voiced(_ x: [Float]) -> Bool {
        var blocks = [Float](repeating: 0, count: 8)
        var crossings = 0
        for i in x.indices {
            blocks[i / 80] += x[i] * x[i]
            if i > 0, x[i].sign != x[i-1].sign { crossings += 1 }
        }
        let peak = blocks.max() ?? 0
        guard crossings > 10, crossings < 260, blocks.filter({ $0 > peak * 0.04 }).count >= 4,
              (blocks.min() ?? 0) < peak * 0.85 else { return false }
        let n = x.count - 112
        var ac = [Float](repeating: 0, count: 113)
        vDSP_conv(x, 1, x, 1, &ac, 1, 113, vDSP_Length(n))
        guard ac[0] > 0 else { return false }
        return (ac[19...].max() ?? 0) > 0.33 * ac[0]
    }

}

// Matched mean-square levels from the same 80 ms of mic input. These
// numbers alone go to the graph. Never retain samples or recognised words.
struct VideoSpeechLevels: Sendable, Equatable {
    var before: Float = 0
    var after: Float = 0
}

// Streaming box filter and DC blocker. Fractional sample counts carry over
// across callbacks, including 44.1 kHz devices. — GPT-6.3 Astra
struct VideoSpeechBand {
    private var phase = 0.0
    private var sum: Float = 0, count: Float = 0, dc: Float = 0
    mutating func append(_ value: Float, rate: Double) -> Float? {
        sum += value.isFinite ? value : 0
        count += 1
        phase += Double(VideoSpeechDetector.rate)
        guard phase >= rate else { return nil }
        phase -= rate
        let mean = sum / count
        sum = 0
        count = 0
        dc += 0.075 * (mean - dc)
        return mean - dc
    }
}
