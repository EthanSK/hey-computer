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
    func observe(speaking: Bool, now: Double, source: String = "microphone") {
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
            Diagnostics.shared.record("voice.video.hold", info: ["state": String(describing: state), "source": source])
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
    static let repliesPreference = "pauseVideoDuringCodexReplies"
    static let quietPreference = "videoResumeQuietMilliseconds"
    let monitor = VideoSpeechMonitor()
    private let replyReader: () -> any VideoReplyReading
    private var replyTask: Task<Void, Never>?
    private var replyCall: String?
    private var replyActive = false
    private var replyMissing = false
    private var replyManual = false
    private var quietMilliseconds = VideoSpeechDetector.defaultQuietMilliseconds
    private var reducing = false
    private let worker: VideoSpeechWorker
    private let suppliedBridge: NotificationReplyVideoHolding?
    private lazy var turn: VideoSpeechTurn = {
        let turn = VideoSpeechTurn(suppliedBridge ?? NotificationReplyVideoHold(requireBoundPlayer: true))
        turn.onResult = { [weak self] result in
            if let self, self.speaking { self.monitor.bridgeResult(result) }
        }
        return turn
    }()
    private var evidence = VideoSpeechDecision()
    private var generation = UUID()
    private var running = false
    // “Keep spoken command recognition separate.” A decoder reset used to play
    // the video while Ethan was still speaking. The mic check now carries on
    // through a reset. It stops after this long without any mic buffers.
    // Found and fixed by Claude Opus 5.6.
    nonisolated static let recoverySeconds = 2.0
    private let recoverySeconds: Double
    private var recovery: Task<Void, Never>?
    private var lastFrame = 0.0
    var onSpeech: ((Bool) -> Void)?
    private var speaking = false {
        didSet { if oldValue != speaking { onSpeech?(speaking) } }
    }

    init(bridge: NotificationReplyVideoHolding? = nil, reference: VideoSpeechReference? = nil,
         recoverySeconds: Double = PauseVideoDuringVoice.recoverySeconds,
         replyReader: @escaping () -> any VideoReplyReading = { VideoReplyAudio() }) {
        worker = VideoSpeechWorker(reference: reference)
        suppliedBridge = bridge
        self.recoverySeconds = recoverySeconds
        self.replyReader = replyReader
    }

    deinit { replyTask?.cancel(); recovery?.cancel() }

    private func followReplies(_ identifier: String?, uncertain: Bool) {
        if uncertain {
            // Losing proof of a call stops the tap. It cannot prove the
            // speaker finished, so don't release or renew on that basis.
            replyTask?.cancel()
            replyTask = nil
            replyCall = nil
            replyMissing = true
            monitor.setReply(nil)
            return
        }
        guard identifier != replyCall || (identifier == nil && replyMissing) else { return }
        replyTask?.cancel()
        replyTask = nil
        replyCall = identifier
        if identifier == nil || !replyMissing {
            replyActive = false
            replyManual = false
            replyMissing = false
        }
        monitor.setReply(nil)
        guard let identifier else { return }
        let reader = replyReader()
        replyTask = Task { [weak self] in
            while !Task.isCancelled, let delay = self?.quietMilliseconds {
                let value = await reader.read(quietMilliseconds: delay)
                guard !Task.isCancelled, let self, self.replyCall == identifier else { return }
                self.observeReply(value)
                try? await Task.sleep(for: .seconds(VideoSpeechDetector.hopSeconds))
            }
        }
    }

    private func observeReply(_ value: VideoReplyObservation) {
        guard value != .collecting else { return }
        monitor.setReply(value)
        replyMissing = value == .unavailable
        if replyMissing { return }
        if value == .quiet { replyManual = false }
        replyActive = value == .speaking && !replyManual
        reconcile(freshSpeech: replyActive)
    }

    // Each detector counts the same quiet interval in parallel. One browser
    // owner spans both voices, including handovers and short gaps. — GPT-6.3 Astra
    private func reconcile(freshSpeech: Bool = false) {
        let active = speaking || (replyActive && !replyMissing)
        // Quiet callbacks from the other source cannot keep stale speech alive.
        if active && !freshSpeech { return }
        if !active && (evidence.waitingForEndpoint || replyActive) { return }
        turn.observe(speaking: active, now: ProcessInfo.processInfo.systemUptime,
                     source: speaking ? "microphone" : "codex")
    }

    // Follow the one live command listener, even outside Codex Voice.
    // Switching the graph on or off never starts or stops a microphone. — GPT-6.3 Astra
    // `recovering` means Ethan still has listening on and only recognition is
    // restarting. Anything he turns off stops here at once. Found and fixed by Claude Opus 5.6.
    func follow(_ listener: SpeechListener, listening: Bool, recovering: Bool = false, enabled: Bool,
                hasVideoCommand: Bool, reduce: Bool, replyCall: String? = nil, uncertainCall: Bool = false,
                quietMilliseconds: Int = VideoSpeechDetector.defaultQuietMilliseconds) {
        self.quietMilliseconds = quietMilliseconds
        followReplies(hasVideoCommand ? replyCall : nil, uncertain: hasVideoCommand && uncertainCall)
        defer { reconcile() }
        let continuing = recovering && running
        let inactive: String?
        if !enabled { inactive = "Pause video while speaking is off" }
        else if !hasVideoCommand { inactive = "Turn on a video command in Agent Flow Bridge" }
        else if !listening && !continuing { inactive = Self.waitingForMicrophone }
        else { inactive = nil }
        if inactive == nil, !listening { awaitRecovery(listener) }
        else { recovery?.cancel(); recovery = nil }
        update(listener, inactive: inactive, reduce: reduce)
    }

    private static let waitingForMicrophone = "Waiting for the command microphone"

    // Mic buffers show that capture survived the reset. Without them, release
    // the video as before, only after a short wait. Found and fixed by Claude Opus 5.6.
    private func awaitRecovery(_ listener: SpeechListener) {
        guard recovery == nil else { return }
        let limit = recoverySeconds
        recovery = Task { [weak self, weak listener] in
            var wait = limit
            while true {
                do { try await Task.sleep(for: .seconds(wait)) } catch { return }
                guard !Task.isCancelled, let self, let listener else { return }
                let age = ProcessInfo.processInfo.systemUptime - self.lastFrame
                if age < limit { wait = limit - age; continue }
                self.recovery = nil
                self.update(listener, inactive: Self.waitingForMicrophone, reduce: self.reducing)
                self.reconcile()
                return
            }
        }
    }

    private func update(_ listener: SpeechListener, inactive: String?, reduce: Bool) {
        let active = inactive == nil
        guard running != active || monitor.reducing != reduce || monitor.inactiveReason != inactive else { return }
        generation = UUID()
        listener.onLiveMicrophone = nil
        reducing = reduce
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
        guard running || replyCall != nil || replyActive else { return }
        replyManual = replyCall != nil || replyActive
        replyActive = false
        generation = UUID()
        evidence.reset(at: ProcessInfo.processInfo.systemUptime, manualControl: true)
        turn.finish()
        speaking = false
        if running { monitor.manualControl() }
    }

    private func receive(_ frame: AVAudioPCMBuffer, at time: Double, gap: Bool) {
        guard running else { return }
        lastFrame = time
        if gap { generation = UUID(); evidence.interrupt(at: time); speaking = false; monitor.unavailable() }
        let token = generation
        // The mic can arrive before its matching playback callback. Comparing
        // it with only older samples classified restarted dialogue as speech.
        // Give the reference one analysis hop to catch up, off the command path.
        // Found and fixed by GPT-6.3 Astra.
        if reducing {
            DispatchQueue.main.asyncAfter(deadline: .now() + VideoSpeechDetector.hopSeconds) { [weak self] in
                guard let self, self.generation == token else { return }
                self.compare(frame, at: time, gap: gap, token: token)
            }
        } else {
            compare(frame, at: time, gap: gap, token: token)
        }
    }

    private func compare(_ frame: AVAudioPCMBuffer, at time: Double, gap: Bool, token: UUID) {
        worker.process(frame, time: time, gap: gap, hasOwner: turn.hasOwner,
                       quietMilliseconds: quietMilliseconds) { [weak self] decision in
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
            self.reconcile(freshSpeech: self.speaking)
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
    private var opensTap = false
    private var upkeep = VideoReferenceUpkeep()
    private var reportedUnavailable = false
    private var referenceGeneration: UInt64?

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
            opensTap = active && reducing && suppliedReference == nil
            upkeep = VideoReferenceUpkeep()
            reportedUnavailable = false
        }
    }
    // Called only for a real live mic frame. Neither a preference read nor a
    // recognition fixture opens a tap. An existing turn survives a new tap:
    // its fresh history can still show that Ethan stopped.
    // Found by Claude Opus 5.6 and GPT-6.3 Astra. Fixed by Claude Opus 5.6.
    private func keepTapOpen() {
        let now = ProcessInfo.processInfo.systemUptime
        guard opensTap, upkeep.due(at: now) else { return }
        let route = VideoSpeechTap.outputRoute()
        guard upkeep.needsTap(route: route, heardAt: tap?.reference.heardAt ?? 0, at: now) else { return }
        tap = nil
        referenceGeneration = nil
        let input = VideoSpeechTap()
        if input.start(.mac) {
            tap = input
            detector.outputDelay = VideoSpeechTap.outputDelay()
        } else if !reportedUnavailable {
            reportedUnavailable = true
            Diagnostics.shared.record("voice.video.reference_unavailable")
        }
        upkeep.opened(tap != nil, route: route, at: ProcessInfo.processInfo.systemUptime)
    }
    private func reset() {
        mic.removeAll(keepingCapacity: true)
        detector.discontinuity()
        band = VideoSpeechBand()
        last = 0
    }
    func process(_ buffer: AVAudioPCMBuffer, time: Double, gap: Bool, hasOwner: Bool,
                 quietMilliseconds: Int, result: @escaping @MainActor (Observation?) -> Void) {
        queue.async { [self] in
            detector.quietMilliseconds = quietMilliseconds
            let hz = buffer.format.sampleRate
            guard let samples = buffer.floatChannelData?[0], (8000...384000).contains(hz),
                  ProcessInfo.processInfo.systemUptime - time < 0.25 else {
                reset()
                Task { @MainActor in result(nil) }
                return
            }
            keepTapOpen()
            let source = suppliedReference ?? tap?.reference
            let reference: (left: [Float], right: [Float], generation: UInt64, end: Double)? = reducing
                ? source?.snapshot(finishingTurn: hasOwner && detector.speaking, covering: time) : ([], [], 0, time)
            if gap || time - last > 0.30 || rate != hz || (referenceGeneration == nil) != (reference == nil) {
                reset()
            } else if referenceGeneration != reference?.generation {
                // The playback tap restarted between mic buffers. Its new history
                // cannot explain the previous 40 ms of mic audio. Align the filters
                // again without counting the gap as silence or losing observed quiet.
                // Found and fixed by GPT-6.3 Astra.
                mic.removeAll(keepingCapacity: true)
                band = VideoSpeechBand()
            }
            referenceGeneration = reference?.generation
            last = time
            rate = hz
            var value: Observation?
            for i in 0..<Int(buffer.frameLength) {
                guard let v = band.append(samples[i], rate: hz) else { continue }
                mic.append(v)
                if mic.count == VideoSpeechDetector.window {
                    if let reference {
                        let after = reference.end - time + Double(Int(buffer.frameLength) - 1 - i) / hz
                        let speech = detector.observe(mic, left: reference.left, right: reference.right,
                                                      behind: Int((after * Double(VideoSpeechDetector.rate)).rounded()))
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
