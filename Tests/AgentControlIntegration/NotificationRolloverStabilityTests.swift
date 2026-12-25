// The native decoder drain must freeze retired reply words without pretending
// that the speaker ended their utterance. Found by GPT-6.2 Astra, fixed by GPT-6.1 Sol.
import XCTest
@testable import HelloChat

final class NotificationRolloverStabilityTests: XCTestCase {
    private func feed(_ text: String, at start: Double, stable: Bool,
                      adapter: inout NotificationReplySpeech, core: inout NotificationReplyCore) {
        let words = PhraseMatcher.words(text)
        let spans = words.enumerated().map {
            (word: $0.element, start: 1 + Double($0.offset) * 0.2, end: 1.1 + Double($0.offset) * 0.2)
        }
        let duration = Double(words.count) * 0.2
        if let result = adapter.observe(text: text, timings: spans, inputTime: 1 + duration,
            capturedAt: start + duration, finalWords: stable ? words.count : nil,
            ended: stable, revision: stable ? 2 : 1) {
            core.observe(result, now: start + duration)
        }
    }

    func testRetiredNativePrefixBecomesStableBeforeReplyBoundary() async throws {
        let forms: [(NotificationReplyControl, String, String)] = [
            (.end, "End", "reply"), (.cancel, "Cancel", "reply"), (.stop, "Shut", "up")]
        for (control, first, second) in forms {
            var core = NotificationReplyCore(at: 0, manualFinish: true, stopSpeaking: true)
            var adapter = NotificationReplySpeech()
            core.audioStarted(at: 10)
            if control != .stop {
                core.audioEnded(at: 10.5, completed: true, now: 10.5)
                feed("Reply yes", at: 11, stable: true, adapter: &adapter, core: &core)
                adapter.boundary()
            }
            feed(first, at: 12, stable: false, adapter: &adapter, core: &core)
            var clock = SpeechRollover()
            clock.consumed(seconds: 45, quiet: true)
            let drained = try await NeuralRolloverDrain.publishIfDue(clock,
                current: SpeechUpdate(text: first, audioTime: 1.2), realSamples: 19_200) {
                    .timedFinish { (first, [(word: first.lowercased(), start: 1, end: 1.1)]) }
                }
            let update = try XCTUnwrap(drained?.update)
            XCTAssertFalse(update.utteranceEnded)
            XCTAssertTrue(update.completedCommandUtterances.isEmpty)
            XCTAssertEqual(update.finalizedWordCount, 1, control.rawValue)
            if let result = adapter.observe(text: update.text, timings: update.wordTimings,
                inputTime: update.inputAudioTime, capturedAt: 12.2, finalWords: update.finalizedWordCount,
                ended: update.utteranceEnded, revision: update.recognitionRevision) {
                core.observe(result, now: 12.2)
            }
            XCTAssertFalse(core.acceptedControls.contains(control))
            adapter.boundary()
            feed(second, at: 12.3, stable: false, adapter: &adapter, core: &core)
            XCTAssertFalse(core.acceptedControls.contains(control), "A partial suffix is not confirmation")
            feed(second, at: 12.3, stable: true, adapter: &adapter, core: &core)
            XCTAssertTrue(core.acceptedControls.contains(control), control.rawValue)
            let accepted = core.acceptedControls
            feed(second, at: 12.3, stable: true, adapter: &adapter, core: &core)
            XCTAssertEqual(core.acceptedControls, accepted)
        }
    }

    func testOnlyAlignedRealNativeWordsAreFinalizedByDrain() async throws {
        let invalid: [[CommandRecognitionContext.Span]] = [[], [("other", 1, 1.1)],
            [("end", .nan, 1.1)], [("end", 1.1, 1)], [("end", 1.3, 1.4)]]
        for timings in invalid {
            var clock = SpeechRollover()
            clock.consumed(seconds: 45, quiet: true)
            let drained = try await NeuralRolloverDrain.publishIfDue(clock,
                current: SpeechUpdate(text: "old text", audioTime: 1.2, finalizedWordCount: 2),
                realSamples: 19_200) { .timedFinish { ("End", timings) } }
            XCTAssertNil(drained?.update.finalizedWordCount)
            XCTAssertNil(drained?.update.wordTimings)
            XCTAssertThrowsError(try XCTUnwrap(drained).notificationFinal(through: 1.2))
            XCTAssertFalse(try XCTUnwrap(drained?.update.utteranceEnded))
            XCTAssertTrue(try XCTUnwrap(drained?.update.completedCommandUtterances.isEmpty))
        }
    }

    func testNativeParakeetPointTimestampsBecomeStableWithoutInventedDuration() async throws {
        var clock = SpeechRollover()
        clock.consumed(seconds: 45, quiet: true)
        let drained = try await NeuralRolloverDrain.publishIfDue(clock,
            current: SpeechUpdate(text: "End", audioTime: 1.2), realSamples: 19_200) {
                .timedFinish { ("End", [(word: "end", start: 1, end: 1)]) }
            }
        let update = try XCTUnwrap(drained?.update)
        XCTAssertEqual(update.finalizedWordCount, 1)
        XCTAssertEqual(update.wordTimings?.first?.start, 1)
        XCTAssertEqual(update.wordTimings?.first?.end, 1)
        XCTAssertFalse(update.utteranceEnded)
        XCTAssertTrue(update.completedCommandUtterances.isEmpty)
    }
}
