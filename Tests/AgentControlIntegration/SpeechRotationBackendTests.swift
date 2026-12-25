// Opt-in local model check. Only a bundled test recording and generated
// samples reach the decoder. No listener, command handling, or sound output. Found and fixed by GPT-6.3 Astra. — GPT-6.3 Astra
import AVFoundation
import XCTest
@testable import HelloChat

final class SpeechRotationBackendTests: XCTestCase {
    func testLongSpeechThenQuietWithBundledModel() async throws {
        guard let root = ProcessInfo.processInfo.environment["HCHAT_ROLLOVER_TEST_RESOURCES"] else {
            throw XCTSkip("Requires the optional built app's test recording and English model")
        }
        let resources = URL(fileURLWithPath: root)
        let backend = NeuralSpeech(model: .nemotron560)
        addTeardownBlock { await backend.close() }
        _ = try await backend.prepare(directory: resources.appendingPathComponent("LocalSpeech/nemotron560"))
        let file = try AVAudioFile(forReading: resources.appendingPathComponent("SpeechNegative.wav"))
        let format = file.processingFormat
        let chunk = AVAudioFrameCount(format.sampleRate * 0.1)
        let input = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk))
        let gap = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk))
        gap.frameLength = chunk
        let zeros = try XCTUnwrap(gap.floatChannelData?[0])
        zeros.update(repeating: 0, count: Int(chunk))
        for target in [121.0, 46, 46, 46, 46] {
            var duration = 0.0, heard = false
            while duration < target {
                if file.framePosition == file.length { file.framePosition = 0 }
                try file.read(into: input, frameCount: chunk)
                guard input.frameLength > 0 else { return XCTFail("Missing recorded input") }
                // Keep the room audible even between phrases of the recording.
                let audio = try XCTUnwrap(input.floatChannelData?[0])
                for index in 0..<Int(input.frameLength) {
                    audio[index] += index.isMultiple(of: 2) ? 0.006 : -0.006
                }
                let update = try await backend.consume(input)
                XCTAssertFalse(update.reset)
                if update.text != nil { heard = true }
                duration += Double(input.frameLength) / format.sampleRate
            }
            XCTAssertTrue(heard)
            var times = [Double]()
            for _ in 0..<30 {
                let start = ProcessInfo.processInfo.systemUptime
                let update = try await backend.consume(gap)
                times.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
                if update.continuousRollover {
                    XCTAssertTrue(update.reset)
                    XCTAssertFalse(update.lostAudio)
                    XCTAssertGreaterThanOrEqual(update.continuablePause ?? 0, SpeechRollover.pauseSeconds - 1e-9)
                    break
                }
                XCTAssertFalse(update.reset)
            }
            XCTAssertLessThan(times.count, 30)
            XCTAssertGreaterThanOrEqual(times.count, 9)
            print("Offline rollover after \(Int(duration)) s, quiet buffers \(times.count - 1), drain ms \(times.dropLast().last ?? -1), reset + first buffer ms \(times.last ?? -1)")
        }
    }
}
