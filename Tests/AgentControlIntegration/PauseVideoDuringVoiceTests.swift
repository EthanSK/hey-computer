import Foundation
import SwiftUI
import AVFoundation
import XCTest
@testable import HelloChat

final class PauseVideoDuringVoiceTests: XCTestCase {
    // Exercise the production acoustic detector, including a delayed stereo
    // reference, both voices at once, and a reply after the local voice ends.
    // No hardware access, downloaded models or user recordings. — GPT-6.3 Astra
    func testDialogueInterruptionAndReply() {
        for scenario in ["dialogue", "reply", "overlap", "short", "noise", "click", "changedDelay", "silence"] {
            var detector = VideoSpeechDetector()
            var random: UInt32 = 123
            var left = [Float](), right = [Float](), mic = [Float]()
            var edges = [Int]()
            let stop = scenario == "short" ? 17280 : 25600
            for i in 0..<40000 {
                random = 1664525 &* random &+ 1013904223
                let t = Double(i) / 8000
                let noise = Float(random) / Float(UInt32.max) - 0.5
                let tone = Float(sin(t * 910 + sin(t * 9) * 10) * (0.1 + 0.07 * cos(69 * t)))
                let reply = Float(sin(t * 1390) * (0.1 + 0.07 * cos(43 * t)))
                let near = Float(sin(t * 735 + 2 * sin(34*t)) * (0.05 + 0.038 * cos(58 * t)))
                left.append(scenario == "silence" || scenario == "reply" || i >= 17000 ? 0 : tone)
                right.append(scenario == "reply" || (scenario != "silence" && i > 24400) ? reply : 0)
                let lag = scenario == "changedDelay" && i >= 14000 ? 760 : 250
                var value = noise * (scenario == "noise" ? 0.04 : 0.001)
                if i > lag + 32 {
                    value += 0.24 * left[i-lag] + 0.1 * left[i-lag-32] + 0.35 * right[i-lag]
                }
                if scenario == "click" && i == 16000 { value += 0.8 }
                if (scenario == "short" || scenario == "overlap") && (15360..<stop).contains(i) { value += near }
                mic.append(value)
                if i >= 4000 && i % 320 == 0 {
                    if scenario == "overlap", i == 22400 {
                        XCTAssertTrue(detector.speaking)
                        detector.discontinuity()
                        XCTAssertTrue(detector.speaking)
                    }
                    let previous = detector.speaking
                    let active = detector.observe(Array(mic.suffix(640)), left: Array(left.suffix(4000)), right: Array(right.suffix(4000)))
                    if previous != active { edges.append(i) }
                }
            }
            if scenario == "short" || scenario == "overlap" {
                XCTAssertEqual(edges.count, 2, "\(scenario) \(edges)")
                guard edges.count == 2 else { continue }
                XCTAssertTrue((15360...17280).contains(edges[0]), scenario)
                XCTAssertTrue((stop+3520...stop+5120).contains(edges[1]), scenario)
            } else { XCTAssertEqual(edges, [], scenario) }
        }
    }

    @MainActor private final class Bridge: NotificationReplyVideoHolding {
        var acquisitions: [UUID] = [], renewals: [UUID] = [], releases: [UUID] = []
        func acquire(_ owner: UUID, changed: @escaping (NotificationReplyCoordinator.MediaHold) -> Void) {
            acquisitions.append(owner)
            changed(.paused)
        }
        func renew(_ owner: UUID) { renewals.append(owner) }
        func release(_ owner: UUID, completion: @escaping (Bool) -> Void) {
            releases.append(owner)
            completion(true)
        }
    }

    private actor ReplySource: VideoReplyReading {
        var current = VideoReplyObservation.quiet
        func set(_ value: VideoReplyObservation) { current = value }
        func read(quietMilliseconds: Int) -> VideoReplyObservation { current }
    }

    @MainActor func testIndependentReplySwitchManualPlayAndLossOfCall() async throws {
        let bridge = Bridge(), listener = SpeechListener(diagnostics: nil)
        let source = ReplySource()
        var sessions = 0
        let video = PauseVideoDuringVoice(bridge: bridge, reference: VideoSpeechReference()) {
            sessions += 1
            return source
        }
        func follow(_ call: String? = nil, command: Bool = true) {
            video.follow(listener, listening: false, enabled: false, hasVideoCommand: command,
                         reduce: true, replyCall: call)
        }
        func change(_ value: VideoReplyObservation) async throws {
            await source.set(value)
            for _ in 0..<80 {
                if video.monitor.reply == value { return }
                try await Task.sleep(for: .milliseconds(5))
            }
            XCTFail("Missing reply update")
        }
        follow()
        follow("test", command: false)
        XCTAssertEqual(sessions, 0)
        follow("test")
        follow("test")
        XCTAssertNil(listener.onLiveMicrophone)
        XCTAssertEqual(sessions, 1)
        try await change(.speaking)
        video.follow(listener, listening: false, enabled: false, hasVideoCommand: true,
                     reduce: true, uncertainCall: true)
        XCTAssertTrue(bridge.releases.isEmpty)
        await source.set(.unavailable)
        follow("test")
        try await change(.unavailable)
        XCTAssertTrue(bridge.releases.isEmpty)
        try await change(.speaking)
        try await change(.quiet)
        XCTAssertEqual(bridge.acquisitions.count, 1)
        XCTAssertEqual(bridge.releases, bridge.acquisitions)
        try await change(.speaking)
        video.manualControl()
        try await change(.unavailable)
        try await change(.speaking)
        XCTAssertEqual(bridge.acquisitions.count, 2)
        try await change(.quiet)
        try await change(.speaking)
        follow()
        XCTAssertEqual(bridge.acquisitions.count, 3)
        XCTAssertEqual(bridge.releases, bridge.acquisitions)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(video.monitor.reply)
        XCTAssertEqual(bridge.acquisitions.count, 3)
    }

    func testReplySpeechUsesOneQuietPeriodAndResetsOnNewSpeech() {
        let silence = [Float](repeating: 0, count: VideoSpeechDetector.hop)
        for ms in [200, 500, 1100, 3000] {
            var detector = VideoReplyDetector(), pos = 0
            func feed(_ speech: Bool, gap: Bool = false) -> VideoReplyObservation {
                let right = (0..<silence.count).map { i -> Float in
                    let t = Double(pos+i) / 8000
                    return speech ? Float(sin(1390*t) * (0.1 + 0.07 * cos(43*t))) : 0
                }
                pos += silence.count
                return detector.consume((silence, right, gap), quietMilliseconds: ms)
            }
            for _ in 0..<4 { _ = feed(false) }
            XCTAssertEqual(feed(false), .quiet)
            for _ in 0..<6 { _ = feed(true) }
            XCTAssertEqual(feed(true), .speaking)
            let hops = (ms + 39) / 40
            for _ in 1..<hops { XCTAssertEqual(feed(false), .speaking) }
            for _ in 0..<5 { XCTAssertEqual(feed(true), .speaking) }
            XCTAssertEqual(feed(false, gap: true), .collecting)
            for _ in 1..<hops { XCTAssertEqual(feed(false), .speaking) }
            XCTAssertEqual(feed(false), .quiet)
        }
    }

    func testReplyTapIgnoresSilenceClicksAndConstantTones() {
        var d = VideoReplyDetector()
        for step in 0..<75 {
            let x = (0..<320).map { i -> Float in
                if step == 10 && i == 45 { return 0.7 }
                if step < 24 { return 0 }
                return Float(0.15 * sin(2 * .pi * 440 * Double(i + step * 320) / 8000))
            }
            XCTAssertNotEqual(d.consume((x, x, false), quietMilliseconds: 500), .speaking)
        }
    }

    func testOnlyVerifiedCodexAudioCanDriveReplies() {
        typealias Discovery = VoiceClarityDiscovery
        func process(_ id: UInt32, _ pid: pid_t, _ bundle: String, _ argument: String) -> Discovery.AudioProcess {
            .init(object: id, pid: pid_t(id), parent: pid, executable: bundle + "/Contents/Helpers/Audio",
                  arguments: [argument], runningOutput: true, outputDevices: [42])
        }
        let app = "/Applications/Codex.app", service = Discovery.audioServiceArgument
        let reply = process(1, 72, app, service)
        let other = [process(2, 16, "/Applications/Chrome.app", service), process(3, 72, app, "GPU"),
                     process(4, 72, "/Applications/Chrome.app", service), process(5, 22, app, service)]
        func matches(_ list: [Discovery.AudioProcess]) -> [Discovery.AudioProcess] {
            Discovery.voiceHelpers(codexPID: 72, codexBundlePath: app, processes: list)
        }
        XCTAssertEqual(matches(other), [])
        XCTAssertEqual(matches(other + [reply]), [reply])
        var gate = VoiceClarityCallGate()
        gate.observe(.init(presence: .active, callIdentifier: "stale"))
        XCTAssertNil(gate.callIdentifier)
        gate.observe(.init(presence: .active, callIdentifier: "a", verifiedCallIdentifier: "a"))
        XCTAssertEqual(gate.callIdentifier, "a")
        gate.observe(.init(presence: .inactive, callIdentifier: nil))
        XCTAssertNil(gate.callIdentifier)
    }


    @MainActor func testCommandMicWithoutCallPausesAndResumesTheSameVideo() async throws {
        // Route synthetic frames through the actual listener callback and worker.
        // No call identity, transcript, device, system tap or browser.
        let bridge = Bridge(), reference = VideoSpeechReference()
        let listener = SpeechListener(diagnostics: nil)
        let source = ReplySource()
        let video = PauseVideoDuringVoice(bridge: bridge, reference: reference, recoverySeconds: 1,
                                          replyReader: { source })
        func follow(listening: Bool = true, recovering: Bool = false, enabled: Bool = true, command: Bool = true,
                    reply: String? = nil) {
            video.follow(listener, listening: listening, recovering: recovering, enabled: enabled,
                         hasVideoCommand: command, reduce: true, replyCall: reply)
        }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1))
        var position = 0
        func feed(voice: Bool, playback: Bool, late: Bool = false, dropped: Bool = false) async throws {
            let frames = 960
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
            buffer.frameLength = AVAudioFrameCount(frames)
            let samples = try XCTUnwrap(buffer.floatChannelData?[0])
            var stereo = [Float]()
            for index in 0..<frames {
                let t = Double(position + index) / 8000
                let speaker: Float = playback ? Float(sin(1510*t) * (0.07 + 0.045*cos(42*t))) : 0
                stereo.append(speaker)
                stereo.append(speaker)
                let local = Float(sin(790*t + 3*sin(13*t)) * (0.075 + 0.052*cos(71*t)))
                samples[index] = 0.20 * speaker + (voice ? local : 0)
            }
            position += frames
            try await Task.sleep(for: .milliseconds(85))
            let time = ProcessInfo.processInfo.systemUptime
            let callback = try XCTUnwrap(listener.onLiveMicrophone)
            if late {
                callback(buffer, time, false)
                try await Task.sleep(for: .milliseconds(18))
            }
            if dropped {
                var missing = AudioBufferList()
                reference.receive(&missing, rate: 8000)
            }
            stereo.withUnsafeMutableBytes { bytes in
                var buffers = AudioBufferList(mNumberBuffers: 1,
                    mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(bytes.count),
                                          mData: bytes.baseAddress))
                reference.receive(&buffers, rate: 8000)
            }
            if !late { callback(buffer, time, false) }
            for _ in 0..<100 {
                if video.monitor.points.last?.time == time { return }
                try await Task.sleep(for: .milliseconds(3))
            }
            XCTFail("No fresh graph sample")
        }
        follow(listening: false)
        XCTAssertNil(listener.onLiveMicrophone)
        follow(enabled: false)
        XCTAssertNil(listener.onLiveMicrophone)
        follow(command: false)
        XCTAssertNil(listener.onLiveMicrophone)
        follow()
        try await feed(voice: true, playback: false)
        let diagnostic = video.monitor.diagnostics(now: ProcessInfo.processInfo.systemUptime)
        XCTAssertNotNil(diagnostic["beforeDbFS"])
        XCTAssertNil(diagnostic["afterDbFS"])
        XCTAssertNil(diagnostic["reductionPercent"])
        XCTAssertTrue(bridge.acquisitions.isEmpty)
        for _ in 0..<4 { try await feed(voice: false, playback: true, late: true) }
        XCTAssertTrue(bridge.acquisitions.isEmpty)
        for _ in 0..<3 { try await feed(voice: true, playback: true) }
        XCTAssertEqual(bridge.acquisitions.count, 1)
        await source.set(.speaking)
        follow(reply: "confirmed-call")
        for _ in 0..<8 { try await feed(voice: false, playback: true) }
        XCTAssertEqual(video.monitor.reply, .speaking)
        XCTAssertEqual(bridge.acquisitions.count, 1)
        XCTAssertTrue(bridge.releases.isEmpty)
        for _ in 0..<3 { try await feed(voice: true, playback: true) }
        await source.set(.quiet)
        try await feed(voice: true, playback: true)
        XCTAssertEqual(video.monitor.reply, .quiet)
        XCTAssertTrue(bridge.releases.isEmpty)
        XCTAssertEqual(bridge.acquisitions.count, 1)
        for _ in 0..<8 { try await feed(voice: false, playback: true) }
        XCTAssertEqual(bridge.releases, bridge.acquisitions)
        XCTAssertEqual(video.monitor.points.last?.reason, .playback)
        for _ in 0..<3 { try await feed(voice: true, playback: true) }
        XCTAssertEqual(bridge.acquisitions.count, 2)
        // The same discontinuity as a tap arriving more than 150 ms late,
        // independent of the runner's speed. No early release after 320 ms.
        for _ in 0..<4 { try await feed(voice: false, playback: true, dropped: true) }
        XCTAssertEqual(bridge.releases.count, 1)
        for _ in 0..<4 { try await feed(voice: false, playback: true, dropped: true) }
        XCTAssertEqual(video.monitor.points.last?.reason, .playback)
        XCTAssertEqual(bridge.releases, bridge.acquisitions)
        for _ in 0..<3 { try await feed(voice: true, playback: true) }
        XCTAssertEqual(bridge.acquisitions.count, 3)
        // Recognition restarts while the mic still hears Ethan. Keep the same
        // hold for as long as buffers arrive, here past the one second limit.
        // — Claude Opus 5.6
        follow(listening: false, recovering: true)
        XCTAssertNotNil(listener.onLiveMicrophone)
        for _ in 0..<10 { try await feed(voice: true, playback: true) }
        follow()
        try await feed(voice: true, playback: true)
        XCTAssertEqual(bridge.acquisitions.count, 3)
        XCTAssertEqual(bridge.releases.count, 2)
        // A mic that stops delivering cannot keep the video paused.
        follow(listening: false, recovering: true)
        XCTAssertEqual(bridge.releases.count, 2)
        for _ in 0..<60 where listener.onLiveMicrophone != nil { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertNil(listener.onLiveMicrophone)
        XCTAssertEqual(bridge.releases, bridge.acquisitions)
        follow(listening: false, recovering: true)
        XCTAssertNil(listener.onLiveMicrophone, "Recovery alone never starts the check")
        follow()
        for _ in 0..<4 { try await feed(voice: false, playback: true, late: true) }
        for _ in 0..<3 { try await feed(voice: true, playback: true) }
        XCTAssertEqual(bridge.acquisitions.count, 4)
        follow(listening: false)
        XCTAssertNil(listener.onLiveMicrophone)
        XCTAssertEqual(bridge.releases, bridge.acquisitions)
        XCTAssertTrue(video.monitor.points.isEmpty)
    }

    // A comparison copies the history under the same lock as the Mac audio
    // callback. Those callbacks must be late, never lost. — Claude Opus 5.6
    func testACallbackDuringAComparisonKeepsThePlaybackHistory() {
        let gate = NSLock()
        let busy = VideoSpeechReference(lock: gate), free = VideoSpeechReference()
        func send(_ block: Int, to reference: VideoSpeechReference) {
            let samples = (0..<480).flatMap { i -> [Float] in
                let t = Double(block * 480 + i) / 48000
                return [Float(0.2 * sin(2800*t)), Float(0.1 * cos(5100*t))]
            }
            samples.withUnsafeBytes { bytes in
                var input = AudioBufferList(mNumberBuffers: 1,
                    mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(bytes.count),
                                          mData: UnsafeMutableRawPointer(mutating: bytes.baseAddress)))
                reference.receive(&input, rate: 48000)
            }
        }
        for block in 0..<31 {
            send(block, to: free)
            let comparing = block % 5 > 2
            if comparing { gate.lock() }
            send(block, to: busy)
            if comparing { gate.unlock() }
        }
        let expected = free.snapshot(), kept = busy.snapshot()
        XCTAssertEqual(expected?.left.count, 31 * 80)
        XCTAssertEqual(kept?.left, expected?.left)
        XCTAssertEqual(kept?.right, expected?.right)
        XCTAssertEqual(kept?.generation, expected?.generation)
        // Audio that really went missing still restarts the history, even if
        // the next callback has to wait for a comparison.
        var missing = AudioBufferList()
        busy.receive(&missing, rate: 48000)
        gate.lock()
        send(31, to: busy)
        gate.unlock()
        for block in 32..<41 { send(block, to: busy) }
        let restarted = busy.snapshot()
        XCTAssertEqual(restarted?.left.count, 10 * 80)
        XCTAssertEqual(restarted?.generation, expected.map { $0.generation + 1 })
    }

    func testMacAudioTapReopensForANewRouteOrStallButNotForSilence() {
        typealias Route = VideoReferenceUpkeep.Route
        let desk = Route(device: 4, rate: 48000)
        var upkeep = VideoReferenceUpkeep()
        XCTAssertTrue(upkeep.due(at: 10))
        XCTAssertTrue(upkeep.needsTap(route: desk, heardAt: 0, at: 10))
        upkeep.opened(false, route: desk, at: 10)
        XCTAssertFalse(upkeep.due(at: 11.5))
        XCTAssertTrue(upkeep.due(at: 12))
        XCTAssertTrue(upkeep.needsTap(route: desk, heardAt: 0, at: 12), "Try a failed tap again")
        upkeep.opened(true, route: desk, at: 12)
        XCTAssertFalse(upkeep.due(at: 12.5))
        XCTAssertFalse(upkeep.needsTap(route: desk, heardAt: 0, at: 60), "No callback yet")
        XCTAssertFalse(upkeep.needsTap(route: desk, heardAt: 59.9, at: 60))
        XCTAssertFalse(upkeep.needsTap(route: nil, heardAt: 59.9, at: 60), "Between two devices")
        XCTAssertTrue(upkeep.needsTap(route: Route(device: 9, rate: 48000), heardAt: 59.9, at: 60))
        XCTAssertTrue(upkeep.needsTap(route: Route(device: 4, rate: 24000), heardAt: 59.9, at: 60))
        XCTAssertTrue(upkeep.needsTap(route: desk, heardAt: 58.5, at: 60), "Callbacks stopped")
    }

    @MainActor func testContinuousSpeechDoesNotRetakeManualControl() async {
        let bridge = Bridge()
        let turn = VideoSpeechTurn(bridge)
        turn.observe(speaking: false, now: 0)
        XCTAssertTrue(bridge.releases.isEmpty)
        XCTAssertFalse(turn.hasOwner)
        for time in 1...12 { turn.observe(speaking: true, now: Double(time)) }
        XCTAssertEqual(bridge.acquisitions.count, 1)
        XCTAssertTrue(turn.hasOwner)
        XCTAssertEqual(bridge.renewals, bridge.acquisitions + bridge.acquisitions)
        turn.observe(speaking: false, now: 13)
        XCTAssertFalse(turn.hasOwner)
        turn.finish()
        XCTAssertEqual(bridge.releases, bridge.acquisitions)
        turn.observe(speaking: true, now: 15)
        turn.finish()
        XCTAssertEqual(Set(bridge.acquisitions).count, 2)
        XCTAssertEqual(bridge.releases, bridge.acquisitions)
    }

    @MainActor private final class Wire: NotificationReplyVideoTransport {
        var received: (([AnyHashable: Any]) -> Void)?
        var posts = [[String: Any]]()
        func post(_ fields: [String: Any]) { posts.append(fields) }
        func reply(_ caps: [String]) {
            var response = posts[0]
            response["capabilities"] = caps
            response["protocolVersion"] = 1
            response["state"] = "available"
            received?(response)
        }
    }

    @MainActor func testOldBridgeCannotPauseOrResumeAndLateStatusCannotStart() async {
        for mode in ["old", "new", "late"] {
            let wire = Wire()
            let hold = NotificationReplyVideoHold(transport: wire, requireBoundPlayer: true, schedule: { _, _ in {} })
            let turn = VideoSpeechTurn(hold)
            turn.observe(speaking: true, now: 0)
            if mode == "late" { turn.finish() }
            wire.reply(["replyVideoPauseLeaseV1"] + (mode == "old" ? [] : ["boundReplyVideoV1"]))
            turn.finish()
            let actions = wire.posts.compactMap { $0["action"] as? String }
            XCTAssertEqual(actions, mode == "new" ? ["status","replyHoldAcquire","replyHoldRelease"] : ["status"])
            if mode == "new" {
                XCTAssertEqual(wire.posts[1]["replyLeaseId"] as? String, wire.posts[2]["replyLeaseId"] as? String)
            }
        }
    }

    @MainActor func testCheckboxAndControlDefaultOnAndRememberAnOptOut() async throws {
        guard let home = ProcessInfo.processInfo.environment["HCHAT_CONTROL_FIXTURE_HOME"],
              home == ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path == URL(fileURLWithPath: home).resolvingSymlinksInPath().path,
              FileManager.default.fileExists(atPath: home + "/control-fixture-owner") else { throw XCTSkip("Needs isolated app profile") }
        let key = PauseVideoDuringVoice.preference
        let reduction = PauseVideoDuringVoice.reductionPreference
        let reply = PauseVideoDuringVoice.repliesPreference, delay = PauseVideoDuringVoice.quietPreference
        let saved = [key, reduction, reply, delay].map { ($0, UserDefaults.standard.object(forKey: $0)) }
        defer { for (name, value) in saved { UserDefaults.standard.set(value, forKey: name) } }
        for (name, _) in saved { UserDefaults.standard.removeObject(forKey: name) }
        let model = GateModel(enableSpotifyControl: false)
        let control = HAgentControl(model, zoom: InterfaceZoom(), updater: AppUpdater())
        func request(_ op: String, _ args: [String: Any] = [:]) throws -> HControlRequest {
            try HControlRequest(JSONSerialization.data(withJSONObject: ["version": 1, "id": UUID().uuidString,
                "expiresAt": Date().timeIntervalSince1970 + 20, "operation": op, "arguments": args]))
        }
        XCTAssertTrue(model.pauseVideoDuringVoice)
        XCTAssertTrue(model.reduceMacAudioDuringVoice)
        XCTAssertFalse(model.pauseVideoDuringCodexReplies)
        XCTAssertEqual(model.videoResumeQuietMilliseconds, 500)
        for value in [false, true] {
            let read = try await control.handle(request("settings.read"))
            let before = try XCTUnwrap(read.result as? [String: Any])
            XCTAssertEqual((before["settings"] as? [String: Any])?[key] as? Bool, !value)
            _ = try await control.handle(request("settings." + key, ["value": value, "revision": try XCTUnwrap(before["revision"] as? String)]))
            XCTAssertEqual(model.pauseVideoDuringVoice, value)
            XCTAssertEqual(UserDefaults.standard.bool(forKey: key), value)
            XCTAssertEqual(GateModel(enableSpotifyControl: false).pauseVideoDuringVoice, value)
            XCTAssertFalse(model.nearbyVoiceDetected)
            let updated = try await control.handle(request("settings.read"))
            let after = try XCTUnwrap(updated.result as? [String: Any])
            XCTAssertEqual((after["settings"] as? [String: Any])?[reduction] as? Bool, !value)
            _ = try await control.handle(request("settings." + reduction, ["value": value, "revision": try XCTUnwrap(after["revision"] as? String)]))
            XCTAssertEqual(model.reduceMacAudioDuringVoice, value)
            XCTAssertEqual(GateModel(enableSpotifyControl: false).reduceMacAudioDuringVoice, value)
            for (setting, requested) in [(reply, !value as Any), (delay, (value ? 350 : 1500) as Any)] {
                let current = try await control.handle(request("settings.read"))
                let values = try XCTUnwrap(current.result as? [String: Any])
                _ = try await control.handle(request("settings." + setting, ["value": requested,
                    "revision": try XCTUnwrap(values["revision"] as? String)]))
            }
            let restored = GateModel(enableSpotifyControl: false)
            XCTAssertEqual(restored.pauseVideoDuringCodexReplies, !value)
            XCTAssertEqual(restored.videoResumeQuietMilliseconds, value ? 350 : 1500)
            XCTAssertEqual(model.pauseVideoDuringVoice, value)
        }
    }

    func testAcousticEvidenceAndManualOverride() {
        var evidence = VideoSpeechDecision()
        let nearby = VideoSpeechLevels(before: 0.01, after: 0.008)
        let playback = VideoSpeechLevels(before: 0.01, after: 0.00001)
        XCTAssertEqual(evidence.observe(speaking: false, local: true, levels: nearby, at: 10), .checking)
        XCTAssertFalse(evidence.active)
        XCTAssertEqual(evidence.observe(speaking: true, local: true, levels: nearby, at: 10.04), .nearby)
        XCTAssertTrue(evidence.active)
        XCTAssertEqual(evidence.observe(speaking: false, local: false, levels: playback, at: 10), .nearby)
        evidence.reset(at: 10.1, manualControl: true)
        for tick in 102...125 {
            XCTAssertEqual(evidence.observe(speaking: true, local: true, levels: nearby,
                                             at: Double(tick)/10), .manual)
        }
        XCTAssertFalse(evidence.active)
        for tick in 126...136 {
            XCTAssertEqual(evidence.observe(speaking: tick < 132, local: false, levels: playback,
                                            at: Double(tick)/10), .manual)
        }
        XCTAssertEqual(evidence.observe(speaking: false, local: false, levels: playback, at: 13.7), .playback)
        XCTAssertEqual(evidence.observe(speaking: true, local: true, levels: nearby, at: 13.8), .nearby)
        evidence.reset(at: 13.9)
        XCTAssertFalse(evidence.active)
    }

    @MainActor func testLongSpeechThenPlaybackWithSteadyNoiseReleasesOnce() {
        let bridge = Bridge(), turn = VideoSpeechTurn(bridge)
        var evidence = VideoSpeechDecision(), detector = VideoSpeechDetector()
        var reference = [Float](), mic = [Float]()
        var seed: UInt32 = 728
        var first: Int?, release: Int?
        let start = 16000, stop = 72000
        for i in 0..<104000 {
            seed = 1664525 &* seed &+ 1013904223
            let t = Double(i) / 8000
            // Continued Mac dialogue, a gain change and a quiet noise floor.
            let playback = Float(sin(1410*t + sin(6*t)*8) * (0.1 + 0.06*cos(31*t)))
            reference.append(playback)
            var value = (Float(seed) / Float(UInt32.max) - 0.5) * 0.014
            if i >= 1800 { value += reference[i-1800] * (i < stop ? 0.17 : 0.31) }
            if (start..<stop).contains(i), !(38000..<40700).contains(i) {
                value += Float(sin(810*t + sin(12*t)*3) * (0.065 + 0.023*cos(63*t)))
            }
            mic.append(value)
            guard mic.count >= 4000, mic.count % 320 == 0 else { continue }
            let output = Array(reference.suffix(4000))
            let on = detector.observe(Array(mic.suffix(640)), left: output, right: output)
            _ = evidence.observe(speaking: on, local: detector.nearbyFrame, levels: detector.levels, at: t)
            turn.observe(speaking: evidence.active, now: t)
            if !bridge.acquisitions.isEmpty && first == nil { first = i }
            if !bridge.releases.isEmpty && release == nil { release = i }
        }
        XCTAssertTrue((start...start+1600).contains(first ?? -1))
        XCTAssertTrue((stop+3520...stop+5120).contains(release ?? -1))
        XCTAssertEqual(bridge.acquisitions.count, 1)
        XCTAssertEqual(bridge.renewals, bridge.acquisitions)
        XCTAssertEqual(bridge.releases, bridge.acquisitions)
    }

    func testSteadyHumAndRepeatedKeysCannotOwnAPause() {
        for frequency in [85.0, 130.0, 195.0] {
            var seed: UInt32 = 314
            var detector = VideoSpeechDetector()
            var mic = [Float](), ref = [Float]()
            var edges = [Int]()
            for i in 0..<40_000 {
                seed = 1664525 &* seed &+ 1013904223
                let t = Double(i) / 8000
                ref.append(Float(sin(1390*t + 6*sin(13*t)) * (0.07 + 0.04*cos(39*t))))
                var sample = Float(0.012 * sin(2 * .pi * frequency * t))
                sample += (Float(seed) / Float(UInt32.max) - 0.5) * 0.008
                if i >= 2400 { sample += 0.24 * ref[i-2400] }
                if (8_000..<15_000).contains(i) {
                    let phase = Double(i % 1090)
                    sample += Float(0.09 * cos(phase * 0.53) * exp(-phase / 30))
                }
                if (16_000..<24_000).contains(i) {
                    let phase = 902*t + 6*sin(19*t)
                    let vowel = sin(phase) + 0.45*sin(3*phase)
                    sample += Float(vowel * (0.045 + 0.032*cos(48*t)))
                }
                mic.append(sample)
                guard mic.count >= 640, mic.count % 320 == 0 else { continue }
                let previous = detector.speaking
                let output = Array(ref.suffix(8000))
                let on = detector.observe(Array(mic.suffix(640)), left: output, right: output)
                if previous != on { edges.append(i) }
            }
            XCTAssertEqual(edges.count, 2, "Hum at \(frequency) Hz, transitions \(edges)")
            guard edges.count == 2 else { continue }
            XCTAssertTrue((16_000...17_920).contains(edges[0]), "\(edges)")
            XCTAssertTrue((27_520...29_120).contains(edges[1]), "\(edges)")
        }
    }

    func testDelayFollowsPlaybackEvenWhenHardwareEstimateIsWrong() {
        var seed: UInt32 = 73
        let ref: [Float] = (0..<VideoSpeechDetector.history).map { _ in
            seed = 1664525 &* seed &+ 1013904223
            return Float(seed) / Float(UInt32.max) - 0.5
        }
        var d = VideoSpeechDetector()
        d.outputDelay = 1850
        for delay in [1850, 1866, 0, 24000, 85] {
            let end = ref.count - delay
            let mic = ref[(end-640)..<end].map { $0 * 0.31 }
            XCTAssertFalse(d.observe(mic, left: ref, right: ref))
            XCTAssertEqual(d.measuredDelay, delay)
            XCTAssertLessThan(d.levels.after, d.levels.before * 0.01)
        }
        d.discontinuity()
        XCTAssertNil(d.measuredDelay)
        // Two 256 ms buffers from a 16 kHz mic. Each window has its own age,
        // while the speaker stays at one delay. — Claude Opus 5.6
        for behind in [1408, 1088, 768, 448, 128, 1408, 1088, 768, 448, 128] {
            let end = ref.count - 1850 - behind
            let mic = ref[(end-640)..<end].map { $0 * 0.31 }
            XCTAssertFalse(d.observe(mic, left: ref, right: ref, behind: behind))
            XCTAssertEqual(d.measuredDelay, 1850)
        }
    }

    func testOldMacAudioCannotStandInForTheNextWordOrBeCountedTwice() {
        let reference = VideoSpeechReference()
        let audio = [Float](repeating: 0.08, count: 2 * VideoSpeechDetector.window)
        audio.withUnsafeBytes { bytes in
            var input = AudioBufferList(mNumberBuffers: 1,
                mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(bytes.count),
                                      mData: UnsafeMutableRawPointer(mutating: bytes.baseAddress)))
            reference.receive(&input, rate: 8000)
        }
        XCTAssertNotNil(reference.snapshot())
        XCTAssertNil(reference.snapshot(covering: ProcessInfo.processInfo.systemUptime + 0.04))
        XCTAssertEqual(reference.takeReply()?.left.count, VideoSpeechDetector.window)
        XCTAssertNil(reference.takeReply())
    }

    func testFreshSilentReferenceCanOnlyFinishAnExistingTurnAfterDropout() {
        let reference = VideoSpeechReference()
        func send(_ samples: [Float]) {
            samples.withUnsafeBytes { bytes in
                var buffer = AudioBufferList(mNumberBuffers: 1,
                    mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(bytes.count),
                                          mData: UnsafeMutableRawPointer(mutating: bytes.baseAddress)))
                reference.receive(&buffer, rate: 8000)
            }
        }
        let silent = [Float](repeating: 0, count: 2 * VideoSpeechDetector.window)
        send(silent)
        XCTAssertNil(reference.snapshot())
        send(silent.map { $0 + 0.1 })
        XCTAssertNotNil(reference.snapshot())
        var missing = AudioBufferList()
        reference.receive(&missing, rate: 8000)
        send(Array(silent.prefix(200)))
        XCTAssertNil(reference.snapshot(finishingTurn: true))
        send(silent)
        XCTAssertNil(reference.snapshot())
        XCTAssertEqual(reference.snapshot(finishingTurn: true)?.left.max(), 0)
        XCTAssertNil(reference.snapshot())
    }

    func testAStreamGapCannotStandInForAQuietEndpoint() {
        var e = VideoSpeechDecision()
        let levels = VideoSpeechLevels(before: 0.02, after: 0.01)
        XCTAssertEqual(e.observe(speaking: true, local: true, levels: levels, at: 1), .nearby)
        e.interrupt(at: 1.1)
        e.interrupt(at: 3)
        XCTAssertTrue(e.waitingForEndpoint)
        _ = e.observe(speaking: true, local: false, levels: levels, at: 5.1)
        XCTAssertTrue(e.waitingForEndpoint)
        _ = e.observe(speaking: true, local: true, levels: levels, at: 5.2)
        XCTAssertTrue(e.active)
        XCTAssertFalse(e.waitingForEndpoint)
        e.interrupt(at: 5.3)
        XCTAssertTrue(e.waitingForEndpoint)
        _ = e.observe(speaking: false, local: false, levels: levels, at: 6.5)
        XCTAssertFalse(e.waitingForEndpoint)
        XCTAssertFalse(e.active)
        e.reset(at: 8.2, manualControl: true)
        e.interrupt(at: 8.3)
        XCTAssertEqual(e.observe(speaking: true, local: true, levels: levels, at: 8.4), .manual)
    }

    func testLongDelayedDialogueAndNoReduction() {
        // Around three seconds of delay with callback batching and a reflection.
        var seed: UInt32 = 28
        let reference: [Float] = (0..<VideoSpeechDetector.history).map { _ in
            seed = 1664525 &* seed &+ 1013904223
            return Float(seed) / Float(UInt32.max) - 0.5
        }
        let mic: [Float] = (0..<VideoSpeechDetector.window).map { index -> Float in
            let direct: Float = reference[670 + index] * 0.3
            let reflection: Float = reference[584 + index] * 0.1
            return direct + reflection
        }
        var detector = VideoSpeechDetector()
        XCTAssertFalse(detector.observe(mic, left: reference, right: Array(reference.reversed())))
        XCTAssertGreaterThan(detector.levels.before, 0)
        XCTAssertLessThan(detector.levels.after, detector.levels.before * 0.02)
        _ = detector.observe(mic, left: [], right: [])
        XCTAssertEqual(detector.levels.before, detector.levels.after)
    }

    @MainActor func testAllGroupsToggleAndReopenOnTheirOwn() {
        let groups = CommandGroupVisibility()
        XCTAssertTrue(CommandSection.choices.allSatisfy(groups.shows))
        groups.set(false, for: .custom)
        XCTAssertEqual(groups.action, "Collapse All")
        groups.toggleAll()
        XCTAssertTrue(CommandSection.choices.allSatisfy { !groups.shows($0) })
        XCTAssertEqual(groups.action, "Expand All")
        groups.toggleAll()
        XCTAssertTrue(CommandSection.choices.allSatisfy(groups.shows))
        groups.toggleAll()
        groups.set(true, for: .notifications)
        XCTAssertEqual(CommandSection.choices.filter(groups.shows), [.notifications])
        XCTAssertEqual(groups.action, "Collapse All")
    }

    @MainActor func testGraphUsesPairedSamplesAndConfirmedPausesOnly() {
        let monitor = VideoSpeechMonitor()
        monitor.reset(running: true, reducing: true)
        XCTAssertNil(monitor.reduction)
        for i in 0...160 {
            monitor.observe(levels: .init(before: 0.04, after: 0.01), reason: .nearby, at: Double(i) / 10)
        }
        XCTAssertEqual(monitor.reduction, 50)
        let live = monitor.diagnostics(now: 16)
        XCTAssertEqual(live["beforeDbFS"] as? Int, -14)
        XCTAssertEqual(live["afterDbFS"] as? Int, -20)
        XCTAssertEqual(live["reductionPercent"] as? Int, 50)
        XCTAssertNil(monitor.diagnostics(now: 17)["afterDbFS"])
        XCTAssertLessThanOrEqual(monitor.points.count, 101)
        monitor.bridgeResult(.unconfirmed)
        XCTAssertTrue(monitor.paused.isEmpty)
        monitor.bridgeResult(.paused)
        monitor.bridgeResult(.paused)
        XCTAssertEqual(monitor.paused, [16])
        monitor.unavailable()
        XCTAssertNil(monitor.reduction)
        monitor.reset(running: true, reducing: false)
        monitor.observe(levels: .init(before: 0.04, after: 0.04), reason: .nearby, at: 20)
        XCTAssertNil(monitor.reduction)
        XCTAssertTrue(monitor.paused.isEmpty)
        XCTAssertNil(monitor.diagnostics(now: 20)["afterDbFS"])
        XCTAssertNil(monitor.diagnostics(now: 20)["reductionPercent"])
        monitor.reset(running: false, reducing: true)
        XCTAssertTrue(monitor.points.isEmpty)
    }

    @MainActor func testLevelsAndGroupsRenderedWithoutOpeningAWindow() async throws {
        _ = NSApplication.shared
        guard let folder = ProcessInfo.processInfo.environment["HEY_MAC_GRAPH_RENDERS"] else {
            throw XCTSkip("Optional light and dark mode captures")
        }
        let model = GateModel(enableSpotifyControl: false)
        let monitor = model.videoMonitor
        monitor.reset(running: true, reducing: true)
        let start = ProcessInfo.processInfo.systemUptime - 10
        for i in 0...100 {
            let before = Float(0.001 + 0.0007 * cos(Double(i)*0.54))
            let speech = (55...78).contains(i)
            monitor.observe(levels: .init(before: before, after: before * (speech ? 0.8 : 0.012)),
                            reason: speech ? .nearby : .playback, at: start + Double(i) / 10)
            if i == 60 { monitor.bridgeResult(.paused) }
        }
        for dark in [false, true] {
            let groups = CommandGroupVisibility()
            let root = VStack {
                CommandsHeading(groups: groups)
                ExtensionGroup(section: .custom) { Text("Custom commands") } controls: { EmptyView() } content: {
                    Text("Example command")
                }
                VideoSpeechSetting(model: model, disabled: false, showReduction: true)
            }.environment(groups).padding().frame(maxWidth: .infinity).background(Color(nsColor: .windowBackgroundColor))
            let view = NSHostingView(rootView: root)
            func capture(_ name: String, _ host: NSView) async throws {
                host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                host.frame = NSRect(x: 0, y: 0, width: 520, height: 450)
                try await Task.sleep(nanoseconds: 35_000_000)
                host.layoutSubtreeIfNeeded()
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                let url = URL(fileURLWithPath: folder).appendingPathComponent(name + (dark ? "-dark.png" : "-light.png"))
                try data.write(to: url)
            }
            try await capture("expanded", view)
            let height = view.fittingSize.height
            groups.toggleAll()
            try await capture("collapsed", view)
            XCTAssertLessThan(view.fittingSize.height, height)
            groups.toggleAll()
            try await capture("reopened", view)
            XCTAssertEqual(view.fittingSize.height, height, accuracy: 1)
            try await capture("graph", NSHostingView(rootView: VideoSpeechChart(model: model, monitor: monitor)))
            let bypass = VideoSpeechMonitor()
            bypass.reset(running: true, reducing: false)
            for i in 0...100 {
                let level = Float(0.001 + 0.0008 * cos(Double(i)*0.45))
                bypass.observe(levels: .init(before: level, after: level), reason: .checking, at: start + Double(i) / 10)
            }
            try await capture("bypass", NSHostingView(rootView: VideoLevelPlot(monitor: bypass).padding(16)))
        }
    }
}
