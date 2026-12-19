import Foundation

// “Actual speech” needs both a nearby voiced sound after reduction and
// a fresh word from the command recogniser. Only times cross that boundary.
// No new model, microphone, voice profile or archived text. — GPT-6.3 Astra
struct VideoSpeechDecision {
    enum Reason: Equatable {
        case quiet, playback, waitingForWords, nearby, manual
    }

    private var word: Double?
    private var voiced: [Double] = []
    private var notBefore = -Double.infinity
    private var manual = false
    private(set) var active = false

    mutating func heardWord(at time: Double) {
        guard time.isFinite, time > notBefore, !manual, time > (word ?? -.infinity) else { return }
        word = time
    }

    mutating func reset(at time: Double, manualControl: Bool = false) {
        active = false
        word = nil
        voiced.removeAll(keepingCapacity: true)
        notBefore = time
        manual = manualControl
    }

    mutating func observe(speaking: Bool, local: Bool, levels: VideoSpeechLevels, at time: Double) -> Reason {
        guard time > notBefore else { return manual ? .manual : .quiet }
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
        if !active, let word, time - word <= 0.85, word <= time + 0.05,
           voiced.contains(where: { abs($0 - word) <= 0.26 }) {
            active = true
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
