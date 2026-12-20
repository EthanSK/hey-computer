import Foundation

// "Pause video while speaking" follows the acoustic detector, independently
// of the words used for commands. Only observed audio can end a turn.
struct VideoSpeechDecision {
    enum Reason: Equatable {
        case quiet, playback, checking, nearby, manual, micOnly
    }

    private var notBefore = -Double.infinity
    private var manual = false
    private var manualQuietSince: Double?
    private var observedAt: Double?
    private(set) var waitingForEndpoint = false
    private(set) var active = false

    mutating func interrupt(at time: Double) {
        guard time.isFinite, time >= notBefore, time >= (observedAt ?? -.infinity) else { return }
        waitingForEndpoint = active || waitingForEndpoint
        active = false
        notBefore = time
        observedAt = nil
        manualQuietSince = nil
    }

    mutating func reset(at time: Double, manualControl: Bool = false) {
        self = Self()
        notBefore = time
        manual = manualControl
    }

    mutating func observe(speaking: Bool, local: Bool, levels: VideoSpeechLevels, at time: Double) -> Reason {
        guard time.isFinite, time > notBefore, time > (observedAt ?? -.infinity) else {
            return manual ? .manual : active ? .nearby : .quiet
        }
        if let previous = observedAt, time - previous > 0.35 { interrupt(at: previous) }
        observedAt = time
        if manual {
            // A spoken Play or Pause command is itself speech. Require a
            // continuous quiet interval before another turn can take over.
            if local { manualQuietSince = time; return .manual }
            if manualQuietSince == nil { manualQuietSince = time }
            guard !speaking, let start = manualQuietSince, time - start >= 1.12 else { return .manual }
            manual = false
        }

        // After a gap the detector preserves the turn while restarting
        // its quiet count. Keep the original hold until speech returns or
        // the detector actually observes the end. Never start on a tail.
        if !speaking {
            active = false
            waitingForEndpoint = false
        } else if local {
            active = true
            waitingForEndpoint = false
        }
        if active { return .nearby }
        if local || speaking { return .checking }
        return levels.before > 0.000006 && levels.after < levels.before * 0.5 ? .playback : .quiet
    }
}
