import Accelerate
import Foundation

// Ethan's “Pause video while speaking” listens for nearby speech over Mac playback.
// Both streams are reduced to the same speech band. Estimate the acoustic path
// afresh on each window, so an old gain or Bluetooth delay cannot become a
// permanent subtraction. No voiceprint or transcription. — GPT-6.3 Astra
struct VideoSpeechDetector {
    static let rate = 8000
    static let hop = 320
    static let window = 2 * hop
    static let hopSeconds = Double(hop) / Double(rate)
    static let defaultQuietMilliseconds = 500
    static let quietRange = 200...3000
    var quietMilliseconds = Self.defaultQuietMilliseconds
    private var quietHops: Int {
        let ms = min(Self.quietRange.upperBound, max(Self.quietRange.lowerBound, quietMilliseconds))
        return (ms * Self.rate + 1000 * Self.hop - 1) / (1000 * Self.hop)
    }
    // Compare the whole Mac mix, including delayed AirPlay playback. Start
    // with a short valid history and grow it without delaying a new call.
    static let minimumHistory = window
    // Include callback batching, tap skew and the tail of the echo at 3 s.
    static let history = 3 * rate + rate / 4 + window
    private(set) var levels = VideoSpeechLevels()
    private(set) var nearbyFrame = false
    // Delay in 8 kHz samples. The waveform always wins over the hardware hint.
    // This is the speaker path alone, without the window's place in its buffer.
    var outputDelay = 0
    private(set) var measuredDelay: Int?
    private var noise = NoiseFloor()
    private var recent = 0
    private var closeFrame = false
    private var quiet = 0
    private(set) var speaking = false

    // Restart evidence collection after lost input. A turn already underway
    // must still get a complete endpoint after recovery. — GPT-6.3 Astra
    mutating func discontinuity() {
        measuredDelay = nil
        noise = NoiseFloor()
        recent = 0
        closeFrame = false
        quiet = 0
        nearbyFrame = false
        levels = VideoSpeechLevels()
    }

    // Count only observed audio. A gap in either stream is never evidence
    // of silence. Each source counts the same quiet window in parallel.
    // — GPT-6.3 Astra
    //
    // `behind` is how many samples this window ends before the reference does.
    // A 16 kHz mic delivers 256 ms at once, so its first window is that much
    // older than its last. Counting that as speaker delay moved the search by
    // more than its own range on each new buffer. It then searched all three
    // seconds and could treat Mac dialogue as another voice “far from the last
    // confirmed speaker delay”. Found and fixed by Claude Opus 5.6.
    mutating func observe(_ mic: [Float], left: [Float], right: [Float], behind: Int = 0) -> Bool {
        guard mic.count == Self.window, right.count == left.count,
              left.isEmpty || (Self.minimumHistory...Self.history).contains(left.count) else { return speaking }
        let power = PlaybackProjection.energy(mic, mic.indices)
        var local = false, close = false, weakInNoise = false
        var clean = power
        if power > Float(mic.count) * (speaking ? 0.000006 : 0.000016) {
            var residual = mic
            var offPath = false
            // Fit the whole short window. Extrapolating an older vowel into
            // the newest samples can manufacture an apparent interruption.
            if !left.isEmpty {
                let last = left.count - mic.count
                let second = left == right ? nil : right
                func fit(_ range: ClosedRange<Int>) -> (rest: [Float], power: Float, delay: Int)? {
                    guard let match = PlaybackProjection.fit(
                        mic, left, second: second, train: mic.count, search: range,
                        back: 1000, ahead: 1000, paths: 6, minimum: 0.095, floor: 0.060
                    ) else { return nil }
                    let remaining = PlaybackProjection.energy(match.rest, match.rest.indices)
                    return (match.rest, remaining, last - match.index - behind)
                }
                // Try the last good delay or the device estimate first. Only
                // trust it while playback explains at least 90% of the energy.
                let radius = Self.rate / 8
                let center = last - min(max(0, (measuredDelay ?? outputDelay) + behind), last)
                let nearby = max(0, center - radius)...min(last, center + radius)
                let limit = power * 0.10
                var match = fit(nearby)
                if nearby.count < last + 1, (match?.power ?? power) > limit {
                    match = fit(0...last)
                }
                if let match {
                    residual = match.rest
                    clean = match.power
                    if clean <= limit {
                        measuredDelay = match.delay
                    } else if let measuredDelay {
                        // Another voice may match an unrelated syllable
                        // far from the last confirmed speaker delay.
                        offPath = abs(match.delay - measuredDelay) > radius
                    }
                }
            }
            // A louder local voice can still be a minority of the total
            // during dialogue. All thresholds here are in mean-square units.
            let level = clean / Float(mic.count)
            let floor = noise.power
            let minimum = max(speaking ? 0.000005 : 0.000012, min(floor, 0.00009) * (speaking ? 1.75 : 3))
            let weak = level < 0.000125
            weakInNoise = weak && floor > 0.000010
            let fraction: Float = offPath && !weak ? 0.12 : 0.26
            if clean > power * fraction, level > minimum {
                local = Self.voiced(residual, noisy: floor > 0.000015 || noise.fresh,
                                    strong: level > max(0.0004, floor * 10))
                let strongFraction: Float = offPath ? 0.15 : 0.29
                let closeFraction: Float = level > 0.00022 ? strongFraction : 0.50
                if local, level > 0.00014, clean > power * closeFraction {
                    // Adjacent windows overlap. Require new sound in each
                    // half-window or one tap can be counted twice.
                    let tail = PlaybackProjection.energy(residual, Self.hop..<Self.window)
                    close = tail / Float(Self.hop) > max(0.000065, floor * 3)
                }
            }
        }
        nearbyFrame = local
        levels = VideoSpeechLevels(before: power / Float(mic.count), after: clean / Float(mic.count))
        if !local { noise.observe(levels.after) }
        recent = (recent << 1 | (local ? 1 : 0)) & 15
        let votes = recent.nonzeroBitCount
        quiet = local && (speaking || votes >= 2) ? 0 : min(quiet + 1, quietHops)
        // Two strong frames or three voiced frames in four. With weak
        // speech over steady noise, require the fourth frame to agree.
        // No wait for a word. Any voiced frame can extend an existing turn.
        if local, votes >= (weakInNoise ? 4 : 3) || (close && closeFrame) { speaking = true }
        closeFrame = close
        if quiet == quietHops { speaking = false }
        return speaking
    }

    // Ethan’s “constant noise offset” is what remains when neither speech
    // nor playback is present. Use the median of recent non-speech frames
    // so a knock or a single unusually good echo match cannot move it far.
    private struct NoiseFloor {
        private var frames = [Float]()
        var fresh: Bool { frames.count < 3 }
        var power: Float { frames.isEmpty ? 0 : frames.sorted()[frames.count / 2] }
        mutating func observe(_ value: Float) {
            frames.append(value)
            if frames.count > 24 { frames.removeFirst() }
        }
    }

    // A periodic fundamental in a sustained, modulated signal. Reject isolated
    // clicks, low rumble, steady pure tones and unvoiced broadband noise.
    // — GPT-6.3 Astra
    private static func voiced(_ x: [Float], noisy: Bool, strong: Bool) -> Bool {
        var blocks = [Float](repeating: 0, count: 8)
        var crossings = 0
        for i in x.indices {
            blocks[i / 80] += x[i] * x[i]
            if i > 0, x[i].sign != x[i-1].sign { crossings += 1 }
        }
        let peak = blocks.max() ?? 0
        guard peak < 0.54 * blocks.reduce(0, +), crossings > 10, crossings < 350,
              blocks.filter({ $0 > peak * 0.04 }).count >= 4,
              (blocks.min() ?? 0) < peak * 0.75 else { return false }
        let n = x.count - 112
        var ac = [Float](repeating: 0, count: 113)
        vDSP_conv(x, 1, x, 1, &ac, 1, 113, vDSP_Length(n))
        guard ac[0] > 0, (ac[19...].max() ?? 0) > 0.26 * ac[0] else { return false }
        if strong { return true }

        // A fan can also have a pitch. For weaker signals, check that
        // periodicity survives attenuating the low hum. With a noisy
        // background, look for changing energy in that band too.
        let slope = zip(x.dropFirst(), x).map(-)
        if noisy {
            var high = [Float](repeating: 0, count: 8)
            for i in slope.indices { high[i / 80] += slope[i] * slope[i] }
            guard (high.min() ?? 0) < 0.38 * (high.max() ?? 0) else { return false }
        }
        vDSP_conv(slope, 1, slope, 1, &ac, 1, 113, vDSP_Length(n - 1))
        return (ac[19...].max() ?? 0) > 0.20 * ac[0]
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
