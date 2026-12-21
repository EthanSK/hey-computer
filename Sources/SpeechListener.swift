import AudioToolbox
import AVFoundation
import Foundation
import CoreAudio

@MainActor final class SpeechListener {
    var onText: ((String, [(word: String, start: Double, end: Double)]) -> Void)?
    var onLevel: ((InputAudioLevel) -> Void)?
    var onStartingLevel: ((InputAudioLevel?) -> Void)?
    var onLiveMicrophone: ((AVAudioPCMBuffer, Double, Bool) -> Void)?
    var onError: ((Error) -> Void)?
    var onSession: (() -> Void)?
    var onWaiting: (() -> Void)?
    var onAudioActivity: ((Double, Double, Double) -> Void)?
    var onFrame: ((SpeechUpdate) -> Void)?
    var onCompletedCommandUtterance: ((CustomCommandUtterance) -> Void)?
    var commandRecognitionContext: (() -> CommandRecognitionContext?)?
    var matchesCustomCommandPhrase: ((String) -> Bool)?
    var customCommandPhrases: (() -> CustomScriptPhrases?)?
    var onRecordedCommandUtterance: ((CustomCommandUtterance) -> Void)?
    var onUtteranceEnd: (() -> Void)?
    var onReplyRecognition: ((NotificationReplyCore.Recognition) -> Void)?
    var onReplyInterruption: ((String) -> Void)?
    var onReplyProgress: ((Double) -> Void)?
    var needsReplyRecognition: (() -> Bool)?
    var onComputePlan: ((Double) -> Void)?
    var onInputNoiseReductionState: ((InputNoiseReductionState) -> Void)?
    // Ethan's optional “voice isolation” applies only to this listener's samples.
    // A change uses the existing fresh-context boundary, never a device restart.
    // — GPT-6.1 Sol
    var inputNoiseReductionEnabled = false {
        didSet {
            guard oldValue != inputNoiseReductionEnabled else { return }
            inputNoiseReductionRevision &+= 1
            discardPendingRecognition()
        }
    }
    private var inputNoiseReductionRevision: UInt64 = 0
    private(set) var inputNoiseReductionState: InputNoiseReductionState = .off
    private func reportInputNoiseReduction(_ state: InputNoiseReductionState) {
        guard inputNoiseReductionState != state else { return }
        inputNoiseReductionState = state
        onInputNoiseReductionState?(state)
    }
    var model: SpeechModel = .defaultModel
    var contextualPhrases = ["Hello Chat", "Bye Chat"]
    var recognitionWordHints: [String] = [] {
        didSet { if oldValue != recognitionWordHints { wordHintsRevision &+= 1 } }
    }
    var nemotronEnglish: NemotronEnglish = .defaultChoice {
        didSet { if oldValue != nemotronEnglish { wordHintsRevision &+= 1 } }
    }
    private var wordHintsRevision: UInt64 = 0
    var refreshInput: (() -> Void)?
    var inputDevice: (() throws -> AudioDeviceID)?
    var onConfigurationChange: (() -> Void)?
    var onDelay: (() -> Void)?
    var onRecovery: (() -> Void)?
    var onStall: ((Double) -> Void)?
    private(set) var resultCapturedAt: Double?
    private(set) var resultInputAudioTime: Double?
    private(set) var liveFrameDeadline: Double?
    private let diagnostics: Diagnostics?
    private var recordingProducer: Task<Void, Never>?
    private(set) var resultAudioSeconds = 0.0
    private(set) var resultWasFlushed = false
    private(set) var adoptedSpeech: WarmSpeechRPC?
    private(set) var recordingError: String?
    init(diagnostics: Diagnostics? = .shared) { self.diagnostics = diagnostics }
#if DEBUG
    // Recorded-only fixture ports exercise the real serial listener without a
    // speech model or microphone. Neither port exists in release. — GPT-6.1 Sol
    var recordedBackendFixture: (any SpeechBackend)?
    var inputNoiseReductionFailureFixture: InputNoiseReductionFailure?
    // Recorded-only "live" fixture (DEBUG). The real loop and the real watchdog run with an
    // injected clock, the live audio horizon of a microphone at `sampleRate`, and a
    // test-controlled watchdog sleep. Frames come only from `commandFixtureFeed`; no file
    // producer, microphone, model or audio device is involved. Release has none of this.
    // — Claude Opus 5.5
    struct RecordedLiveFixture {
        let clock: () -> Double
        let sampleRate: Double
        let sleep: (UInt64) async throws -> Void
    }
    var recordedLiveFixture: RecordedLiveFixture?
    private var liveFixtureActive = false
    @discardableResult func commandFixtureFeed(_ buffer: AVAudioPCMBuffer) -> UInt64? {
        guard liveFixtureActive, let continuation else { return nil }
        let mark = captureCursor.capture()
        let frame = Frame(buffer: buffer, sequence: mark.sequence, capturedAt: mark.capturedAt, audioEnd: nil)
        videoFeed?.yield(frame)
        continuation.yield(frame)
        return mark.sequence
    }
    var commandFixtureRecoveringStaleAudio: Bool { recoveringStaleAudio }
    func commandFixtureNewCaptureGeneration() -> Bool {
        guard Diagnostics.hasControlFixtureEnvironment, capture == nil else { return false }
        session = UUID() // The same identity edge as startOnce, with no capture or backend.
        recognitionBoundary()
        return true
    }
    // The existing isolated GateModel callback fixture supplies a real admission
    // clock without opening capture. Release has no test clock or control route. — GPT-6.1 Sol
    func commandFixtureClock(capturedAt: Double?, deadline: Double?, inputAudioTime: Double? = nil,
                             reset: Bool = false, continuablePause: Double? = nil, continuousRollover: Bool = false, perform: () -> Void) {
        let previousCapture = resultCapturedAt, previousDeadline = liveFrameDeadline, previousInputTime = resultInputAudioTime
        resultCapturedAt = capturedAt; liveFrameDeadline = deadline; resultInputAudioTime = inputAudioTime
        defer { resultCapturedAt = previousCapture; liveFrameDeadline = previousDeadline; resultInputAudioTime = previousInputTime }
        if reset { recognitionBoundary(continuablePause: continuablePause, continuousRollover: continuousRollover) }
        perform()
    }
#endif
    // Live input, pinned to the selected microphone before its unit starts.
    // AVAudioEngine's input node followed default-input changes (the Bose
    // call-profile bug described in MicrophoneCapture), so each start builds a
    // fresh, already-pinned unit; that setup emits no route event to settle.
    private var capture: MicrophoneCapture?
    private var processing: Task<Void, Never>?
    private var cleanup: Task<Void, Never>?
    private var progress = AudioProgressWatchdog(now: Diagnostics.now)
    private var watchdog: Task<Void, Never>?
    private var contextBoundary = SpeechContextBoundary()
    private var captureCursor = SpeechCaptureCursor()
    private var lastCommittedCaptureAt: Double?
    // Source callback identity remains raw for update handoff. Command/reply host
    // clocks instead describe the signal after the effect's measured delay.
    // — GPT-6.1 Sol
    private var resultSourceCapturedAt: Double?
    private var handoffObservation: WarmSpeechBoundaryObservation?
    var handoffEvidence: [String: Double] {
        ["capture_present": capture == nil ? 0 : 1,
         "recovering_stale": recoveringStaleAudio ? 1 : 0,
         "captured_uptime": captureCursor.lastCapturedAt ?? -1,
         "committed_uptime": lastCommittedCaptureAt ?? -1,
         "result_uptime": resultSourceCapturedAt ?? -1,
         "signal_uptime": resultCapturedAt ?? -1,
         "frame_deadline": liveFrameDeadline ?? -1,
         "observed_uptime": Diagnostics.now]
    }
    // Installed only for an explicit update Quit. The existing commit callback
    // drives it; normal frames have only the nil optional check. — Codex
    func atCommittedCaptureBoundary(deadline: Double,
        evaluate: @escaping () -> WarmSpeechBoundaryObservation.Decision) async -> Bool {
        guard capture != nil, handoffObservation == nil else { return false }
        let observation = WarmSpeechBoundaryObservation(deadline: deadline, evaluate: evaluate)
        handoffObservation = observation
        defer { if handoffObservation === observation { handoffObservation = nil } }
        return await observation.value()
    }
    var canHandoffCurrentCapture: Bool {
        let now = Diagnostics.now
        guard capture != nil, !recoveringStaleAudio, let processed = lastCommittedCaptureAt,
              resultSourceCapturedAt == processed,
              let captured = captureCursor.lastCapturedAt, let deadline = liveFrameDeadline,
              captured <= processed, now >= captured, now <= deadline else { return false }
        return contextBoundary.accepts(capturedAt: processed)
    }
    func pauseCaptureForHandoff() -> Bool {
        guard canHandoffCurrentCapture, let committed = lastCommittedCaptureAt,
              captureCursor.claimHandoff(processedAt: committed) else { return false }
        capture?.stop(); capture = nil
        diagnostics?.record("speech.update.capture_handoff", numbers: [
            "last_capture_uptime": captureCursor.lastCapturedAt ?? 0,
            "last_committed_uptime": committed, "handoff_uptime": captureCursor.handoffAt ?? 0])
        return true
    }
    private var replySpeech = NotificationReplySpeech()
    private var replyFinalize: ((Double) async throws -> Void)?
    private var replyFinalizeTask: Task<Void, Never>?
    private var replyFinalizeRequested: Double?
    private var replyEndFinalize: ((Double) async throws -> SpeechUpdate?)?
    private var replyUsesAnalyzer = false
    private var recoveringStaleAudio = false
    private var replyFinalizedThrough = -Double.infinity
    func discardPendingRecognition() {
        let mark = captureCursor.boundary()
        contextBoundary.invalidate(at: mark.capturedAt, nextSequence: mark.sequence)
    }
    func finalizeReplyRecognition(through hostTime: Double) {
        guard hostTime.isFinite, hostTime > replyFinalizedThrough else { return }
        replyFinalizeRequested = max(replyFinalizeRequested ?? -.infinity, hostTime)
        flushReplyFinalization()
    }
    private func flushReplyFinalization() {
        // Both notification controls use the selected neural SDK's real final result.
        // Initial Reply previously reached its no-op generic finalizer.
        // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
        // Neural commands are finalized serially below, between actual input frames.
        // Keep Apple's already-working analyzer callback path asynchronous.
        guard replyUsesAnalyzer else { return }
        guard replyFinalizeTask == nil, let requested = replyFinalizeRequested,
              let modelTime = replySpeech.modelTime(for: requested), let finalize = replyFinalize else { return }
        let token = session, batch = replySpeech.batch
        replyFinalizedThrough = requested; replyFinalizeRequested = nil
        replyFinalizeTask = Task { [weak self] in
            defer {
                if let self, self.session == token, self.replySpeech.batch == batch {
                    self.replyFinalizeTask = nil
                }
            }
            do { try await finalize(modelTime) }
            catch {
                guard let self, self.session == token, self.replySpeech.batch == batch else { return }
                self.onReplyInterruption?("recognition-finalization-failed")
                self.diagnostics?.failure("notification.reply.finalization_failed", error)
            }
        }
    }
    // These describe the provider boundary only during its synchronous session callback.
    private(set) var boundaryPause: Double?
    private(set) var boundaryContinuousRollover = false
    private(set) var boundaryLostAudio = false
    private func recognitionBoundary(continuablePause: Double? = nil, continuousRollover: Bool = false, lostAudio: Bool = false) {
        replyFinalizeTask?.cancel(); replyFinalizeTask = nil; replyFinalizeRequested = nil
        replyFinalizedThrough = -.infinity; replySpeech.boundary()
        boundaryLostAudio = lostAudio
        boundaryPause = continuablePause
        boundaryContinuousRollover = continuousRollover
        defer { boundaryPause = nil; boundaryContinuousRollover = false; boundaryLostAudio = false }
        onSession?()
        // Recording/SpeechCheck has no GateModel command context to advance
        // the custom grouping generation. Its provider batches stay independent.
        if commandRecognitionContext?() == nil { customSpeech = TimedCustomSpeech(); customGroup = nil }
    }
    private(set) var hasAlignedNativeWordTimes = false
    private(set) var nativeCommandWordTimes: [CommandRecognitionContext.Span]?
    func deliverCommandText(_ text: String, aligned: [CommandRecognitionContext.Span], native: [CommandRecognitionContext.Span]?) {
        // An SDK timestamp may be a real point. The tracker's arrival fallbacks
        // have the same shape and must never authorize a cross-model join.
        // Establish SDK origin and lexical alignment here. The context validates
        // each original clock and checks ordering across the whole junction.
        hasAlignedNativeWordTimes = native?.map(\.word) == PhraseMatcher.words(text)
        nativeCommandWordTimes = hasAlignedNativeWordTimes ? native : nil
        defer { hasAlignedNativeWordTimes = false; nativeCommandWordTimes = nil }
        onText?(text, aligned)
    }
    // REGRESSION F3-ORDER (R12; GPT-6.2 Astra r11): the built-in frame used to be delivered, and its
    // one word-ordered start queue drained, before this frame's saved-phrase completions were even
    // computed, so “fixture lamp pause music” could pause music before the earlier script. The
    // completions are now offered to the frame owner during onFrame: it takes them after its own
    // frame bookkeeping and queues each occurrence at its word (GateModel.checkStandaloneWake). They
    // are computed exactly once, under the caller's delivery guard (Reply ownership, session and
    // context boundary), which is evaluated when they are taken. A frame owner that does not take
    // them (the speech check, a refused frame) still receives them right after the frame, through
    // `observe`, as before. One decision for the live loop and the Debug fixture. — Claude Opus 5.5
    private var frameCustoms: (() -> [CustomCommandUtterance])?
    func takeFrameCustomCompletions() -> [CustomCommandUtterance] {
        guard let customs = frameCustoms else { return [] }
        frameCustoms = nil
        return customs()
    }
    func deliverCommandFrame(_ result: SpeechUpdate, usesNativeSegments: Bool = false, customGrouping: Bool? = nil,
                             recorded: Bool = false, deliverable: @escaping () -> Bool = { true }) {
        var frame = result
        if usesNativeSegments && frame.genuineFinalCount == nil { frame.genuineFinalCount = 0 }
        let observe = recorded ? onRecordedCommandUtterance : onCompletedCommandUtterance
        var customs: (() -> [CustomCommandUtterance])?
        if let customGrouping, observe != nil, let matches = matchesCustomCommandPhrase {
            customs = { [weak self] in
                guard let self else { return [] }
                // Always advance the custom ledgers, as before; deliver only when still owned.
                let completed = self.completedCommandUtterances(result, usesTimedGrouping: customGrouping,
                    usesNativeSegments: usesNativeSegments, matches: matches)
                return deliverable() ? completed : []
            }
        }
        // A recorded check delivers to its own observer after the frame, as before.
        frameCustoms = recorded ? nil : customs
        onFrame?(frame)
        let remaining = recorded ? customs : frameCustoms
        frameCustoms = nil
        if let remaining, let observe { for utterance in remaining() { observe(utterance) } }
    }
#if DEBUG
    // The Debug fixture's delivery guard: the same Reply-ownership and session terms as the live
    // loop. A fixture frame has no capture sequence, so the context-boundary term is not exercised.
    func commandFixtureDeliverable() -> () -> Bool {
        let handlingReply = needsReplyRecognition?() == true, token = session
        return { [weak self] in !handlingReply && self?.session == token }
    }
#endif
    private var customSpeech = TimedCustomSpeech()
    private var customGroup: UUID?
    func completedCommandUtterances(_ result: SpeechUpdate, usesTimedGrouping: Bool, usesNativeSegments: Bool = false, matches: (String) -> Bool) -> [CustomCommandUtterance] {
        let view = commandRecognitionContext?()
        guard view?.needsFreshWords != true || view?.canCompleteFrozen == true else { return [] }
        let changedGroup = view?.customGroup != customGroup
        if changedGroup {
            customSpeech = TimedCustomSpeech(); customGroup = view?.customGroup
        }
        // R12 (Ethan's literal policy; Astra r11 F3): the whole-alias repeated-attempt precedence
        // is gone. “Fixture lamp fixture lamp” is two complete occurrences, each run once, at any
        // separation; only the same recorded occurrence republished is refused (its claim).
        // — Claude Opus 5.5
        let registry = customCommandPhrases?()
        guard usesTimedGrouping else {
            // R11 CUST-N1 (Astra r10p1): a native genuine final or quiet completion delivers every
            // complete saved phrase inside it, each with its exact range, instead of only a final
            // that is one whole saved phrase. Finality, the pre-flush count, the cross-final joins
            // and their claims are unchanged. Without a registry the old whole delivery stays.
            // — Claude Opus 5.5
            func occurrences(_ utterance: CustomCommandUtterance) -> [CustomCommandUtterance] {
                guard let registry else { return [utterance] }
                return view?.customOccurrences(in: utterance, registry: registry) ?? registry.textOccurrences(in: utterance)
            }
            if let completed = view?.pendingNativeCustom() {
                let found = occurrences(completed).filter { matches($0.text) }
                if !found.isEmpty { return found }
            }
            // Apple's scheduled flush may retire a native segment before the
            // speaker has finished. Only pre-flush finals have immediate authority.
            let count = result.genuineFinalCount ?? (usesNativeSegments ? 0 : result.completedCommandUtterances.count)
            var earlierCustoms: [Range<Int>] = []
            return result.completedCommandUtterances.prefix(max(0, count)).flatMap { utterance -> [CustomCommandUtterance] in
                guard let view else { return occurrences(utterance) }
                guard let command = view.nativeFinal(utterance, registry: registry, earlierCustoms: earlierCustoms,
                                                     matches: matches) else { return [] }
                let found = occurrences(command)
                // The caller dispatches after this mapping. Keep earlier complete occurrences in
                // this callback separate, too: words of a saved phrase already found here are never
                // a later final's joined prefix. R12 (Astra r11 F3 native boundaries): only those
                // exact ranges, not the whole earlier segment, so “fixture fan fixture” then “lamp”
                // still joins its trailing “fixture”. — Claude Opus 5.5
                if count > 1 { earlierCustoms += found.map(\.wordRange) }
                return found
            }
        }
        // These providers finalize their whole hypothesis. Keep its full logical
        // indices for TimedCustomSpeech's emitted-word and acoustic-range ledger.
        let completed = result.completedCommandUtterances.map { utterance in
            guard let view, view.hasPrefix else { return CustomCommandUtterance(CommandRecognitionContext.softLines(utterance.text), wordRange: utterance.wordRange) }
            return CustomCommandUtterance(view.text, wordRange: 0..<view.spans.count)
        }
        if let text = result.text ?? (changedGroup ? view?.text : nil) {
            customSpeech.update(view?.text ?? CommandRecognitionContext.softLines(text),
                timings: view?.spans ?? result.wordTimings, matches: matches, registry: registry)
        }
        return customSpeech.completed(through: view?.commandTime(result.audioTime) ?? result.audioTime,
            quietFinals: completed, matches: matches, registry: registry)
    }
    private struct Frame {
        let buffer: AVAudioPCMBuffer
        let sequence: UInt64
        let capturedAt: Double
        let audioEnd: Double?
    }
    // Ethan's “pause a playing video quickly” must not wait on recognition.
    // Keep the owned buffers in order, even when the decoder is busy. Bound
    // the independent queue and signal a real gap if the UI falls behind.
    // Found by Claude Opus 5.6. Fixed by Claude Opus 5.6 and GPT-6.3 Astra.
    private var videoFeed: AsyncStream<Frame>.Continuation?
    private func startVideoFeed(_ token: UUID) -> AsyncStream<Frame>.Continuation {
        videoFeed?.finish()
        let (stream, feed) = AsyncStream<Frame>.makeStream(bufferingPolicy: .bufferingNewest(8))
        videoFeed = feed
        Task { @MainActor [weak self] in
            var expected: UInt64?
            for await frame in stream {
                guard let self, self.session == token else { break }
                let gap = expected.map { frame.sequence != $0 } ?? false
                expected = frame.sequence &+ 1
                self.onLiveMicrophone?(frame.buffer, frame.capturedAt, gap)
            }
        }
        return feed
    }
    private var continuation: AsyncStream<Frame>.Continuation?
    private var session = UUID()
    // Recognition resets keep this physical capture identity; a real restart changes it.
    // Read only, for bounded cross-boundary command refusal evidence. — GPT-6.1 Sol
    var commandCaptureGeneration: UUID { session }
    func recovered(since time: Double) -> Bool { progress.recovered(since: time) }
    // The loop's freshness, progress and watchdog clock. Always the uptime clock in
    // release; only an active DEBUG recorded-live fixture substitutes its own. — Claude Opus 5.5
    private var now: Double {
#if DEBUG
        if liveFixtureActive, let fixture = recordedLiveFixture { return fixture.clock() }
#endif
        return Diagnostics.now
    }

    // A USB route can change during a long model load, before GateModel
    // marks listening as running. Release only that unfinished input.
    func invalidateStartingInput() {
        guard let capture, !capture.recognition.ready else { return }
        capture.stop()
        self.capture = nil
        onStartingLevel?(nil)
    }

    private func open(_ capture: MicrophoneCapture, token: UUID, cursor captureCursor: SpeechCaptureCursor,
                      deliver: ((AVAudioPCMBuffer) -> Void)?) throws {
        let level: (InputAudioLevel) -> Void = { [weak self, weak capture] reading in
            if captureCursor.offerMeter(reading) {
                Task { @MainActor [weak self, weak capture] in
                    let latest = captureCursor.takeMeter()
                    guard let self, self.session == token, let capture, self.capture === capture, let latest else { return }
                    if capture.recognition.ready { self.onLevel?(latest) }
                    else { self.onStartingLevel?(latest) }
                }
            }
        }
        let configurationChanged: @Sendable () -> Void = { [weak self, weak capture] in
            Task { @MainActor [weak capture] in
                guard let self, self.session == token, let capture, self.capture === capture else { return }
                let hardware = capture.deviceFormat
                self.diagnostics?.record("speech.capture.configuration_changed", numbers: ["sample_rate": hardware?.mSampleRate ?? 0, "channels": Double(hardware?.mChannelsPerFrame ?? 0), "device": Double(capture.currentDevice ?? 0)], info: ["engine_running": String(capture.isRunning)])
                // Starting also reports its running state. A settled,
                // running pinned route needs no stop/model reload.
                let selected = try? self.inputDevice?()
                if capture.matches(selected, hardware: hardware) {
                    self.diagnostics?.record("speech.capture.configuration_settled")
                    return
                }
                if capture.recognition.ready { self.onConfigurationChange?() }
                else { self.invalidateStartingInput() }
            }
        }
        self.capture = capture
        do {
            try capture.start(bufferFrames: SpeechContinuity.captureFrames, onBuffer: deliver,
                              onLevel: level, onConfigurationChange: configurationChanged)
        } catch { self.capture = nil; throw error }
        diagnostics?.record("speech.capture.formats", numbers: capture.formatDiagnostics(),
                            info: ["phase": deliver == nil ? "meter_only" : "after_start"])
    }

    static func authorize() async throws {
#if DEBUG
        guard !Diagnostics.hasControlFixtureEnvironment else { throw CancellationError() }
#endif
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            throw BridgeError.message("Allow Microphone for Hey Mac in System Settings.")
        }
    }
    func start(recording: URL? = nil, channels: Int = 20, recoverBeforeAudio: Bool = false, recordedModelDirectory: URL? = nil) async throws {
#if DEBUG
        // A fixture HOME alone does not disconnect the Mac. Refuse before startOnce
        // touches the old session, capture cursor, model, warm worker or audio device.
        // Found by GPT-6.1 Sol. Fixed by GPT-6.2 Astra. — GPT-6.2 Astra
        guard recording != nil || !Diagnostics.hasControlFixtureEnvironment else { throw CancellationError() }
#endif
        let retryDelays: [Double] = [0.5, 1, 2]
        for attempt in 0...retryDelays.count {
            do {
                try Task.checkCancellation()
                try await startOnce(recording: recording, channels: channels, recoverBeforeAudio: recoverBeforeAudio, recordedModelDirectory: recordedModelDirectory)
                return
            } catch {
                let failure = error as NSError
                if !(error is CancellationError) { diagnostics?.failure("speech.capture.start_failed", error) }
                guard recording == nil, attempt < retryDelays.count, !Task.isCancelled,
                      failure.domain == NSOSStatusErrorDomain, failure.code == Int(kAudioUnitErr_FormatNotSupported) else { throw error }
                // The device format can change between reading it and starting
                // the unit. Retry only on this bounded recovery path, never on
                // every event; each attempt configures a fresh unit.
                diagnostics?.record("speech.capture.format_retry", numbers: ["attempt": Double(attempt + 1)])
                try await Task.sleep(nanoseconds: UInt64(retryDelays[attempt] * 1_000_000_000))
            }
        }
    }
    private func startOnce(recording: URL?, channels: Int, recoverBeforeAudio: Bool, recordedModelDirectory: URL?) async throws {
        let selectedModel = model
        stop()
        let token = UUID(); session = token
        await cleanup?.value
        guard session == token else { throw CancellationError() }
#if DEBUG
        let liveFixture = recording == nil ? nil : recordedLiveFixture
        liveFixtureActive = liveFixture != nil
        let captureCursor = liveFixture.map { SpeechCaptureCursor(clock: $0.clock) } ?? SpeechCaptureCursor()
#else
        let captureCursor = SpeechCaptureCursor()
#endif
        self.captureCursor = captureCursor
        // A new physical capture is a fresh recognition context. A stale-audio recovery left
        // pending by the previous capture (loop discard followed by a restart) must not fire a
        // late onRecovery, or block update handoff, in this one. — Claude Opus 5.5
        recoveringStaleAudio = false
        lastCommittedCaptureAt = nil
        resultSourceCapturedAt = nil
        contextBoundary = SpeechContextBoundary()
        // Recorded checks may use the same checksum-qualified installed models without
        // copying them into the test host. Live capture uses the bundled default or a
        // verified download, through SpeechModel.directory.
        let selectedDirectory = recording != nil ? recordedModelDirectory ?? selectedModel.directory : selectedModel.directory
        // Resolve/retire an update receipt even if settings changed to Apple
        // Speech or an unavailable model. Never leave the old prepared neural
        // worker resident merely because that branch won't use it. — Codex
        let warmed = recording == nil ? try await WarmSpeechStart.take(model: selectedModel, directory: selectedDirectory, diagnostics: diagnostics) : nil
        guard let directory = selectedDirectory else { throw BridgeError.message(selectedModel.missingFilesMessage) }
        let worker: any SpeechBackend
        var adoptedChannel: WarmSpeechRPC?
#if DEBUG
        let fixtureWorker = recording == nil ? nil : recordedBackendFixture
#else
        let fixtureWorker: (any SpeechBackend)? = nil
#endif
        if let fixtureWorker { worker = fixtureWorker }
        else if selectedModel == .appleLocal {
            if #available(macOS 26.0, *) { worker = AppleLocalSpeech(phrases: contextualPhrases) }
            else { throw BridgeError.message("Apple local speech needs macOS 26 or later.") }
        } else if let adopted = warmed {
            worker = adopted.backend; adoptedChannel = adopted.channel
        } else { worker = NeuralSpeech(model: selectedModel) }
        guard session == token, !Task.isCancelled else { await worker.close(); throw CancellationError() }
        // Ethan expects the command microphone meter during “Starting”.
        // Never touch hardware for file checks, or before warm-worker adoption
        // and its hint checks finish. A missing input may arrive during loading.
        if recording == nil, warmed == nil, selectedModel != .appleLocal, !recoverBeforeAudio,
           onStartingLevel != nil, let device = try? inputDevice?() {
            onStartingLevel?(nil)
            do {
                try open(MicrophoneCapture(device: device), token: token, cursor: captureCursor, deliver: nil)
            } catch { diagnostics?.failure("speech.meter.start_failed", error) }
        }
        let preparing = Diagnostics.now
        var appliedWordHintsRevision = wordHintsRevision
        do {
            let share = try await worker.prepare(directory: directory)
            guard session == token else { throw CancellationError() }
            if selectedModel.supportsWordHints {
                let phrases = recognitionWordHints
                appliedWordHintsRevision = wordHintsRevision
                await worker.setWordHints(phrases, english: self.nemotronEnglish)
                guard session == token else { throw CancellationError() }
                // SpeechBackend's hint API is nonthrowing. A failed remote
                // exchange must still fail readiness before capture/logging.
                // Found and fixed during warm integration by Codex.
                if let warmed = worker as? WarmSpeechBackend { try await warmed.ensureReady() }
                diagnostics?.record("speech.word_hints.applied", numbers: ["phrases": Double(phrases.count)], info: ["model": selectedModel.rawValue])
            }
            onComputePlan?(share)
            if recoverBeforeAudio { try await worker.resetForDiscontinuity() }
            guard session == token else { throw CancellationError() }
            var metrics = ["ms": (Diagnostics.now - preparing) * 1000]
            if selectedModel.neuralPlacementKnown { metrics["ane_plan_share"] = share }
            diagnostics?.record("speech.model.ready", numbers: metrics, info: ["model": selectedModel.rawValue])
            try Task.checkCancellation()
        } catch {
            if session == token { invalidateStartingInput() }
            await worker.close(); throw error
        }
        // Live capture opens only the selected microphone, pinned before its
        // unit starts (see MicrophoneCapture). A recorded check opens none.
        let capture: MicrophoneCapture?
        do {
            if recording == nil {
                // Resolve again at admission. The default and available USB
                // devices may both have changed while the model was loading.
                refreshInput?()
                guard let device = try inputDevice?() else { throw BridgeError.message("No supported microphone is available.") }
                if let current = self.capture, current.matches(device, hardware: current.deviceFormat) {
                    capture = current
                } else {
                    invalidateStartingInput()
                    capture = try MicrophoneCapture(device: device)
                }
            } else { capture = nil }
        } catch { invalidateStartingInput(); await worker.close(); throw error }
        if let capture { diagnostics?.record("speech.capture.formats", numbers: capture.formatDiagnostics(), info: ["phase": "after_route"]) }
        let file: AVAudioFile?
        do { file = try recording.map { try AVAudioFile(forReading: $0) } }
        catch { await worker.close(); throw error }
        let format: AVAudioFormat
        if let capture { format = capture.format }
        else if let file { format = file.processingFormat }
        else { await worker.close(); throw BridgeError.message("No supported microphone is available.") }
        guard format.sampleRate > 0, format.channelCount > 0, format.commonFormat == .pcmFormatFloat32 else {
            invalidateStartingInput()
            await worker.close()
            throw BridgeError.message("No supported microphone is available.")
        }
        // “Switch speakers computer” lost its destination during a short live backlog.
        // Leave the recorder fixture's pacing alone. Only buffer when inference falls behind.
        let capacity = capture == nil ? 12 : SpeechContinuity.liveBufferCount(sampleRate: format.sampleRate)
        let (stream, continuation) = AsyncStream<Frame>.makeStream(bufferingPolicy: .bufferingNewest(capacity))
        self.continuation = continuation
#if DEBUG
        if liveFixture != nil { _ = startVideoFeed(token) }
#endif
        var reportedBufferFormat = false
        let captureDiagnostics = diagnostics
        if let capture {
            // Runs on Core Audio's input thread with an owned buffer, like the
            // former engine tap: it touches only the stream, these counters
            // and main-actor hops.
            let shareLive = startVideoFeed(token)
            let deliver: (AVAudioPCMBuffer) -> Void = { buffer in
                if !reportedBufferFormat {
                    reportedBufferFormat = true
                    // Same uptime clock as capture_handoff; measured once, never per frame.
                    captureDiagnostics?.record("speech.capture.first_buffer", numbers: ["sample_rate": buffer.format.sampleRate,
                        "channels": Double(buffer.format.channelCount), "capture_uptime": Diagnostics.now])
                }
                guard let mono = SpeechPCM.mono(buffer) else { return }
                guard let mark = captureCursor.captureIfOpen() else { return }
                let frame = Frame(buffer: mono, sequence: mark.sequence, capturedAt: mark.capturedAt, audioEnd: nil)
                shareLive.yield(frame)
                continuation.yield(frame)
            }
            if self.capture === capture {
                capture.recognition.enable(deliver)
            } else {
                do { try open(capture, token: token, cursor: captureCursor, deliver: deliver) }
                catch { stop(); await worker.close(); throw error }
            }
        }
        resultAudioSeconds = 0; resultWasFlushed = false; recordingError = nil
        customSpeech = TimedCustomSpeech(); customGroup = nil
        adoptedSpeech = adoptedChannel
        replyFinalize = { try await worker.finalizeRecognition(through: $0) }
        replyEndFinalize = { try await worker.finalizeNotificationCommand(through: $0) }
        replyUsesAnalyzer = selectedModel == .appleLocal
        diagnostics?.record("speech.capture.started", numbers: ["sample_rate": format.sampleRate, "channels": Double(format.channelCount)])
        if let capture { diagnostics?.record("speech.capture.route", numbers: ["current_device": Double(capture.currentDevice ?? 0)], info: ["engine_running": String(capture.isRunning)]) }
        // The live audio horizon applies to a microphone, or to the DEBUG recorded-live fixture
        // standing in for one; ordinary recorded checks keep no horizon. — Claude Opus 5.5
#if DEBUG
        let liveSampleRate: Double? = liveFixture?.sampleRate ?? (capture == nil ? nil : format.sampleRate)
#else
        let liveSampleRate: Double? = capture == nil ? nil : format.sampleRate
#endif
        processing = Task(priority: capture == nil ? .utility : .userInitiated) { [weak self] in
            var noiseProcessor: InputNoiseReductionProcessor?
            var noiseRevision = self?.inputNoiseReductionRevision ?? 0
            var noiseFailed = false
            var noiseTotalMS = 0.0, noiseMaxMS = 0.0
            var continuity = SpeechContinuity()
            let freshness = SpeechFrameFreshness(liveSampleRate: liveSampleRate)
            var timing = SpeechTimingTracker()
            var frames = 0, textUpdates = 0, gaps = 0
            var modelAudioTime = 0.0
            var queueMax = 0.0, processMax = 0.0, processTotal = 0.0, audioTotal = 0.0
            var summaryAt = Diagnostics.now
            do {
                for await frame in stream {
                    try Task.checkCancellation()
                    guard let self, self.session == token else { break }
                    // The loop only takes the next frame once every await of the previous one (decoder,
                    // reset, finalize) has returned, so this is real progress for this capture
                    // (Fable finding 1). While capture runs, a frame is already queued when the
                    // decoder returns, so no separate mark is needed there. — Claude Opus 5.5
                    self.progress.advanced(at: self.now)
                    guard let admission = continuity.admit(sequence: frame.sequence, capturedAt: frame.capturedAt,
                                                           boundary: &self.contextBoundary) else { continue }
                    guard freshness.accepts(capturedAt: frame.capturedAt, now: self.now) else {
                        self.discardStaleRecognition(capturedAt: frame.capturedAt, stage: "before-consume")
                        continue
                    }
                    let gap = admission.audioGap, boundaryReset = admission.contextReset
                    let noiseChanged = noiseRevision != self.inputNoiseReductionRevision
                    if noiseChanged {
                        noiseRevision = self.inputNoiseReductionRevision
                        if let noiseProcessor { await noiseProcessor.reset() }
                        guard self.session == token else { break }
                        noiseProcessor = nil; noiseFailed = false
                        self.reportInputNoiseReduction(self.inputNoiseReductionEnabled ? .waiting : .off)
                    }
                    if boundaryReset || gap, let noiseProcessor { await noiseProcessor.reset() }
                    if selectedModel.supportsWordHints, appliedWordHintsRevision != self.wordHintsRevision {
                        let phrases = self.recognitionWordHints, revision = self.wordHintsRevision
                        await worker.setWordHints(phrases, english: self.nemotronEnglish)
                        if let warmed = worker as? WarmSpeechBackend { try await warmed.ensureReady() }
                        guard self.session == token else { break }
                        guard self.contextBoundary.accepts(sequence: frame.sequence, capturedAt: frame.capturedAt) else { continue }
                        appliedWordHintsRevision = revision
                        self.diagnostics?.record("speech.word_hints.applied", numbers: ["phrases": Double(phrases.count)], info: ["model": selectedModel.rawValue])
                    }
                    if boundaryReset || gap {
                        if gap {
                            gaps += 1
                            self.diagnostics?.record("speech.audio_gap", numbers: ["missing_buffers": Double(continuity.missingFrames), "queue_capacity": Double(capacity), "context_reset": boundaryReset ? 1 : 0])
                        }
                        if !boundaryReset { self.onDelay?() }
                        // Immediately retire the stale command context, including pending
                        // repeats, before waiting for the same local decoder reset.
                        if gap { self.onWaiting?() }
                        self.replyFinalizeTask?.cancel(); self.replyFinalizeTask = nil
                        if gap { self.onReplyInterruption?("recognition-audio-gap") }
                        let resetting = Diagnostics.now
                        try await worker.resetForDiscontinuity()
                        guard self.session == token else { break }
                        // A newer boundary during this reset (for example the watchdog discarding
                        // stale audio while the reset was held) owns its own reset at the next
                        // frame. Completing this one would fire onRecovery early, and the stale
                        // frame's own discard would then need a second one. — Claude Opus 5.5
                        // A real gap's lost audio carries over to that next completion.
                        guard self.contextBoundary.accepts(sequence: frame.sequence, capturedAt: frame.capturedAt) else {
                            if gap { self.recoveringStaleAudio = true }
                            continue
                        }
                        self.completeDiscontinuity(missingBuffers: gap)
                        timing = SpeechTimingTracker()
                        if gap { self.onReplyInterruption?("recognition-audio-gap") }
                        self.diagnostics?.record(boundaryReset ? "speech.context.discarded" : "speech.recovered", numbers: ["ms": (Diagnostics.now - resetting) * 1000])
                        if gap {
                            // A reset may take longer than the queue's capacity.
                            // Resume from live audio without a reset cascade.
                            continuity.resetCompleted(at: Diagnostics.now)
                            continue
                        }
                    }
                    guard freshness.accepts(capturedAt: frame.capturedAt, now: self.now) else {
                        self.discardStaleRecognition(capturedAt: frame.capturedAt, stage: "after-reset")
                        continue
                    }
                    let consuming = Diagnostics.now
                    let queuedMS = (consuming - frame.capturedAt) * 1000
                    var inferenceStarted = consuming
                    var input = frame.buffer, signalCapturedAt = frame.capturedAt
                    if self.inputNoiseReductionEnabled, !noiseFailed {
                        if noiseProcessor == nil { noiseProcessor = InputNoiseReductionProcessor() }
                        let processingNoise = Diagnostics.now
                        do {
#if DEBUG
                            if let failure = self.inputNoiseReductionFailureFixture { throw failure }
#endif
                            let output = try await noiseProcessor!.process(input)
                            guard self.session == token else { break }
                            guard noiseRevision == self.inputNoiseReductionRevision,
                                  self.contextBoundary.accepts(sequence: frame.sequence, capturedAt: frame.capturedAt) else { continue }
                            input = output.buffer
                            signalCapturedAt -= output.latency
                            let elapsed = (Diagnostics.now - processingNoise) * 1000
                            noiseTotalMS += elapsed; noiseMaxMS = max(noiseMaxMS, elapsed)
                            self.reportInputNoiseReduction(.active(latency: output.latency))
                            guard freshness.accepts(capturedAt: signalCapturedAt, now: self.now) else {
                                self.discardStaleRecognition(capturedAt: frame.capturedAt, stage: "after-input-processing")
                                continue
                            }
                            inferenceStarted = Diagnostics.now
                        } catch {
                            guard self.session == token else { break }
                            guard noiseRevision == self.inputNoiseReductionRevision else { continue }
                            if let noiseProcessor { await noiseProcessor.reset() }
                            guard self.session == token else { break }
                            guard noiseRevision == self.inputNoiseReductionRevision else { continue }
                            // Never mix a delayed tail and raw speech in one recognizer
                            // context. Retry on the next capture or explicit off/on,
                            // not on every frame. Listening itself remains available.
                            // — GPT-6.1 Sol
                            noiseProcessor = nil; noiseFailed = true
                            let unsupported = (error as? InputNoiseReductionFailure).map { if case .unsupported = $0 { return true }; return false } ?? false
                            self.reportInputNoiseReduction(unsupported ? .unsupported : .unavailable)
                            self.diagnostics?.failure("speech.input_noise_reduction.failed", error)
                            self.discardPendingRecognition()
                            self.onWaiting?()
                            self.onReplyInterruption?("recognition-configuration-changed")
                            continue
                        }
                    }
                    let result = try await worker.consume(input)
                    guard self.session == token else { break }
                    guard self.contextBoundary.accepts(sequence: frame.sequence, capturedAt: frame.capturedAt) else { continue }
                    guard freshness.accepts(capturedAt: signalCapturedAt, now: self.now) else {
                        self.discardStaleRecognition(capturedAt: frame.capturedAt, stage: "after-consume")
                        continue
                    }
                    let processMS = (Diagnostics.now - inferenceStarted) * 1000
                    frames += 1; queueMax = max(queueMax, queuedMS); processMax = max(processMax, processMS); processTotal += processMS
                    audioTotal += Double(frame.buffer.frameLength) / frame.buffer.format.sampleRate
                    self.resultAudioSeconds = frame.audioEnd ?? audioTotal
                    if result.reset {
                        self.diagnostics?.record("speech.context.reset", info: ["continuous_rollover": String(!result.lostAudio && result.continuousRollover)])
                        // Before this frame's clock: onSession maps the interrupted context's words. — Claude Opus 5.5
                        self.recognitionBoundary(continuablePause: result.lostAudio ? nil : result.continuablePause,
                                                 continuousRollover: !result.lostAudio && result.continuousRollover, lostAudio: result.lostAudio)
                        timing = SpeechTimingTracker()

                    }
                    if result.lostAudio { self.onReplyInterruption?("recognition-audio-gap") }
                    modelAudioTime = result.audioTime
                    var publishedNativeFinal = false
                    self.resultSourceCapturedAt = frame.capturedAt
                    self.resultCapturedAt = signalCapturedAt
                    self.resultInputAudioTime = result.inputAudioTime
                    self.liveFrameDeadline = freshness.maximumAge.map { signalCapturedAt + $0 }
                    self.onAudioActivity?(SpeechPCM.level(input), Double(input.frameLength) / input.format.sampleRate, modelAudioTime)
                    let handlingReply = self.needsReplyRecognition?() == true
                    if handlingReply {
                        let recognition = self.replySpeech.observe(text: result.text, timings: result.wordTimings,
                            inputTime: result.inputAudioTime, capturedAt: signalCapturedAt, finalWords: result.finalizedWordCount, ended: result.utteranceEnded, revision: result.recognitionRevision,
                            commandFinal: selectedModel == .appleLocal && self.replyFinalizedThrough.isFinite)
                        if let through = self.replySpeech.hostTime(forDecodedTime: result.audioTime) { self.onReplyProgress?(through) }
                        if let recognition { self.onReplyRecognition?(recognition) }
                        self.flushReplyFinalization()
                        if selectedModel != .appleLocal,
                           let requested = self.replyFinalizeRequested,
                           let modelTime = self.replySpeech.modelTime(for: requested),
                           let finalize = self.replyEndFinalize {
                            let replyBatch = self.replySpeech.batch
                            self.replyFinalizedThrough = requested; self.replyFinalizeRequested = nil
                            do {
                                let final = try await finalize(modelTime)
                                guard self.session == token else { break }
                                guard self.contextBoundary.accepts(sequence: frame.sequence, capturedAt: frame.capturedAt) else { continue }
                                guard freshness.accepts(capturedAt: signalCapturedAt, now: self.now) else {
                                    self.discardStaleRecognition(capturedAt: frame.capturedAt, stage: "after-finalize")
                                    continue
                                }
                                if let final,
                                   self.replySpeech.batch == replyBatch, self.needsReplyRecognition?() == true,
                                   self.contextBoundary.accepts(sequence: frame.sequence, capturedAt: frame.capturedAt) {
                                    // Archive/display the same native final before consuming its
                                    // End command. Terminal cancellation may invalidate this frame.
                                    if let text = final.text {
                                        self.deliverCommandText(text, aligned: timing.update(text, at: final.audioTime, supplied: final.wordTimings), native: final.wordTimings)
                                        publishedNativeFinal = true
                                    }
                                    if let recognition = self.replySpeech.observe(text: final.text, timings: final.wordTimings,
                                        inputTime: final.inputAudioTime, capturedAt: signalCapturedAt,
                                        finalWords: final.finalizedWordCount, ended: final.utteranceEnded, commandFinal: true) {
                                        self.onReplyRecognition?(recognition)
                                    }
                                    self.diagnostics?.record("notification.reply.native_finalized", numbers: ["words": Double(final.finalizedWordCount ?? 0)])
                                }
                            } catch {
                                if self.session == token, self.replySpeech.batch == replyBatch,
                                   self.needsReplyRecognition?() == true {
                                    self.onReplyInterruption?("recognition-finalization-failed")
                                    self.diagnostics?.failure("notification.reply.finalization_failed", error)
                                }
                            }
                        }
                    }
                    guard self.session == token else { break }
                    guard self.contextBoundary.accepts(sequence: frame.sequence, capturedAt: frame.capturedAt) else { continue }
                    guard freshness.accepts(capturedAt: signalCapturedAt, now: self.now) else {
                        self.discardStaleRecognition(capturedAt: frame.capturedAt, stage: "before-callbacks")
                        continue
                    }
                    if let text = result.text, !publishedNativeFinal {
                        textUpdates += 1
                        let aligned = timing.update(text, at: modelAudioTime, supplied: result.wordTimings)
                        self.deliverCommandText(text, aligned: aligned, native: result.wordTimings)
                    }
                    if result.utteranceEnded && selectedModel != .appleLocal {
                        self.diagnostics?.record("speech.utterance.ended", info: ["source": "model_eou"])
                        self.onUtteranceEnd?()
                    }
                    self.progress.processed(at: self.now)
                    let frameSequence = frame.sequence, frameCapturedAt = frame.capturedAt
                    self.deliverCommandFrame(result, usesNativeSegments: selectedModel == .appleLocal,
                        customGrouping: selectedModel.usesTimedCommandGrouping, recorded: recording != nil,
                        deliverable: { [weak self] in
                            guard let self else { return false }
                            return !handlingReply && self.session == token
                                && self.contextBoundary.accepts(sequence: frameSequence, capturedAt: frameCapturedAt)
                        })
                    if self.session == token {
                        self.lastCommittedCaptureAt = frame.capturedAt
                        self.handoffObservation?.signal()
                    }
                    if Diagnostics.now - summaryAt >= 5 {
                        var numbers = ["frames": Double(frames), "text_updates": Double(textUpdates), "gaps": Double(gaps), "queue_max_ms": queueMax, "inference_max_ms": processMax, "inference_total_ms": processTotal, "audio_seconds": audioTotal]
                        if self.inputNoiseReductionEnabled {
                            numbers["input_noise_reduction_total_ms"] = noiseTotalMS
                            numbers["input_noise_reduction_max_ms"] = noiseMaxMS
                        }
                        self.diagnostics?.record("speech.performance", numbers: numbers)
                        noiseTotalMS = 0; noiseMaxMS = 0
                        summaryAt = Diagnostics.now; frames = 0; textUpdates = 0; gaps = 0; queueMax = 0; processMax = 0; processTotal = 0; audioTotal = 0
                    }
                }
                if recording != nil, !Task.isCancelled, let self, self.session == token {
                    let text = try await worker.finish()
                    self.resultWasFlushed = true
                    if !text.isEmpty { self.deliverCommandText(text, aligned: timing.update(text, at: modelAudioTime, supplied: nil), native: nil) }
                }
            } catch is CancellationError { }
            catch {
                if let self, self.session == token {
                    self.recordingError = error.localizedDescription
                    self.onReplyInterruption?("recognition-failed")
                    self.diagnostics?.failure("speech.failed", error); self.onError?(error)
                }
            }
            if let self, self.session == token { self.recordingProducer?.cancel() }
            // The MainActor owns the stream task, not native-effect disposal.
            // Complete retirement on its existing processor before final release.
            // Found and fixed by GPT-6.1 Sol.
            if let noiseProcessor { await noiseProcessor.reset() }
            await worker.close()
        }
        recognitionBoundary()
        reportInputNoiseReduction(inputNoiseReductionEnabled ? .waiting : .off)
#if DEBUG
        let watchdogSleep: ((UInt64) async throws -> Void)? = liveFixture?.sleep
#else
        let watchdogSleep: ((UInt64) async throws -> Void)? = nil
#endif
        if capture != nil || watchdogSleep != nil {
            progress = AudioProgressWatchdog(now: now)
            // The same live horizon the loop uses for stale frames (≈2 s). A watchdog that wakes
            // later than this was itself held by the shared actor. — Claude Opus 5.5
            let horizon = SpeechFrameFreshness(liveSampleRate: liveSampleRate).maximumAge
            watchdog = Task { [weak self] in
                while !Task.isCancelled {
                    // When this tick should wake. Its lateness is the measured oversleep.
                    guard let due = self.map({ $0.now + 5 }) else { return }
                    do {
                        if let watchdogSleep { try await watchdogSleep(5_000_000_000) }
                        else { try await Task.sleep(nanoseconds: 5_000_000_000) }
                    } catch { return }
                    guard let self, self.session == token else { return }
                    let woke = self.now, late = woke - due
                    // The heartbeat is the actual capture callback, never a delayed UI hop.
                    if let captured = captureCursor.lastCapturedAt { self.progress.captured(at: captured) }
                    // Fable finding 4: make the next main-thread stall attributable. Logged only
                    // when the oversleep exceeds the live horizon, never on a normal tick.
                    if let horizon, late > horizon {
                        self.diagnostics?.record("speech.watchdog.late", numbers: ["late_ms": late * 1_000])
                    }
                    guard let stage = self.progress.stalled(at: woke) else { continue }
                    self.diagnostics?.record("speech.pipeline.stalled", numbers: ["late_ms": late * 1_000], info: ["stage": stage])
                    // Fable finding 2: use the loop's own stale-audio owner, so lost audio is marked
                    // and onRecovery fires once at the next real frame. If the loop already
                    // discarded the held frame (loop-first), recovery is already pending:
                    // discarding again would only drop fresh audio. — Claude Opus 5.5
                    if !self.recoveringStaleAudio {
                        self.discardStaleRecognition(capturedAt: self.lastCommittedCaptureAt ?? woke,
                                                     stage: "watchdog", reason: "recognition-stalled")
                    }
                    // The existing restart request. Its owner's existing 350 ms check skips the
                    // restart if this loop has made real progress since (see AudioProgressWatchdog).
                    if let onStall = self.onStall { onStall(self.now) }
                    else { self.onConfigurationChange?() }
                    // Stay armed: a real restart stops this capture and cancels this task. If the
                    // owner skipped the restart, a later genuine stall must still be reported.
                    continue
                }
            }
        }
#if DEBUG
        let fileProducer = liveFixture == nil ? file : nil  // The live fixture feeds its own frames.
#else
        let fileProducer = file
#endif
        if let file = fileProducer {
            let start = Diagnostics.now
            recordingProducer = Task { [weak self] in
                do {
                    var producedSeconds = 0.0
                    @MainActor func enqueue(_ buffer: AVAudioPCMBuffer) async throws {
                        let mono = try Self.recordedChannel(buffer, channels: channels)
                        producedSeconds += Double(buffer.frameLength) / file.processingFormat.sampleRate
                        let mark = captureCursor.capture()
                        continuation.yield(Frame(buffer: mono, sequence: mark.sequence, capturedAt: mark.capturedAt, audioEnd: producedSeconds))
                        let remaining = start + producedSeconds - Diagnostics.now
                        if remaining > 0 { try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000)) }
                    }
                    while file.framePosition < file.length {
                        try Task.checkCancellation()
                        guard self?.session == token else { break }
                        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096) else { throw BridgeError.message("Couldn't read recorded speech.") }
                        try file.read(into: buffer)
                        try await enqueue(buffer)
                    }
                    // A live microphone continues after the last spoken word.
                    // Feed that quiet tail at real speed rather than depending
                    // on the recognizer's special end-of-file flush.
                    var tailFrames = Int(file.processingFormat.sampleRate)
                    while tailFrames > 0 {
                        try Task.checkCancellation()
                        guard self?.session == token else { break }
                        let count = min(4096, tailFrames)
                        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(count)) else { throw BridgeError.message("Couldn't prepare recorded speech.") }
                        buffer.frameLength = AVAudioFrameCount(count)
                        for channel in 0..<Int(buffer.format.channelCount) { buffer.floatChannelData?[channel].initialize(repeating: 0, count: count) }
                        try await enqueue(buffer)
                        tailFrames -= count
                    }
                } catch is CancellationError { }
                catch { self?.recordingError = error.localizedDescription; self?.diagnostics?.failure("speech.recording.failed", error) }
                continuation.finish()
            }
        }
    }
    func waitForRecording() async { await recordingProducer?.value; await processing?.value }
    private func completeDiscontinuity(missingBuffers: Bool) {
        let lostAudio = missingBuffers || recoveringStaleAudio
        recognitionBoundary(lostAudio: lostAudio)
        customSpeech = TimedCustomSpeech(); customGroup = nil
        if lostAudio { onRecovery?(); recoveringStaleAudio = false }
    }
#if DEBUG
    func commandFixtureDiscardAndRecoverStaleFrame() {
        discardStaleRecognition(capturedAt: Diagnostics.now - 5, stage: "fixture")
        completeDiscontinuity(missingBuffers: false)
    }
#endif
    // The one owner for discarding expired audio. The watchdog passes its own reason, so a
    // notification reply still says recognition stopped responding. — Claude Opus 5.5
    private func discardStaleRecognition(capturedAt: Double, stage: String, reason: String = "recognition-audio-gap") {
        recoveringStaleAudio = true
        discardPendingRecognition()
        recognitionBoundary(lostAudio: true)
        onWaiting?(); onDelay?(); onReplyInterruption?(reason)
        diagnostics?.record("speech.audio.expired", numbers: ["age_ms": (now - capturedAt) * 1_000], info: ["stage": stage])
    }
    func waitUntilStopped() async { await cleanup?.value }
    private static func recordedChannel(_ buffer: AVAudioPCMBuffer, channels: Int) throws -> AVAudioPCMBuffer {
        guard (1...32).contains(channels), let source = buffer.floatChannelData?[0],
              let layout = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | AVAudioChannelCount(channels)) else { throw BridgeError.message("Couldn't prepare recorded speech channels.") }
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: buffer.format.sampleRate, interleaved: false, channelLayout: layout)
        guard let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength) else { throw BridgeError.message("Couldn't prepare recorded speech.") }
        input.frameLength = buffer.frameLength
        for channel in 0..<channels { input.floatChannelData?[channel].initialize(repeating: 0, count: Int(input.frameLength)) }
        input.floatChannelData?[0].update(from: source, count: Int(input.frameLength))
        guard let mono = SpeechPCM.mono(input) else { throw BridgeError.message("Couldn't select microphone channel 1.") }
        return mono
    }
    func stop() {
        reportInputNoiseReduction(inputNoiseReductionEnabled ? .waiting : .off)
        resultSourceCapturedAt = nil
        handoffObservation?.cancel(); handoffObservation = nil
        adoptedSpeech = nil
        onReplyInterruption?("listening-stopped")
        replyFinalizeTask?.cancel(); replyFinalizeTask = nil; replyFinalizeRequested = nil; replyFinalize = nil; replyEndFinalize = nil
        watchdog?.cancel(); watchdog = nil
        onWaiting?()
        session = UUID()
        recordingProducer?.cancel(); recordingProducer = nil
        // Disposes the unit, ending its input callbacks before the stream finishes.
        capture?.stop(); capture = nil
        videoFeed?.finish(); videoFeed = nil
        continuation?.finish(); continuation = nil
        let old = processing
        processing = nil; old?.cancel()
        if let old { cleanup = Task { await old.value } }
        onLevel?(.silence(at: ProcessInfo.processInfo.systemUptime))
    }
}
