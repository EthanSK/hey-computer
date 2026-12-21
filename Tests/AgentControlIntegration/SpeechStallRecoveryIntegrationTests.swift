// The REAL SpeechListener loop and watchdog across a simulated 26 s MainActor stall.
// Fable 5.2 findings 1 and 2 (8 Dec): a stale frame must publish nothing, the watchdog and the
// loop must share one stale-audio owner (lost audio marked, recovery exactly once), and a
// listener that is recovering must show real progress to its owner's EXISTING 350 ms restart
// check, so that check skips the restart. No wait is added anywhere.
//
// How it runs: the DEBUG recorded-live fixture gives the real listener an injected clock, a
// microphone's 2.048 s live horizon (48 kHz) and a test-controlled watchdog sleep. Frames are
// fed by the test; the inert backend can hold consume, reset or finalize at a gate. No
// microphone, model, audio device, app, Voice call or wall-clock wait beyond short polls.
// — Claude Opus 5.5
import AVFoundation
import Foundation
import XCTest
@testable import HelloChat

@MainActor final class SpeechStallRecoveryIntegrationTests: XCTestCase {
    private func requireIsolatedHome() throws -> URL {
        guard let expected = ProcessInfo.processInfo.environment["HCHAT_CONTROL_FIXTURE_HOME"],
              expected == ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path == URL(fileURLWithPath: expected).resolvingSymlinksInPath().path,
              FileManager.default.fileExists(atPath: expected + "/control-fixture-owner") else {
            throw XCTSkip("Run with the disposable control fixture home.")
        }
        return URL(fileURLWithPath: expected)
    }

    // Everything the listener tells its owner, in the order it happens.
    @MainActor final class Observed {
        var texts: [String] = []
        var frames = 0, recoveries = 0, configurationChanges = 0, lostAudioBoundaries = 0
        var stallTimes: [Double] = []
        var stalls: Int { stallTimes.count }
        var interruptions: [String] = []
        var replyRecognitions = 0
        var live: [Int] = []
        var liveAt: Double?
    }

    private struct Run {
        let listener: SpeechListener
        let backend: StallBackend
        let clock: FixtureClock
        let ticker: FixtureTicker
        let observed: Observed
        let diagnostics: Diagnostics
        let directory: URL
        let file: URL
    }

    private func start(home: URL, reply: Bool = false) async throws -> Run {
        let clock = FixtureClock(1_000), ticker = FixtureTicker()
        let directory = home.appendingPathComponent("stall-diagnostics-" + UUID().uuidString)
        let diagnostics = Diagnostics(directory: directory)
        let listener = SpeechListener(diagnostics: diagnostics)
        let backend = StallBackend(clock: clock)
        let observed = Observed()
        listener.recordedBackendFixture = backend
        listener.recordedLiveFixture = .init(clock: { clock.now }, sampleRate: 48_000, sleep: { _ in try await ticker.sleep() })
        listener.inputDevice = { XCTFail("A fixture must not resolve a microphone"); return 0 }
        listener.onText = { text, _ in observed.texts.append(text) }
        listener.onFrame = { _ in observed.frames += 1 }
        listener.onRecovery = { observed.recoveries += 1 }
        listener.onStall = { observed.stallTimes.append($0) }
        listener.onConfigurationChange = { observed.configurationChanges += 1 }
        listener.onReplyInterruption = { observed.interruptions.append($0) }
        listener.onReplyRecognition = { _ in observed.replyRecognitions += 1 }
        listener.onSession = { [weak listener] in if listener?.boundaryLostAudio == true { observed.lostAudioBoundaries += 1 } }
        if reply { listener.needsReplyRecognition = { true } }
        let file = try makeFormatFile(in: home)
        try await listener.start(recording: file, channels: 1, recordedModelDirectory: home)
        try await eventually("watchdog armed") { ticker.waiting }
        observed.interruptions.removeAll()  // start() itself reports "listening-stopped"
        return Run(listener: listener, backend: backend, clock: clock, ticker: ticker, observed: observed,
                   diagnostics: diagnostics, directory: directory, file: file)
    }

    private func finish(_ run: Run) async {
        run.listener.stop()
        // A held decoder call must return, or the stopped loop could never finish.
        await run.backend.releaseAll()
        await run.listener.waitUntilStopped()
        run.ticker.cancel()
        try? FileManager.default.removeItem(at: run.directory)
        try? FileManager.default.removeItem(at: run.file)
    }

    // Feed one 4096-sample frame whose first sample labels it, as capture would.
    private func feed(_ run: Run, _ label: Int) {
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096)!
        buffer.frameLength = 4096
        buffer.floatChannelData![0].initialize(repeating: Float(label), count: 4096)
        XCTAssertNotNil(run.listener.commandFixtureFeed(buffer), "The live fixture must accept frame \(label)")
    }

    // One watchdog tick: the fixture sleep returns, after the clock moved as the test says. The
    // watchdog always sleeps again afterwards (it stays armed), so wait for that next sleep.
    private func tick(_ run: Run) async throws {
        let before = run.ticker.sleeps
        XCTAssertTrue(run.ticker.fire(), "The watchdog must be sleeping before a tick")
        try await eventually("watchdog finished its tick and slept again") { run.ticker.sleeps > before }
    }

    private func eventually(_ what: String, _ condition: () async -> Bool) async throws {
        for _ in 0..<2_000 {
            if await condition() { return }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTFail("Timed out waiting for: \(what)")
        throw CancellationError()
    }

    private func events(_ run: Run) -> [[String: Any]] {
        run.diagnostics.flush()
        let text = (try? String(contentsOf: run.directory.appendingPathComponent("events.jsonl"), encoding: .utf8)) ?? ""
        return text.split(separator: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }
    private func stages(_ run: Run, _ event: String) -> [String] {
        events(run).filter { $0["event"] as? String == event }.compactMap { $0["stage"] as? String }
    }

    // A frame consumed normally, so processing and capture are both recent.
    private func warm(_ run: Run) async throws {
        feed(run, 1)
        try await eventually("frame 1 published") { run.observed.texts == ["frame 1"] }
    }

    // GateModel.restartMicrophone's existing rule, on the listener's own clock: 350 ms after the
    // stall request it skips the restart if `recovered(since:)` is true.
    private func assertOwnerSkipsRestart(_ run: Run, _ what: String) {
        guard let stalledAt = run.observed.stallTimes.last else { return XCTFail("No stall request: \(what)") }
        XCTAssertLessThanOrEqual(run.clock.now - stalledAt, 0.35, "Evidence must come within the existing 350 ms: \(what)")
        XCTAssertTrue(run.listener.recovered(since: stalledAt), "Real loop progress lets the owner skip the restart: \(what)")
    }

    // After the stale discard: the queued frame is gone, the next real frame resets the decoder
    // (300 ms) and publishes exactly once, and the next on-time tick finds nothing to report.
    // With `evidenceAtNextFrame`, the owner's 350 ms check is made while that reset is held,
    // when only the loop's progress (not a published frame) can prove recovery.
    private func recover(_ run: Run, generation: UUID, evidenceAtNextFrame: Bool, expectedResets: Int = 1) async throws {
        let resetGate = FixtureGate()
        await run.backend.holdReset(resetGate)
        run.clock.advance(0.1)
        feed(run, 4)
        try await eventually("frame 4 reached the decoder reset") { resetGate.arrived }
        if evidenceAtNextFrame { assertOwnerSkipsRestart(run, "next frame taken, reset still running") }
        resetGate.open()
        try await eventually("fresh frame 4 published") { run.observed.texts.last == "frame 4" }
        run.clock.advance(5)
        try await tick(run)
        XCTAssertEqual(run.observed.texts, ["frame 1", "frame 4"], "Stale input publishes nothing; one fresh continuation")
        XCTAssertEqual(run.observed.recoveries, 1, "Recovery is reported exactly once")
        XCTAssertEqual(run.observed.stalls, 1, "One restart request, which the owner's existing check skips")
        XCTAssertEqual(run.observed.configurationChanges, 0)
        XCTAssertEqual(run.listener.commandCaptureGeneration, generation, "The physical capture generation is kept")
        XCTAssertFalse(run.listener.commandFixtureRecoveringStaleAudio)
        XCTAssertTrue(run.ticker.waiting, "The watchdog stays armed")
        let snapshot = await run.backend.snapshot()
        XCTAssertEqual(snapshot.resets, expectedResets, "One decoder reset for the recovery")
        XCTAssertEqual(snapshot.prepared, 1, "No model reload")
    }

    // The held frame is inside consume when the 26 s stall ends. Capture kept running.
    private func holdInConsume(_ run: Run) async throws -> FixtureGate {
        let gate = FixtureGate()
        await run.backend.holdConsume(2, gate)
        run.clock.advance(0.1)
        feed(run, 2)
        try await eventually("frame 2 held in consume") { gate.arrived }
        run.clock.advance(26)
        feed(run, 3)
        return gate
    }

    func testWatchdogFirstAfterConsumeDiscardsOnceAndRecoversLocally() async throws {
        let run = try await start(home: try requireIsolatedHome())
        do {
            try await warm(run)
            let generation = run.listener.commandCaptureGeneration
            let gate = try await holdInConsume(run)
            try await tick(run)  // the watchdog wins the race to the free actor
            XCTAssertEqual(run.observed.stalls, 1)
            XCTAssertFalse(run.listener.recovered(since: run.observed.stallTimes[0]), "The watchdog's own discard proves nothing")
            XCTAssertEqual(run.observed.lostAudioBoundaries, 1, "The watchdog marks lost audio (finding 2)")
            XCTAssertTrue(run.listener.commandFixtureRecoveringStaleAudio)
            run.clock.advance(0.01)
            gate.open()
            try await eventually("held and queued frames drained") { await run.backend.snapshot().consumed == 2 }
            // The fixture counts a consume when it starts, so `consumed == 2` was already true while
            // frame 2 was held: it does not prove the held decoder returned. Wait (with the fixture
            // clock frozen) until the loop has really taken the queued frame, as the held-reset
            // test does; a loop that never records progress still times out here. The 8 Dec Mini
            // run failed on the earlier, too-early check. — Claude Opus 5.5
            try await eventually("loop took the queued frame") { run.listener.recovered(since: run.observed.stallTimes[0]) }
            assertOwnerSkipsRestart(run, "held decoder returned and the loop took the queued frame")
            try await recover(run, generation: generation, evidenceAtNextFrame: false)
            XCTAssertEqual(run.observed.interruptions, ["recognition-stalled"])
            XCTAssertEqual(run.observed.lostAudioBoundaries, 2, "The discard and the completed recovery each mark lost audio")
            XCTAssertEqual(stages(run, "speech.audio.expired"), ["watchdog"])
            let stalled = events(run).filter { $0["event"] as? String == "speech.pipeline.stalled" }
            XCTAssertEqual(stalled.map { $0["stage"] as? String }, ["processing"])
            XCTAssertEqual((stalled.first?["late_ms"] as? Double) ?? 0, 21_100, accuracy: 1)
            XCTAssertEqual(events(run).filter { $0["event"] as? String == "speech.watchdog.late" }.count, 1)
        } catch { await finish(run); throw error }
        await finish(run)
    }

    func testLoopFirstAfterConsumeUsesTheLoopsDiscardOnly() async throws {
        let run = try await start(home: try requireIsolatedHome())
        do {
            try await warm(run)
            let generation = run.listener.commandCaptureGeneration
            let gate = try await holdInConsume(run)
            gate.open()  // the loop wins the race to the free actor
            try await eventually("loop discarded the held frame") { run.listener.commandFixtureRecoveringStaleAudio }
            try await tick(run)
            XCTAssertFalse(run.listener.recovered(since: run.observed.stallTimes[0]), "Progress before the stall is not recovery from it")
            try await recover(run, generation: generation, evidenceAtNextFrame: true)
            XCTAssertEqual(run.observed.interruptions, ["recognition-audio-gap"], "The watchdog must not discard a second time")
            XCTAssertEqual(stages(run, "speech.audio.expired"), ["after-consume"])
        } catch { await finish(run); throw error }
        await finish(run)
    }

    // The frame waits in the queue while the actor is busy: here the test itself holds the
    // MainActor while the clock jumps, exactly like the historical stall.
    func testHeldBeforeConsumeIsDiscardedBeforeTheDecoder() async throws {
        let run = try await start(home: try requireIsolatedHome())
        do {
            try await warm(run)
            let generation = run.listener.commandCaptureGeneration
            run.clock.advance(0.1)
            feed(run, 2)
            run.clock.advance(26)
            feed(run, 3)
            try await eventually("loop discarded the queued frame") { run.listener.commandFixtureRecoveringStaleAudio }
            try await tick(run)
            try await recover(run, generation: generation, evidenceAtNextFrame: true)
            XCTAssertEqual(stages(run, "speech.audio.expired"), ["before-consume"])
            let consumed = await run.backend.snapshot().consumed
            XCTAssertEqual(consumed, 2, "The stale frames never reached the decoder")
        } catch { await finish(run); throw error }
        await finish(run)
    }

    // A notification reply's final decode is held: its result must not publish.
    func testHeldAfterFinalizeDiscardsTheFinalResult() async throws {
        let run = try await start(home: try requireIsolatedHome(), reply: true)
        do {
            try await warm(run)
            let generation = run.listener.commandCaptureGeneration
            let gate = FixtureGate()
            await run.backend.holdFinalize(gate)
            run.listener.finalizeReplyRecognition(through: 1_000)
            run.clock.advance(0.1)
            feed(run, 2)
            try await eventually("final decode held") { gate.arrived }
            run.clock.advance(26)
            feed(run, 3)
            let recognitions = run.observed.replyRecognitions
            gate.open()
            try await eventually("loop discarded the final") { run.listener.commandFixtureRecoveringStaleAudio }
            try await tick(run)
            try await recover(run, generation: generation, evidenceAtNextFrame: true)
            XCTAssertFalse(run.observed.texts.contains("final"), "The held final result is never published")
            XCTAssertEqual(stages(run, "speech.audio.expired"), ["after-finalize"])
            XCTAssertLessThanOrEqual(run.observed.replyRecognitions, recognitions + 1, "Only the fresh frame may reach the reply")
        } catch { await finish(run); throw error }
        await finish(run)
    }

    // The watchdog discards while the decoder reset is itself held: recovery is still reported once.
    func testWatchdogDuringHeldResetRecoversExactlyOnce() async throws {
        let run = try await start(home: try requireIsolatedHome())
        do {
            try await warm(run)
            let generation = run.listener.commandCaptureGeneration
            let gate = FixtureGate()
            await run.backend.holdReset(gate)
            run.listener.discardPendingRecognition()  // an ordinary boundary: the next frame resets
            run.clock.advance(0.1)
            feed(run, 2)
            try await eventually("reset held") { gate.arrived }
            run.clock.advance(26)
            feed(run, 3)
            try await tick(run)
            gate.open()  // the reset takes 300 ms on the fixture clock
            try await eventually("reset returned") { await run.backend.snapshot().resets == 1 }
            try await eventually("loop took the queued frame") { run.listener.recovered(since: run.observed.stallTimes[0]) }
            assertOwnerSkipsRestart(run, "a 300 ms reset returned and the loop moved on")
            try await recover(run, generation: generation, evidenceAtNextFrame: false, expectedResets: 2)
            XCTAssertEqual(run.observed.interruptions, ["recognition-stalled"])
        } catch { await finish(run); throw error }
        await finish(run)
    }

    // The same late wake, but the decoder never returns: no progress, so the owner's existing
    // check finds nothing and restarts. The watchdog asks only once and stays armed.
    func testNeverReturningConsumeStillReachesTheRestart() async throws {
        let run = try await start(home: try requireIsolatedHome())
        do {
            try await warm(run)
            let generation = run.listener.commandCaptureGeneration
            _ = try await holdInConsume(run)
            try await tick(run)
            XCTAssertEqual(run.observed.stalls, 1)
            let stalledAt = run.observed.stallTimes[0]
            run.clock.advance(0.35)
            feed(run, 4)
            XCTAssertFalse(run.listener.recovered(since: stalledAt), "No progress: the owner's existing check restarts")
            run.clock.advance(5)
            try await tick(run)
            XCTAssertEqual(run.observed.stalls, 1, "One restart request per stall without progress")
            XCTAssertTrue(run.ticker.waiting, "Still armed")
            XCTAssertEqual(run.observed.texts, ["frame 1"])
            XCTAssertEqual(run.listener.commandCaptureGeneration, generation, "The restart itself belongs to the owner")
        } catch { await finish(run); throw error }
        await finish(run)
    }

    // After a skipped restart the loop recovers, then the decoder sticks again: the watchdog,
    // still armed, reports the new stall once its full timeout has passed with no publication.
    func testWatchdogStaysArmedAfterASkippedRestart() async throws {
        let run = try await start(home: try requireIsolatedHome())
        do {
            try await warm(run)
            let generation = run.listener.commandCaptureGeneration
            let gate = try await holdInConsume(run)
            try await tick(run)
            run.clock.advance(0.01)
            gate.open()
            try await eventually("loop moved on") { run.listener.recovered(since: run.observed.stallTimes[0]) }
            try await recover(run, generation: generation, evidenceAtNextFrame: false)
            let stuck = FixtureGate()
            await run.backend.holdConsume(4, stuck)  // the 4th decoder call: frame 5
            feed(run, 5)
            try await eventually("frame 5 held") { stuck.arrived }
            for label in 6...8 {
                run.clock.advance(5)
                feed(run, label)
                try await tick(run)
            }
            XCTAssertEqual(run.observed.stalls, 2, "A later genuine stall is reported again")
        } catch { await finish(run); throw error }
        await finish(run)
    }

    // After a skipped restart the loop moves on but then sticks before publishing anything:
    // that progress re-armed the watchdog, so the new stall is reported a full timeout later.
    func testProgressWithoutPublishingReArmsTheWatchdog() async throws {
        let run = try await start(home: try requireIsolatedHome())
        do {
            try await warm(run)
            let gate = try await holdInConsume(run)
            try await tick(run)
            run.clock.advance(0.01)
            let stuck = FixtureGate()
            await run.backend.holdConsume(3, stuck)  // the next decoder call: fresh frame 4
            gate.open()
            try await eventually("loop moved on") { run.listener.recovered(since: run.observed.stallTimes[0]) }
            feed(run, 4)
            try await eventually("frame 4 held") { stuck.arrived }
            for label in 5...7 {
                run.clock.advance(5)
                feed(run, label)
                try await tick(run)
            }
            XCTAssertEqual(run.observed.stalls, 2, "Progress without publication re-arms detection")
            XCTAssertEqual(run.observed.texts, ["frame 1"])
        } catch { await finish(run); throw error }
        await finish(run)
    }

    // On-time ticks while the decoder is stuck: the existing restart request, no lateness log.
    func testOnTimeProcessingStallRestartsImmediately() async throws {
        let run = try await start(home: try requireIsolatedHome())
        do {
            try await warm(run)
            let gate = FixtureGate()
            await run.backend.holdConsume(2, gate)
            feed(run, 2)
            try await eventually("frame 2 held") { gate.arrived }
            for label in 3...5 {
                run.clock.advance(5)
                feed(run, label)
                try await tick(run)
            }
            XCTAssertEqual(run.observed.stalls, 1)
            XCTAssertEqual(stages(run, "speech.pipeline.stalled"), ["processing"])
            XCTAssertTrue(events(run).filter { $0["event"] as? String == "speech.watchdog.late" }.isEmpty, "On-time ticks log no lateness")
            gate.open()
        } catch { await finish(run); throw error }
        await finish(run)
    }

    // Ethan's “pause a playing video quickly” must not wait for recognition. The video check
    // gets each buffer once, as captured, even while the decoder is busy. — Claude Opus 5.6
    func testVideoSpeechHearsTheMicWhileTheDecoderIsBusy() async throws {
        let run = try await start(home: try requireIsolatedHome())
        do {
            run.listener.onLiveMicrophone = { [observed = run.observed] buffer, time, _ in
                observed.live.append(Int(buffer.floatChannelData![0][0]))
                observed.liveAt = time
            }
            try await warm(run)
            let gate = FixtureGate()
            await run.backend.holdConsume(2, gate)
            feed(run, 2)
            try await eventually("frame 2 held in consume") { gate.arrived }
            run.clock.advance(0.1)
            feed(run, 3)
            try await eventually("frame 3 heard while frame 2 is held") { run.observed.live == [1, 2, 3] }
            XCTAssertEqual(run.observed.liveAt, run.clock.now)
            XCTAssertEqual(run.observed.texts, ["frame 1"], "Recognition is still busy")
            gate.open()
            try await eventually("frame 3 recognised") { run.observed.texts.last == "frame 3" }
            XCTAssertEqual(run.observed.live, [1, 2, 3], "Each buffer is shared once")
            feed(run, 4)
            run.listener.stop()
            for _ in 0..<20 { await Task.yield() }
            XCTAssertEqual(run.observed.live, [1, 2, 3], "A stopped capture shares nothing")
        } catch { await finish(run); throw error }
        await finish(run)
    }

    // No capture callbacks at all: the restart request, however late the wake.
    func testDeadCaptureRestartsImmediately() async throws {
        let run = try await start(home: try requireIsolatedHome())
        do {
            try await warm(run)
            run.clock.advance(26)
            try await tick(run)
            XCTAssertEqual(run.observed.stalls, 1)
            XCTAssertFalse(run.listener.recovered(since: run.observed.stallTimes[0]))
            XCTAssertEqual(stages(run, "speech.pipeline.stalled"), ["capture"])
        } catch { await finish(run); throw error }
        await finish(run)
    }

    // Stop right after a stall request: nothing is published or recovered afterwards.
    func testStopAfterAStallRequestPublishesNothing() async throws {
        let run = try await start(home: try requireIsolatedHome())
        do {
            try await warm(run)
            let gate = try await holdInConsume(run)
            try await tick(run)
            run.listener.stop()
            gate.open()
            await run.listener.waitUntilStopped()
            try await eventually("watchdog cancelled") { !run.ticker.waiting }
            XCTAssertEqual(run.observed.stalls, 1)
            XCTAssertEqual(run.observed.recoveries, 0)
            XCTAssertEqual(run.observed.texts, ["frame 1"])
        } catch { await finish(run); throw error }
        await finish(run)
    }

    // A model change starts a new capture while a stale-audio recovery is pending. The new
    // capture is a fresh context: no late "resumed after an audio delay" in it.
    func testNewCaptureClearsAPendingStaleRecovery() async throws {
        let home = try requireIsolatedHome()
        let run = try await start(home: home)
        do {
            try await warm(run)
            let first = run.listener.commandCaptureGeneration
            run.clock.advance(0.1)
            feed(run, 2)
            run.clock.advance(26)
            try await eventually("stale frame discarded") { run.listener.commandFixtureRecoveringStaleAudio }
            run.ticker.cancel()
            let backend = StallBackend(clock: run.clock)
            run.listener.recordedBackendFixture = backend
            try await run.listener.start(recording: run.file, channels: 1, recordedModelDirectory: home)
            XCTAssertNotEqual(run.listener.commandCaptureGeneration, first, "A model change is a new capture generation")
            XCTAssertFalse(run.listener.commandFixtureRecoveringStaleAudio)
            try await eventually("new watchdog armed") { run.ticker.waiting }
            feed(run, 5)
            run.listener.discardPendingRecognition()  // a later ordinary boundary
            feed(run, 6)
            try await eventually("new capture published") { run.observed.texts.last == "frame 6" }
            XCTAssertEqual(run.observed.recoveries, 0, "The old capture's pending recovery does not fire in the new one")
        } catch { await finish(run); throw error }
        await finish(run)
    }

    private func makeFormatFile(in home: URL) throws -> URL {
        // Only the format is read: the live fixture supplies every frame.
        let file = home.appendingPathComponent("stall-format-" + UUID().uuidString + ".caf")
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 160)!
        buffer.frameLength = 160
        try AVAudioFile(forWriting: file, settings: format.settings).write(from: buffer)
        return file
    }
}

final class FixtureClock: @unchecked Sendable {
    private let lock = NSLock()
    private var time: Double
    init(_ start: Double) { time = start }
    var now: Double { lock.lock(); defer { lock.unlock() }; return time }
    func advance(_ seconds: Double) { lock.lock(); time += seconds; lock.unlock() }
}

// The watchdog's 5 s sleep, ended only by the test (or by cancellation).
final class FixtureTicker: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private var count = 0
    var waiting: Bool { lock.lock(); defer { lock.unlock() }; return continuation != nil }
    var sleeps: Int { lock.lock(); defer { lock.unlock() }; return count }
    func sleep() async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (next: CheckedContinuation<Void, Error>) in
                lock.lock()
                if Task.isCancelled { lock.unlock(); next.resume(throwing: CancellationError()); return }
                continuation = next; count += 1
                lock.unlock()
            }
        } onCancel: { self.cancel() }
    }
    func fire() -> Bool {
        lock.lock(); let next = continuation; continuation = nil; lock.unlock()
        next?.resume()
        return next != nil
    }
    func cancel() {
        lock.lock(); let next = continuation; continuation = nil; lock.unlock()
        next?.resume(throwing: CancellationError())
    }
}

final class FixtureGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?
    private var opened = false, reached = false
    var arrived: Bool { lock.lock(); defer { lock.unlock() }; return reached }
    func pass() async {
        await withCheckedContinuation { (next: CheckedContinuation<Void, Never>) in
            lock.lock()
            reached = true
            if opened { lock.unlock(); next.resume(); return }
            continuation = next
            lock.unlock()
        }
    }
    func open() {
        lock.lock(); opened = true; let next = continuation; continuation = nil; lock.unlock()
        next?.resume()
    }
}

// An inert decoder. Text names the frame's label; a 300 ms reset is measured on the fixture clock.
private actor StallBackend: SpeechBackend {
    private let clock: FixtureClock
    private var consumeGates: [Int: FixtureGate] = [:]
    private var gates: [FixtureGate] = []
    private var resetGate: FixtureGate?
    private var finalizeGate: FixtureGate?
    private var prepared = 0, consumed = 0, resets = 0
    private var time = 0.0
    init(clock: FixtureClock) { self.clock = clock }
    func holdConsume(_ index: Int, _ gate: FixtureGate) { consumeGates[index] = gate; gates.append(gate) }
    func holdReset(_ gate: FixtureGate) { resetGate = gate; gates.append(gate) }
    func holdFinalize(_ gate: FixtureGate) { finalizeGate = gate; gates.append(gate) }
    func releaseAll() { gates.forEach { $0.open() } }
    func prepare(directory: URL) -> Double { prepared += 1; return 0 }
    func consume(_ mono: AVAudioPCMBuffer) async -> SpeechUpdate {
        consumed += 1
        let label = Int(mono.floatChannelData![0][0])
        if let gate = consumeGates.removeValue(forKey: consumed) { await gate.pass() }
        time += Double(mono.frameLength) / mono.format.sampleRate
        return SpeechUpdate(text: "frame \(label)", audioTime: time, inputAudioTime: time)
    }
    func resetForDiscontinuity() async {
        if let gate = resetGate { resetGate = nil; await gate.pass() }
        resets += 1; time = 0
        clock.advance(0.3)
    }
    func finalizeNotificationCommand(through time: Double) async -> SpeechUpdate? {
        if let gate = finalizeGate { finalizeGate = nil; await gate.pass() }
        return SpeechUpdate(text: "final", audioTime: self.time, inputAudioTime: self.time)
    }
    func finish() -> String { "" }
    func close() { }
    func snapshot() -> (prepared: Int, consumed: Int, resets: Int) { (prepared, consumed, resets) }
}
