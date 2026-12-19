import AVFoundation
import Foundation

// One UUID per speaking turn. A manual Play during that turn must stick,
// so frames renew the existing share and never ask for a second pause.
// Only the bridge can release its own pause, including with other holders.
// — GPT-6.3 Astra
@MainActor final class VideoSpeechTurn {
    private let bridge: NotificationReplyVideoHolding
    private var owner: UUID?
    var hasOwner: Bool { owner != nil }
    private var renewal = 0.0
    var onResult: ((NotificationReplyCoordinator.MediaHold) -> Void)?
    init(_ bridge: NotificationReplyVideoHolding) { self.bridge = bridge }
    func observe(speaking: Bool, now: Double) {
        guard speaking else { finish(); return }
        if let owner {
            if now >= renewal {
                renewal = now + 5
                bridge.renew(owner)
            }
            return
        }
        let id = UUID()
        owner = id
        renewal = now + 5
        bridge.acquire(id) { [weak self] state in
            guard self?.owner == id else { return }
            self?.onResult?(state)
            Diagnostics.shared.record("voice.video.hold", info: ["state": String(describing: state)])
        }
    }
    func finish() {
        guard let id = owner else { return }
        owner = nil
        bridge.release(id) { confirmed in
            Diagnostics.shared.record("voice.video.release", info: ["confirmed": String(confirmed)])
        }
    }
}

@MainActor final class PauseVideoDuringVoice {
    static let preference = "pauseVideoDuringVoice"
    static let reductionPreference = "reduceMacAudioDuringVoice"
    let monitor = VideoSpeechMonitor()
    private let worker: VideoSpeechWorker
    private let suppliedBridge: NotificationReplyVideoHolding?
    private lazy var turn: VideoSpeechTurn = {
        let turn = VideoSpeechTurn(suppliedBridge ?? NotificationReplyVideoHold(requireBoundPlayer: true))
        turn.onResult = { [weak self] result in self?.monitor.bridgeResult(result) }
        return turn
    }()
    private var evidence = VideoSpeechDecision()
    private var generation = UUID()
    private var running = false
    var onSpeech: ((Bool) -> Void)?
    private var speaking = false {
        didSet { if oldValue != speaking { onSpeech?(speaking) } }
    }

    init(bridge: NotificationReplyVideoHolding? = nil, reference: VideoSpeechReference? = nil) {
        worker = VideoSpeechWorker(reference: reference)
        suppliedBridge = bridge
    }

    // Follow the one live command listener, even outside Codex Voice.
    // Switching the graph on or off never starts or stops a microphone.
    func follow(_ listener: SpeechListener, listening: Bool, enabled: Bool,
                hasVideoCommand: Bool, reduce: Bool) {
        let inactive: String?
        if !enabled { inactive = "Pause video when speaking is off" }
        else if !hasVideoCommand { inactive = "Turn on a video command in Agent Flow Bridge" }
        else if !listening { inactive = "Waiting for the command microphone" }
        else { inactive = nil }
        let active = inactive == nil
        guard running != active || monitor.reducing != reduce || monitor.inactiveReason != inactive else { return }
        generation = UUID()
        listener.onLiveMicrophone = nil
        if running { turn.finish() }
        speaking = false
        running = active
        evidence.reset(at: ProcessInfo.processInfo.systemUptime)
        monitor.reset(running: active, reducing: reduce, inactiveReason: inactive)
        worker.setActive(active, reducing: reduce)
        if active {
            listener.onLiveMicrophone = { [weak self] in self?.receive($0, at: $1, gap: $2) }
        }
    }

    func manualControl() {
        guard running else { return }
        generation = UUID()
        evidence.reset(at: ProcessInfo.processInfo.systemUptime, manualControl: true)
        turn.finish()
        speaking = false
        monitor.manualControl()
    }

    private func receive(_ frame: AVAudioPCMBuffer, at time: Double, gap: Bool) {
        guard running else { return }
        if gap { generation = UUID(); evidence.interrupt(at: time); monitor.unavailable() }
        let token = generation
        worker.process(frame, time: time, gap: gap, hasOwner: turn.hasOwner) { [weak self] decision in
            guard let self, self.generation == token, self.running,
                  ProcessInfo.processInfo.systemUptime - time < 0.30 else { return }
            guard let decision else {
                // No inferred silence or Play from missing audio. An unrenewed
                // bridge lease expires without starting any video. — GPT-6.3 Astra
                self.evidence.interrupt(at: time)
                self.speaking = false
                self.monitor.unavailable()
                return
            }
            if decision.micOnly {
                self.evidence.interrupt(at: time)
                self.speaking = false
                self.monitor.observe(levels: decision.levels, reason: .micOnly, at: time)
                return
            }
            let reason = self.evidence.observe(speaking: decision.speaking, local: decision.local,
                                               levels: decision.levels, at: time)
            self.speaking = self.evidence.active
            self.monitor.observe(levels: decision.levels, reason: reason, at: time)
            // A missing reference is not a request to resume playback.
            if !self.evidence.waitingForEndpoint {
                self.turn.observe(speaking: self.speaking, now: time)
            }
        }
    }
}

// Capture delivers immutable mono buffers. All Core Audio setup, comparison
// and disposal are serial, off the capture and UI threads. — GPT-6.3 Astra
private final class VideoSpeechWorker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "voice.video.audio", qos: .userInitiated)
    struct Observation: Sendable {
        let levels: VideoSpeechLevels
        let speaking: Bool
        let local: Bool
        var micOnly = false
    }
    private var reducing = true
    private let suppliedReference: VideoSpeechReference?
    private var tap: VideoSpeechTap?
    private var attempted = false
    private var paired = false

    init(reference: VideoSpeechReference?) {
        suppliedReference = reference
    }

    private var mic = [Float]()
    private var band = VideoSpeechBand()
    private var detector = VideoSpeechDetector()
    private var last = 0.0
    private var rate = 0.0

    func setActive(_ active: Bool, reducing: Bool) {
        queue.async { [self] in
            tap = nil
            detector = VideoSpeechDetector()
            reset()
            self.reducing = reducing
            attempted = !active || !reducing || suppliedReference != nil
        }
    }
    private func reset() {
        mic.removeAll(keepingCapacity: true)
        detector.discontinuity()
        band = VideoSpeechBand()
        last = 0
    }
    func process(_ buffer: AVAudioPCMBuffer, time: Double, gap: Bool, hasOwner: Bool,
                 result: @escaping @MainActor (Observation?) -> Void) {
        queue.async { [self] in
            let hz = buffer.format.sampleRate
            guard let samples = buffer.floatChannelData?[0], (8000...384000).contains(hz),
                  ProcessInfo.processInfo.systemUptime - time < 0.25 else {
                reset()
                Task { @MainActor in result(nil) }
                return
            }
            // Open the reference only upon receiving a real live mic frame.
            // Neither a preference read nor a recognition fixture opens a tap.
            if !attempted {
                attempted = true
                let input = VideoSpeechTap()
                if input.start() {
                    tap = input
                    detector.outputDelay = VideoSpeechTap.outputDelay()
                } else { Diagnostics.shared.record("voice.video.reference_unavailable") }
            }
            let source = suppliedReference ?? tap?.reference
            let reference: (left: [Float], right: [Float])? = reducing
                ? source?.snapshot(finishingTurn: hasOwner && detector.speaking) : ([], [])
            // Do not carry mic-only samples into the first playback comparison.
            if gap || time - last > 0.30 || rate != hz || paired != (reference != nil) { reset() }
            paired = reference != nil
            last = time
            rate = hz
            var value: Observation?
            for i in 0..<Int(buffer.frameLength) {
                guard let v = band.append(samples[i], rate: hz) else { continue }
                mic.append(v)
                if mic.count == VideoSpeechDetector.window {
                    if let reference {
                        let speech = detector.observe(mic, left: reference.left, right: reference.right)
                        value = Observation(levels: detector.levels, speaking: speech,
                                            local: detector.nearbyFrame || value?.local == true)
                    } else {
                        // Show live mic levels while the Mac is silent. No
                        // invented echo reduction, pause or release evidence.
                        detector.discontinuity()
                        let power = PlaybackProjection.energy(mic, mic.indices) / Float(mic.count)
                        value = Observation(levels: .init(before: power, after: power),
                                            speaking: false, local: false, micOnly: true)
                    }
                    mic.removeFirst(VideoSpeechDetector.hop)
                }
            }
            if let value { Task { @MainActor in result(value) } }
        }
    }
}
