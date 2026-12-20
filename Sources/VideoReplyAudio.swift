import CoreAudio
import Foundation

// Ethan's “while Codex speaks” follows speech in Codex's own output during
// a confirmed call. Never take a reply signal from the Mac mix. — GPT-6.3 Astra
protocol VideoReplyReading: Sendable {
    func read(quietMilliseconds: Int) async -> VideoReplyObservation
}

enum VideoReplyObservation: Sendable, Equatable {
    case unavailable, collecting, speaking, quiet
}

struct VideoReplyDetector {
    private var detector = VideoSpeechDetector()
    private var left = [Float]()
    private var right = [Float]()

    mutating func interrupt() {
        left.removeAll(keepingCapacity: true)
        right.removeAll(keepingCapacity: true)
        detector.discontinuity()
    }

    mutating func consume(_ audio: (left: [Float], right: [Float], gap: Bool),
                          quietMilliseconds: Int) -> VideoReplyObservation {
        if audio.gap { interrupt() }
        guard audio.left.count == audio.right.count else { interrupt(); return .unavailable }
        detector.quietMilliseconds = quietMilliseconds
        left += audio.left
        right += audio.right
        var result = VideoReplyObservation.collecting
        while left.count >= VideoSpeechDetector.window {
            let range = 0..<VideoSpeechDetector.window
            let louder = PlaybackProjection.energy(left, range) >= PlaybackProjection.energy(right, range) ? left : right
            let active = detector.observe(Array(louder[range]), left: [], right: [])
            result = active ? .speaking : .quiet
            left.removeFirst(VideoSpeechDetector.hop)
            right.removeFirst(VideoSpeechDetector.hop)
        }
        return result
    }
}

// The on-demand worker owns its own private tap. It neither needs nor
// enables Voice Clarity's EQ, mixer or output routing. — GPT-6.3 Astra
actor VideoReplyAudio: VideoReplyReading {
    private var tap: VideoSpeechTap?
    private var helper: AudioObjectID?
    private var nextCheck = 0.0
    private var lastFrame = 0.0
    private var detector = VideoReplyDetector()

    static func audioHelper() -> AudioObjectID? {
        guard let app = VoiceBridge.currentApplication(), let path = app.bundleURL?.path else { return nil }
        let pid = app.processIdentifier
        let matches = VoiceClarityDiscovery.voiceHelpers(codexPID: pid, codexBundlePath: path,
            processes: VoiceClarityHAL.processes(codexPID: pid, spotifyPID: nil))
        guard matches.count == 1, let process = matches.first, process.object != kAudioObjectUnknown else { return nil }
        return process.object
    }

    func read(quietMilliseconds: Int) -> VideoReplyObservation {
        guard !Task.isCancelled else { return .unavailable }
        let now = ProcessInfo.processInfo.systemUptime
        if now >= nextCheck {
            let current = Self.audioHelper()
            if current != helper {
                tap = nil
                helper = current
                detector.interrupt()
            }
            if let current, tap == nil, !Task.isCancelled {
                let input = VideoSpeechTap()
                if input.start(.codex(current)) {
                    tap = input
                    lastFrame = now
                }
            }
            nextCheck = now + (tap == nil ? 2 : 1)
        }
        guard let tap else { return .unavailable }
        if let frame = tap.reference.takeReply() {
            lastFrame = now
            return detector.consume(frame, quietMilliseconds: quietMilliseconds)
        }
        guard now - lastFrame > 0.3 else { return .collecting }
        self.tap = nil
        detector.interrupt()
        return .unavailable
    }
}
