import AVFoundation
import Foundation
import Speech

// SpeechAnalyzer processes on-device. Its public API does not expose which
// processor executes recognition; never describe this as verified ANE use.
@available(macOS 26.0, *)
actor AppleLocalSpeech: SpeechBackend {
    private let phrases: [String]
    init(phrases: [String] = []) { self.phrases = phrases }
    private var analyzer: SpeechAnalyzer?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var results: Task<Void, Never>?
    private var targetFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var latest = "", emitted = "", finalized = ""
    private var finalizedFramePending = false
    private var customSpeechFinals = CustomSpeechFinals()
    private var completedCommandUtterances: [CustomCommandUtterance] = []
    private var latestTimings: [(word: String, start: Double, end: Double)] = []
    private var finalizedTimings: [(word: String, start: Double, end: Double)] = []
    private var failure: Error?
    private var scheduledRollover: DrainedSpeechRollover?
    private var rollover = SpeechRollover()
    private var processedSeconds = 0.0
    private var recognitionRevision: UInt64 = 0
    private var generation = UUID()

    func prepare(directory: URL) async throws -> Double {
        try await SpeechPreparationGate.shared.withPermit {
            do { try await self.load(); return 0 }
            catch { await self.close(); throw error }
        }
    }
    private func load() async throws {
        let locale: Locale
        switch await AppleSpeechAssets.installed() {
        case .ready(let installed): locale = installed
        case .missing(let reason): throw BridgeError.message(reason)
        }
        try Task.checkCancellation()
        let transcriber = SpeechTranscriber(locale: locale, preset: .timeIndexedProgressiveTranscription)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { throw BridgeError.message("Apple local speech has no supported audio format.") }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        self.analyzer = analyzer; targetFormat = format
        let context = AnalysisContext()
        context.contextualStrings[.general] = phrases
        try await analyzer.setContext(context)
        let token = UUID(); generation = token
        results = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    let timings = result.text.runs.flatMap { run -> [(word: String, start: Double, end: Double)] in
                        guard let range = run.audioTimeRange else { return [] }
                        return PhraseMatcher.words(String(result.text[run.range].characters)).map {
                            (word: $0, start: range.start.seconds, end: range.end.seconds)
                        }
                    }
                    await self?.receive(String(result.text.characters), timings: timings, final: result.isFinal, range: result.range, token: token)
                }
            } catch { await self?.failed(error, token: token) }
        }
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(12))
        self.continuation = continuation
        try await analyzer.prepareToAnalyze(in: format)
        try Task.checkCancellation()
        try await analyzer.start(inputSequence: stream)
    }
    private func receive(_ text: String, timings: [(word: String, start: Double, end: Double)], final: Bool, range: CMTimeRange, token: UUID) {
        guard token == generation else { return }
        recognitionRevision &+= 1
        let transcript = [finalized, text].filter { !$0.isEmpty }.joined(separator: " ")
        if transcript != latest { rollover.wordsChanged() }
        latest = transcript
        latestTimings = finalizedTimings + timings
        finalizedFramePending = finalizedFramePending || (final && !text.isEmpty)
        if final, !text.isEmpty, customSpeechFinals.accept(start: range.start.seconds, end: range.end.seconds) {
            let start = PhraseMatcher.words(finalized).count
            let end = start + PhraseMatcher.words(text).count
            completedCommandUtterances.append(CustomCommandUtterance(text, wordRange: start..<end))
        }
        if final { finalized = latest; finalizedTimings = latestTimings }
    }
#if DEBUG
    // Exercise the real receive/consume/finish ordering with deterministic
    // analyzer callbacks, without loading a model or opening a microphone.
    func commandFixtureInput(format: AVAudioFormat, processed: Double, onFinish: @escaping @Sendable () async -> Void) {
        targetFormat = format; processedSeconds = processed
        rollover.consumed(seconds: processed, quiet: false)
        let (stream, input) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(12))
        continuation = input
        results = Task { for await _ in stream { }; await onFinish() }
    }
    func commandFixtureResult(_ text: String, timings: [SpeechOccurrenceTimings.Span], final: Bool) {
        guard let first = timings.first, let last = timings.last else { return }
        let range = CMTimeRange(start: CMTime(seconds: first.start, preferredTimescale: 16_000),
            end: CMTime(seconds: last.end, preferredTimescale: 16_000))
        receive(text, timings: timings, final: final, range: range, token: generation)
    }
#endif
    private func failed(_ error: Error, token: UUID) { if token == generation { failure = error } }
    func consume(_ mono: AVAudioPCMBuffer) async throws -> SpeechUpdate {
        try Task.checkCancellation()
        if let failure { throw failure }
        let rolloverQuiet = scheduledRollover?.quiet
        if rolloverQuiet != nil {
            // The previous consume drained and published this generation. Start
            // the new decoder with this buffer; a dropped queue still reports loss.
            try await resetForDiscontinuity()
        }
        let seconds = Double(mono.frameLength) / mono.format.sampleRate
        rollover.consumed(seconds: seconds, quiet: SpeechPCM.level(mono) < 0.02)
        guard let targetFormat, let continuation else { throw BridgeError.message("Apple local speech isn't ready.") }
        let buffer: AVAudioPCMBuffer
        if mono.format == targetFormat { buffer = mono }
        else {
            if converter?.inputFormat != mono.format { converter = AVAudioConverter(from: mono.format, to: targetFormat) }
            guard let converter, let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: AVAudioFrameCount(ceil(Double(mono.frameLength) * targetFormat.sampleRate / mono.format.sampleRate)) + 32) else { throw BridgeError.message("Couldn't convert microphone audio for Apple Speech.") }
            var sent = false
            var error: NSError?
            let status = converter.convert(to: converted, error: &error) { _, state in
                if sent { state.pointee = .noDataNow; return nil }
                sent = true; state.pointee = .haveData; return mono
            }
            if let error { throw error }
            guard status != .error else { throw BridgeError.message("Couldn't convert microphone audio for Apple Speech.") }
            buffer = converted
        }
        if buffer.frameLength > 0 {
            if case .dropped = continuation.yield(AnalyzerInput(buffer: buffer)) {
                // Never silently feed discontinuous audio to the analyzer.
                try await resetForDiscontinuity()
                return SpeechUpdate(text: nil, audioTime: processedSeconds, reset: true, lostAudio: true)
            }
            processedSeconds += Double(buffer.frameLength) / buffer.format.sampleRate
        }
        await Task.yield()
        // A real final can precede another editable segment in the same analyzer
        // batch. Only a genuine final covering the aggregate tail closes it.
        let genuineAggregate = finalizedFramePending ? finalized : nil
        let genuineFinalCount = completedCommandUtterances.count
        // Finish may publish more words. Keep the quiet measured before that flush. Found and fixed by GPT-6.3 Astra. — GPT-6.3 Astra
        let retirementPause = rollover.shouldReset ? rollover.quietSeconds : nil
        let retiresGeneration = retirementPause != nil
        if retiresGeneration {
            // Native finish joins the existing producer before its generation is
            // retired. Publish the real words and native completed ranges, so an
            // exact saved script whose only final arrived here is evaluated once.
            // The artificial flush does not close all ambient command owners.
            _ = try await finish()
        }
        let completed = completedCommandUtterances
        // Retiring an unchanged hypothesis still publishes its final native
        // spans. Later quiet can qualify a literal custom command from that proof.
        let changed = !latest.isEmpty && (retiresGeneration || latest != emitted)
        let utteranceEnded = !latest.isEmpty && genuineAggregate == latest
        finalizedFramePending = false
        completedCommandUtterances.removeAll(keepingCapacity: true)
        if changed { emitted = latest }
        let update = SpeechUpdate(text: changed ? latest : nil, audioTime: processedSeconds, reset: rolloverQuiet != nil,
                            utteranceEnded: utteranceEnded, wordTimings: changed ? latestTimings : nil,
                            finalizedWordCount: finalizedTimings.count, inputAudioTime: processedSeconds, recognitionRevision: recognitionRevision,
                            completedCommandUtterances: completed, genuineFinalCount: genuineFinalCount,
                            continuablePause: rolloverQuiet.flatMap { $0 >= SpeechRollover.pauseSeconds ? min($0, SpeechOnset.pauseSeconds) : nil },
                            continuousRollover: rolloverQuiet != nil)
        if let retirementPause { scheduledRollover = DrainedSpeechRollover(quiet: retirementPause, text: latest, update: update) }
        return update
    }
    // Finalize the existing analyzer through a candidate control word, without stopping capture or opening another recognizer. — GPT-6.1 Sol
    func finalizeRecognition(through time: Double) async throws {
        guard scheduledRollover == nil, let analyzer, time.isFinite, time >= 0, time <= processedSeconds else { return }
        try await analyzer.finalize(through: CMTime(seconds: time, preferredTimescale: 24_000))
    }
    func finish() async throws -> String {
        try await DrainedSpeechRollover.finish(scheduledRollover) {
            self.continuation?.finish()
            try await self.analyzer?.finalizeAndFinishThroughEndOfInput()
            await self.results?.value
            if let failure = self.failure { throw failure }
            return self.latest
        }
    }
    func resetForDiscontinuity() async throws {
        await close()
        try Task.checkCancellation()
        try await load()
    }
    func close() async {
        generation = UUID()
        continuation?.finish(); continuation = nil
        await analyzer?.cancelAndFinishNow()
        results?.cancel(); await results?.value; results = nil
        analyzer = nil; targetFormat = nil; converter = nil
        latest = ""; emitted = ""; finalized = ""; failure = nil; rollover = SpeechRollover(); scheduledRollover = nil
        finalizedFramePending = false
        customSpeechFinals = CustomSpeechFinals()
        completedCommandUtterances.removeAll()
        processedSeconds = 0
        recognitionRevision = 0
        latestTimings = []; finalizedTimings = []
    }
}
