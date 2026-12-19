import Foundation

// “Actual speech” needs both a nearby voiced sound after reduction and
// a fresh word from the command recogniser. Only times cross that boundary.
// No new model, microphone, voice profile or archived text. — GPT-6.3 Astra
struct VideoSpeechDecision {
    enum Reason: Equatable {
        case quiet, playback, waitingForWords, nearby, manual
    }

    // Ethan: “resume when I stop talking”. A nearby sound and a word
    // have to agree throughout the hold, not just for its first frame.
    // Pin the endpoint to capture time so repeating a partial can't renew it.
    private var lastMatchedWord: Double?
    private var word: Double?
    private var voiced: [Double] = []
    private var notBefore = -Double.infinity
    private var manual = false
    private var recovering = false
    private var recoveryStart: Double?
    private var observedAt: Double?
    private(set) var waitingForEndpoint = false

    // Missing frames are neither words nor evidence of silence. Keep any
    // manual override, and require a new run of observed audio before release.
    mutating func interrupt(at time: Double) {
        let pending = active || waitingForEndpoint
        reset(at: time, manualControl: manual)
        waitingForEndpoint = pending
        recovering = true
    }
    private(set) var active = false

    mutating func heardWord(at time: Double) {
        guard time.isFinite, time > notBefore, !manual, time > (word ?? -.infinity) else { return }
        word = time
    }

    mutating func reset(at time: Double, manualControl: Bool = false) {
        active = false
        word = nil
        lastMatchedWord = nil
        voiced.removeAll(keepingCapacity: true)
        notBefore = time
        manual = manualControl
        recoveryStart = nil
        observedAt = nil
        recovering = false
        waitingForEndpoint = false
    }

    mutating func observe(speaking: Bool, local: Bool, levels: VideoSpeechLevels, at time: Double) -> Reason {
        guard time > notBefore else { return manual ? .manual : .quiet }
        if let previous = observedAt, time <= previous { return active ? .nearby : manual ? .manual : .quiet }
        if let previous = observedAt, time - previous > 0.35, active || waitingForEndpoint {
            interrupt(at: previous)
        }
        observedAt = time
        if recovering {
            if recoveryStart == nil { recoveryStart = time }
            if !speaking && waitingForEndpoint {
                reset(at: time)
            } else if time - (recoveryStart ?? time) >= 1.12 {
                recovering = false
                waitingForEndpoint = false
            }
        }
        if manual {
            // A Play or Pause command is itself speech. Only a new turn
            // after observed quiet may take control again.
            if local { notBefore = time }
            if speaking || time - notBefore < 1.12 { return .manual }
            manual = false
        }
        voiced.removeAll { time - $0 > 0.85 }
        if local { voiced.append(time) }
        if !speaking {
            if active { reset(at: time) }
            return levels.before > 0.000006 && levels.after < levels.before * 0.5 ? .playback : .quiet
        }
        if let word, time - word <= 0.85, word <= time + 0.05,
           voiced.contains(where: { abs($0 - word) <= 0.26 }) {
            lastMatchedWord = word
            active = true
            recovering = false
            waitingForEndpoint = false
        }
        // Release after 720 ms without local voice. While the mic still
        // hears sustained vowels, tolerate a slow word update: the delayed
        // speech replay had a 2.16 s capture-to-next-result gap. Four
        // 560 ms decoder batches bound this grace even under continuous bleed.
        // Neither a stale final nor a timer without input extends the hold.
        if active, let matched = lastMatchedWord,
           time - matched >= 2.24 || time - (voiced.last ?? matched) >= 0.72 {
            reset(at: time)
            return .quiet
        }
        return active ? .nearby : .waitingForWords
    }
}

// Map the latest word to the same monotonic microphone clock as the detector.
// Revisions to older text and repeated finals must not start a second turn.
struct VideoSpeechWords {
    private var through = -Double.infinity

    mutating func observe(_ aligned: [(word: String, start: Double, end: Double)],
                          inputTime: Double, capturedAt: Double) -> Double? {
        guard let latest = aligned.last,
              latest.word.unicodeScalars.contains(where: CharacterSet.alphanumerics.contains),
              inputTime.isFinite, latest.end.isFinite, latest.end > through,
              latest.end >= 0, latest.end <= inputTime + 0.12 else { return nil }
        through = latest.end
        let age = max(0, inputTime - latest.end)
        guard age <= 0.85 else { return nil }
        return capturedAt - age
    }
}
