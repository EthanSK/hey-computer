import XCTest
@testable import HelloChat

final class PlaybackProjectionTests: XCTestCase {
    func testHeldOutInterruptionIsNotLearnedAsEcho() throws {
        var seed: UInt32 = 42
        let playback: [Float] = (0..<4000).map { _ in
            seed = 1664525 &* seed &+ 1013904223
            return Float(seed) / Float(UInt32.max) - 0.5
        }
        var mixed = playback[240..<880].map { $0 * 0.25 }
        for i in 480..<640 { mixed[i] += 0.1 }
        let fit = try XCTUnwrap(PlaybackProjection.fit(mixed, Array(repeating: 0, count: playback.count),
            second: playback, train: 480, search: 0...3360, back: 144, ahead: 28,
            paths: 6, minimum: 0.2, floor: 0.05))
        XCTAssertEqual(fit.index, 240)
        XCTAssertLessThan(PlaybackProjection.energy(fit.rest, 0..<480), 0.00001)
        XCTAssertEqual(PlaybackProjection.energy(fit.rest, 480..<640), 1.6, accuracy: 0.001)
    }

    func testCloseVoiceNeedsConsecutiveEvidenceAndAWord() {
        let voice: [Float] = (0..<960).map { i in
            let t = Double(i) / 8000
            return Float(sin(t * 735 + 2 * sin(34*t)) * (0.05 + 0.038 * cos(58*t)))
        }
        var detector = VideoSpeechDetector()
        let first = Array(voice.prefix(640)), second = Array(voice.suffix(640))
        XCTAssertFalse(detector.observe(first, left: [], right: []))
        detector.discontinuity()
        XCTAssertFalse(detector.observe(first, left: [], right: []))
        XCTAssertTrue(detector.observe(second, left: [], right: []))
        var decision = VideoSpeechDecision()
        XCTAssertEqual(decision.observe(speaking: detector.speaking, local: detector.nearbyFrame,
                                        levels: detector.levels, at: 1), .waitingForWords)
        decision.heardWord(at: 1)
        XCTAssertEqual(decision.observe(speaking: true, local: false, levels: detector.levels, at: 1.04), .nearby)
    }
}
