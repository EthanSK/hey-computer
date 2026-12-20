import AVFoundation
import Foundation

// Ethan's British and American English choices are prompts for the same 3.5
// model, independent of the word hint list. Preserve the original UK prompt
// for existing installations and for older workers. — GPT-6.3 Astra
enum NemotronEnglish: String, CaseIterable, Codable, Sendable {
    case british = "en-GB", american = "en-US"
    static let defaultChoice: Self = .british
    var title: String { self == .british ? "British English" : "American English" }
}

// Stable persisted identities, matching SpeechModels.json's model IDs. Packaging,
// downloads and live recognition share that catalog's layout.
enum SpeechModel: String, CaseIterable, Identifiable, Sendable {
    case nemotron560, nemotron35Latin560, parakeet320, parakeet160, appleLocal
    // Keep the working English default: the same local synthetic comparison
    // found no better final command score with 3.5 hints; first-word timing
    // varied with the hint set. A newer name alone is not a default-quality win.
    // Explicit saved choices remain independent of this factory choice. — GPT-6.1 Sol
    static let defaultModel: SpeechModel = .nemotron560
    static func saved(in preferences: UserDefaults = .standard) -> SpeechModel {
        SpeechModel(rawValue: preferences.string(forKey: "speechModel") ?? "") ?? defaultModel
    }
    var id: String { rawValue }
    // Ethan wants the actual checkpoint family/size visible, with latency
    // separate from its version. Core ML's encoder-v2 conversion is not an
    // invented Nemotron model version. Stable saved IDs above do not change. — GPT-6.1 Sol
    var modelName: String {
        switch self {
        case .parakeet320, .parakeet160: return "Parakeet Realtime EOU 120M"
        case .nemotron560: return "Nemotron Speech EN 0.6B"
        case .nemotron35Latin560: return "Nemotron 3.5 Latin 0.6B"
        case .appleLocal: return "Apple Speech"
        }
    }
    var latencyMilliseconds: Int? {
        switch self {
        case .nemotron560, .nemotron35Latin560: return 560
        case .parakeet320: return 320
        case .parakeet160: return 160
        case .appleLocal: return nil
        }
    }
    private var latencyLabel: String { latencyMilliseconds.map { " · \($0) ms" } ?? " · local" }
    var compactTitle: String { modelName + latencyLabel }
    var title: String { modelName + (supportsWordHints ? " (supports word hints)" : "") + latencyLabel }
    // Decode-time hints can influence the first recognizable command words.
    // Unified's optional CTC segment correction happens later and is not this
    // capability. — GPT-6.1 Sol
    var supportsWordHints: Bool { self == .nemotron35Latin560 }
    var usesTimedCommandGrouping: Bool { self == .nemotron560 || self == .nemotron35Latin560 }
    // NeuralSpeech.currentAudioTime reports these models' progress only through whole decoded
    // chunks, on the same clock as their token times, so that progress can measure a command's
    // trailing speech gap (CommandEnding.hasDecodedProgress). Apple's progress is audio fed to an
    // asynchronous analyzer; Parakeet's overlapping-window timing was not verified for this.
    // Both keep the measured-quiet requirement. — Claude Opus 5.5
    var hasDecodedSpeechProgress: Bool { self == .nemotron560 || self == .nemotron35Latin560 }
    var detail: String {
        self == .appleLocal ? "On-device Apple speech. Neural Engine placement isn't exposed by Apple." : "Local Core ML · Neural Engine + CPU · GPU off"
    }
    var neuralPlacementKnown: Bool { self != .appleLocal }
    var hasNativeUtteranceEnd: Bool { self == .parakeet320 || self == .parakeet160 }
    // The one lookup for live, recorded and CLI recognition: the bundled copy, then a
    // verified download (SpeechModelStore). Raw values are SpeechModels.json IDs.
    // Apple Speech uses macOS's own assets and ignores this folder. — Claude Opus 5.5
    var directory: URL? {
        if self == .appleLocal { return Bundle.main.resourceURL?.appendingPathComponent("LocalSpeech", isDirectory: true) }
        return SpeechModelStore.live?.location(for: rawValue)?.directory
    }
    var missingFilesMessage: String {
        guard let store = SpeechModelStore.live, !store.catalog.bundled.contains(rawValue) else {
            return "Local speech model is missing. Reinstall Hey Mac."
        }
        return "\(title) isn't downloaded. Download it in Settings → Local speech models."
    }
    var encoderPath: String {
        // SpeechModels.json remaps the compatible v2 graph here; this guard and
        // the pinned SDK load the same single encoder, with unchanged weights.
        switch self {
        case .nemotron560: return "encoder/encoder_int8.mlmodelc"
        case .nemotron35Latin560: return "encoder.mlmodelc"
        case .parakeet160, .parakeet320, .appleLocal: return "streaming_encoder.mlmodelc"
        }
    }
}

struct SpeechUpdate {
    var text: String?
    var audioTime: Double // Audio progress on the same resettable clock as wordTimings, including model priming.
    var reset = false
    var utteranceEnded = false
    var wordTimings: [(word: String, start: Double, end: Double)]? = nil
    var finalizedWordCount: Int? = nil
    var inputAudioTime: Double? = nil // Full fed-input timeline, including priming, before decoder chunk rounding.
    var recognitionRevision: UInt64? = nil
    var lostAudio = false // A recovery reset after dropped input is different from a normal context rollover. — GPT-6.1 Sol
    var completedCommandUtterances: [CustomCommandUtterance] = []
    // Apple can publish several semantic finals and then a flush-only final in
    // one consume. Only the native pre-flush ranges are complete utterances.
    var genuineFinalCount: Int? = nil
    // Quiet measured at a re-prime or scheduled rotation, capped by the existing
    // onset policy. Receipts and repeat counts always retain the physical clock.
    var continuablePause: Double? = nil
    // A drained provider generation can split any command without losing audio.
    var continuousRollover = false
}

// Keep one final publication until the next physical buffer starts a new
// generation. EOF can coincide exactly with a scheduled Apple or neural rotation.
struct DrainedSpeechRollover {
    let quiet: Double
    let text: String
    let update: SpeechUpdate

    static func finish(_ drained: Self?, or decode: () async throws -> String) async rethrows -> String {
        if let drained { return drained.text }
        return try await decode()
    }
}

protocol SpeechBackend: Actor {
    func prepare(directory: URL) async throws -> Double
    func consume(_ mono: AVAudioPCMBuffer) async throws -> SpeechUpdate
    func finish() async throws -> String
    func resetForDiscontinuity() async throws
    func finalizeRecognition(through time: Double) async throws
    func finalizeNotificationCommand(through time: Double) async throws -> SpeechUpdate?
    func setWordHints(_ phrases: [String], english: NemotronEnglish) async
    func close() async
}

extension SpeechBackend {
    func setWordHints(_ phrases: [String], english: NemotronEnglish) async { }
    // Apple analyzer-prefix request. Neural notification Reply/End/Cancel share the
    // real final-decode hook; ordinary ambient command behavior is unchanged.
    func finalizeRecognition(through time: Double) async throws { }
    func finalizeNotificationCommand(through time: Double) async throws -> SpeechUpdate? { nil }
}
