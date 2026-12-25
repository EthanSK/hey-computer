import AVFoundation
import CoreML
import FluidAudio
import Foundation

// A scheduled decoder rotation retires its current generation only after publishing
// its real buffered words. The neural SDKs expose two different final-read APIs.
enum NeuralRolloverDrain {
    typealias Decode = (text: String, timings: [CommandRecognitionContext.Span])
    case timedFinish(() async throws -> Decode)
    case overlapping(chunk: Int, shift: Int, padAndProcess: (Int) async throws -> Void, read: () async -> Decode)

    func finish(realSamples: Int) async throws -> Decode {
        switch self {
        case .timedFinish(let finish):
            return try await finish()
        case let .overlapping(chunk, shift, pad, read):
            // Parakeet consumes shift samples from each complete overlapping window.
            // Its destructive finish clears token clocks. Complete that same last
            // window through the SDK's non-clearing drain, then read the actual tokens.
            let windows = realSamples < chunk ? 0 : 1 + (realSamples - chunk) / shift
            let pending = realSamples - windows * shift
            if pending > 0, pending < chunk { try await pad(chunk - pending) }
            return await read()
        }
    }

    static func publishIfDue(_ clock: SpeechRollover, current: SpeechUpdate,
                             realSamples: Int, decoder: () async throws -> Self) async throws -> DrainedSpeechRollover? {
        guard clock.shouldReset else { return nil }
        let final = try await decoder().finish(realSamples: realSamples)
        let inputEnd = Double(realSamples) / 16_000
        var result = current
        // Padding is decoder input only. Neither its duration nor a synthetic EOU
        // may extend the original capture clock, close repeat roots, or create a custom final.
        result.audioTime = inputEnd; result.inputAudioTime = inputEnd
        result.recognitionRevision = UInt64(realSamples)
        if !final.text.isEmpty {
            // Publish even when the text is identical: the final drain can supply
            // accurate word spans that an earlier editable hypothesis did not have.
            result.text = final.text
            // Retiring this decoder freezes its native words, not the speaker's
            // utterance. Reply controls need that stable prefix after the reset.
            // Native Parakeet point timestamps are valid; arrival estimates never
            // enter this SDK-only seam. Found by GPT-6.2 Astra, fixed by GPT-6.1 Sol.
            let aligned = PhraseMatcher.words(final.text) == final.timings.map(\.word)
                && !final.timings.isEmpty
                && final.timings.allSatisfy { $0.start.isFinite && $0.end.isFinite
                    && $0.start >= 0 && $0.end >= $0.start && $0.start < inputEnd }
                && zip(final.timings, final.timings.dropFirst()).allSatisfy { $0.start <= $1.start }
            // Keep invalid or padding-only times out of both native provenance
            // and the cached notification finalizer, not just its stable count.
            result.wordTimings = aligned ? final.timings.map {
                (word: $0.word, start: $0.start, end: min(inputEnd, $0.end))
            } : nil
            result.finalizedWordCount = aligned ? final.timings.count : nil
            if result.utteranceEnded { result.completedCommandUtterances = [CustomCommandUtterance(final.text)] }
        }
        return DrainedSpeechRollover(quiet: clock.quietSeconds, text: final.text, update: result)
    }
}

extension DrainedSpeechRollover {
    func notificationFinal(through time: Double) throws -> SpeechUpdate? {
        guard let end = update.inputAudioTime, time.isFinite, time >= 0, time <= end else { return nil }
        guard let text = update.text, let spans = update.wordTimings, PhraseMatcher.words(text) == spans.map(\.word) else {
            throw BridgeError.message("Reply recognition couldn't confirm its word times.")
        }
        return SpeechUpdate(text: text, audioTime: update.audioTime, utteranceEnded: true,
            wordTimings: spans, finalizedWordCount: spans.count, inputAudioTime: end)
    }
}

// Local recognition only. Files come from the bundle or a verified, user-requested
// download (SpeechModelStore); listening itself never uses the network.
// Core ML permits CPU and ANE; it has no public ANE-only execution mode. Refuse
// a CPU-only / CPU-majority encoder plan rather than silently ignoring ANE.
actor NeuralSpeech: SpeechBackend {
    static func rememberQualifiedPlan(directory: URL, model: SpeechModel, share: Double) async throws {
        guard model != .appleLocal, share.isFinite, share > 0.5, share <= 1 else { throw WarmSpeechService.Failure.invalidRequest }
        await NeuralPlan.shared.remember(directory: directory, encoder: model.encoderPath, share: share)
    }
    private let configuration: MLModelConfiguration
    private let manager: StreamingEouAsrManager?
    private let nemotron: StreamingNemotronAsrManager?
    private let multilingual: StreamingNemotronMultilingualAsrManager?
    private let model: SpeechModel
    private let resampler = SpeechResampler()
    private var rollover = SpeechRollover()
    private var scheduledRollover: DrainedSpeechRollover?
    private var onset = SpeechOnset()
    private var recentAudio: [AVAudioPCMBuffer] = []
    private var recentSeconds = 0.0
    private var previousText = ""
    private var completedUtterance = false
    private var utteranceHasText = false
    private var fedSamples = 0
    private var resetAfterNotificationCommand = false

    init(model: SpeechModel = .defaultModel) {
        self.model = model
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuAndNeuralEngine
        self.configuration = configuration
        manager = model.hasNativeUtteranceEnd ? StreamingEouAsrManager(configuration: configuration,
            chunkSize: model == .parakeet160 ? .ms160 : .ms320,
            eouDebounceMs: .max) : nil
        nemotron = model == .nemotron560 ? StreamingNemotronAsrManager(configuration: configuration, requestedChunkSize: .ms560) : nil
        multilingual = model == .nemotron35Latin560 ? StreamingNemotronMultilingualAsrManager(configuration: configuration) : nil
    }

    func prepare(directory: URL) async throws -> Double {
        try await SpeechPreparationGate.shared.withPermit {
            do { return try await self.loadAndPrime(directory: directory) }
            catch { await self.close(); throw error }
        }
    }
    private func loadAndPrime(directory: URL) async throws -> Double {
        guard MLComputeDevice.allComputeDevices.contains(where: { if case .neuralEngine = $0 { return true }; return false }) else {
            throw BridgeError.message("Neural Engine isn't available. Local listening stays off.")
        }
        let share = try await NeuralPlan.shared.check(directory: directory, encoder: model.encoderPath)
        try Task.checkCancellation()
        if let manager { try await manager.loadModels(from: directory) }
        if let nemotron { try await nemotron.loadModels(from: directory) }
        if let multilingual {
            try await multilingual.loadModels(from: directory)
            await multilingual.setLanguage(NemotronEnglish.defaultChoice.rawValue)
        }
        try Task.checkCancellation()
        try await prime()
        try Task.checkCancellation()
        return share
    }

    // One second of context prevents the streaming encoder losing words spoken
    // immediately after Start / rollover. The recorded check uses the same path.
    private func prime() async throws {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16000),
              let samples = buffer.floatChannelData?[0] else { throw BridgeError.message("Couldn't prepare local speech recognition.") }
        buffer.frameLength = 16000
        samples.initialize(repeating: 0, count: 16000)
        try await process(buffer)
    }

    func consume(_ mono: AVAudioPCMBuffer) async throws -> SpeechUpdate {
        try Task.checkCancellation()
        var reset = false
        // The provider's finish pads/clears its token stream. Reset before the
        // next real frame so that padding cannot shift later word clocks. — GPT-6.1 Sol
        if resetAfterNotificationCommand { try await resetForDiscontinuity(); reset = true }
        let duration = Double(mono.frameLength) / mono.format.sampleRate
        let quiet = SpeechPCM.level(mono) < 0.02
        recentAudio.append(mono); recentSeconds += duration
        while recentAudio.count > 1, recentSeconds - Double(recentAudio[0].frameLength) / recentAudio[0].format.sampleRate >= 0.5 {
            let old = recentAudio.removeFirst()
            recentSeconds -= Double(old.frameLength) / old.format.sampleRate
        }
        // A re-prime or a scheduled rotation can report its measured quiet.
        // A notification or audio loss starts fresh. Found and fixed by GPT-6.3 Astra. — GPT-6.3 Astra
        var continuablePause: Double?
        var continuousRollover = false
        let quietBeforeOnset = onset.quietSeconds
        let beginsAfterPause = onset.consumed(seconds: duration, quiet: quiet)
        if beginsAfterPause || (completedUtterance && !quiet) {
            // Re-prime at an utterance onset after a long quiet gap. Retain a
            // short lead-in so a quiet first consonant is never gated away.
            let leadIn = recentAudio
            try await resetForDiscontinuity()
            for buffer in leadIn { try await process(buffer) }
            if !reset { continuablePause = min(quietBeforeOnset, SpeechOnset.pauseSeconds) }
            reset = true
        } else if let rolloverQuiet = scheduledRollover?.quiet {
            // The preceding real buffer crossed the normal threshold and published
            // the drained generation. The next real buffer starts the fresh decoder.
            try await resetForDiscontinuity()
            continuousRollover = !reset
            if !reset, rolloverQuiet >= SpeechRollover.pauseSeconds { continuablePause = min(rolloverQuiet, SpeechOnset.pauseSeconds) }
            reset = true
            try await process(mono)
        } else {
            try await process(mono)
        }
        rollover.consumed(seconds: duration, quiet: quiet)
        let text = await partial()
        if let manager, !utteranceHasText, !text.isEmpty {
            // The SDK latches EOU until reset. Silent priming / waiting must
            // not spend that one-shot signal before any words are recognized.
            await manager.setUtteranceEndDebounce(milliseconds: Int(StandaloneWake.endSilenceSeconds * 1000))
            utteranceHasText = true
        }
        var ended = false
        if let manager, !completedUtterance, !text.isEmpty, await manager.eouDetected {
            completedUtterance = true; ended = true
        }
        // Nemotron already treats this pause as the boundary before its next
        // utterance. Report it now too, so startup speech can become ready
        // without waiting for another spoken command. This does not gate Start
        // or alter the existing onset/reset threshold.
        if model.usesTimedCommandGrouping, !completedUtterance, !text.isEmpty, onset.reachedPause {
            completedUtterance = true; ended = true
        }
        let changed = !text.isEmpty && text != previousText
        if changed { previousText = text; rollover.wordsChanged() }
        let decodedTime = await currentAudioTime()
        let update = SpeechUpdate(text: changed ? text : nil, audioTime: decodedTime, reset: reset, utteranceEnded: ended,
                            wordTimings: changed ? await currentWordTimings() : nil, inputAudioTime: Double(fedSamples) / 16000,
                            recognitionRevision: UInt64(max(0, (decodedTime * 16000).rounded())),
                            completedCommandUtterances: ended ? [CustomCommandUtterance(text)] : [],
                            continuablePause: continuablePause, continuousRollover: continuousRollover)
        if let drained = try await NeuralRolloverDrain.publishIfDue(rollover, current: update,
            realSamples: fedSamples, decoder: rolloverDecoder) {
            scheduledRollover = drained
            return drained.update
        }
        return update
    }

    private func rolloverDecoder() async throws -> NeuralRolloverDrain {
        if let manager {
            let size = await manager.chunkSize
            return .overlapping(chunk: size.chunkSamples, shift: size.shiftSamples,
                padAndProcess: { samples in
                    // The SDK truncates seconds * 16000. nextUp retains exactly
                    // the requested integer sample count after a floating-point round trip.
                    await manager.injectSilence((Double(samples) / 16_000).nextUp)
                    try await manager.processBufferedAudio()
                }, read: { (await manager.getPartialTranscript(), await self.currentWordTimings()) })
        }
        if let nemotron { return .timedFinish { Self.wordDecode(try await nemotron.finishWithTokenTimings()) } }
        if let multilingual { return .timedFinish { Self.wordDecode(try await multilingual.finishWithTokenTimings()) } }
        throw BridgeError.message("Local speech model isn't available.")
    }

    private static func wordDecode(_ decode: (text: String, timings: [TokenTiming])) -> NeuralRolloverDrain.Decode {
        (decode.text, buildWordTimings(from: decode.timings).flatMap { span in
            PhraseMatcher.words(span.word).map { (word: $0, start: span.startTime, end: span.endTime) }
        })
    }

    private func currentWordTimings() async -> [(word: String, start: Double, end: Double)] {
        let tokens: [TokenTiming]
        if let nemotron { tokens = await nemotron.getTokenTimings() }
        else if let multilingual { tokens = await multilingual.getTokenTimings() }
        else if let manager {
            let pieces = await manager.getRawTokenStrings()
            let times = await manager.getTokenTimestampsMs()
            tokens = zip(pieces, times).map { TokenTiming(token: $0.0, tokenId: 0,
                startTime: Double($0.1) / 1000, endTime: Double($0.1) / 1000, confidence: 1) }
        } else { return [] }
        return buildWordTimings(from: tokens).flatMap { span in
            PhraseMatcher.words(span.word).map { (word: $0, start: span.startTime, end: span.endTime) }
        }
    }
    func finish() async throws -> String {
        // EOF can arrive on the just-drained buffer. A second SDK finish would
        // pad or clear the retired hypothesis again.
        try await DrainedSpeechRollover.finish(scheduledRollover) {
            try await self.prime()
            if let manager = self.manager { return try await manager.finish() }
            if let multilingual = self.multilingual { return try await multilingual.finish() }
            if let nemotron = self.nemotron { return try await nemotron.finish() }
            throw BridgeError.message("Local speech model isn't available.")
        }
    }
    // Notification command finalization (formerly finalizeNotificationEnd) now also confirms initial Reply.
    // Neither explicit control depends on a whole-room quiet gap.
    // Called only between consumes on the existing processing loop. Final words
    // come from the selected SDK's real final decode, never a fabricated EOU.
    func finalizeNotificationCommand(through time: Double) async throws -> SpeechUpdate? {
        guard time.isFinite, time >= 0, time <= Double(fedSamples) / 16000 else { return nil }
        if let scheduledRollover {
            let final = try scheduledRollover.notificationFinal(through: time)
            if final != nil { resetAfterNotificationCommand = true }
            return final
        }
        let inputTime = Double(fedSamples) / 16000
        let decodedTime = await currentAudioTime()
        resetAfterNotificationCommand = true
        let text: String
        let timings: [(word: String, start: Double, end: Double)]
        if let nemotron {
            (text, timings) = Self.wordDecode(try await nemotron.finishWithTokenTimings())
        } else if let multilingual {
            (text, timings) = Self.wordDecode(try await multilingual.finishWithTokenTimings())
        } else if let manager {
            // This SDK clears timing buffers on finish. Accept only a final
            // transcript that still aligns with its actual pre-finish timings.
            timings = await currentWordTimings()
            text = try await manager.finish()
        } else { return nil }
        guard PhraseMatcher.words(text) == timings.map(\.word) else {
            throw BridgeError.message("Reply recognition couldn't confirm its word times.")
        }
        return SpeechUpdate(text: text, audioTime: decodedTime, utteranceEnded: true,
            wordTimings: timings, finalizedWordCount: timings.count, inputAudioTime: inputTime)
    }
    func resetForDiscontinuity() async throws {
        try Task.checkCancellation()
        if let manager { await manager.reset() }
        if let nemotron { await nemotron.reset() }
        if let multilingual { await multilingual.reset() }
        resampler.reset()
        fedSamples = 0
        resetAfterNotificationCommand = false
        if let manager { await manager.setUtteranceEndDebounce(milliseconds: .max) }
        try await prime()
        rollover = SpeechRollover(); scheduledRollover = nil; previousText = ""
        onset = SpeechOnset(); recentAudio.removeAll(); recentSeconds = 0; completedUtterance = false; utteranceHasText = false
    }
    func close() async {
        resampler.reset()
        fedSamples = 0
        resetAfterNotificationCommand = false
        if let manager { await manager.cleanup() }
        if let nemotron { await nemotron.cleanup() }
        if let multilingual { await multilingual.cleanup() }
        recentAudio.removeAll(); recentSeconds = 0; previousText = ""
        rollover = SpeechRollover(); scheduledRollover = nil; onset = SpeechOnset(); completedUtterance = false; utteranceHasText = false
    }

    private func process(_ input: AVAudioPCMBuffer) async throws {
        guard let buffer = try resampler.convert(input) else { return }
        if let manager { _ = try await manager.process(audioBuffer: buffer) }
        if let nemotron { _ = try await nemotron.process(audioBuffer: buffer) }
        if let multilingual { _ = try await multilingual.process(audioBuffer: buffer) }
        fedSamples += Int(buffer.frameLength)
    }
    private func currentAudioTime() async -> Double {
        if let nemotron {
            let chunk = await nemotron.config.chunkSamples
            return Double(fedSamples / chunk * chunk) / 16000 // Pending SDK input is not yet decoded and must not count toward the speech pause.
        }
        if let multilingual {
            let chunk = await multilingual.config.chunkSamples
            return Double(fedSamples / chunk * chunk) / 16000
        }
        if let manager {
            let chunk = await manager.chunkSize
            let count = fedSamples < chunk.chunkSamples ? 0 : 1 + (fedSamples - chunk.chunkSamples) / chunk.shiftSamples
            return Double(count * chunk.shiftSamples) / 16000 // Parakeet token times advance by the overlap shift, not the complete input window.
        }
        return 0
    }
    private func partial() async -> String {
        if let manager { return await manager.getPartialTranscript() }
        if let multilingual { return await multilingual.getPartialTranscript() }
        if let nemotron { return await nemotron.getPartialTranscript() }
        return ""
    }
    func setWordHints(_ phrases: [String], english: NemotronEnglish) async {
        guard let multilingual else { return }
        await multilingual.setLanguage(english.rawValue)
        await multilingual.setCustomVocabulary(phrases.map { CustomVocabularyTerm(text: $0) })
    }
}

// Isolated configuration keeps the SDK actor's public setting on its actor.
private extension StreamingEouAsrManager {
    func setUtteranceEndDebounce(milliseconds: Int) { eouDebounceMs = milliseconds }
}

// Keep only the checked scalar result, not a second loaded model/plan. It is
// valid for this process's pinned model files (bundled or a verified download,
// whose folder is per revision) and fixed compute configuration.
private actor NeuralPlan {
    static let shared = NeuralPlan()
    private var shares: [URL: Double] = [:]
    func remember(directory: URL, encoder: String, share: Double) {
        shares[directory.appendingPathComponent(encoder)] = share
    }
    func check(directory: URL, encoder: String) async throws -> Double {
        let modelURL = directory.appendingPathComponent(encoder)
        if let share = shares[modelURL] { return share }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuAndNeuralEngine
        let plan = try await MLComputePlan.load(contentsOf: modelURL, configuration: configuration)
        var ane = 0.0, other = 0.0
        func inspect(_ operations: [MLModelStructure.Program.Operation]) {
            for operation in operations {
                let cost = plan.estimatedCost(of: operation)?.weight ?? 0
                if case .neuralEngine = plan.deviceUsage(for: operation)?.preferred { ane += cost }
                else { other += cost }
                for block in operation.blocks { inspect(block.operations) }
            }
        }
        if case .program(let program) = plan.modelStructure {
            for function in program.functions.values { inspect(function.block.operations) }
        }
        guard ane > other, ane > 0 else {
            throw BridgeError.message("Core ML hasn't assigned most encoder work to Neural Engine. Local listening stays off.")
        }
        let share = ane / (ane + other)
        shares[modelURL] = share
        return share
    }
}
