// Feed the actual SpeechListener callbacks through GateModel's admission, durable receipt,
// injected event sender and injected cue player. No microphone, window or native input. — GPT-6.1 Sol
import AppKit
import XCTest
@testable import HelloChat

#if DEBUG

@MainActor final class CommandAdmissionIntegrationTests: XCTestCase {
    private final class PlaybackRead: VideoBridgeTransport {
        var onReply: (@MainActor (VideoBridgeReply) -> Void)?
        var reads: [(String, Int)] = []
        func post(requestId: String, action: String, issuedAt: Int, seconds: Int?, volumePercent: Int?) {
            XCTAssertEqual(action, "playbackStatus", "No player command in a playback-state fixture")
            XCTAssertNil(seconds); XCTAssertNil(volumePercent)
            reads.append((requestId, issuedAt))
        }
        @MainActor func reply(_ playing: Bool?, capabilities: [String] = ["videoPlaybackStateV1", "hostVideoPlaybackStateV1", "relayVideoPlaybackStateV1"]) {
            guard let read = reads.last else { return XCTFail("No playback read") }
            onReply?(.init(requestId: read.0, action: "playbackStatus", state: "done", changed: false,
                protocolVersion: 1, capabilities: capabilities, playing: playing, paused: playing.map(!),
                confirmed: playing != nil, observedAt: read.1))
        }
    }
    private final class Player: FeedbackPlayback {
        var currentTime = 0.0
        var volume: Float = 0
        var duration = 0.2
        let played: () -> Void
        init(_ played: @escaping () -> Void) { self.played = played }
        func play() -> Bool { played(); return true }
        func stop() {}
    }
    // OI-178/OI-186 (Chrome Zoom): an inert tab-zoom transport. It records request payloads and
    // lets the test deliver Bridge replies; nothing is posted to DistributedNotificationCenter,
    // Chrome or the Bridge. — Claude Opus 5.5
    private final class FixtureTabZoomTransport: TabZoomTransport {
        var onReply: (@MainActor (String) -> Void)?
        var posted: [[String: Any]] = []
        let provider = UUID().uuidString
        func post(payload: String) {
            posted.append((try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [String: Any] ?? [:])
        }
        var inspects: [[String: Any]] { posted.filter { $0["action"] as? String == "inspect" } }
        var sets: [[String: Any]] { posted.filter { $0["action"] as? String == "set" } }
        @MainActor func replyInspect(factor: Double, capabilities: [String] = ["tabZoomV1", "hostTabZoomV1", "relayTabZoomV1"],
                                     state: String = "ok") {
            guard let request = inspects.last else { return XCTFail("No inspect was posted") }
            send(["protocolVersion": 1, "requestId": request["requestId"]!, "action": "inspect", "state": state, "reason": "ok",
                  "stage": "inspect", "attempted": false, "confirmed": state == "ok", "changed": false, "capabilities": capabilities,
                  "providerBinding": UUID().uuidString, "providerInstanceID": provider, "windowID": 1, "tabID": 2,
                  "factor": factor, "mode": "automatic", "scope": "per-origin", "defaultZoomFactor": 1, "bindingExpiresAt": 12_500])
        }
        @MainActor func replySet(state: String = "ok", attempted: Bool = true, successor: Bool = true) {
            guard let request = sets.last else { return XCTFail("No set was posted") }
            var reply: [String: Any] = ["protocolVersion": 1, "requestId": request["requestId"]!, "action": "set", "state": state,
                "reason": state == "ok" ? "ok" : "input-changed", "stage": state == "ok" ? "readback" : "prewrite",
                "attempted": attempted, "confirmed": state == "ok", "changed": state == "ok",
                "capabilities": ["tabZoomV1", "hostTabZoomV1", "relayTabZoomV1"], "factor": request["factor"]!,
                "previousFactor": request["expectedFactor"]!, "requestedFactor": request["factor"]!,
                "providerInstanceID": provider, "windowID": 1, "tabID": 2, "mode": "automatic",
                "scope": "per-origin", "defaultZoomFactor": 1, "bindingExpiresAt": 12_500]
            if successor, state == "ok" { reply["providerBinding"] = UUID().uuidString }
            send(reply)
        }
        @MainActor private func send(_ fields: [String: Any]) {
            onReply?(String(decoding: try! JSONSerialization.data(withJSONObject: fields), as: UTF8.self))
        }
    }
    @MainActor private final class Effects {
        // Chrome Zoom: whether the zoom target is Chrome (a proof exists), the inert Bridge and
        // the tab-zoom client's timeouts, fired only when a test asks.
        var chrome = false
        let tabZoom = FixtureTabZoomTransport()
        var zoomTimers: [@MainActor () -> Void] = []
        var buttons: [Int64] = []
        var cues: [String] = []
        var mediaPairs = 0
        var onMediaPair: (() -> Void)?
        var voiceCommands: [String] = []
        var allowTarget = true
        var hasTarget = true
        var zoomTargets: [pid_t] = []
        var zoomPID: pid_t = 117
        var switchAfterZoom = false
        var homeShows = 0
        var events: [String] = []
        let playback = PlaybackRead()
    }
    private func model(_ effects: Effects, allowAudio: Bool = false, repetitions: RepeatedCommands? = nil,
                       journal: SpokenCommandJournal? = nil, timing: Bool = false,
                       playbackExecutor: FeedbackPlaybackExecutor? = nil,
                       playCue: ((String) -> Void)? = nil) throws -> GateModel {
        guard let home = ProcessInfo.processInfo.environment["HCHAT_CONTROL_FIXTURE_HOME"],
              home == ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path == URL(fileURLWithPath: home).resolvingSymlinksInPath().path,
              FileManager.default.fileExists(atPath: home + "/control-fixture-owner") else { throw XCTSkip("Needs isolated app profile") }
        UserDefaults.standard.set(true, forKey: "soundEffects")
        UserDefaults.standard.set(0.4, forKey: "soundEffectsVolume")
        // These older witnesses exercise the still-supported literal choice. The paired timing
        // methods below explicitly enable the new default policy through the real owner.
        UserDefaults.standard.set(timing, forKey: CommandTimingSettings.enabledPreferenceKey)
        UserDefaults.standard.removeObject(forKey: CommandTimingSettings.preferenceKey)
        UserDefaults.standard.removeObject(forKey: "disabledCommands")
        let feedback = FeedbackSounds(locate: { URL(fileURLWithPath: "/fixture/" + $0.rawValue) },
            createPlayer: { url in Player {
                if let playCue { playCue(url.lastPathComponent) }
                else { effects.cues.append(url.lastPathComponent) }
            } },
            createCustomPlayer: { _ in Player { XCTFail("Unexpected custom cue") } },
            resolveCustom: { _ in throw CancellationError() },
            playbackExecutor: playbackExecutor ?? FeedbackPlaybackExecutor(submit: { $0() }), record: { _, _, _ in })
        // Even an unexpected Wake/End/audio match must stay inside inert ports.
        // New mixed-command fixtures must never use NativeVoice.live. — GPT-6.1 Sol
        let native = NativeVoice(transport: .init(snapshot: {
            VoiceSnapshot(pid: 123, inputRunning: true, recorderRunning: false,
                microphone: .listening, accessibilityAllowed: true)
        }, send: { command, _ in
            guard allowAudio else { XCTFail("No real Voice shortcut"); throw CancellationError() }
            effects.voiceCommands.append(command)
        },
            activate: { _ in XCTFail("No activation"); throw CancellationError() },
            requestEnd: { XCTFail("No real End"); throw CancellationError() },
            startSession: { .interactive }, audioTargetPID: { allowAudio ? 123 : nil }, physicalInput: { [0] }))
        let pid: pid_t = 6101
        let target = AppCandidate(id: "fixture.active", names: ["Fixture"], url: nil, pid: pid)
        var environment = DesktopCommands.Environment()
        environment.session = { .interactive }; environment.running = { [target] }; environment.isFrontmost = { _ in true }
        environment.reveal = { _ in effects.allowTarget }
        environment.frontmostName = { "Fixture" }
        environment.installed = { [] }
        environment.verify = { _ in false }
        environment.activate = { _ in XCTFail("No activation"); return false }
        environment.open = { _ in XCTFail("No launch"); return false }
        environment.zoom.frontmost = { effects.hasTarget ? effects.zoomPID : nil }
        environment.zoom.session = { .interactive }
        environment.zoom.accessibilityTrusted = { true }
        environment.zoom.currentFlags = { [] }
        environment.zoom.post = { _, _, _ in
            effects.zoomTargets.append(effects.zoomPID)
            if effects.switchAfterZoom { effects.zoomPID = 119 }
            return true
        }
        environment.mediaNextTrack = MediaPlayPauseShortcut(session: { .interactive }, accessibilityTrusted: { true },
            makeEvents: MediaPlayPauseShortcut.nextTrackEvents, post: { _ in effects.mediaPairs += 1 })
        environment.mediaPlayPause = MediaPlayPauseShortcut(session: { .interactive }, accessibilityTrusted: { true },
            post: { _ in effects.mediaPairs += 1; effects.onMediaPair?() })
        var owners = GateModelOwners()
        owners.frontmostPID = { effects.hasTarget ? pid : nil }
        owners.physicalInputCounters = { [0] }
        owners.desktopState = { .interactive }
        owners.accessibilityTrusted = { true }
        owners.codexApplicationPID = { allowAudio ? 123 : nil }
        owners.receipts = journal
        owners.desktopCommands = DesktopCommands(environment: environment)
        // Always inert: a model built here never posts a real tab-zoom request. — Claude Opus 5.5
        owners.chromeTabZoom = ChromeTabZoom(transport: effects.tabZoom, now: { 10_000 },
            schedule: { _, action in effects.zoomTimers.append(action); return {} },
            frontmost: { effects.hasTarget ? effects.zoomPID : nil },
            proof: { pid in effects.chrome && pid == effects.zoomPID ? TabZoomProof(pid: pid, launchedAt: 1, counters: [0, 0, 0, 0]) : nil })
        let video = VideoBridge(transport: effects.playback, schedule: { _, _ in {} })
        let model = GateModel(enableSpotifyControl: false, voice: native, videoBridge: video, feedback: feedback, repetitions: repetitions, owners: owners)
        model.openHome = { effects.homeShows += 1; effects.events.append("Home") }
        model.bringHomeForward = false
        model.historyNavigation.session = { .interactive }; model.historyNavigation.trusted = { true }
        model.historyNavigation.frontmost = { pid }
        model.historyNavigation.post = { pair, _ in
            let button = pair[0].getIntegerValueField(.mouseEventButtonNumber)
            effects.buttons.append(button); effects.events.append(button == 3 ? "Back" : "Forward")
        }
        return model
    }
    // Run the real immediate media handler while the production cue executor is held by an
    // inert player. Native media/key/call transports remain the fixture's silent ports.
    // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
    func testBlockedCueCannotHoldAnAcceptedCommandUntilExpiry() async throws {
        let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        let returned = DispatchSemaphore(value: 0)
        let effects = Effects()
        let model = try model(effects, playbackExecutor: FeedbackPlaybackExecutor(), playCue: { _ in
            entered.signal(); release.wait()
        })
        let watchdog = Task.detached {
            guard entered.wait(timeout: .now() + 5) == .success else { release.signal(); return false }
            let early = returned.wait(timeout: .now() + 2) == .success
            release.signal()
            return early
        }
        let now = Diagnostics.now
        XCTAssertTrue(model.commandFixtureFrame("Pause music", reset: true, capturedAt: now, liveDeadline: now + 0.5))
        returned.signal()
        XCTAssertEqual(effects.mediaPairs, 1, "The real owner sends while the cue is blocked")
        let early = await watchdog.value
        XCTAssertTrue(early, "Recognition/dispatch returned before the native cue was released")
        XCTAssertTrue(model.commandFixtureFrame("Pause music", capturedAt: now, liveDeadline: now + 0.5))
        XCTAssertEqual(effects.mediaPairs, 1, "The same occurrence does not replay")
        await model.notificationReplies.shutdown()
    }
    func testExpiredTransferReportsLateRatherThanSuperseded() async throws {
        let effects = Effects(), engine = RepeatedCommands()
        var expired = false
        engine.clock = { expired ? .greatestFiniteMagnitude : 0 }
        let model = try model(effects, repetitions: engine, playCue: { _ in expired = true })
        let now = Diagnostics.now
        XCTAssertTrue(model.commandFixtureFrame("Pause music", reset: true, capturedAt: now, liveDeadline: now + 2))
        XCTAssertEqual(effects.mediaPairs, 0)
        XCTAssertTrue(model.lastCommandMessage?.contains("came too late") == true)
        XCTAssertFalse(model.lastCommandMessage?.contains("Superseded") == true)
        XCTAssertFalse(engine.hasPendingWork)
        await model.notificationReplies.shutdown()
    }
    func testSentenceTimingPlaybackReceiptKeepsUnknownDistinctFromConfirmed() async throws {
        let effects = Effects(), model = try model(effects, timing: true)
        let controller = HAgentControl(model, zoom: InterfaceZoom(), updater: AppUpdater())
        for playing: Bool? in [nil, false, true] {
            let count = effects.playback.reads.count
            let request = try HControlRequest(JSONSerialization.data(withJSONObject: ["version": 1, "id": UUID().uuidString,
                "expiresAt": Date().timeIntervalSince1970 + 20, "operation": "video.playback", "arguments": [:]]))
            let task = Task { try await controller.handle(request) }
            for _ in 0..<100 where effects.playback.reads.count == count { await Task.yield() }
            XCTAssertEqual(effects.playback.reads.count, count + 1)
            effects.playback.reply(playing)
            let outcome = try await task.value
            XCTAssertEqual(outcome.state, playing == nil ? .unknown : .confirmed)
            let result = try XCTUnwrap(outcome.result as? [String: Any])
            XCTAssertEqual(result["confirmed"] as? Bool, playing != nil)
            if let playing { XCTAssertEqual(result["playing"] as? Bool, playing) }
            else { XCTAssertTrue(result["playing"] is NSNull) }
        }
        await model.notificationReplies.shutdown()
    }
    func testSentenceTimingWaitsForTrailingGapAndRunsOneOccurrence() async throws {
        let effects = Effects(), model = try model(effects, timing: true), now = Diagnostics.now
        let spans: [SpeechOccurrenceTimings.Span] = [("pause",1,1.1),("music",1.1,1.2)]
        XCTAssertTrue(model.commandFixtureFrame("Pause music", reset: true, timings: spans, capturedAt: now,
            inputAudioTime: 1.2, liveDeadline: now + 3))
        XCTAssertEqual(effects.mediaPairs, 0); XCTAssertEqual(effects.playback.reads.count, 1)
        XCTAssertFalse(timingRuns(model).contains(where: \.skipped), "Waiting for an ending is not a discard")
        effects.playback.reply(false)
        model.commandFixtureQuiet(seconds: 0.299, capturedAt: now, inputTime: 1.499, deadline: now + 3)
        XCTAssertEqual(effects.mediaPairs, 0, "299ms is not the ending")
        model.commandFixtureQuiet(seconds: 0.001, capturedAt: now, inputTime: 1.5, deadline: now + 3)
        XCTAssertEqual(effects.mediaPairs, 1, "The real quiet/input clock reaches 300ms")
        model.commandFixtureQuiet(seconds: 0.5, capturedAt: now, inputTime: 2, deadline: now + 3)
        XCTAssertEqual(effects.mediaPairs, 1)
        let continued = spans + [("ordinary", 1.51, 1.61)]
        XCTAssertTrue(model.commandFixtureFrame("Pause music ordinary", timings: continued, capturedAt: now,
            inputAudioTime: 1.61, liveDeadline: now + 3))
        XCTAssertFalse(timingRuns(model).contains(where: \.skipped), "A dispatched occurrence cannot become an orange skip")
        await model.notificationReplies.shutdown()
    }
    // No physical keys, sound, lamp changes or application launch. This is
    // recognition through the real command start, with both effects injected.
    private func recordingLights(_ model: GateModel, receive: @escaping ([String: Any]) -> Void) async -> LumaBeatBridge {
        let client = LumaBeatBridge { bytes, _ in
            let request = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String:Any])
            if request["op"] as? String == "status" {
                return try JSONSerialization.data(withJSONObject: ["ok":true, "version":1, "room":"all",
                    "status":"Off", "mic":false, "music":false, "replies":false, "active":false,
                    "callActive":false, "musicActive":false, "source":"off", "speaking":false,
                    "leadMs":120, "available":true, "commandPulseProtocol":1, "commandPulseAvailable":true])
            }
            XCTAssertEqual(request["op"] as? String, "commandPulse")
            receive(request)
            return try JSONSerialization.data(withJSONObject: ["ok":true, "accepted":true, "commandPulseProtocol":1])
        }
        await client.send("status")
        XCTAssertTrue(client.report?.commandPulseAvailable == true)
        model.fixtureLightSwitches(client)
        model.commandLightPulse = true
        model.soundEffects = false
        return client
    }

    func testSpeakNeedsASentReceiptBeforeAnyRoomFlash() async throws {
        let saved = UserDefaults.standard.object(forKey: "commandLightPulse")
        defer { UserDefaults.standard.set(saved, forKey: "commandLightPulse") }
        for available in [false, true] {
            let effects = Effects(), model = try model(effects, allowAudio: available)
            var packets: [String] = []
            let client = await recordingLights(model) { packets.append($0["id"] as? String ?? "") }
            let before = Set(try journalEntries().map(\.id)), now = Diagnostics.now
            XCTAssertTrue(model.commandFixtureFrame("Speak", reset: true, capturedAt: now, liveDeadline: now + 3))
            for _ in 0..<200 where model.busy { try await Task.sleep(nanoseconds: 10_000_000) }
            await client.lastPulse?.value
            let events = try journalEntries().filter { !before.contains($0.id) && $0.action == VoiceAudioAction.unsilenceSpeakers.rawValue }
            XCTAssertEqual(events.count, 1)
            let entry = try XCTUnwrap(events.first)
            XCTAssertEqual(entry.phase, available ? .submitted : .failedBeforeDispatch)
            XCTAssertEqual(packets, available ? [entry.id.uuidString] : [])
            XCTAssertEqual(effects.voiceCommands.count, available ? 1 : 0)
            await model.notificationReplies.shutdown()
        }
    }

    func testOnlyOneLampPulseForACompleteSpokenOccurrence() async throws {
        let effects = Effects(), model = try model(effects, timing: true)
        let saved = UserDefaults.standard.object(forKey: "commandLightPulse")
        defer { UserDefaults.standard.set(saved, forKey: "commandLightPulse") }
        var packets: [[String:Any]] = []
        let client = await recordingLights(model) { packets.append($0) }
        var flashes = 0
        let subscription = model.artwork.flashes.sink { _ in flashes += 1 }
        defer { subscription.cancel() }
        let now = Diagnostics.now
        let spans: [SpeechOccurrenceTimings.Span] = [("pause",1,1.1),("music",1.1,1.2)]
        XCTAssertTrue(model.commandFixtureFrame("Pause music", reset: true, timings: spans, capturedAt: now,
            inputAudioTime: 1.2, liveDeadline: now + 3))
        XCTAssertNil(client.lastPulse)
        XCTAssertEqual(flashes, 0, "No flash before the trailing pause")
        effects.onMediaPair = {
            XCTAssertEqual(flashes, 1)
            XCTAssertNil(client.lastPulse, "Sending a key has not returned Sent yet")
        }
        effects.playback.reply(false)
        model.commandFixtureQuiet(seconds: 0.3, capturedAt: now, inputTime: 1.5, deadline: now + 3)
        model.commandFixtureQuiet(seconds: 0.5, capturedAt: now, inputTime: 2, deadline: now + 3)
        XCTAssertEqual(effects.mediaPairs, 1)
        // Local feedback stays immediate. A sent media key can now pulse the room.
        XCTAssertEqual(flashes, 1)
        XCTAssertNotNil(client.lastPulse)
        await client.lastPulse?.value
        XCTAssertEqual(flashes, 1)
        XCTAssertEqual(packets.count, 1)
        XCTAssertEqual(packets.first?["op"] as? String, "commandPulse")
        let command = try XCTUnwrap(HomeCommand.containing(.pauseMusicPhrase))
        XCTAssertEqual(packets.first?["rgb"] as? String, String(format: "%06X", CommandPulse.home(command).selected().rgb))
        await model.notificationReplies.shutdown()
    }

    // 22:41 shared hold (synthetic spans and levels, not a natural replay): a lone complete
    // command's trailing 0.3 s is a SPEECH gap. Nemotron's decoded progress measures it while
    // room noise keeps every frame above the quiet level, so the command runs at 300 ms instead of
    // waiting for later speech and expiring. Apple keeps its measured-quiet requirement. Two owner
    // families share the one ending. — Claude Opus 5.5
    func testSentenceTimingDecodedProgressClosesLoneCommandThroughRoomNoise() async throws {
        let rows: [(text: String, action: String)] = [("Pause music", "pauseMusicPhrase"), ("Play video", "playVideoPhrase")]
        for running in [SpeechModel.nemotron560, .appleLocal] {
            for row in rows {
                let effects = Effects(), model = try model(effects, timing: true)
                var runs: [String] = []
                XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
                _ = try XCTUnwrap(model.armCommandFixtureIsolation())
                model.soundEffects = false
                model.commandFixtureRunningModel(running)
                let grouping = running.usesTimedCommandGrouping, label = "\(running.rawValue): \(row.text)"
                let now = Diagnostics.now
                let spans = PhraseMatcher.words(row.text).enumerated().map { (word: $0.element, start: 1 + Double($0.offset)*0.1, end: 1.1 + Double($0.offset)*0.1) }
                XCTAssertTrue(model.commandFixtureFrame(row.text, reset: true, timings: spans, capturedAt: now,
                    inputAudioTime: 1.2, liveDeadline: now + 3, nativeCustomGrouping: grouping, nativeSegments: !grouping))
                XCTAssertTrue(runs.isEmpty, "No trailing gap yet. \(label)")
                // Room noise: level 0.05 is above StandaloneWake's 0.02 quiet level on every frame.
                model.commandFixtureQuiet(seconds: 0.299, capturedAt: now, inputTime: 1.499, deadline: now + 3,
                    nativeCustomGrouping: grouping, level: 0.05)
                XCTAssertTrue(runs.isEmpty, "299 ms of progress is not the ending. \(label)")
                model.commandFixtureQuiet(seconds: 0.001, capturedAt: now, inputTime: 1.5, deadline: now + 3,
                    nativeCustomGrouping: grouping, level: 0.05)
                XCTAssertEqual(runs, running.hasDecodedSpeechProgress ? [row.action] : [],
                    "Decoded progress measures the speech gap through room noise; Apple still needs measured quiet. \(label)")
                model.commandFixtureQuiet(seconds: 0.3, capturedAt: now, inputTime: 1.8, deadline: now + 3,
                    nativeCustomGrouping: grouping)
                XCTAssertEqual(runs, [row.action], "Measured quiet closes it inside the original deadline, exactly once. \(label)")
                XCTAssertFalse(timingRuns(model).contains(where: \.skipped), label)
                XCTAssertEqual(model.commandFixtureListenerStarts, 0)
                XCTAssertEqual(effects.mediaPairs, 0)
                _ = await model.commandFixtureTeardown()
            }
        }
    }
    // The decoded-progress ending cannot outrun its own words: one frame that advances progress
    // past 300 ms also carries the following word (audio is applied before text, as in
    // SpeechListener), so the sentence continues. Synthetic shape. — Claude Opus 5.5
    func testSentenceTimingDecodedProgressStillSeesSameFrameFollowingWord() async throws {
        let effects = Effects(), model = try model(effects, timing: true)
        var runs: [String] = []
        XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
        _ = try XCTUnwrap(model.armCommandFixtureIsolation())
        model.soundEffects = false
        model.commandFixtureRunningModel(.nemotron560)
        let now = Diagnostics.now
        let spans: [SpeechOccurrenceTimings.Span] = [("pause",1,1.1),("music",1.1,1.2)]
        XCTAssertTrue(model.commandFixtureFrame("Pause music", reset: true, timings: spans, capturedAt: now,
            inputAudioTime: 1.2, liveDeadline: now + 3))
        model.commandFixtureQuiet(seconds: 0.2, capturedAt: now, inputTime: 1.4, deadline: now + 3, level: 0.05)
        XCTAssertTrue(runs.isEmpty)
        let continued = spans + [("ordinary", 1.3, 1.65)]
        XCTAssertTrue(model.commandFixtureFrame("Pause music ordinary", timings: continued, capturedAt: now,
            inputAudioTime: 1.65, liveDeadline: now + 3))
        XCTAssertTrue(runs.isEmpty, "A word decoded with that progress continues the sentence")
        model.commandFixtureQuiet(seconds: 0.4, capturedAt: now, inputTime: 2.05, deadline: now + 3, level: 0.05)
        XCTAssertTrue(runs.isEmpty, "Later progress cannot release a continued command")
        XCTAssertEqual(model.commandFixtureListenerStarts, 0)
        _ = await model.commandFixtureTeardown()
    }
    func testTrailingTimingAndPluralChannelOwnership() async throws {
        for (text, expected) in [("please switch audio computer", ["speakerOutput"]),
                                 ("unmutes", ["unsilenceSpeakers"]),
                                 ("unmutes chat", ["unmuteChatPhrase"]),
                                 ("unmutes mic", ["unmuteMicrophone"]),
                                 ("unmutes chat mute chat", ["unmuteChatPhrase", "muteChatPhrase"])] {
            let effects = Effects(), model = try model(effects, timing: true)
            var runs: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
            _ = try XCTUnwrap(model.armCommandFixtureIsolation())
            model.soundEffects = false
            model.commandFixtureRunningModel(.nemotron560)
            var settings = SpeakerOutputSettings()
            settings.destinations = [.init(names: "Computer", output: "Absent fixture output")]
            XCTAssertTrue(model.saveSpeakerOutputSettings(settings))
            let spans = PhraseMatcher.words(text).enumerated().map { index, word -> SpeechOccurrenceTimings.Span in
                let start = 1 + Double(index) * 0.14
                return (word, start, start + 0.11)
            }
            let now = Diagnostics.now
            XCTAssertTrue(model.commandFixtureFrame(text, reset: true, timings: spans, capturedAt: now,
                inputAudioTime: spans.last?.end, liveDeadline: now + 3))
            if expected.count == 2 { XCTAssertEqual(runs, expected, "Chained commands run immediately") }
            else { XCTAssertEqual(runs, [], text) }
            await model.commandFixtureEndingTask?.value
            XCTAssertEqual(runs, expected, text)
            _ = await model.commandFixtureTeardown()
        }
    }
    // A fixed sleep can finish before the main actor starts the 300 ms timer.
    // Wait on the timer itself and keep the same audio and admission deadlines.
    func testSpokenLightSourcesRespectTimingAndAvoidMediaCommands() async throws {
        let model = try model(Effects(), timing: true)
        var runs: [String] = []
        XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
        _ = try XCTUnwrap(model.armCommandFixtureIsolation())
        model.soundEffects = false
        model.commandFixtureRunningModel(.nemotron560)
        let bridge = LumaBeatBridge { _,_ in XCTFail("No live light operation"); throw LumaBeatBridge.Failure.unavailable }
        let before = model.commandInventory(settingsRevision: "fixture")
        XCTAssertFalse(before.rows.contains { $0.id == MicLightAction.key })
        model.fixtureLightSwitches(bridge)
        let after = model.commandInventory(settingsRevision: "fixture")
        let row = try XCTUnwrap(after.rows.first { $0.id == MicLightAction.key })
        XCTAssertEqual(row.phrases.map(\.text), MicLightAction.switches.map(\.words))
        let forms = Set(row.phrases.map { $0.text.lowercased() })
        XCTAssertEqual(forms.count, row.phrases.count, "No duplicate spoken owners")
        for name in ["lights action", "mic light", "light cue"] {
            for noun in ["mic", "microphone", "codex", "codex voice", "ai voice", "voice", "speaker", "music", "spotify"] {
                for verb in ["start", "stop", "mute", "turn on", "turn off"] {
                    XCTAssertTrue(forms.contains("\(verb) \(name) \(noun)"))
                }
                for state in ["on", "off"] {
                    for prefix in [name, "mod mic"] { XCTAssertTrue(forms.contains("\(prefix) \(noun) \(state)")) }
                }
            }
        }
        for alias in ["Start Codex light", "Stop Codex light", "Start Codex mic light", "Stop Codex mic light"] {
            XCTAssertEqual(row.phrases.filter { $0.text == alias }.count, 1)
        }
        XCTAssertEqual(row.sentenceTimingEnabled, true)
        let voice = try after.result(profile: .local, view: .voice, cursor: nil)
        let old = try before.result(profile: .local, view: .voice, cursor: nil)
        XCTAssertNotEqual(old["commandRevision"] as? String, voice["commandRevision"] as? String)
        var cursor: String?
        var lines = [String]()
        repeat {
            let page = try after.result(profile: .local, view: .voice, cursor: cursor)
            lines += try XCTUnwrap(page["text"] as? String).components(separatedBy: "\n")
            cursor = page["nextCursor"] as? String
        } while cursor != nil
        let spoken = try XCTUnwrap(lines.first { $0.contains("\"owner\":\"micLight\"") })
        for phrase in row.phrases { XCTAssertTrue(spoken.contains(phrase.text)) }
        for speech in MicLightAction.switches.map(\.words) + ["mod mic", "mic light", "mod mic spotify",
            "mic light speaker off later", "mic off", "spotify on", "mod mic voice record",
            "stop codex", "start codex mic", "stop codex light tomorrow", "codex light",
            "start mic light tomorrow", "stop mic light codex tomorrow",
            "start lights action ai", "stop lights action mic later", "start light cue ai voice tomorrow"] {
            runs.removeAll()
            let clock: [SpeechOccurrenceTimings.Span] = speech.lowercased().components(separatedBy: " ").enumerated().map { i, word in
                let start = 1 + Double(i) * 0.15
                return (word, start, start + 0.12)
            }
            let now = Diagnostics.now
            let end = try XCTUnwrap(clock.last).end + 0.35
            for reset in [true,false] {
                XCTAssertTrue(model.commandFixtureFrame(speech.lowercased(), reset: reset, timings: clock,
                    finalized: !reset, capturedAt: now, inputAudioTime: end, liveDeadline: now + 3,
                    nativeCustomGrouping: true, audioTime: end))
            }
            await model.commandFixtureEndingTask?.value
            XCTAssertEqual(runs, MicLightAction.switches.contains(where: { $0.words == speech }) ? [MicLightAction.key] : [], speech)
        }
        _ = await model.commandFixtureTeardown()
    }

    func testHueValueCommandsThroughSpeech() async throws {
        let model = try model(Effects(), timing: true)
        var runs: [String] = []
        XCTAssertTrue(model.recordCommandFixtureDispatch { action, target, _ in
            runs.append(action + "=" + target)
        })
        _ = try XCTUnwrap(model.armCommandFixtureIsolation())
        model.soundEffects = false
        model.commandFixtureRunningModel(.nemotron560)
        let brightness = PhraseSlot.lightBrightnessPhrase.rawValue
        let colour = PhraseSlot.lightColourPhrase.rawValue
        func check(_ speech: String, _ expected: [String]) async throws {
            runs.removeAll()
            let words: [SpeechOccurrenceTimings.Span] = PhraseMatcher.words(speech).enumerated().map { i, word in
                (word, 1 + Double(i) * 0.15, 1.12 + Double(i) * 0.15)
            }
            let now = Diagnostics.now
            // A timed command must survive every prefix without acting.
            // Literal mode accepts the first complete input immediately, so
            // submit the whole number as a single recognition in that case.
            let firstFrame = model.commandTimingEnabled ? 2 : words.count
            for i in firstFrame...words.count {
                let partial = Array(words.prefix(i)), last = try XCTUnwrap(partial.last).end
                XCTAssertTrue(model.commandFixtureFrame(partial.map(\.word).joined(separator: " "), reset: i == firstFrame,
                    timings: partial, capturedAt: now, inputAudioTime: last, liveDeadline: now + 3,
                    nativeCustomGrouping: true, audioTime: last))
                if model.commandTimingEnabled { XCTAssertTrue(runs.isEmpty, speech) }
            }
            let end = try XCTUnwrap(words.last).end + 0.4
            for _ in 0..<2 {
                XCTAssertTrue(model.commandFixtureFrame(speech, timings: words, finalized: true, capturedAt: now,
                    inputAudioTime: end, liveDeadline: now + 3, nativeCustomGrouping: true, audioTime: end))
                await model.commandFixtureEndingTask?.value
            }
            if expected.count > 1 {
                for _ in 0..<40 where runs.count < expected.count { try await Task.sleep(nanoseconds: 25_000_000) }
            }
            XCTAssertEqual(runs, expected, speech)
        }
        try await check("light brightness plus ten", [brightness + "=relative:10"])
        try await check("set light brightness minus fifteen", [brightness + "=relative:-15"])
        try await check("lights brightness down by five", [brightness + "=relative:-5"])
        try await check("set light brightness to forty percent", [brightness + "=40"])
        try await check("light colour blue", [colour + "=blue"])
        try await check("set the light color blue", [colour + "=blue"])
        try await check("set lights brightness plus five", [brightness + "=relative:5"])
        try await check("light brightness +10", [brightness + "=relative:10"])
        try await check("light brightness -5", [brightness + "=relative:-5"])
        try await check("set light color to warm white", [colour + "=warm white"])
        try await check("light colour minus ten", [colour + "=relative:-10"])
        try await check("light colour plus twenty", [colour + "=relative:20"])
        try await check("light brightness undo", [brightness + "=undo"])
        try await check("light colour redo", [colour + "=redo"])
        try await check("light brightness plus ten two times", [brightness + "=relative:10", brightness + "=relative:10"])
        try await check("set light colour green two times", [colour + "=green", colour + "=green"])
        for phrase in ["light brightness", "light brightness minus", "light brightness minus plus ten",
                       "light brightness one hundred and twenty", "screen brightness plus ten",
                       "light color tomorrow", "light colour warm", "light colour red carpet",
                       "light brightness ten minutes", "light colour twenty", "light brightness zero"] {
            try await check(phrase, [])
        }
        model.commandTimingEnabled = false
        try await check("light brightness one hundred and twenty", [])
        try await check("light brightness plus a hundred and five", [])
        try await check("light colour minus one hundred and one", [])
        try await check("light colour warm blue", [])
        try await check("light colour red carpet", [colour + "=red"])
        model.commandTimingEnabled = true
        model.similarPhrases = false
        try await check("set light color orange", [])
        try await check("set light colour orange", [colour + "=orange"])
        model.similarPhrases = true
        let builtIn = try XCTUnwrap(HomeIntegration.hue.section.builtIns.first { $0.id == brightness })
        model.setBuiltIn(builtIn, enabled: false)
        try await check("light brightness plus ten", [])
        model.setBuiltIn(builtIn, enabled: true)
        try await check("light brightness plus ten", [brightness + "=relative:10"])
    }

    func testHueChangesOnlyRecordVerifiedValues() async throws {
        let lamp = UUID()
        var level = 90.0
        var refused = false
        var writes = 0
        let lights = HueLights { request, permission in
            try permission?.claimDispatch()
            let before = HueLights.Sample(id: lamp, level: level, xy: nil, mirek: nil)
            if refused { return .init(status: "unknown", count: 0, before: nil, after: nil) }
            if let expected = request.expected, expected != [before] {
                return .init(status: "changed", count: 0, before: nil, after: nil)
            }
            level = request.target?.first?.level ?? min(100, level + Double(request.delta ?? 0))
            writes += 1
            return .init(status: "ok", count: 1, before: [before],
                         after: [.init(id: lamp, level: level, xy: nil, mirek: nil)])
        }
        func apply(_ change: HueChange, _ confirmed: Bool = true, slot: PhraseSlot = .lightBrightnessPhrase) async {
            let result = await lights.apply(change, slot: slot, expires: Date().timeIntervalSince1970 + 15)
            XCTAssertEqual(result.confirmed, confirmed)
        }
        let stale = SpokenDispatchPermission(expires: 1, clock: { 2 })
        let cancelled = await lights.apply(.level(.relative(20)), slot: .lightBrightnessPhrase,
                                           expires: Date().timeIntervalSince1970 + 8, permission: stale)
        XCTAssertFalse(cancelled.attempted)
        XCTAssertEqual(writes, 0)
        await apply(.level(.relative(20)))
        XCTAssertEqual(level,100)
        await apply(.level(.relative(-30)))
        await apply(.history(.undo), false, slot: .lightColourPhrase)
        await apply(.history(.undo))
        XCTAssertEqual(level,100)
        await apply(.history(.undo))
        XCTAssertEqual(level,90)
        refused = true
        await apply(.history(.redo), false)
        refused = false
        await apply(.history(.redo))
        XCTAssertEqual(level,100)
        await apply(.level(.relative(-20)))
        await apply(.history(.redo),false)
        level = 51
        await apply(.history(.undo),false)
        XCTAssertEqual(level,51)
        XCTAssertEqual(writes,6)
    }

    func testLightsActionMusicStockSpellingsRespectOwnerAndTiming() async throws {
        let model = try model(Effects(), timing: true)
        var runs: [String] = []
        var targets: [MicLightAction.Target] = []
        XCTAssertTrue(model.recordCommandFixtureDispatch { [weak model] action, _, _ in
            runs.append(action)
            targets += model?.fixtureLightTargets ?? []
        })
        _ = try XCTUnwrap(model.armCommandFixtureIsolation())
        model.soundEffects = false
        model.commandFixtureRunningModel(.nemotron560)
        model.fixtureLightSwitches(LumaBeatBridge { _, _ in
            XCTFail("No live light operation"); throw LumaBeatBridge.Failure.unavailable
        })
        let primary = "Start Lights Action music"
        let spellings = ["Start Light Action music", "Start Light Actions music", "Start Lights Actions music"]
        func effective() throws -> [String] {
            let inventory = model.commandInventory(settingsRevision: "fixture")
            let row = try XCTUnwrap(inventory.rows.first { $0.id == MicLightAction.key })
            let phrase = try XCTUnwrap(row.phrases.first { $0.text == primary })
            XCTAssertEqual(phrase.configuredSpellings, spellings)
            return phrase.effectiveSpellings
        }
        func check(_ speech: String, matches: Bool) async throws {
            runs.removeAll()
            targets.removeAll()
            let clock: [SpeechOccurrenceTimings.Span] = PhraseMatcher.words(speech).enumerated().map { i, word in
                (word, 1 + Double(i) * 0.15, 1.12 + Double(i) * 0.15)
            }
            let now = Diagnostics.now
            for count in 2...clock.count {
                let partial = Array(clock.prefix(count))
                let last = try XCTUnwrap(partial.last).end
                let text = partial.map(\.word).joined(separator: " ")
                XCTAssertTrue(model.commandFixtureFrame(text, reset: count == 2, timings: partial,
                    capturedAt: now, inputAudioTime: last, liveDeadline: now + 3, nativeCustomGrouping: true, audioTime: last))
                if count < clock.count { XCTAssertTrue(runs.isEmpty, "Early dispatch for " + text) }
            }
            let end = try XCTUnwrap(clock.last).end + 0.4
            XCTAssertTrue(model.commandFixtureFrame(speech, timings: clock, finalized: true,
                capturedAt: now, inputAudioTime: end, liveDeadline: now + 3, nativeCustomGrouping: true, audioTime: end))
            await model.commandFixtureEndingTask?.value
            XCTAssertEqual(runs, matches ? [MicLightAction.key] : [], speech)
            XCTAssertEqual(targets, matches ? [.source(.music, true)] : [], speech)
        }
        XCTAssertEqual(try effective(), spellings)
        for phrase in [primary] + spellings { try await check(phrase.lowercased(), matches: true) }
        for phrase in ["light action music", "start light actions", "start light action movie",
                       "start light action music lessons", "start action music"] {
            try await check(phrase, matches: false)
        }
        model.similarPhrases = false
        XCTAssertEqual(try effective(), [])
        try await check(spellings[0], matches: false)
        try await check(primary, matches: true)
        model.similarPhrases = true
        let music = try XCTUnwrap(CommandSection.lighting.builtIns.first { $0.id == "micLight.music.on" })
        model.setBuiltIn(music, enabled: false)
        try await check(spellings[2], matches: false)
        model.setBuiltIn(music, enabled: true)
        XCTAssertEqual(try effective(), spellings)
        let saved = model.phraseDictionaries
        model.phraseDictionaries[PhraseSlot.zoomInPhrase.rawValue] = [spellings[1]]
        XCTAssertEqual(try effective(), [spellings[0], spellings[2]])
        model.phraseDictionaries = saved
        let command = CustomScriptPhrases.Command(name: "Fixture", phrases: [spellings[0]],
            executable: "/fixture/never-run", arguments: [], workingDirectory: nil)
        try FileManager.default.createDirectory(at: CustomScriptPhrases.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode([command]).write(to: CustomScriptPhrases.file)
        defer { try? FileManager.default.removeItem(at: CustomScriptPhrases.file) }
        model.loadCustomScriptPhrases()
        XCTAssertEqual(try effective(), Array(spellings.dropFirst()))
        _ = await model.commandFixtureTeardown()
    }

    func testLightSwitchSentenceBoundaryAndPartialTurnOff() async throws {
        // The same transcript can contain a distinct command or continued speech.
        for (phrase, gap, playing, wanted) in [
            ("um sorry set lights action microphone on okay okay", 0.03, false, nil as MicLightAction.Target?),
            ("um sorry set lights action microphone on okay okay", 0.35, false, .source(.mic, true)),
            ("turn off lights action music", 0.03, true, .source(.music, false)),
            ("turn off lights action ai voice", 0.03, false, .source(.replies, false))
        ] {
            let effects = Effects(), model = try model(effects, timing: true)
            var runs: [String] = [], targets = [MicLightAction.Target]()
            XCTAssertTrue(model.recordCommandFixtureDispatch { [weak model] action, _, _ in
                runs.append(action)
                targets += model?.fixtureLightTargets ?? []
            })
            _ = try XCTUnwrap(model.armCommandFixtureIsolation())
            model.soundEffects = false
            model.commandFixtureRunningModel(.nemotron560)
            let bridge = LumaBeatBridge { _,_ in
                try JSONSerialization.data(withJSONObject: ["ok":true, "version":1, "room":"all",
                    "status":"Active", "mic":true, "music":true, "replies":true, "active":true,
                    "callActive":false, "musicActive":false, "source":"mic", "speaking":false,
                    "leadMs":-80, "available":true])
            }
            model.fixtureLightSwitches(bridge)
            await bridge.send("status")
            XCTAssertTrue(model.micLight.enabled, "Bare Turn off must also be available")
            let spans: [SpeechOccurrenceTimings.Span] = phrase.split(separator: " ").enumerated().map { i, w in
                let start = 1 + Double(i)*0.15 + (i >= 7 ? gap - 0.03 : 0.0)
                return (String(w), start, start+0.12)
            }
            let now = Diagnostics.now
            for (i, count) in [4, spans.count, spans.count].enumerated() {
                let frame = Array(spans.prefix(count)), text = frame.map(\.word).joined(separator: " ")
                let end = try XCTUnwrap(frame.last).end + (i == 2 ? 0.35 : 0)
                XCTAssertTrue(model.commandFixtureFrame(text, reset: i == 0, timings: frame,
                    finalized: i == 2, capturedAt: now, inputAudioTime: end, liveDeadline: now + 3,
                    nativeCustomGrouping: true, audioTime: end))
                if i == 0 {
                    XCTAssertTrue(runs.isEmpty, text)
                    if !effects.playback.reads.isEmpty { effects.playback.reply(playing) }
                }
            }
            await model.commandFixtureEndingTask?.value
            XCTAssertEqual(runs, wanted == nil ? [] : [MicLightAction.key], "\(phrase) gap \(gap)")
            XCTAssertEqual(targets, wanted.map { [$0] } ?? [], "\(phrase) gap \(gap)")
            _ = await model.commandFixtureTeardown()
        }
    }

    func testLightChainNeverTurnsIntoAPlaybackCommandOrWholeAppPause() async throws {
        let model = try model(Effects(), timing: true)
        var runs: [String] = []
        var targets: [MicLightAction.Target] = []
        XCTAssertTrue(model.recordCommandFixtureDispatch { [weak model] action, _, _ in
            runs.append(action)
            if action == MicLightAction.key, targets.isEmpty { targets = model?.fixtureLightTargets ?? [] }
        })
        _ = try XCTUnwrap(model.armCommandFixtureIsolation())
        model.soundEffects = false
        model.commandFixtureRunningModel(.nemotron560)
        model.fixtureLightSwitches(LumaBeatBridge { _,_ in
            XCTFail("No live light operation"); throw LumaBeatBridge.Failure.unavailable
        })
        let speech = "stop lights action music start lights action microphone"
        let spans: [SpeechOccurrenceTimings.Span] = speech.split(separator: " ").enumerated().map { i, w in
            (String(w), 1 + Double(i) * 0.15, 1.12 + Double(i) * 0.15)
        }
        let end = try XCTUnwrap(spans.last).end + 0.36
        let now = Diagnostics.now
        for first in [true,false] {
            XCTAssertTrue(model.commandFixtureFrame(speech, reset: first, timings: spans, finalized: !first,
                capturedAt: now, inputAudioTime: end, liveDeadline: now + 3, nativeCustomGrouping: true, audioTime: end))
        }
        await model.commandFixtureEndingTask?.value
        XCTAssertEqual(runs, [MicLightAction.key, MicLightAction.key])
        XCTAssertEqual(targets, [.source(.music,false),.source(.mic,true)])
        _ = await model.commandFixtureTeardown()
    }

    func testSpokenLightSpecificSourceWaitsForItsLastWord() async throws {
        for timing in [true, false] {
            let model = try model(Effects(), timing: timing)
            var runs: [String] = []
            var selections = [MicLightAction.Target]()
            XCTAssertTrue(model.recordCommandFixtureDispatch { [weak model] action, _, _ in
                runs.append(action)
                selections += model?.fixtureLightTargets ?? []
            })
            _ = try XCTUnwrap(model.armCommandFixtureIsolation())
            model.soundEffects = false
            model.commandFixtureRunningModel(.nemotron560)
            let bridge = LumaBeatBridge { _,_ in XCTFail("No live light operation"); throw LumaBeatBridge.Failure.unavailable }
            model.fixtureLightSwitches(bridge)
            if timing {
                // A bare request also works when the decoder sends no more words.
                for action in MicLightAction.session {
                    let speech = action.words.lowercased()
                    let spans: [SpeechOccurrenceTimings.Span] = speech.split(separator: " ").enumerated().map { i, w in
                        (String(w), 1 + Double(i) * 0.15, 1.12 + Double(i) * 0.15)
                    }
                    let now = Diagnostics.now
                    runs.removeAll()
                    XCTAssertTrue(model.commandFixtureFrame(speech, reset: true, timings: spans, capturedAt: now,
                        inputAudioTime: 1.42, liveDeadline: now + 3, nativeCustomGrouping: true, audioTime: 1.42))
                    XCTAssertTrue(runs.isEmpty)
                    await model.commandFixtureEndingTask?.value
                    XCTAssertEqual(runs, [MicLightAction.key], speech)
                }
            }
            let alternateTranscriptions: [MicLightAction] = [
                .init(words: "set lights action microphone on", target: .source(.mic, true)),
                .init(words: "set lights action microphone off", target: .source(.mic, false)),
                .init(words: "set lights action ai voice on", target: .source(.replies, true)),
                .init(words: "set lights action music off", target: .source(.music, false)),
                .init(words: "Start Lights, Action mic", target: .source(.mic, true)),
                .init(words: "Stop Lights Action A I voice", target: .source(.replies, false)),
                .init(words: "Start Lights Action CodeX Voice", target: .source(.replies, true))
            ]
            for action in MicLightAction.namedSources + alternateTranscriptions {
                runs.removeAll()
                selections.removeAll()
                let speech = action.words
                let clock: [SpeechOccurrenceTimings.Span] = PhraseMatcher.words(speech).enumerated().map { i, word in
                    let start = 1 + Double(i) * 0.15
                    return (word, start, start + 0.12)
                }
                let now = Diagnostics.now
                for count in 2...clock.count {
                    let partial = Array(clock.prefix(count))
                    let last = try XCTUnwrap(partial.last).end
                    let text = partial.map(\.word).joined(separator: " ")
                    XCTAssertTrue(model.commandFixtureFrame(text, reset: count == 2, timings: partial,
                        capturedAt: now, inputAudioTime: last, liveDeadline: now + 3, nativeCustomGrouping: true, audioTime: last))
                    if count < clock.count { XCTAssertTrue(runs.isEmpty, "Early dispatch for " + text + " in " + speech) }
                }
                let end = try XCTUnwrap(clock.last).end + 0.4
                XCTAssertTrue(model.commandFixtureFrame(speech, timings: clock, finalized: true,
                    capturedAt: now, inputAudioTime: end, liveDeadline: now + 3, nativeCustomGrouping: true, audioTime: end))
                await model.commandFixtureEndingTask?.value
                XCTAssertEqual(runs, [MicLightAction.key], speech)
                XCTAssertEqual(selections, [action.target], speech)
            }
            _ = await model.commandFixtureTeardown()
        }
    }

    func testMicLightUsesHomeRoomsTimingAndOccurrenceClaims() async throws {
        let model = try model(Effects(), timing: true)
        var runs: [String] = []
        var pulses = 0
        let subscription = model.artwork.flashes.sink { _ in pulses += 1 }
        defer { subscription.cancel() }
        XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
        _ = try XCTUnwrap(model.armCommandFixtureIsolation())
        model.soundEffects = false
        model.commandFixtureRunningModel(.nemotron560)
        model.fixtureMicLight(["Bathroom", "Living room"].map {
            .init(id: UUID(), name: $0, protected: false, available: true)
        })
        let inventory = model.commandInventory(settingsRevision: "fixture")
        let privateRow = try XCTUnwrap(inventory.rows.first { $0.id == MicLightAction.key })
        XCTAssertTrue(privateRow.phrases.contains { $0.text == "Set mic light Living room" })
        XCTAssertFalse(privateRow.phrases.contains { $0.text == "Mod Mic Spotify on" })
        var cursor: String?
        repeat {
            let page = try inventory.result(profile: .shareable, view: .json, cursor: cursor)
            XCTAssertFalse(String(decoding: try JSONSerialization.data(withJSONObject: page), as: UTF8.self).contains("Living room"))
            cursor = page["nextCursor"] as? String
        } while cursor != nil
        for (speech, expected) in [("set mic light bathroom", 1), ("set mic light living room", 1),
            ("set mic light all rooms", 1), ("stop mic light", 1), ("set mic light", 0),
            ("set mic light unknown", 0), ("set mic light bathroom please", 0)] {
            runs.removeAll()
            pulses = 0
            let clock: [SpeechOccurrenceTimings.Span] = speech.components(separatedBy: " ").enumerated().map { i, word in
                let start = 1 + Double(i) * 0.15
                return (word, start, start + 0.12)
            }
            let now = Diagnostics.now
            let end = try XCTUnwrap(clock.last).end + 0.35
            for reset in [true,false] {
                XCTAssertTrue(model.commandFixtureFrame(speech, reset: reset, timings: clock,
                    capturedAt: now, inputAudioTime: end, liveDeadline: now + 3, nativeCustomGrouping: true, audioTime: end))
            }
            await model.commandFixtureEndingTask?.value
            XCTAssertEqual(runs, Array(repeating: MicLightAction.key, count: expected), speech)
            // Wait for the UI event linked to each actual start, never a fixed sleep.
            await model.lastArtworkTask?.value
            XCTAssertEqual(pulses, expected, speech)
            XCTAssertNil(model.meter.micLightLevel)
        }
        _ = await model.commandFixtureTeardown()
    }

    // A live "Unmute Chat" was refused after the shorter speaker command had
    // already sent a shortcut. Model progress can lead an editable partial.
    // Deliberately simulated spans, not timestamps inferred from the archive.
    func testLaggingChannelSuffixStillBelongsToTheFullCommand() async throws {
        let effects = Effects(), model = try model(effects, timing: true)
        var runs: [String] = []
        XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
        _ = try XCTUnwrap(model.armCommandFixtureIsolation())
        model.soundEffects = false
        model.commandFixtureRunningModel(.nemotron560)
        for (first, second, action) in [("unmute", "chat", "unmuteChatPhrase"),
                                        ("unmutes", "chat", "unmuteChatPhrase"),
                                        ("unmute", "mic", "unmuteMicrophone"),
                                        ("mute", "chat", "muteChatPhrase"),
                                        ("mute", "mic", "muteMicrophone"),
                                        ("unmute", "voice", "unmuteMicrophone"),
                                        ("mute", "voice", "muteMicrophone"),
                                        ("unmute", "speaker", "unsilenceSpeakers"),
                                        ("mute", "speaker", "silenceSpeakers")] {
            runs.removeAll()
            let start: [SpeechOccurrenceTimings.Span] = [(first, 1, 1.12)]
            let now = Diagnostics.now
            XCTAssertTrue(model.commandFixtureFrame(first, reset: true, timings: start, capturedAt: now,
                inputAudioTime: 1.52, liveDeadline: now + 3, nativeCustomGrouping: true, audioTime: 1.52))
            model.commandFixtureQuiet(seconds: 0.02, capturedAt: now, inputTime: 1.54, deadline: now + 3, level: 0.05)
            XCTAssertTrue(runs.isEmpty, "A late first partial cannot spend the prefix: \(first)")
            let full = start + [(second, 1.15, 1.39)]
            for _ in 0..<2 {
                XCTAssertTrue(model.commandFixtureFrame(first + " " + second, timings: full,
                    capturedAt: now, inputAudioTime: 1.74, liveDeadline: now + 3, nativeCustomGrouping: true, audioTime: 1.74))
            }
            await model.commandFixtureEndingTask?.value
            XCTAssertEqual(runs, [action], "The longer command owns both words exactly once")
        }
        runs.removeAll()
        let now = Diagnostics.now
        XCTAssertTrue(model.commandFixtureFrame("unmute", reset: true, timings: [("unmute", 1, 1.12)],
            capturedAt: now, inputAudioTime: 1.63, liveDeadline: now + 3, nativeCustomGrouping: true, audioTime: 1.63))
        XCTAssertTrue(runs.isEmpty)
        await model.commandFixtureEndingTask?.value
        XCTAssertEqual(runs, ["unsilenceSpeakers"], "A genuine standalone restore needs no further text")
        _ = await model.commandFixtureTeardown()
    }

    func testShortPluralCannotStealAnExtendedChannelRequest() async throws {
        let effects = Effects(), model = try model(effects, timing: true)
        var runs: [String] = []
        XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
        _ = try XCTUnwrap(model.armCommandFixtureIsolation())
        model.soundEffects = false
        model.commandFixtureRunningModel(.nemotron560)
        let now = Diagnostics.now
        let start: [SpeechOccurrenceTimings.Span] = [("unmutes",1,1.12)]
        XCTAssertTrue(model.commandFixtureFrame("unmutes", reset: true, timings: start, capturedAt: now,
            inputAudioTime: 1.12, liveDeadline: now + 3))
        XCTAssertTrue(runs.isEmpty)
        XCTAssertTrue(model.commandFixtureFrame("unmutes chat", timings: start + [("chat",1.14,1.28)],
            capturedAt: now, inputAudioTime: 1.28, liveDeadline: now + 3))
        await model.commandFixtureEndingTask?.value
        XCTAssertEqual(runs, ["unmuteChatPhrase"])
        _ = await model.commandFixtureTeardown()
    }
    func testSentenceTimingAfterOnlyWithNoFurtherFrame() async throws {
        let effects = Effects(), model = try model(effects, timing: true)
        var runs: [String] = []
        XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
        _ = try XCTUnwrap(model.armCommandFixtureIsolation())
        model.soundEffects = false
        model.commandFixtureRunningModel(.nemotron560)
        let spans: [SpeechOccurrenceTimings.Span] = [("ordinary",1,1.1),("play",1.1,1.2),("music",1.2,1.3)]
        for mode in ["continued", "expired", "revised", "settings", "no-more-events"] {
            let now = Diagnostics.now
            XCTAssertTrue(model.commandFixtureFrame("ordinary play music", reset: true, timings: spans, capturedAt: now,
                inputAudioTime: 1.3, liveDeadline: now + (mode == "expired" ? 0.15 : 3)))
            XCTAssertTrue(runs.isEmpty)
            // An already-expired frame can be refused before the timer is created.
            let original = model.commandFixtureEndingTask
            if mode != "expired" || Diagnostics.now < now + 0.15 { XCTAssertNotNil(original, mode) }
            if mode == "continued" {
                XCTAssertTrue(model.commandFixtureFrame("ordinary play music later", timings: spans + [("later",1.4,1.5)],
                    capturedAt: now, inputAudioTime: 1.5, liveDeadline: now + 3))
            } else if mode == "revised" {
                XCTAssertTrue(model.commandFixtureFrame("ordinary music", timings: [spans[0],spans[2]],
                    capturedAt: now, inputAudioTime: 1.3, liveDeadline: now + 3))
            } else if mode == "settings" {
                model.commandPluralsEnabled.toggle()
                model.commandPluralsEnabled.toggle()
            }
            await original?.value
            await model.commandFixtureEndingTask?.value
            XCTAssertEqual(runs, mode == "no-more-events" ? ["playMusicPhrase"] : [], mode)
        }
        model.commandFixtureQuiet(seconds: 0.5, capturedAt: Diagnostics.now, inputTime: 1.8, deadline: Diagnostics.now + 3)
        XCTAssertEqual(runs, ["playMusicPhrase"], "A real quiet frame cannot replay an elapsed command")
        XCTAssertEqual(model.commandFixtureListenerStarts, 0)
        _ = await model.commandFixtureTeardown()
    }
    // A complete unique saved phrase uses the same decoder-measured ending as built-ins;
    // a genuine later final cannot replay it or grant old partial words final-only credit.
    // All script effects stay behind the armed fixture sink. — GPT-6.1 Sol
    func testSentenceTimingStandaloneCustomClosesWithoutRecognizerFinal() async throws {
        let savedFlash = UserDefaults.standard.object(forKey: "commandLightPulse")
        defer { UserDefaults.standard.set(savedFlash, forKey: "commandLightPulse") }
        struct Row {
            let text: String
            let runs: Int
            var longer = false
            var lag = 0.0
        }
        let rows: [Row] = [
            .init(text: "Fixture width standard", runs: 1),
            .init(text: "ordinary Fixture width standard", runs: 1),
            .init(text: "Fixture width standard ordinary", runs: 0),
            .init(text: "Fixture width standard", runs: 0, longer: true),
            .init(text: "Fixture width standard", runs: 0, lag: 3)
        ]
        let file = CustomScriptPhrases.file, saved = try? Data(contentsOf: file)
        defer {
            if let saved { try? saved.write(to: file) }
            else { try? FileManager.default.removeItem(at: file) }
        }
        let command = CustomScriptPhrases.Command(name: "Fixture standard", phrases: ["Fixture width standard"],
            executable: "/fixture/never-run", arguments: [], workingDirectory: nil)
        let longer = CustomScriptPhrases.Command(name: "Fixture longer", phrases: ["Fixture width standard extra"],
            executable: "/fixture/never-run", arguments: [], workingDirectory: nil)
        for row in rows {
            let effects = Effects(), model = try model(effects, timing: true)
            var runs: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
            let boundary = try XCTUnwrap(model.armCommandFixtureIsolation())
            var packets = 0
            let client = await recordingLights(model) { _ in packets += 1 }
            model.commandFixtureRunningModel(.nemotron560)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(row.longer ? [command, longer] : [command]).write(to: file)
            model.loadCustomScriptPhrases()
            let spans = PhraseMatcher.words(row.text).enumerated().map {
                (word: $0.element, start: 1 + Double($0.offset)*0.1, end: 1.1 + Double($0.offset)*0.1)
            }
            let end = try XCTUnwrap(spans.last).end, now = Diagnostics.now
            XCTAssertTrue(model.commandFixtureFrame(row.text, reset: true, timings: spans, capturedAt: now,
                inputAudioTime: end + row.lag, liveDeadline: now + 2.05, nativeCustomGrouping: true))
            XCTAssertTrue(runs.isEmpty, "No ending yet, or stale words. \(row.text)")
            model.commandFixtureQuiet(seconds: 0.299, capturedAt: now, inputTime: end + row.lag + 0.299,
                deadline: now + 2.05, nativeCustomGrouping: true, level: 0.05, audioTime: end + 0.299)
            XCTAssertTrue(runs.isEmpty, "A custom also needs the complete 300ms ending. \(row.text)")
            model.commandFixtureQuiet(seconds: 0.001, capturedAt: now, inputTime: end + row.lag + 0.3,
                deadline: now + 2.05, nativeCustomGrouping: true, level: 0.05, audioTime: end + 0.3)
            XCTAssertEqual(runs, Array(repeating: "customScript", count: row.runs),
                "A complete standalone custom uses the real ending without a model final. \(row.text)")
            if row.runs == 1 {
                XCTAssertTrue(model.commandFixtureFrame(row.text, timings: spans, finalized: true, capturedAt: now,
                    inputAudioTime: end + 0.4, liveDeadline: now + 2.05,
                    completedCustom: [.init(row.text, wordRange: 0..<spans.count)],
                    nativeCustomGrouping: true, genuineFinalCount: 1))
                XCTAssertEqual(runs, ["customScript"], "A later real final cannot replay the early occurrence")
            }
            if row.lag > 0 {
                XCTAssertTrue(boundary.expiredAdmissions.contains(where: { $0.action == "customScript" }),
                    "An early custom cannot borrow model-final freshness credit")
            }
            // The sink completes before the detached colour lookup.
            await model.lastArtworkTask?.value
            await client.lastPulse?.value
            XCTAssertEqual(packets, row.runs, row.text)
            XCTAssertEqual(model.commandFixtureListenerStarts, 0)
            XCTAssertEqual(effects.mediaPairs, 0)
            _ = await model.commandFixtureTeardown()
        }
    }
    private func timingRuns(_ model: GateModel) -> [PhraseHighlights.Run] {
        PhraseHighlights.runs(in: model.transcript, phrase: "", similar: true, patterns: model.phrasePatterns,
            accepted: model.customTranscriptHighlights + model.commandOutcomeHighlights,
            commandPrefix: model.transcriptCommandPrefix)
    }
    func testSentenceTimingRejectsOnlyContinuingSpeechAfterTheCommand() async throws {
        for text in ["ordinary Pause music", "Pause music ordinary"] {
            let effects = Effects(), model = try model(effects, timing: true), now = Diagnostics.now
            let spans = PhraseMatcher.words(text).enumerated().map { (word: $0.element, start: 1 + Double($0.offset)*0.1, end: 1.1 + Double($0.offset)*0.1) }
            XCTAssertTrue(model.commandFixtureFrame(text, reset: true, timings: spans, capturedAt: now, inputAudioTime: 1.3, liveDeadline: now + 3))
            effects.playback.reply(false)
            XCTAssertFalse(timingRuns(model).contains(where: \.skipped), "A partial can still change")
            XCTAssertTrue(model.commandFixtureFrame(text, timings: spans, finalized: true, capturedAt: now,
                inputAudioTime: 1.3, liveDeadline: now + 3))
            model.commandFixtureQuiet(seconds: 0.5, capturedAt: now, inputTime: 1.8, deadline: now + 3)
            let continued = text.hasSuffix("ordinary")
            XCTAssertEqual(effects.mediaPairs, continued ? 0 : 1, text)
            XCTAssertEqual(timingRuns(model).filter(\.skipped).map(\.text).joined(), continued ? "Pause music" : "", text)
            XCTAssertEqual(effects.cues.count, continued ? 0 : 1, "Only the admitted command gets a cue")
            await model.notificationReplies.shutdown()
        }
    }
    // A delayed video reply used to turn "maybe go back to the nineteen nineties"
    // from a timing rejection into a navigation. These ports only record attempted effects.
    func testVideoCannotPromoteEmbeddedBackToNavigation() async throws {
        for text in ["maybe go back to the nineteen nineties", "go back to the beginning", "go back twice to the beginning"] {
            let effects = Effects(), model = try model(effects, timing: true), now = Diagnostics.now
            let spans: [SpeechOccurrenceTimings.Span] = PhraseMatcher.words(text).enumerated().map { i, word in
                let start = 1 + Double(i) * 0.12
                return (word, start, start + 0.10)
            }
            let audio = try XCTUnwrap(spans.last?.end)
            XCTAssertTrue(model.commandFixtureFrame(text, reset: true, timings: spans, capturedAt: now,
                inputAudioTime: audio, liveDeadline: now + 3))
            XCTAssertTrue(effects.buttons.isEmpty)
            effects.playback.reply(true)
            XCTAssertTrue(model.commandFixtureFrame(text, timings: spans, capturedAt: now,
                inputAudioTime: audio, liveDeadline: now + 3))
            XCTAssertTrue(model.commandFixtureFrame(text, timings: spans, finalized: true, capturedAt: now,
                inputAudioTime: audio, liveDeadline: now + 3))
            model.commandFixtureQuiet(seconds: 0.8, capturedAt: now, inputTime: audio + 0.8, deadline: now + 3)
            XCTAssertEqual(effects.buttons, [], text)
            XCTAssertEqual(effects.cues, [], text)
            XCTAssertTrue(timingRuns(model).contains(where: \.skipped), text)
            XCTAssertEqual(effects.playback.reads.count, 1)
            _ = await model.commandFixtureTeardown()
        }
    }
    // A decoder can rotate between an unfinished sentence and a new command.
    // Use the real listener callbacks and a dispatch sink, never the desktop. Found and fixed by GPT-6.3 Astra. — GPT-6.3 Astra
    func testSensitiveStartAfterContinuousRollover() async throws {
        let effects = Effects(), model = try model(effects, timing: true)
        model.commandFixtureRunningModel(.nemotron560)
        var runs: [(String, String)] = []
        XCTAssertTrue(model.recordCommandFixtureDispatch { key, target, _ in runs.append((key, target)) })
        var env = DesktopCommands.Environment()
        env.session = { .interactive }
        env.running = { [AppCandidate(id: "fixture.player", names: ["Player"], pid: 51)] }
        env.installed = { [] }
        env.open = { _ in XCTFail("No launch"); return false }
        env.activate = { _ in XCTFail("No activation"); return false }
        model.desktopCommands = DesktopCommands(environment: env)

        func check(_ text: String, _ action: String?, offset: Double = 11, playing: Bool = false,
                   continuous: Bool = true, settled: Bool = false, reprime: Bool = false) {
            runs.removeAll()
            let now = Diagnostics.now
            let first = now - offset - 0.5
            let reads = effects.playback.reads.count
            let boundary = first - (reprime ? 2.5 : 0)
            let last = settled ? 119.2 : 120.0
            XCTAssertTrue(model.commandFixtureFrame("discussion", reset: true, timings: [("discussion", last - 0.1, last)],
                capturedAt: boundary, inputAudioTime: 120, liveDeadline: now + 4, audioTime: 120))
            XCTAssertTrue(model.commandFixtureBoundary(pause: settled ? 0.8 : (continuous ? nil : 0), capturedAt: boundary,
                inputAudioTime: 120, continuousRollover: continuous))
            if reprime {
                model.commandFixtureQuiet(seconds: 2.5, capturedAt: first, inputTime: 2.5, deadline: now + 4)
                XCTAssertTrue(model.commandFixtureBoundary(pause: 2, capturedAt: first, inputAudioTime: 2.5))
            }
            let spans: [SpeechOccurrenceTimings.Span] = PhraseMatcher.words(text).enumerated().map { i, word in
                let start = offset + Double(i) * 0.1
                return (word, start, start + 0.1)
            }
            let end = spans.last!.end
            for count in [1, spans.count, spans.count] {
                let partial = Array(spans.prefix(count))
                let time = partial.last!.end
                XCTAssertTrue(model.commandFixtureFrame(partial.map(\.word).joined(separator: " "),
                    timings: partial, capturedAt: first + time, inputAudioTime: time,
                    liveDeadline: now + 4, nativeCustomGrouping: true, audioTime: time))
                if effects.playback.reads.count > reads { effects.playback.reply(playing) }
                XCTAssertTrue(runs.isEmpty, "Must still wait after \(text)")
            }
            for extra in [0.8, 1.3] {
                model.commandFixtureQuiet(seconds: 0.5, capturedAt: first + end + extra, inputTime: end + extra,
                                          deadline: now + 4)
            }
            XCTAssertEqual(runs.map(\.0), action.map { [$0] } ?? [], "\(text), offset=\(offset), video=\(playing)")
            if action == "app" { XCTAssertEqual(runs.first?.1, "player") }
        }
        for playing in [false, true] {
            check("Open Player", "app", playing: playing)
            check("Player window right", "rightHalfPhrase", playing: playing)
            check("Speak", "unsilenceSpeakers", playing: playing)
            check("Open Player", nil, offset: 0.299, playing: playing)
            check("Open Player", "app", offset: 0.300, playing: playing)
            check("we open player", nil, playing: playing)
            check("Open Player", nil, playing: playing, continuous: false)
            check("Open Player", "app", playing: playing, settled: true)
            check("Open Player", "app", offset: 0.05, playing: playing, settled: true, reprime: true)
            check("we open player", nil, offset: 0.05, playing: playing, settled: true, reprime: true)
        }
        _ = await model.commandFixtureTeardown()
    }

    // Real timing, app and Voice owners. Nothing here opens or moves a window,
    // touches playback or sends a shortcut to a call.
    func testNamedSnapsAndSensitiveCommandsOnRealFrames() async throws {
        let effects = Effects(), model = try model(effects, timing: true)
        var runs: [(String, String)] = []
        XCTAssertTrue(model.recordCommandFixtureDispatch { key, target, _ in runs.append((key, target)) })
        var env = DesktopCommands.Environment()
        env.session = { .interactive }
        env.running = { [
            AppCandidate(id: "fixture.other", names: ["Other"], pid: 49),
            AppCandidate(id: "com.google.Chrome", names: ["Google Chrome", "Chrome"], pid: 52),
            AppCandidate(id: "com.openai.codex", names: ["Codex"], pid: 50),
            AppCandidate(id: "com.microsoft.VSCode", names: ["Visual Studio Code", "Code"], pid: 51)
        ] }
        env.installed = { [] }
        env.open = { _ in XCTFail("No launch"); return false }
        env.activate = { _ in XCTFail("No activation"); return false }
        model.desktopCommands = DesktopCommands(environment: env)
        func check(_ text: String, _ action: String?, gap: Double = 0, playing: Bool = true,
                   app: String = "com.openai.codex") {
            runs.removeAll()
            let now = Diagnostics.now, initialReads = effects.playback.reads.count
            let spans: [SpeechOccurrenceTimings.Span] = PhraseMatcher.words(text).enumerated().map { i, word in
                let start = 1 + Double(i) * 0.1 + (i >= 2 ? gap : 0)
                return (word, start, start + 0.1)
            }
            let end = spans.last!.end
            for pass in 0...1 {
                XCTAssertTrue(model.commandFixtureFrame(text, reset: pass == 0, timings: spans, finalized: pass == 1,
                    capturedAt: now, inputAudioTime: end, liveDeadline: now + 4))
                if effects.playback.reads.count > initialReads { effects.playback.reply(playing) }
            }
            model.commandFixtureQuiet(seconds: 0.8, capturedAt: now, inputTime: end + 0.8, deadline: now + 4)
            model.commandFixtureQuiet(seconds: 0.5, capturedAt: now, inputTime: end + 1.3, deadline: now + 4)
            XCTAssertEqual(runs.map(\.0), action.map { [$0] } ?? [], "\(text), gap \(gap), video \(playing)")
            if let action, PhraseSlot(rawValue: action)?.isWindowSize == true {
                XCTAssertEqual(runs.first?.1, app, text)
            }
        }
        for (phrase, key) in [("Open Code", "app"), ("Speak", "unsilenceSpeakers"),
                              ("Codex right half", "rightHalfPhrase"), ("Codex window right", "rightHalfPhrase"),
                              ("Codex window left", "leftHalfPhrase"), ("Codex window top", "topHalfPhrase"),
                              ("Codex window bottom", "bottomHalfPhrase")] {
            for playing in [true, false] {
                check("now we " + phrase, nil, gap: 0.299, playing: playing)
                check("now we " + phrase, key, gap: 0.300, playing: playing)
                check(phrase, key, playing: playing)
            }
        }
        let inventory = model.commandInventory(settingsRevision: "fixture")
        let restore = try XCTUnwrap(inventory.rows.first { $0.id == "unsilencePhrase" })
        XCTAssertEqual(restore.sentenceTimingEffective, "timed")
        XCTAssertTrue(restore.beforeAndAfterPhrases?.contains("Speak") == true)
        let voice = try inventory.result(profile: .local, view: .voice, cursor: nil)
        XCTAssertTrue((voice["text"] as? String)?.contains("beforeAndAfterPhrases") == true)
        XCTAssertEqual(Set(inventory.rows.filter { $0.operationRefs.contains("desktop.snap") }.map(\.id)),
                       ["leftHalfPhrase", "rightHalfPhrase", "topHalfPhrase", "bottomHalfPhrase", "fullWindowPhrase"])
        for row in inventory.rows where row.operationRefs.contains("desktop.snap") || row.id == "openAppPhrase" {
            XCTAssertTrue(row.active)
            XCTAssertEqual(row.sentenceTimingEffective, "both")
        }
        // The recognizer returned "Chrome write half". Exercise both partial
        // and final frames and check the app identity, not just the direction.
        let chrome = "com.google.Chrome"
        for playing in [true, false] {
            for suffix in ["right", "write", "writ", "rite", "wright"] {
                check("Chrome " + suffix + " half", "rightHalfPhrase", playing: playing, app: chrome)
                check("Google Chrome " + suffix + " half", "rightHalfPhrase", playing: playing, app: chrome)
                check("Chrome window " + suffix, "rightHalfPhrase", playing: playing, app: chrome)
                check("Chrome " + suffix, nil, playing: playing)
                check(suffix + " half", nil, playing: playing)
            }
            check("Visual Studio Code window bottom", "bottomHalfPhrase", playing: playing, app: "com.microsoft.VSCode")
            check("Google Chrome top half", "topHalfPhrase", playing: playing, app: chrome)
            check("Visual Studio Code write half", "rightHalfPhrase", playing: playing, app: "com.microsoft.VSCode")
            check("now we Chrome write half", nil, gap: 0.299, playing: playing)
            check("now we Chrome write half", "rightHalfPhrase", gap: 0.300, playing: playing, app: chrome)
            for text in ["Chrome write half the story", "I use Chrome write half the time",
                         "please write half", "Chrome write a half", "Chrome write have", "Unknown writ half"] {
                check(text, nil, playing: playing)
            }
        }
        let previous = model.similarPhrases
        model.similarPhrases = false
        check("Chrome write half", nil)
        check("Chrome window write", nil)
        check("Codex window right", "rightHalfPhrase")
        check("Chrome right half", "rightHalfPhrase", app: chrome)
        model.similarPhrases = previous
        check("Codex left half", "leftHalfPhrase")
        check("Code X left half", "leftHalfPhrase")
        for suffix in ["full", "fullscreen", "full screen", "window full", "window fullscreen", "window full screen"] { check("Codex " + suffix, "fullWindowPhrase") }
        for phrase in ["Codex top", "Codex bottom", "Codex window", "window top", "Codex window bottom of the page",
                       "Unknown window right", "Codex left", "Codex right", "full screen", "right half", "unknown right half",
                       "now we show Code", "now we switch to Code", "now we speak again", "now we open Code", "we speak freely"] {
            check(phrase, nil)
        }
        check("Speak again", "unsilenceSpeakers")
        check("Mute speaker", "silenceSpeakers")
        check("Unmute speaker", "unsilenceSpeakers")
        model.setCommandTimingMode(.timed, key: PhraseSlot.unsilencePhrase.rawValue)
        check("now we speak", "unsilenceSpeakers")
        model.setCommandTimingMode(.inherited, key: PhraseSlot.unsilencePhrase.rawValue)
        model.setCommandEnabled(false, command: try XCTUnwrap(HomeCommand.containing(.rightHalfPhrase)))
        check("Codex right half", nil)
        check("Codex window right", nil)
        check("Codex window top", nil)
        check("Codex bottom half", nil)
        model.setCommandEnabled(true, command: try XCTUnwrap(HomeCommand.containing(.rightHalfPhrase)))
        _ = await model.commandFixtureTeardown()
    }

    func testMuteSpeakerIsNotSpeakOnARevisedPartial() async throws {
        for timing in [true, false] {
            let effects = Effects(), model = try model(effects, timing: timing)
            var runs: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { key, _, _ in runs.append(key) })
            for middle in ["", "the "] {
                runs.removeAll()
                for (i, tail) in ["speak", "speaker"].enumerated() {
                    let now = Diagnostics.now, text = "mute " + middle + tail
                    let spans: [SpeechOccurrenceTimings.Span] = PhraseMatcher.words(text).enumerated().map { i, word in
                        let t = 1 + Double(i) * 0.15
                        return (word, t, t + 0.14)
                    }
                    let end = spans.last!.end
                    XCTAssertTrue(model.commandFixtureFrame(text, reset: i == 0, timings: spans, finalized: i == 1,
                        capturedAt: now, inputAudioTime: end, liveDeadline: now + 4))
                    if !effects.playback.reads.isEmpty { effects.playback.reply(true) }
                    model.commandFixtureQuiet(seconds: 0.4, capturedAt: now, inputTime: end + 0.4, deadline: now + 4)
                    XCTAssertEqual(runs, i == 0 ? [] : ["silenceSpeakers"], "\(text), timing \(timing)")
                }
            }
            _ = await model.commandFixtureTeardown()
        }
    }

    func testNamedWindowSnapKeepsOtherCustomCommandsAndRefusesAmbiguity() throws {
        let app = AppCandidate(id: "com.openai.codex", names: ["Codex"], pid: 100)
        let right = PhraseSlot.rightHalfPhrase
        let half = PhrasePattern(slot: right, text: right.defaultText, similar: true,
            dictionaries: PhraseDictionaries(savedByTrigger: [:], active: .init(rows: [right: [right.defaultText]])))
        let spoken = "Codex right half"
        func matches(_ apps: [AppCandidate], _ custom: CustomScriptPhrases? = nil,
                     text: String = "Codex right half") -> [NamedWindowSnap] {
            NamedWindowSnap.matches(words: PhraseMatcher.words(text), suffixes: [(.right, half)],
                spellings: .init(), running: { apps }, custom: custom)
        }
        let other = AppCandidate(id: "fixture.other", names: ["Codex"], pid: 101)
        XCTAssertTrue(matches([app, other]).isEmpty)
        XCTAssertTrue(matches([]).isEmpty)
        let arguments = ["--codex-window-size", "width", "0.5"]
        let legacy = CustomScriptPhrases.Command(name: "Width", phrases: [spoken, "Codex width half"],
            executable: "/Applications/HelloChat.app/Contents/MacOS/HelloChat", arguments: arguments, workingDirectory: nil)
        let saved = try CustomScriptPhrases(entries: [legacy])
        XCTAssertEqual(matches([app], saved).first?.app, app)
        XCTAssertFalse(NamedWindowSnap.replacesWidthAlias("Codex width half", command: legacy))
        let custom = CustomScriptPhrases.Command(name: "Custom", phrases: [spoken, "Codex write half"],
            executable: "/fixture/HelloChat", arguments: arguments, workingDirectory: nil)
        let scripts = try CustomScriptPhrases(entries: [custom])
        XCTAssertTrue(matches([app], scripts).isEmpty)
        XCTAssertEqual(matches([app], text: "Codex write half").first?.app, app)
        XCTAssertTrue(matches([app], scripts, text: "Codex write half").isEmpty)
        XCTAssertTrue(matches([app, other], text: "Codex write half").isEmpty)
        XCTAssertEqual(matches([app], scripts, text: "Codex writ half").first?.placement, .right)
        XCTAssertFalse(WindowPlacement.valid(["window", "left"][...], for: .top))
        XCTAssertFalse(WindowPlacement.valid(["right"][...], for: .full))
        XCTAssertFalse(WindowPlacement.valid(["left"][...], for: .left))
        XCTAssertFalse(WindowPlacement.valid(["right"][...], for: .right))
    }

    func testNamedSnapOwnerAndRefusals() async throws {
        let app = AppCandidate(id: "fixture.app", names: ["Example"], pid: 101)
        var running = [app], sent: [String] = []
        var env = DesktopCommands.Environment()
        env.session = { .interactive }; env.running = { running }
        let send: (AppCandidate, WindowPlacement, Double) async -> AgenticMouseSnap.Result = { target, side, _ in
            XCTAssertEqual(target, app); sent.append(side.rawValue); return .ok
        }
        let desktop = DesktopCommands(environment: env)
        for side in WindowPlacement.allCases {
            let result = await desktop.snap(app, to: side, using: send)
            XCTAssertEqual(result, .ok)
        }
        var other = app
        other.pid = 102
        for list in [[], [other], [other, app]] {
            running = list
            let result = await desktop.snap(app, to: .left, using: send)
            XCTAssertEqual(result, .noWindow)
        }
        XCTAssertEqual(sent, ["left", "right", "top", "bottom", "full"])
        let id = UUID(), receipt = Data("\(id) ok\n".utf8)
        XCTAssertEqual(AgenticMouseSnap.reply(receipt, id: id), .ok)
        XCTAssertEqual(AgenticMouseSnap.reply(Data("\(id) invalid\n".utf8), id: id), .invalid)
        XCTAssertEqual(AgenticMouseSnap.reply(receipt, id: UUID()), .uncertain)
    }

    func testSensitiveStartsWithAndWithoutPlayback() async throws {
        for phrase in ["as we zoom in", "if we go back"] {
            for playing in [true, false] {
                for gap in [0.0, 0.299, 0.300] {
                    let effects = Effects(), model = try model(effects, timing: true), now = Diagnostics.now
                    let spans: [SpeechOccurrenceTimings.Span] = PhraseMatcher.words(phrase).enumerated().map { i, word in
                        let start = 1 + Double(i) * 0.10 + (i >= 2 ? gap : 0)
                        return (word, start, start + 0.10)
                    }
                    let audio = try XCTUnwrap(spans.last?.end)
                    XCTAssertTrue(model.commandFixtureFrame(phrase, reset: true, timings: spans, capturedAt: now,
                        inputAudioTime: audio, liveDeadline: now + 3))
                    // A count-capable prefix may settle only on finalization.
                    let beforeFinal = !effects.playback.reads.isEmpty
                    if beforeFinal { effects.playback.reply(playing) }
                    XCTAssertTrue(model.commandFixtureFrame(phrase, timings: spans, finalized: true, capturedAt: now,
                        inputAudioTime: audio, liveDeadline: now + 3))
                    if !beforeFinal && !effects.playback.reads.isEmpty { effects.playback.reply(playing) }
                    XCTAssertEqual(effects.playback.reads.count, 1, phrase)
                    model.commandFixtureQuiet(seconds: 0.8, capturedAt: now, inputTime: audio + 0.8, deadline: now + 3)
                    let expected = gap >= 0.300 ? 1 : 0
                    let label = "\(phrase), playback \(playing), gap \(gap)"
                    XCTAssertEqual(effects.buttons.count, phrase.hasSuffix("back") ? expected : 0, label)
                    XCTAssertEqual(effects.zoomTargets.count, phrase.hasSuffix("in") ? expected : 0, label)
                    XCTAssertEqual(effects.cues.count, expected, label)
                    XCTAssertEqual(timingRuns(model).contains(where: \.skipped), expected == 0, label)
                    _ = await model.commandFixtureTeardown()
                }
            }
        }
    }
    func testPlayingVideoBackTailWaitsLongerAndFiresJustOnceWithNoMoreWords() async throws {
        let effects = Effects(), model = try model(effects, timing: true), now = Diagnostics.now
        let spans: [SpeechOccurrenceTimings.Span] = [("go",1,1.1),("back",1.12,1.22)]
        XCTAssertTrue(model.commandFixtureFrame("go back", reset: true, timings: spans, finalized: true, capturedAt: now,
            inputAudioTime: 1.22, liveDeadline: now + 3))
        effects.playback.reply(true)
        let timer = try XCTUnwrap(model.commandFixtureEndingTask)
        await timer.value
        XCTAssertGreaterThanOrEqual(Diagnostics.now - now, CommandEnding.videoBackGap - 0.001)
        XCTAssertEqual(effects.buttons, [3])
        XCTAssertTrue(model.commandFixtureFrame("go back", timings: spans, finalized: true, capturedAt: now,
            inputAudioTime: 2.12, liveDeadline: now + 3))
        XCTAssertEqual(effects.buttons, [3])
        XCTAssertEqual(effects.cues, ["Back"])
        _ = await model.commandFixtureTeardown()
    }
    func testPlayingVideoBypassesTrailingPauseOnlyOnARealListenerFrame() async throws {
        let effects = Effects(), model = try model(effects, timing: true), now = Diagnostics.now
        let text = "ordinary Pause music continuing"
        let spans = PhraseMatcher.words(text).enumerated().map { (word: $0.element, start: 1 + Double($0.offset)*0.1, end: 1.1 + Double($0.offset)*0.1) }
        XCTAssertTrue(model.commandFixtureFrame(text, reset: true, timings: spans, capturedAt: now, inputAudioTime: 1.4, liveDeadline: now + 3))
        effects.playback.reply(true)
        XCTAssertEqual(effects.mediaPairs, 0, "A browser reply cannot manufacture a speech frame")
        XCTAssertTrue(model.commandFixtureFrame(text, timings: spans, capturedAt: now, inputAudioTime: 1.4, liveDeadline: now + 3))
        XCTAssertEqual(effects.mediaPairs, 1)
        XCTAssertFalse(timingRuns(model).contains(where: \.skipped), "Fresh playing-video evidence removes a timing refusal")
        XCTAssertEqual(effects.playback.reads.count, 1, "Unchanged ASR frames do not poll")
        await model.notificationReplies.shutdown()
    }
    func testCustomTimingHighlightPrecedesFinalAndTracksRefusalRevisionAndReload() async throws {
        let effects = Effects(), model = try model(effects, timing: true)
        model.soundEffects = false
        _ = model.armCommandFixtureIsolation()
        var runs: [String] = []
        XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
        let command = CustomScriptPhrases.Command(name: "Fixture standard", phrases: ["Fixture width standard"],
            executable: "/fixture/never-run", arguments: [], workingDirectory: nil)
        try FileManager.default.createDirectory(at: CustomScriptPhrases.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode([command]).write(to: CustomScriptPhrases.file)
        defer { try? FileManager.default.removeItem(at: CustomScriptPhrases.file) }
        model.loadCustomScriptPhrases()
        let now = Diagnostics.now
        let spans: [SpeechOccurrenceTimings.Span] = [("fixture",1,1.1),("width",1.1,1.2),("standard",1.2,1.3)]
        XCTAssertTrue(model.commandFixtureFrame("Fixture width standard", reset: true, timings: spans,
            capturedAt: now, inputAudioTime: 1.3, liveDeadline: now + 3))
        XCTAssertEqual(timingRuns(model).filter { $0.kind != nil }.map(\.text).joined(), "Fixture width standard",
            "A complete configured custom phrase is heard before any final/completion or script")
        XCTAssertFalse(timingRuns(model).contains(where: \.skipped))
        XCTAssertTrue(runs.isEmpty)
        let continued = spans + [("ordinary",1.3,1.4)]
        XCTAssertTrue(model.commandFixtureFrame("Fixture width standard ordinary", timings: continued,
            capturedAt: now, inputAudioTime: 1.4, liveDeadline: now + 3))
        XCTAssertFalse(timingRuns(model).contains(where: \.skipped))
        XCTAssertTrue(model.commandFixtureFrame("Fixture width standard ordinary", timings: continued, finalized: true,
            capturedAt: now, inputAudioTime: 1.4, liveDeadline: now + 3))
        XCTAssertEqual(timingRuns(model).filter(\.skipped).map(\.text).joined(), "Fixture width standard")
        XCTAssertTrue(runs.isEmpty)
        XCTAssertTrue(model.commandFixtureFrame("Fixture width altered ordinary", timings: [("fixture",1,1.1),("width",1.1,1.2),("altered",1.2,1.3),("ordinary",1.3,1.4)],
            capturedAt: now, inputAudioTime: 1.4, liveDeadline: now + 3))
        XCTAssertFalse(timingRuns(model).contains { $0.skipped || $0.kind != nil }, "ASR replacement retires the old phrase mark")
        XCTAssertTrue(model.commandFixtureFrame("Fixture width standard ordinary", timings: continued,
            capturedAt: now, inputAudioTime: 1.4, liveDeadline: now + 3))
        try JSONEncoder().encode([CustomScriptPhrases.Command]()).write(to: CustomScriptPhrases.file)
        model.loadCustomScriptPhrases()
        XCTAssertTrue(model.commandFixtureFrame("Fixture width standard ordinary", timings: continued,
            capturedAt: now, inputAudioTime: 1.4, liveDeadline: now + 3))
        XCTAssertFalse(timingRuns(model).contains { $0.skipped || $0.kind != nil }, "Same-text settings reload invalidates derived custom matches")
        XCTAssertTrue(runs.isEmpty)
        await model.notificationReplies.shutdown()
    }
    func testTimingRefusedValueKeepsItsArgumentBlue() async throws {
        let effects = Effects(), model = try model(effects, timing: true)
        model.soundEffects = false
        _ = model.armCommandFixtureIsolation()
        var runs: [String] = []
        XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
        let text = "ordinary set volume fifty percent continuing", now = Diagnostics.now
        let spans = PhraseMatcher.words(text).enumerated().map { (word: $0.element, start: 1 + Double($0.offset)*0.1, end: 1.1 + Double($0.offset)*0.1) }
        XCTAssertTrue(model.commandFixtureFrame(text, reset: true, timings: spans, capturedAt: now,
            inputAudioTime: 1.6, liveDeadline: now + 3))
        effects.playback.reply(false)
        XCTAssertFalse(timingRuns(model).contains(where: \.skipped))
        XCTAssertTrue(model.commandFixtureFrame(text, timings: spans, finalized: true, capturedAt: now,
            inputAudioTime: 1.6, liveDeadline: now + 3))
        let rendered = timingRuns(model)
        XCTAssertEqual(rendered.filter(\.skipped).map(\.text).joined(), "set volume")
        XCTAssertEqual(rendered.filter(\.argument).map(\.text).joined(), "fifty percent")
        XCTAssertTrue(runs.isEmpty)
        await model.notificationReplies.shutdown()
    }
    func testIncompletePlaybackContractDoesNotBypassSentenceTiming() async throws {
        let effects = Effects(), model = try model(effects, timing: true), now = Diagnostics.now
        let text = "ordinary Pause music continuing"
        let spans = PhraseMatcher.words(text).enumerated().map { (word: $0.element, start: 1 + Double($0.offset)*0.1, end: 1.1 + Double($0.offset)*0.1) }
        XCTAssertTrue(model.commandFixtureFrame(text, reset: true, timings: spans, capturedAt: now, inputAudioTime: 1.4, liveDeadline: now + 3))
        effects.playback.reply(true, capabilities: ["videoPlaybackStateV1", "relayVideoPlaybackStateV1"])
        XCTAssertTrue(model.commandFixtureFrame(text, timings: spans, capturedAt: now, inputAudioTime: 1.4, liveDeadline: now + 3))
        XCTAssertEqual(effects.mediaPairs, 0)
        await model.notificationReplies.shutdown()
    }
    func testDistinctWakesJoinOnePendingOpeningWithoutBusySkipOrReplay() async throws {
        let effects = Effects(), model = try model(effects, timing: false)
        model.soundEffects = false
        XCTAssertTrue(model.recordCommandFixtureDispatch { _, _, _ in
            XCTFail("Joining an existing opening must not dispatch another Start")
        })
        XCTAssertNotNil(model.armCommandFixtureIsolation())
        XCTAssertTrue(model.commandFixtureFrame("", reset: true))
        let opening = try XCTUnwrap(model.commandFixturePendingOpening())
        let text = Array(repeating: model.wakePhrase, count: 3).joined(separator: " ")
        let words = PhraseMatcher.words(text)
        let spans = words.enumerated().map { (word: $0.element, start: 1 + Double($0.offset) * 0.1, end: 1.1 + Double($0.offset) * 0.1) }
        let now = Diagnostics.now
        XCTAssertTrue(model.commandFixtureFrame(text, timings: spans, finalized: true,
            capturedAt: now, inputAudioTime: spans.last?.end, liveDeadline: now + 3))
        XCTAssertEqual(model.commandFixtureJoinedOpenings, [opening, opening, opening])
        XCTAssertTrue(model.busy, "Acknowledging another Start leaves the original opening owner intact")
        XCTAssertTrue(model.commandOutcomeHighlights.isEmpty, "Joining the same opening is not a deliberate skip")
        XCTAssertNil(model.lastCommandMessage, "No shortcut or completed call is fabricated for an acknowledgement")
        XCTAssertEqual(model.lastEvent, "Voice is already opening.")
        XCTAssertTrue(model.commandFixtureFrame(text, timings: spans, finalized: true,
            capturedAt: now, inputAudioTime: spans.last?.end, liveDeadline: now + 3))
        XCTAssertEqual(model.commandFixtureJoinedOpenings.count, 3, "Republishing the same spoken words cannot join again")
        await model.notificationReplies.shutdown()
    }
    func testSentenceTimingFinalCustomRetainsOnlyItsOriginalProof() async throws {
        for mode in ["quiet", "playing", "expired", "expired-revised"] {
            let effects = Effects(), model = try model(effects, timing: true)
            model.soundEffects = false
            _ = model.armCommandFixtureIsolation()
            var runs: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
            let command = CustomScriptPhrases.Command(name: "Fixture lamp", phrases: ["Fixture lamp"],
                executable: "/fixture/never-run", arguments: [], workingDirectory: nil)
            try FileManager.default.createDirectory(at: CustomScriptPhrases.file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode([command]).write(to: CustomScriptPhrases.file)
            model.loadCustomScriptPhrases()
            // The original deadline starts at this real fixture frame, not at
            // model/file setup; retain the actual 250ms versus 300ms expiry. — GPT-6.1 Sol
            let now = Diagnostics.now
            let hasExpiredFinal = mode.hasPrefix("expired")
            let spans: [SpeechOccurrenceTimings.Span] = [("fixture",1,1.1),("lamp",1.1,1.2)]
            XCTAssertTrue(model.commandFixtureFrame("Fixture lamp", reset: true, timings: spans, finalized: true,
                capturedAt: now, inputAudioTime: 1.2, liveDeadline: now + (hasExpiredFinal ? 0.25 : 3),
                completedCustom: [.init("Fixture lamp", wordRange: 0..<2)], genuineFinalCount: 1))
            XCTAssertTrue(runs.isEmpty)
            effects.playback.reply(mode == "playing")
            XCTAssertTrue(runs.isEmpty, "A browser read alone never runs a saved script")
            if hasExpiredFinal { try await Task.sleep(for: .milliseconds(300)) }
            if mode == "expired-revised" {
                let revised = spans.map { (word: $0.word, start: $0.start + 0.01, end: $0.end + 0.01) }
                XCTAssertTrue(model.commandFixtureFrame("Fixture lamp", timings: revised, capturedAt: now,
                    inputAudioTime: 1.5, liveDeadline: now + 3))
            }
            model.commandFixtureQuiet(seconds: 0.3, capturedAt: now, inputTime: 1.5, deadline: now + 3)
            let expected = hasExpiredFinal ? [] : ["customScript"]
            XCTAssertEqual(runs, expected, "A later quiet frame cannot renew an expired original final")
            model.commandFixtureQuiet(seconds: 0.3, capturedAt: now, inputTime: 1.8, deadline: now + 3)
            XCTAssertEqual(runs, expected, "The original completion is consumed once")
            if hasExpiredFinal {
                XCTAssertTrue(model.commandFixtureFrame("Fixture lamp", timings: spans, capturedAt: now,
                    inputAudioTime: 1.8, liveDeadline: now + 3))
                model.commandFixtureQuiet(seconds: 0.3, capturedAt: now, inputTime: 2.1, deadline: now + 3)
                XCTAssertTrue(runs.isEmpty, "Republication of the same physical words cannot renew the expired final")
                let repeated = spans + [(word: "fixture", start: 4.0, end: 4.1), (word: "lamp", start: 4.1, end: 4.2)]
                XCTAssertTrue(model.commandFixtureFrame("Fixture lamp fixture lamp", timings: repeated, capturedAt: now,
                    inputAudioTime: 4.2, liveDeadline: now + 3))
                model.commandFixtureQuiet(seconds: 0.3, capturedAt: now, inputTime: 4.5, deadline: now + 3)
                XCTAssertEqual(runs, ["customScript"], "A genuinely later occurrence still runs once")
            }
            await model.notificationReplies.shutdown()
            try FileManager.default.removeItem(at: CustomScriptPhrases.file)
        }
    }
    func testSentenceTimingProtectsWholeFinalChatTitleUntilTheBoundary() async throws {
        let effects = Effects(), model = try model(effects, timing: true), now = Diagnostics.now
        model.soundEffects = false
        _ = model.armCommandFixtureIsolation()
        var runs: [String] = []
        XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
        let text = "Show chat pause music notes"
        let spans = PhraseMatcher.words(text).enumerated().map { (word: $0.element, start: 1 + Double($0.offset)*0.1, end: 1.1 + Double($0.offset)*0.1) }
        XCTAssertTrue(model.commandFixtureFrame(text, reset: true, timings: spans, finalized: true,
            capturedAt: now, inputAudioTime: 1.5, liveDeadline: now + 3))
        XCTAssertTrue(runs.isEmpty)
        XCTAssertEqual(effects.mediaPairs, 0, "Command-shaped title words remain title data")
        effects.playback.reply(false)
        model.commandFixtureQuiet(seconds: 0.3, capturedAt: now, inputTime: 1.8, deadline: now + 3)
        XCTAssertEqual(runs, [PhraseSlot.showChatPhrase.rawValue])
        XCTAssertEqual(effects.mediaPairs, 0)
        await model.notificationReplies.shutdown()
    }
    func testSentenceTimingCompleteChainsNeedNoBeginningOrEndingGap() async throws {
        let effects = Effects(), model = try model(effects, timing: true), now = Diagnostics.now
        let text = "Pause music play music"
        let spans = PhraseMatcher.words(text).enumerated().map { (word: $0.element, start: 1 + Double($0.offset)*0.1, end: 1.1 + Double($0.offset)*0.1) }
        let partial = Array(spans.prefix(3))
        XCTAssertTrue(model.commandFixtureFrame("Pause music play", reset: true, timings: partial, capturedAt: now,
            inputAudioTime: 1.3, liveDeadline: now + 3))
        XCTAssertEqual(effects.mediaPairs, 0)
        XCTAssertFalse(timingRuns(model).contains(where: \.skipped), "An unfinished next command is pending")
        XCTAssertTrue(model.commandFixtureFrame(text + " thanks", timings: spans + [("thanks", 1.4, 1.5)], capturedAt: now,
            inputAudioTime: 1.5, liveDeadline: now + 3))
        XCTAssertEqual(effects.mediaPairs, 2, "Both commands dispatch without silence even with later speech in this frame")
        effects.playback.reply(false)
        model.commandFixtureQuiet(seconds: 0.3, capturedAt: now, inputTime: 1.7, deadline: now + 3)
        XCTAssertEqual(effects.mediaPairs, 2, "An eventual gap does not repeat the chain")
        await model.notificationReplies.shutdown()
        let embedded = Effects(), embeddedModel = try self.model(embedded, timing: true)
        let sentence = "ordinary pause music play music continuing"
        let sentenceSpans = PhraseMatcher.words(sentence).enumerated().map {
            (word: $0.element, start: 1 + Double($0.offset)*0.1, end: 1.1 + Double($0.offset)*0.1)
        }
        let captured = Diagnostics.now
        XCTAssertTrue(embeddedModel.commandFixtureFrame(sentence, reset: true, timings: sentenceSpans,
            capturedAt: captured, inputAudioTime: 1.7, liveDeadline: captured + 3))
        XCTAssertEqual(embedded.mediaPairs, 2, "A complete chain needs no pause, even after ordinary speech")
        XCTAssertTrue(embeddedModel.commandFixtureFrame(sentence, timings: sentenceSpans,
            capturedAt: captured, inputAudioTime: 1.7, liveDeadline: captured + 3))
        XCTAssertEqual(embedded.mediaPairs, 2, "The same chained occurrences cannot run twice")
        await embeddedModel.notificationReplies.shutdown()
    }
    func testSentenceTimingMixedOwnerChainsStartWithoutFinalOrTailGap() async throws {
        struct Case {
            var text: String
            var actions: [String]
            var rewindTargets: [String] = []
            var leadingGap: Double = 0
            var frameAge: Double = 0
            var timing = true
            var closesAtFinal = false
            var inputLag: Double = 0
            var actualFinal = false
            var longerConfigured = false
        }
        let cases: [Case] = [
            .init(text: "Play music fixture lamp", actions: ["playMusicPhrase", "customScript"]),
            .init(text: "Fixture lamp play video", actions: ["customScript", "playVideoPhrase"]),
            .init(text: "Background fixture lamp play video", actions: ["customScript", "playVideoPhrase"],
                  leadingGap: 0.34), // 0.35 s measured before the chain; the internal gap is 0.01 s.
            .init(text: "Background fixture lamp play video", actions: ["customScript", "playVideoPhrase"]),
            .init(text: "Background fixture lamp play", actions: []),
            .init(text: "Play music fixture shade", actions: []),
            .init(text: "Play music fixture lamp", actions: [], longerConfigured: true),
            .init(text: "Play music fixture lamp bright", actions: [], longerConfigured: true),
            .init(text: "Play music fixture lamp bright on", actions: ["playMusicPhrase", "customScript"], longerConfigured: true),
            .init(text: "Fixture lamp fixture shade closed", actions: ["customScript", "customScript"]),
            .init(text: "Fixture lamp fixture lamp", actions: ["customScript", "customScript"]),
            .init(text: "Fixture lamp play video thanks", actions: ["customScript", "playVideoPhrase"]),
            .init(text: "Play music fixture lamp", actions: [], frameAge: 4),
            .init(text: "Fixture lamp play video", actions: [], inputLag: 2.2),
            .init(text: "Fixture lamp play video", actions: ["customScript"], inputLag: 2.2, actualFinal: true),
            .init(text: "Play music fixture lamp", actions: ["playMusicPhrase"], timing: false),
            .init(text: "Pause music Show chat fixture lamp notes", actions: []),
            .init(text: "Rewind video play video", actions: ["rewindVideoPhrase", "playVideoPhrase"],
                  rewindTargets: ["27"]),
            .init(text: "Rewind video now play video", actions: ["rewindVideoPhrase", "playVideoPhrase"],
                  rewindTargets: ["27"]),
            .init(text: "Rewind video seventeen seconds play video", actions: ["rewindVideoPhrase", "playVideoPhrase"],
                  rewindTargets: ["17"]),
            .init(text: "Rewind video fixture lamp", actions: ["rewindVideoPhrase", "customScript"],
                  rewindTargets: ["27"]),
            .init(text: "Fixture lamp rewind video", actions: []),
            .init(text: "Pause video rewind video", actions: ["pauseVideoPhrase", "rewindVideoPhrase"],
                  rewindTargets: ["27"], closesAtFinal: true),
            .init(text: "Rewind video by zero play video", actions: [])
        ]
        let file = CustomScriptPhrases.file, oldFile = try? Data(contentsOf: file)
        let rewindKey = VideoCommand.rewindSecondsPreference
        let oldSeconds = UserDefaults.standard.object(forKey: rewindKey)
        defer {
            if let oldFile { try? oldFile.write(to: file) }
            else { try? FileManager.default.removeItem(at: file) }
            UserDefaults.standard.set(oldSeconds, forKey: rewindKey)
        }
        let command = CustomScriptPhrases.Command(name: "Fixture lamp", phrases: ["Fixture lamp"],
            executable: "/fixture/never-run", arguments: [], workingDirectory: nil)
        let longer = CustomScriptPhrases.Command(name: "Fixture lamp brightness", phrases: ["Fixture lamp bright on"],
            executable: "/fixture/never-run", arguments: [], workingDirectory: nil)
        let shade = CustomScriptPhrases.Command(name: "Fixture shade", phrases: ["Fixture shade closed"],
            executable: "/fixture/never-run", arguments: [], workingDirectory: nil)
        for timedGrouping in [true, false] {
            for row in cases where !row.actualFinal || timedGrouping {
                let effects = Effects(), model = try model(effects, timing: row.timing)
                var actions: [String] = [], rewinds: [String] = [], roots: [UUID] = []
                XCTAssertTrue(model.recordCommandFixtureDispatch { action, target, id in
                    actions.append(action)
                    roots.append(id)
                    if action == "rewindVideoPhrase" { rewinds.append(target) }
                })
                let boundary = try XCTUnwrap(model.armCommandFixtureIsolation())
                model.soundEffects = false
                model.commandFixtureRunningModel(timedGrouping ? .nemotron560 : .appleLocal)
                model.rewindVideoSeconds = 27
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                let commands = row.longerConfigured ? [command, longer, shade] : [command, shade]
                try JSONEncoder().encode(commands).write(to: file)
                model.loadCustomScriptPhrases()

                let now = Diagnostics.now - row.frameAge
                let spans = PhraseMatcher.words(row.text).enumerated().map { offset, word in
                    let start = 1 + Double(offset) * 0.1 + (offset == 0 ? 0 : row.leadingGap)
                    return (word: word, start: start, end: start + 0.09)
                }
                let end = try XCTUnwrap(spans.last).end
                let label = "timed=\(timedGrouping), leading=\(row.leadingGap), input=\(row.text)"
                let completed = row.actualFinal ? [CustomCommandUtterance(row.text, wordRange: 0..<spans.count)] : []
                let deadline = now + (row.inputLag > 0 ? 2.05 : 3)
                XCTAssertTrue(model.commandFixtureFrame(row.text, reset: true, timings: spans, finalized: row.actualFinal,
                    capturedAt: now, inputAudioTime: end + row.inputLag, liveDeadline: deadline,
                    completedCustom: completed, nativeCustomGrouping: timedGrouping, genuineFinalCount: completed.count,
                    nativeSegments: !timedGrouping))
                if row.closesAtFinal {
                    XCTAssertTrue(actions.isEmpty, "A partial bare rewind can still acquire a duration. \(label)")
                    XCTAssertTrue(model.commandFixtureFrame(row.text, timings: spans, finalized: true,
                        capturedAt: now, inputAudioTime: end, liveDeadline: now + 3,
                        completedCustom: [], nativeCustomGrouping: timedGrouping, genuineFinalCount: 1,
                        nativeSegments: !timedGrouping))
                }
                XCTAssertEqual(actions, row.actions, label)
                XCTAssertEqual(rewinds, row.rewindTargets, label)
                XCTAssertEqual(Set(roots).count, roots.count, label)
                if row.inputLag > 0 && !row.actualFinal {
                    XCTAssertTrue(boundary.expiredAdmissions.contains(where: { $0.action == "customScript" }),
                        "A complete partial command was considered and could not borrow finalization credit. \(label)")
                }

                let firstDeliveries = roots
                XCTAssertTrue(model.commandFixtureFrame(row.text, timings: spans, finalized: false,
                    capturedAt: now, inputAudioTime: end + row.inputLag, liveDeadline: deadline,
                    completedCustom: [], nativeCustomGrouping: timedGrouping, genuineFinalCount: 0,
                    nativeSegments: !timedGrouping))
                XCTAssertEqual(roots, firstDeliveries, "The same physical word ranges cannot replay. \(label)")
                if row.actions == ["playMusicPhrase", "customScript"] {
                    XCTAssertTrue(model.commandFixtureFrame(row.text, timings: spans, finalized: true,
                        capturedAt: now, inputAudioTime: end, liveDeadline: deadline,
                        completedCustom: [.init(row.text, wordRange: 0..<spans.count)],
                        nativeCustomGrouping: timedGrouping, genuineFinalCount: 1, nativeSegments: !timedGrouping))
                    XCTAssertEqual(roots, firstDeliveries, "A later genuine final cannot replay a fast-path occurrence. \(label)")
                }
                XCTAssertEqual(model.commandFixtureListenerStarts, 0)
                XCTAssertEqual(effects.mediaPairs, 0)
                _ = await model.commandFixtureTeardown()
            }
        }
    }
    func testSentenceTimingSpeakerChainKeepsOriginalWordDeadline() async throws {
        for age in [0.0, 10.0] {
            let effects = Effects(), model = try model(effects, timing: true)
            _ = model.armCommandFixtureIsolation()
            var runs: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
            var settings = SpeakerOutputSettings()
            settings.destinations = [.init(names: "Fixture", output: "Absent fixture output")]
            XCTAssertTrue(model.saveSpeakerOutputSettings(settings))
            let now = Diagnostics.now
            let text = "Switch audio fixture play music"
            let spans = PhraseMatcher.words(text).enumerated().map { (word: $0.element, start: 1 + Double($0.offset)*0.1, end: 1.1 + Double($0.offset)*0.1) }
            XCTAssertTrue(model.commandFixtureFrame(text, reset: true, timings: spans, capturedAt: now,
                inputAudioTime: 1.5 + age, liveDeadline: now + 2))
            XCTAssertEqual(runs, age == 0 ? ["speakerOutput", "playMusicPhrase"] : [],
                "A measured chain starts in word order, and a delayed first hypothesis stays expired")
            await model.notificationReplies.shutdown()
        }
    }
    func testSentenceTimingChainPreservesFinalChatTitleOwnership() async throws {
        let effects = Effects(), model = try model(effects, timing: true)
        _ = model.armCommandFixtureIsolation()
        var runs: [String] = []
        XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
        let now = Diagnostics.now
        let text = "Pause music show chat play music notes"
        let spans = PhraseMatcher.words(text).enumerated().map { (word: $0.element, start: 1 + Double($0.offset)*0.1, end: 1.1 + Double($0.offset)*0.1) }
        XCTAssertTrue(model.commandFixtureFrame(text, reset: true, timings: spans, capturedAt: now,
            inputAudioTime: 1.7, liveDeadline: now + 2))
        XCTAssertTrue(runs.isEmpty, "An unfinished title cannot close the preceding command")
        XCTAssertTrue(model.commandFixtureFrame(text, timings: spans, finalized: true, capturedAt: now,
            inputAudioTime: 1.7, liveDeadline: now + 2))
        XCTAssertEqual(runs, ["pauseMusicPhrase", "showChatPhrase"],
            "A complete title closes the predecessor without exposing command words inside the title")
        await model.notificationReplies.shutdown()
    }
    func testSentenceTimingPerCommandOverrideRetainsLiteralChoice() async throws {
        let effects = Effects(), model = try model(effects, timing: true), now = Diagnostics.now
        model.setCommandTimingMode(.literal, key: PhraseSlot.pauseMusicPhrase.rawValue)
        let text = "ordinary Pause music continuing"
        let spans = PhraseMatcher.words(text).enumerated().map { (word: $0.element, start: 1 + Double($0.offset)*0.1, end: 1.1 + Double($0.offset)*0.1) }
        XCTAssertTrue(model.commandFixtureFrame(text, reset: true, timings: spans, capturedAt: now,
            inputAudioTime: 1.4, liveDeadline: now + 3))
        XCTAssertEqual(effects.mediaPairs, 1)
        XCTAssertEqual(effects.playback.reads.count, 0)
        XCTAssertEqual(model.commandTiming.mode(for: PhraseSlot.pauseMusicPhrase.rawValue), .literal)
        await model.notificationReplies.shutdown()
    }
    // A partial recognizer result can append a count AND revise the same timed
    // phrase into a quotation. Exercise real admission, using only the fixture sink.
    // Found and fixed by GPT-6.2 Astra.
    func testZoomAndOtherCountOwnersRecheckRevisedMentions() async throws {
        let rows = [
            ("Hello Chat", "wakePhrase"), ("Bye Chat", "sleepPhrase"),
            // OI-187: the Chat words own the combined command; the mic words keep the microphone.
            ("Mute Chat", "muteChatPhrase"), ("Unmute Chat", "unmuteChatPhrase"),
            ("Mute mic", "muteMicrophone"), ("Unmute mic", "unmuteMicrophone"),
            ("Shut up", "silenceSpeakers"), ("Silence Voice", "silenceSpeakers"),
            ("Speak again", "unsilenceSpeakers"), ("Unsilence Voice", "unsilenceSpeakers"),
            ("Switch audio computer", "speakerOutput"), ("Switch input Scarlett", "switchInputPhrase"),
            ("Switch app Fixture", "app"),
            ("Rewind video five seconds", "rewindFivePhrase"), ("Rewind video ten seconds", "rewindTenPhrase"),
            ("Rewind video seven seconds", "rewindVideoPhrase"),
            ("Zoom in", "zoomInPhrase"), ("Zoom out", "zoomOutPhrase"),
            ("Play video", "playVideoPhrase"), ("Pause video", "pauseVideoPhrase"),
            ("Play music", "playMusicPhrase"), ("Pause music", "pauseMusicPhrase"), ("Next track", "nextTrackPhrase"),
            ("Go back", "backPhrase"), ("Go forward", "forwardPhrase"),
            ("Show voice", "showVoicePhrase"), ("Show live transcription", "showTranscriptionPhrase")
        ]
        for (phrase, action) in rows {
            for lead in ["I said ", "Don’t ", ""] {
                let effects = Effects(), engine = RepeatedCommands()
                let model = try model(effects, repetitions: engine)
                var runs: [String] = []
                guard model.recordCommandFixtureDispatch({ key, _, _ in runs.append(key) }) else {
                    XCTFail("Disposable profile required"); return
                }
                if action == "speakerOutput" {
                    var settings = SpeakerOutputSettings()
                    settings.destinations = [.init(names: "Computer", output: "Absent fixture output")]
                    XCTAssertTrue(model.saveSpeakerOutputSettings(settings))
                }
                if action == "switchInputPhrase" {
                    model.switchInputNamedMicrophones = .init(microphones: [.init(names: ["Scarlett"], uid: "missing-fixture", deviceName: "Absent fixture")])
                }
                let firstEnd = 1 + Double(PhraseMatcher.words(phrase).count - 1) * 0.14 + 0.11
                let hostBase = Diagnostics.now - firstEnd - 0.7
                func submit(_ text: String, offset: Int, reset: Bool) {
                    let spans = PhraseMatcher.words(text).enumerated().map { i, word -> SpeechOccurrenceTimings.Span in
                        let start = 1 + Double(i - offset) * 0.14
                        return (word, start, start + 0.11)
                    }
                    let audio = spans.last?.end ?? 0, captured = hostBase + audio
                    // Combined Chat needs real capture/audio provenance. One host/audio origin
                    // also keeps the original words at the same physical times after a revision.
                    // The constructor's sink still owns all effects. — GPT-6.1 Sol
                    XCTAssertTrue(model.commandFixtureFrame(text, reset: reset, timings: spans,
                        capturedAt: captured, inputAudioTime: audio, liveDeadline: captured + 2))
                }
                submit(phrase, offset: 0, reset: true)
                // Go back shares its words with Go back five/ten seconds. Without a native final
                // it waits for the competing required argument; 'three times' releases navigation.
                XCTAssertEqual(runs, action == "backPhrase" ? [] : [action], "First step: " + phrase)
                let revision = lead + phrase + " three times"
                let offset = PhraseMatcher.words(lead).count
                submit(revision, offset: offset, reset: false)
                submit(revision, offset: offset, reset: false)
                // LITERAL POLICY (6 December 2026): a lead-in never vetoes. The revised hypothesis is the
                // same audio occurrence, so its explicit count completes three steps in total, once,
                // exactly as without the lead-in. — Claude Opus 5.5
                XCTAssertEqual(runs, Array(repeating: action, count: 3), revision)
                XCTAssertFalse(engine.hasPendingWork, revision)
                XCTAssertTrue(effects.voiceCommands.isEmpty && effects.zoomTargets.isEmpty)
                await model.notificationReplies.shutdown()
            }
        }
    }

    // OI-187 call binding still needs a measured host clock even under literal matching.
    // Supplied SDK spans without capturedAt/inputAudioTime lack that anchor. Actual native SDK
    // points are positive coverage in the separately guarded Chat-owner fixture. — GPT-6.1 Sol
    func testVoiceAudioAfterCapturePauseKeepsOriginalWordTime() async throws {
        // Dec 15. The ADC clock advanced less than uptime while listening.
        // An old revision must stay old. Speech captured afterwards is fresh.
        for (phrase, action) in [("Mute Chat", "muteChatPhrase"), ("Unmute Chat", "unmuteChatPhrase"),
                                 ("Mute mic", "muteMicrophone"), ("Unmute mic", "unmuteMicrophone")] {
            for old in [false, true] {
                let effects = Effects(), model = try model(effects, timing: false)
                var runs = [String]()
                XCTAssertTrue(model.recordCommandFixtureDispatch { key, _, _ in runs.append(key) })
                let boundary = try XCTUnwrap(model.armCommandFixtureIsolation())
                model.soundEffects = false
                model.commandFixtureRunningModel(.nemotron560)
                let now = Diagnostics.now
                // 2.1 s without new samples, then one second of live input.
                XCTAssertTrue(model.commandFixtureFrame("ordinary", reset: true, timings: [("ordinary", 0.3, 0.7)],
                    capturedAt: now - 3.4, inputAudioTime: 1, liveDeadline: now - 3.4 + 2.048, audioTime: 1))
                for frame in 1...12 {
                    let host = now - Double(13-frame) * 0.1 - (frame < 3 ? 2.1 : 0)
                    model.commandFixtureQuiet(seconds: 0.1, capturedAt: host,
                        inputTime: 1 + Double(frame) * 0.1, deadline: host + 2.048, level: 0.15)
                }
                let start: Double = old ? 0.93 : 1.69
                let words = PhraseMatcher.words(phrase)
                let spans: [SpeechOccurrenceTimings.Span] = [(words[0], start, start+0.14), (words[1], start+0.15, start+0.29)]
                for n in 0...1 {
                    let delay = Double(n) * 0.1
                    XCTAssertTrue(model.commandFixtureFrame(phrase, timings: spans, capturedAt: now + delay,
                        inputAudioTime: 2.3 + delay, liveDeadline: now + 2.048 + delay, audioTime: 2.3 + delay))
                }
                await model.commandFixtureEndingTask?.value
                XCTAssertEqual(runs, old ? [] : [action], "\(phrase), old=\(old)")
                XCTAssertEqual(boundary.expiredAdmissions.count, old ? 1 : 0, "\(phrase), old=\(old)")
                XCTAssertTrue(effects.voiceCommands.isEmpty)
                _ = await model.commandFixtureTeardown()
            }
        }
    }

    func testCombinedChatRefusesMissingHostClockProvenance() async throws {
        for phrase in ["Mute Chat", "Unmute Chat"] {
            let effects = Effects(), model = try model(effects)
            var runs: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
            let spans = PhraseMatcher.words(phrase).enumerated().map { i, word -> SpeechOccurrenceTimings.Span in
                let start = 1 + Double(i) * 0.14
                return (word, start, start + 0.11)
            }
            XCTAssertTrue(model.commandFixtureFrame(phrase, reset: true, timings: spans, finalized: true))
            XCTAssertTrue(runs.isEmpty, "No capturedAt/inputAudioTime provenance")
            XCTAssertTrue(effects.voiceCommands.isEmpty)
            await model.notificationReplies.shutdown()
        }
    }

    // Protect a title without losing an earlier command. All actions are
    // injected, including the refusal before any real chat lookup.
    func testRepeatRevisionBeforeProtectedTitle() async throws {
        for quoted in [false, true] {
            let effects = Effects(), engine = RepeatedCommands()
            let model = try model(effects, repetitions: engine)
            var preparations = 0
            model.commandFixtureRefuseChat = { preparations += 1 }
            let first = "Zoom in three times"
            func spans(_ text: String, shift: Int) -> [SpeechOccurrenceTimings.Span] {
                PhraseMatcher.words(text).enumerated().map { i, word in
                    let start = 1 + Double(i - shift) * 0.14
                    return (word, start, start + 0.11)
                }
            }
            XCTAssertTrue(model.commandFixtureFrame(first, reset: true, timings: spans(first, shift: 0)))
            XCTAssertEqual(effects.zoomTargets, [117])
            XCTAssertTrue(engine.hasPendingWork)
            let full = (quoted ? "I said " : "") + first + ". Show chat Zoom out"
            XCTAssertTrue(model.commandFixtureFrame(full, timings: spans(full, shift: quoted ? 2 : 0), finalized: true))
            for _ in 0..<100 where engine.hasPendingWork { await Task.yield() }
            XCTAssertEqual(effects.zoomTargets, [117, 117, 117], "The literal revision keeps the original count: " + full)
            XCTAssertEqual(preparations, 1, full)
            XCTAssertFalse(engine.hasPendingWork)
            await model.notificationReplies.shutdown()
        }
    }

    func testRepeatRevisionUsesItsOriginalAlias() async throws {
        // A newer expired alias passes its detector, but cannot open another
        // scheduler record. The prior phrase still owns its original policy.
        for expiredAlias in [false, true] {
            let effects = Effects(), engine = RepeatedCommands()
            let model = try model(effects, repetitions: engine)
            var runs: [String] = []
            guard model.recordCommandFixtureDispatch({ key, _, _ in runs.append(key) }) else {
                XCTFail("Disposable profile required"); return
            }
            let before = Set(try journalEntries().map(\.id))
            func submit(_ text: String, shift: Int, reset: Bool = false, expired: Bool = false) {
                let spans = PhraseMatcher.words(text).enumerated().map { i, word -> SpeechOccurrenceTimings.Span in
                    let start = 1 + Double(i - shift) * 0.14
                    return (word, start, start + 0.11)
                }
                XCTAssertTrue(model.commandFixtureFrame(text, reset: reset, timings: spans,
                    capturedAt: Diagnostics.now, liveDeadline: Diagnostics.now + (expired ? -1 : 2)))
            }
            submit("Shush", shift: 0, reset: true)
            XCTAssertEqual(runs, ["silenceSpeakers"])
            if expiredAlias {
                submit("Shush. Silence Voice", shift: 0, expired: true)
                let refused = try journalEntries().filter { !before.contains($0.id) && $0.phase == .failedBeforeDispatch }
                XCTAssertEqual(refused.count, 1)
            }
            submit("Birds Shush three times", shift: 1)
            XCTAssertEqual(runs, Array(repeating: "silenceSpeakers", count: 3), "Expired alias present: \(expiredAlias)")
            submit("Birds Shush three times", shift: 1)
            XCTAssertEqual(runs.count, 3, "The same revised occurrence never adds three more")
            await model.notificationReplies.shutdown()
        }
    }

    func testRepeatRevisionKeepsSettledAppPolicyWhenAnotherPrefixWins() {
        // Bare Open retains its original name/timing owner after another prefix wins. Narration
        // is no longer a veto, but the original measured occurrence still is. — GPT-6.1 Sol
        let open = PhrasePattern(slot: .openAppPhrase, text: "Open app", similar: false, dictionaries: .init())
        let change = PhrasePattern(slot: .switchAppPhrase, text: "Switch app", similar: false, dictionaries: .init())
        var detector = AppCommandDetector()
        func update(_ text: String, shift: Int = 0) {
            let spans = PhraseMatcher.words(text).enumerated().map { i, word -> SpeechOccurrenceTimings.Span in
                let start = 1 + Double(i - shift) * 0.14
                return (word, start, start + 0.11)
            }
            detector.update(text, at: 1, timings: spans)
        }
        detector.audio(level: 0.2, seconds: 0.1, at: 1)
        update("Open Fixture")
        detector.audio(level: 0, seconds: 1, at: 2.6)
        let first = detector.poll(switchPrefixes: [change], openPrefixes: [open], immediateSwitchNames: ["Fixture"])
        guard let original = first.first else { XCTFail("Bare Open was not recognized"); return }
        XCTAssertTrue(original.bare)
        update("Open Fixture. Switch app Fixture")
        let newer = detector.poll(switchPrefixes: [change], openPrefixes: [open], immediateSwitchNames: ["Fixture"])
        XCTAssertEqual(newer.first?.admittedImmediately, true)
        update("Birds open Fixture three times", shift: 1)
        XCTAssertTrue(detector.permitsRepeat(in: 1..<3, original: original))
        update("Open Fixture three times")
        XCTAssertTrue(detector.permitsRepeat(in: 0..<2, original: original))
    }

    func testZoomRepeatStaysWithOriginalFrontApp() async throws {
        let effects = Effects(), engine = RepeatedCommands()
        let model = try model(effects, repetitions: engine)
        effects.switchAfterZoom = true
        XCTAssertTrue(model.commandFixtureFrame("Zoom in three times", reset: true)) // OI-178: a bare number is a percentage
        for _ in 0..<100 where engine.hasPendingWork { await Task.yield() }
        XCTAssertEqual(effects.zoomTargets, [117])
        XCTAssertFalse(engine.hasPendingWork)
        await model.notificationReplies.shutdown()
    }

    // OI-178/OI-186 (Percentage Zoom, Ethan's contract): through the real speech owner, a bare
    // number or “N percent” after Zoom is a percentage. No front app has a supported read and
    // set of its exact zoom, so no key is sent, the receipt is failedBeforeDispatch and the
    // status says why. “N times” and bare Zoom keep their native steps. — Claude Opus 5.5
    func testZoomPercentSendsNothingWithoutSupportedReadback() async throws {
        for (phrase, percent, direction) in [("Zoom in twenty", 20, ZoomDirection.zoomIn), ("Zoom out 50 percent", 50, .zoomOut)] {
            let effects = Effects(), engine = RepeatedCommands()
            let model = try model(effects, repetitions: engine)
            let before = Set(try journalEntries().map(\.id))
            XCTAssertTrue(model.commandFixtureFrame(phrase, reset: true, finalized: true))
            for _ in 0..<100 where engine.hasPendingWork { await Task.yield() }
            XCTAssertEqual(effects.zoomTargets, [], "\(phrase): no key for a percentage")
            XCTAssertEqual(effects.cues, [], "An unsupported exact target is not an admitted zoom attempt")
            let claims = try journalEntries().filter { !before.contains($0.id) }
            XCTAssertEqual(claims.map(\.phase), [.failedBeforeDispatch], "\(phrase): one root, nothing sent")
            XCTAssertEqual(claims.first?.target, "\(percent)%")
            XCTAssertEqual(model.desktopCommandStatus, DesktopCommands.zoomExactUnsupported(.percent(direction, percent), app: "Fixture"))
            XCTAssertFalse(engine.hasPendingWork)
            await model.notificationReplies.shutdown()
        }
        let effects = Effects(), engine = RepeatedCommands()
        let model = try model(effects, repetitions: engine)
        XCTAssertTrue(model.commandFixtureFrame("Zoom in", reset: true, finalized: true))
        for _ in 0..<100 where engine.hasPendingWork { await Task.yield() }
        XCTAssertEqual(effects.zoomTargets, [117], "Bare Zoom in keeps one native step")
        await model.notificationReplies.shutdown()
    }

    // OI-178/OI-186 (Chrome Zoom), through the real speech owner, scheduler, receipt and cue with
    // an inert Bridge. Ethan's example: from 125%, “Zoom in twenty” is 150%. — Claude Opus 5.5
    func testChromeZoomPercentSetsTheProportionalFactor() async throws {
        let effects = Effects(), engine = RepeatedCommands()
        effects.chrome = true
        let model = try model(effects, repetitions: engine)
        let before = Set(try journalEntries().map(\.id))
        XCTAssertTrue(model.commandFixtureFrame("Zoom in twenty", reset: true, finalized: true))
        for _ in 0..<20 where effects.tabZoom.inspects.isEmpty { await Task.yield() }
        XCTAssertEqual(effects.tabZoom.inspects.count, 1, "one read of the actual zoom")
        effects.tabZoom.replyInspect(factor: 1.25)
        XCTAssertEqual(effects.tabZoom.sets.first?["factor"] as? Double, 1.5)
        XCTAssertEqual(effects.tabZoom.sets.first?["expectedFactor"] as? Double, 1.25)
        effects.tabZoom.replySet()
        for _ in 0..<100 where engine.hasPendingWork { await Task.yield() }
        let claims = try journalEntries().filter { !before.contains($0.id) }
        XCTAssertEqual(claims.map(\.phase), [.confirmed])
        XCTAssertEqual(claims.first?.target, "20%")
        XCTAssertEqual(model.desktopCommandStatus, ChromeZoomWording.confirmed(1.5, changed: true))
        XCTAssertEqual(effects.zoomTargets, [], "never key presses for a percentage")
        XCTAssertEqual(effects.cues.count, 1, "one cue")
        await model.notificationReplies.shutdown()
    }

    func testRefusedAbsoluteZoomKeepsItsArgumentNeutralAndExplainsTheSkip() async throws {
        let effects = Effects(), engine = RepeatedCommands()
        effects.chrome = true
        let model = try model(effects, repetitions: engine)
        XCTAssertTrue(model.commandFixtureFrame("Set zoom twenty", reset: true, finalized: true))
        for _ in 0..<20 where effects.tabZoom.inspects.isEmpty { await Task.yield() }
        effects.tabZoom.replyInspect(factor: 1.25)
        for _ in 0..<100 where engine.hasPendingWork { await Task.yield() }
        XCTAssertEqual(effects.tabZoom.sets.count, 0)
        XCTAssertEqual(effects.cues, [])
        XCTAssertEqual(model.commandOutcomeHighlights.map(\.range), [0..<2], "Only the actual trigger is marked as skipped")
        XCTAssertTrue(try XCTUnwrap(model.lastCommandMessage).contains("outside 25% to 500%"))
        await model.notificationReplies.shutdown()
    }

    func testBrowserZoomCountsOffKeepsPercentagesAndOnlyOneNormalStep() async throws {
        let slot = PhraseSlot.zoomInPhrase.rawValue
        let previous = CommandRepetition.enabled(slot)
        CommandRepetition.setEnabled(false, command: slot)
        defer { CommandRepetition.setEnabled(previous, command: slot) }
        for (phrase, original, expected) in [("Zoom in three times", 1.25, 1.5), ("Zoom in twenty", 1.0, 1.2)] {
            let effects = Effects(), engine = RepeatedCommands()
            effects.chrome = true
            let model = try model(effects, repetitions: engine)
            XCTAssertTrue(model.commandFixtureFrame(phrase, reset: true, finalized: true))
            for _ in 0..<20 where effects.tabZoom.inspects.isEmpty { await Task.yield() }
            effects.tabZoom.replyInspect(factor: original)
            XCTAssertEqual(effects.tabZoom.sets.last?["factor"] as? Double, expected, phrase)
            effects.tabZoom.replySet()
            for _ in 0..<100 where engine.hasPendingWork { await Task.yield() }
            XCTAssertEqual(effects.tabZoom.sets.count, 1)
            XCTAssertEqual(effects.zoomTargets, [])
            XCTAssertEqual(effects.cues.count, 1)
            await model.notificationReplies.shutdown()
        }
    }

    func testChainedZoomReadsEachResultInSpokenOrder() async throws {
        let effects = Effects(), engine = RepeatedCommands()
        effects.chrome = true
        let model = try model(effects, repetitions: engine)
        XCTAssertTrue(model.commandFixtureFrame("Zoom in twenty zoom out twenty", reset: true, finalized: true))
        for _ in 0..<20 where effects.tabZoom.inspects.isEmpty { await Task.yield() }
        XCTAssertEqual(effects.tabZoom.inspects.count, 1, "second command cannot inspect the old factor")
        effects.tabZoom.replyInspect(factor: 1.25)
        XCTAssertEqual(effects.tabZoom.sets.last?["factor"] as? Double, 1.5)
        effects.tabZoom.replySet()
        for _ in 0..<30 where effects.tabZoom.inspects.count < 2 { await Task.yield() }
        XCTAssertEqual(effects.tabZoom.inspects.count, 2)
        effects.tabZoom.replyInspect(factor: 1.5)
        XCTAssertEqual(effects.tabZoom.sets.last?["factor"] as? Double, 1.2, "second percentage uses the first actual result")
        effects.tabZoom.replySet()
        for _ in 0..<100 where engine.hasPendingWork { await Task.yield() }
        XCTAssertEqual(effects.cues.count, 2)
        XCTAssertEqual(effects.zoomTargets, [])
        XCTAssertFalse(engine.hasPendingWork)
        await model.notificationReplies.shutdown()
    }

    // Streaming: “Zoom in” runs Chrome's own next step at once (100% → 110%); “twenty” then
    // re-targets the SAME root from the original 100% (→ 120%, not 110% × 1.2), and “twenty
    // five” corrects it (→ 125%), each with the confirmed successor and expectedFactor = the last
    // confirmed factor. One receipt, one cue, no keys, no silence wait. — Claude Opus 5.5
    func testChromeZoomStreamingNumberRetargetsFromTheOriginalFactor() async throws {
        let effects = Effects(), engine = RepeatedCommands()
        effects.chrome = true
        let model = try model(effects, repetitions: engine)
        let before = Set(try journalEntries().map(\.id))
        XCTAssertTrue(model.commandFixtureFrame("Zoom in", reset: true))
        for _ in 0..<20 where effects.tabZoom.inspects.isEmpty { await Task.yield() }
        effects.tabZoom.replyInspect(factor: 1)
        XCTAssertEqual(effects.tabZoom.sets.map { $0["factor"] as? Double }, [1.1])
        effects.tabZoom.replySet()
        let firstBinding = effects.tabZoom.sets[0]["providerBinding"] as? String
        XCTAssertTrue(model.commandFixtureFrame("Zoom in twenty"))
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(effects.tabZoom.sets.map { $0["factor"] as? Double }, [1.1, 1.2])
        XCTAssertEqual(effects.tabZoom.sets.last?["expectedFactor"] as? Double, 1.1)
        XCTAssertNotEqual(effects.tabZoom.sets.last?["providerBinding"] as? String, firstBinding, "the successor, not the consumed binding")
        effects.tabZoom.replySet()
        XCTAssertTrue(model.commandFixtureFrame("Zoom in twenty five", finalized: true))
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(effects.tabZoom.sets.map { $0["factor"] as? Double }, [1.1, 1.2, 1.25])
        effects.tabZoom.replySet()
        for _ in 0..<100 where engine.hasPendingWork { await Task.yield() }
        XCTAssertEqual(effects.tabZoom.inspects.count, 1, "one inspection for the occurrence; never a fresh baseline")
        let claims = try journalEntries().filter { !before.contains($0.id) }
        XCTAssertEqual(claims.map(\.phase), [.confirmed], "one root")
        XCTAssertEqual(effects.cues.count, 1, "one cue for the corrected command")
        XCTAssertEqual(effects.zoomTargets, [])
        await model.notificationReplies.shutdown()
    }

    // An uncertain or missing set reply is never retried and gives no authority for a revision.
    func testChromeZoomMissingReplyIsUnknownAndNeverRetried() async throws {
        let effects = Effects(), engine = RepeatedCommands()
        effects.chrome = true
        let model = try model(effects, repetitions: engine)
        let before = Set(try journalEntries().map(\.id))
        XCTAssertTrue(model.commandFixtureFrame("Zoom in twenty", reset: true))
        for _ in 0..<20 where effects.tabZoom.inspects.isEmpty { await Task.yield() }
        effects.tabZoom.replyInspect(factor: 1)
        XCTAssertEqual(effects.tabZoom.sets.count, 1)
        effects.zoomTimers.forEach { $0() }   // The set's reply never arrives.
        XCTAssertTrue(model.commandFixtureFrame("Zoom in thirty", finalized: true))
        for _ in 0..<100 where engine.hasPendingWork { await Task.yield() }
        XCTAssertEqual(effects.tabZoom.sets.count, 1, "no retry and no revision after an uncertain write")
        XCTAssertEqual(try journalEntries().filter { !before.contains($0.id) }.map(\.phase), [.unknown])
        XCTAssertEqual(effects.zoomTargets, [])
        await model.notificationReplies.shutdown()
    }

    // The Bridge refuses before any write (manual zoom, input, navigation…): nothing changed.
    func testChromeZoomRefusedBeforeWriteSendsNothingElse() async throws {
        let effects = Effects(), engine = RepeatedCommands()
        effects.chrome = true
        let model = try model(effects, repetitions: engine)
        let before = Set(try journalEntries().map(\.id))
        XCTAssertTrue(model.commandFixtureFrame("Zoom out 50 percent", reset: true, finalized: true))
        for _ in 0..<20 where effects.tabZoom.inspects.isEmpty { await Task.yield() }
        effects.tabZoom.replyInspect(factor: 2)
        XCTAssertEqual(effects.tabZoom.sets.first?["factor"] as? Double, 1)
        effects.tabZoom.replySet(state: "rejected", attempted: false)
        for _ in 0..<100 where engine.hasPendingWork { await Task.yield() }
        XCTAssertEqual(try journalEntries().filter { !before.contains($0.id) }.map(\.phase), [.failedBeforeDispatch])
        XCTAssertEqual(model.desktopCommandStatus, ChromeZoomWording.refused)
        XCTAssertEqual(effects.zoomTargets, [])
        await model.notificationReplies.shutdown()
    }

    // Out of Chrome's 25–500% range: refused with the real number, never clamped, never written.
    func testChromeZoomOutOfRangeIsRefusedWithoutAWrite() async throws {
        let effects = Effects(), engine = RepeatedCommands()
        effects.chrome = true
        let model = try model(effects, repetitions: engine)
        XCTAssertTrue(model.commandFixtureFrame("Zoom in four hundred", reset: true, finalized: true))
        for _ in 0..<20 where effects.tabZoom.inspects.isEmpty { await Task.yield() }
        effects.tabZoom.replyInspect(factor: 1.25)
        for _ in 0..<100 where engine.hasPendingWork { await Task.yield() }
        XCTAssertEqual(effects.tabZoom.sets.count, 0)
        XCTAssertEqual(model.desktopCommandStatus, ChromeZoomWording.outOfRange(625))
        await model.notificationReplies.shutdown()
    }

    // Absolute “Set zoom N” (and its bare “Zoom N” spelling) is exactly N%, never relative. From
    // 125%, “Set zoom one hundred fifty” is 150% with one receipt, one cue and no key presses;
    // “Zoom twenty” is 20%, outside Chrome's 25–500%, so it is refused with that number and
    // nothing is written (Ethan's own example). — Claude Opus 5.5
    func testChromeSetZoomIsExactAndRefusesOutOfRange() async throws {
        let effects = Effects(), engine = RepeatedCommands()
        effects.chrome = true
        let model = try model(effects, repetitions: engine)
        let before = Set(try journalEntries().map(\.id))
        XCTAssertTrue(model.commandFixtureFrame("Set zoom one hundred fifty", reset: true, finalized: true))
        for _ in 0..<20 where effects.tabZoom.inspects.isEmpty { await Task.yield() }
        XCTAssertEqual(effects.tabZoom.inspects.count, 1, "one read of the actual zoom")
        effects.tabZoom.replyInspect(factor: 1.25)
        XCTAssertEqual(effects.tabZoom.sets.map { $0["factor"] as? Double }, [1.5], "exactly 150%, not 125% × 1.5")
        XCTAssertEqual(effects.tabZoom.sets.first?["expectedFactor"] as? Double, 1.25)
        effects.tabZoom.replySet()
        for _ in 0..<100 where engine.hasPendingWork { await Task.yield() }
        let claims = try journalEntries().filter { !before.contains($0.id) }
        XCTAssertEqual(claims.map(\.phase), [.confirmed])
        XCTAssertEqual(claims.first?.action, PhraseSlot.setZoomPhrase.rawValue)
        XCTAssertEqual(claims.first?.target, "150%")
        XCTAssertEqual(model.desktopCommandStatus, ChromeZoomWording.confirmed(1.5, changed: true))
        XCTAssertEqual(effects.cues.count, 1, "one cue")

        XCTAssertTrue(model.commandFixtureFrame("Zoom twenty", reset: true, finalized: true))
        for _ in 0..<20 where effects.tabZoom.inspects.count < 2 { await Task.yield() }
        if effects.tabZoom.inspects.count == 2 { effects.tabZoom.replyInspect(factor: 1.5) }
        for _ in 0..<100 where engine.hasPendingWork { await Task.yield() }
        XCTAssertEqual(effects.tabZoom.sets.count, 1, "no write for 20%")
        XCTAssertEqual(model.desktopCommandStatus, ChromeZoomWording.outOfRange(20))
        XCTAssertEqual(effects.zoomTargets, [], "never key presses for an exact zoom")
        await model.notificationReplies.shutdown()
    }

    // Without Bridge support (an older peer, or no reply) an unnumbered step still works with the
    // normal shortcut; an exact amount refuses truthfully. After a silent Bridge, later steps use
    // the shortcut at once. — Claude Opus 5.5
    func testChromeZoomWithoutBridgeSupportKeepsUnnumberedStepsUseful() async throws {
        let effects = Effects(), engine = RepeatedCommands()
        effects.chrome = true
        let model = try model(effects, repetitions: engine)
        XCTAssertTrue(model.commandFixtureFrame("Zoom in", reset: true, finalized: true))
        for _ in 0..<20 where effects.tabZoom.inspects.isEmpty { await Task.yield() }
        XCTAssertEqual(effects.tabZoom.inspects.count, 1)
        effects.tabZoom.replyInspect(factor: 1, capabilities: ["tabZoomV1", "hostTabZoomV1"])   // Partial upgrade.
        for _ in 0..<100 where engine.hasPendingWork { await Task.yield() }
        XCTAssertEqual(effects.zoomTargets, [117], "one native step after the Bridge refused before any write")
        XCTAssertEqual(effects.tabZoom.sets.count, 0)
        XCTAssertTrue(model.commandFixtureFrame("Zoom out", reset: true, finalized: true))
        for _ in 0..<20 where effects.tabZoom.inspects.count < 2 { await Task.yield() }
        XCTAssertEqual(effects.tabZoom.inspects.count, 2, "a later occurrence rechecks the actual provider")
        effects.tabZoom.replyInspect(factor: 1, capabilities: ["tabZoomV1"])
        for _ in 0..<100 where engine.hasPendingWork { await Task.yield() }
        XCTAssertEqual(effects.zoomTargets, [117, 117])
        XCTAssertTrue(model.commandFixtureFrame("Zoom in twenty", reset: true, finalized: true))
        for _ in 0..<20 where effects.tabZoom.inspects.count < 3 { await Task.yield() }
        XCTAssertEqual(effects.tabZoom.inspects.count, 3, "an exact amount still asks")
        for _ in 0..<20 where effects.tabZoom.inspects.isEmpty { await Task.yield() }
        effects.tabZoom.replyInspect(factor: 1, capabilities: ["tabZoomV1"])
        for _ in 0..<100 where engine.hasPendingWork { await Task.yield() }
        XCTAssertEqual(model.desktopCommandStatus, ChromeZoomWording.unavailable(.percent(.zoomIn, 20)))
        XCTAssertEqual(effects.zoomTargets, [117, 117], "never key presses for a percentage")
        await model.notificationReplies.shutdown()
    }

    func testZoomQueueCompletesFirstShowChatStep() async throws {
        let effects = Effects(), engine = RepeatedCommands()
        let model = try model(effects, repetitions: engine)
        var preparations = 0
        model.commandFixtureRefuseChat = { preparations += 1 }
        let before = Set(try journalEntries().map(\.id))
        // Keep the earlier repeated operation in flight while a distinct utterance finalizes.
        XCTAssertTrue(model.commandFixtureFrame("Zoom out three times", reset: true, finalized: true)) // OI-178: “times” repeats
        XCTAssertTrue(engine.hasPendingWork)
        XCTAssertTrue(model.commandFixtureFrame("Show chat Purple Lantern", finalized: true))
        XCTAssertEqual(preparations, 0)
        for _ in 0..<100 where engine.hasPendingWork { await Task.yield() }
        XCTAssertEqual(effects.zoomTargets, [117, 117, 117])
        let claims = try journalEntries().filter { !before.contains($0.id) && $0.action == PhraseSlot.showChatPhrase.rawValue }
        XCTAssertEqual(claims.count, 1)
        XCTAssertEqual(claims.first?.phase, .failedBeforeDispatch)
        XCTAssertEqual(preparations, 1)
        XCTAssertFalse(effects.cues.contains(PhraseSlot.showChatPhrase.cue.rawValue))
        XCTAssertFalse(engine.attemptStarted(root: try XCTUnwrap(claims.first?.id)))
        XCTAssertFalse(engine.hasPendingWork)
        await model.notificationReplies.shutdown()
    }

    func testShowChatCueNeedsOneResolvedTitle() async throws {
        for count in 0...2 {
            let effects = Effects(), engine = RepeatedCommands()
            let model = try model(effects, repetitions: engine)
            let before = Set(try journalEntries().map(\.id))
            let title = "Purple Lantern"
            let entries = (0..<count).map { _ in ChatTitleCatalogue.Entry(id: UUID(), title: title, pin: .pinned) }
            var lookups = 0
            model.commandFixtureRefuseChat = {
                XCTAssertTrue(effects.cues.isEmpty)
                lookups += 1
            }
            model.commandFixtureChatSnapshot = .init(entries: entries, pid: 123, launched: Date(), input: [0])
            XCTAssertTrue(model.commandFixtureFrame("Show chat Purple Lantern", reset: true, finalized: true))
            for _ in 0..<200 where engine.hasPendingWork { await Task.yield() }
            let entry = try XCTUnwrap(try journalEntries().first { !before.contains($0.id) && $0.action == PhraseSlot.showChatPhrase.rawValue })
            XCTAssertEqual(lookups, 1)
            XCTAssertEqual(engine.attemptStarted(root: entry.id), count == 1)
            XCTAssertEqual(entry.phase, count == 1 ? .submitted : .failedBeforeDispatch)
            XCTAssertEqual(model.commandFixtureChatAttempts, count == 1 ? entries.map(\.id) : [])
            XCTAssertEqual(effects.cues, count == 1 ? [PhraseSlot.showChatPhrase.cue.rawValue] : [])
            if count == 1 { XCTAssertEqual(entry.target, entries[0].id.uuidString.lowercased()) }
            else { XCTAssertTrue(model.lastCommandMessage?.contains("couldn’t identify one matching chat") == true) }
            XCTAssertFalse(engine.hasPendingWork)
            await model.notificationReplies.shutdown()
        }
    }

    private func journalEntries() throws -> [SpokenCommandJournal.Entry] {
        let file = AppPaths.support.appendingPathComponent("CommandReceipts/recent.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return try JSONDecoder().decode([SpokenCommandJournal.Entry].self, from: Data(contentsOf: file))
    }
    func testMissingTargetRefusesBeforeStartForZoomAndHistory() async throws {
        let effects = Effects(), engine = RepeatedCommands()
        let model = try model(effects, repetitions: engine)
        effects.hasTarget = false
        let before = Set(try journalEntries().map(\.id))
        XCTAssertTrue(model.commandFixtureFrame("Zoom in", reset: true, finalized: true))
        XCTAssertTrue(model.commandFixtureFrame("Go forward", reset: true, finalized: true))
        let entries = try journalEntries().filter { !before.contains($0.id) }
        XCTAssertEqual(entries.map(\.action), [PhraseSlot.zoomInPhrase.rawValue, PhraseSlot.forwardPhrase.rawValue])
        XCTAssertEqual(entries.map(\.phase), [.superseded, .failedBeforeDispatch])
        XCTAssertTrue(effects.zoomTargets.isEmpty && effects.buttons.isEmpty && effects.cues.isEmpty)
        XCTAssertEqual(model.lastCommandMessage, "Heard \(PhraseSlot.forwardPhrase.settingsTitle), but didn’t run because Hey Mac couldn’t identify the active app.")
        XCTAssertEqual(model.commandOutcomeHighlights.count, 1, "The second document cannot retain the first refusal")
        XCTAssertFalse(engine.hasPendingWork)
        await model.notificationReplies.shutdown()
    }

    // Use the real journal acquisition and immediate media owner. Advancing the injected
    // permission clock inside the journal makes expiry deterministic, without holding a lock,
    // waiting or touching any system media session. Found and fixed by GPT-6.2 Astra.
    func testExpiryDuringReservationCannotDispatchAndReportsActualReason() async throws {
        let effects = Effects(), engine = RepeatedCommands()
        let directory = AppPaths.support.appendingPathComponent("expiry-" + UUID().uuidString)
        var expired = false
        engine.clock = { expired ? .greatestFiniteMagnitude : 0 }
        var journal = SpokenCommandJournal(directory: directory)
        journal.now = { expired = true; return Date().timeIntervalSince1970 }
        let model = try model(effects, repetitions: engine, journal: journal)
        defer { try? FileManager.default.removeItem(at: directory) }
        // Seed a private entry so the journal's age check must run during begin itself.
        _ = try journal.begin("fixture", target: "", session: nil, at: Date().timeIntervalSince1970)
        expired = false
        let detail = model.lastCommandDetail
        let captured = Diagnostics.now
        XCTAssertTrue(model.commandFixtureFrame("Pause music", reset: true, capturedAt: captured, liveDeadline: captured + 2))
        XCTAssertTrue(expired)
        XCTAssertEqual(effects.mediaPairs, 0)
        XCTAssertTrue(effects.cues.isEmpty)
        XCTAssertTrue(model.lastCommandMessage?.contains("came too late") == true)
        XCTAssertEqual(model.lastCommandDetail, detail)
        XCTAssertFalse(engine.hasPendingWork)
        let entries = try JSONDecoder().decode([SpokenCommandJournal.Entry].self,
            from: Data(contentsOf: directory.appendingPathComponent("recent.json")))
        XCTAssertEqual(entries.filter { $0.action == PhraseSlot.pauseMusicPhrase.rawValue }.map(\.phase), [.failedBeforeDispatch])
        await model.notificationReplies.shutdown()
    }

    func testLostFinalJournalEntryCannotLeaveRunningOrClaimSent() async throws {
        let effects = Effects(), engine = RepeatedCommands()
        let directory = AppPaths.support.appendingPathComponent("eviction-" + UUID().uuidString)
        var evict = false
        var journal = SpokenCommandJournal(directory: directory)
        journal.now = { Date().timeIntervalSince1970 + (evict ? 3600 : 0) }
        let model = try model(effects, repetitions: engine, journal: journal)
        defer { try? FileManager.default.removeItem(at: directory) }
        let title = PhraseSlot.pauseMusicPhrase.settingsTitle
        effects.onMediaPair = { [weak model] in
            XCTAssertEqual(model?.lastCommandMessage, title + " · Running")
            evict = true
        }
        XCTAssertTrue(model.commandFixtureFrame("Pause music", reset: true))
        XCTAssertEqual(effects.mediaPairs, 1)
        XCTAssertEqual(effects.cues, ["MusicPause"])
        XCTAssertFalse(engine.hasPendingWork)
        XCTAssertEqual(model.lastCommandMessage, title + " · Result unconfirmed")
        XCTAssertNil(model.lastCommandDetail)
        await model.notificationReplies.shutdown()
    }

    func testExpiredSilenceIsReportedWithoutDispatchAndFreshNextPhraseStillRuns() async throws {
        let effects = Effects(), model = try model(effects, allowAudio: true)
        let before = Set(try journalEntries().map(\.id)), now = Diagnostics.now
        XCTAssertTrue(model.commandFixtureFrame("Shut up", reset: true, capturedAt: now - 3, liveDeadline: now - 1))
        let failed = try journalEntries().filter { !before.contains($0.id) && $0.action == VoiceAudioAction.silenceSpeakers.rawValue }
        XCTAssertEqual(failed.count, 1); XCTAssertEqual(failed.first?.phase, .failedBeforeDispatch)
        XCTAssertTrue(model.lastCommandMessage?.hasSuffix("but didn’t run because it came too late.") == true)
        XCTAssertNil(model.lastCommandDetail)
        let visible = PhraseHighlights.Cache().runs(in: model.transcript, patterns: model.phrasePatterns,
            accepted: model.commandOutcomeHighlights, commandPrefix: model.transcriptCommandPrefix)
        XCTAssertEqual(visible.filter(\.skipped).map(\.text), ["Shut up"])
        XCTAssertTrue(effects.voiceCommands.isEmpty); XCTAssertTrue(effects.cues.isEmpty)
        for _ in 0..<200 where model.busy { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(model.commandFixtureFrame("Shut up", capturedAt: Diagnostics.now, liveDeadline: Diagnostics.now + 2))
        XCTAssertTrue(effects.voiceCommands.isEmpty, "The already-consumed stale occurrence cannot replay when its clock changes")
        XCTAssertEqual(try journalEntries().filter { !before.contains($0.id) }.count, 1)
        XCTAssertTrue(model.commandFixtureFrame("Shut up", reset: true, capturedAt: Diagnostics.now, liveDeadline: Diagnostics.now + 2))
        for _ in 0..<200 where model.busy { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(effects.voiceCommands, [VoiceBridge.outputMuteCommand])
        let all = try journalEntries().filter { !before.contains($0.id) && $0.action == VoiceAudioAction.silenceSpeakers.rawValue }
        XCTAssertEqual(all.count, 2); XCTAssertEqual(all.filter { $0.phase == .submitted }.count, 1)
        XCTAssertTrue(model.lastCommandMessage?.contains("Sent") == true)
        await model.notificationReplies.shutdown()
    }

    func testFirstOpeningShowsLiveTranscriptionWithoutQuietOrDuplicateCallback() async throws {
        for timed in [false, true] {
            let effects = Effects(), model = try model(effects)
            let before = Set(try journalEntries().map(\.id))
            let opening = "Hello chat show live transcription. Hello chat"
            let spans = timed ? PhraseMatcher.words(opening).enumerated().map {
                (word: $0.element, start: Double($0.offset) * 0.08, end: Double($0.offset) * 0.08 + 0.07)
            } : []
            XCTAssertTrue(model.commandFixtureFrame(opening, reset: true, timings: spans))
            XCTAssertEqual(effects.homeShows, 1)
            XCTAssertEqual(model.homeRevealRequest?.section, .liveTranscription)
            let sent = try journalEntries().filter { !before.contains($0.id) && $0.action == PhraseSlot.showTranscriptionPhrase.rawValue }
            XCTAssertEqual(sent.count, 1); XCTAssertEqual(sent.first?.phase, .submitted)
            let cue = PhraseSlot.showTranscriptionPhrase.cue.rawValue
            XCTAssertEqual(effects.cues.filter { $0 == cue }.count, 1)
            XCTAssertTrue(effects.cues.allSatisfy { $0 == cue || $0 == PhraseSlot.wakePhrase.cue.rawValue }, "A later distinct Wake retains its own established behavior")
            XCTAssertTrue(model.commandFixtureFrame(opening, timings: spans))
            XCTAssertEqual(effects.homeShows, 1); XCTAssertEqual(effects.cues.filter { $0 == cue }.count, 1)
            await model.notificationReplies.shutdown()
        }
    }
    func testRapidDifferentCommandsRunFromSuccessiveFramesWithoutSilentCooldown() async throws {
        let effects = Effects(), model = try model(effects)
        for (index, text) in ["Hello chat show live transcription", "Hello chat show live transcription go forward",
                              "Hello chat show live transcription go forward next track"].enumerated() {
            XCTAssertTrue(model.commandFixtureFrame(text, reset: index == 0))
            XCTAssertEqual(effects.homeShows, 1)
            XCTAssertEqual(effects.buttons.count, min(index, 1))
            XCTAssertEqual(effects.mediaPairs, index == 2 ? 1 : 0)
            XCTAssertEqual(effects.cues.count, index + 1)
            XCTAssertTrue(model.commandFixtureFrame(text))
            XCTAssertEqual(effects.cues.count, index + 1)
        }
        XCTAssertEqual(effects.buttons, [4])
        XCTAssertEqual(effects.cues, [PhraseSlot.showTranscriptionPhrase.cue.rawValue, "Forward", "NextTrack"])
        await model.notificationReplies.shutdown()
    }
    func testCoalescedDifferentCommandsAndLiteralMentionsAreEachAdmittedOnce() async throws {
        let effects = Effects(), model = try model(effects)
        let text = "Hello chat show live transcription go forward next track"
        XCTAssertTrue(model.commandFixtureFrame(text, reset: true))
        XCTAssertEqual(effects.homeShows, 1); XCTAssertEqual(effects.buttons, [4]); XCTAssertEqual(effects.mediaPairs, 1)
        XCTAssertEqual(effects.cues.count, 3)
        XCTAssertTrue(model.commandFixtureFrame(text))
        XCTAssertEqual(effects.cues.count, 3)
        // Each reset is a distinct literal occurrence, including the quoted/negated forms.
        // The revision of each occurrence still cannot replay it. — GPT-6.1 Sol
        for (index, mention) in ["I said hello chat show live transcription", "don't hello chat show live transcription"].enumerated() {
            XCTAssertTrue(model.commandFixtureFrame(mention, reset: true))
            XCTAssertEqual(effects.homeShows, index + 2)
            XCTAssertEqual(effects.cues.filter { $0 == PhraseSlot.showTranscriptionPhrase.cue.rawValue }.count, index + 2)
            XCTAssertEqual(effects.buttons, [4]); XCTAssertEqual(effects.mediaPairs, 1)
            XCTAssertTrue(model.commandFixtureFrame(mention))
            XCTAssertEqual(effects.homeShows, index + 2)
        }
        model.setCommandEnabled(false, command: try XCTUnwrap(HomeCommand.containing(.showTranscriptionPhrase)))
        XCTAssertTrue(model.commandFixtureFrame("Hello chat show live transcription", reset: true))
        XCTAssertEqual(effects.homeShows, 3, "Disabled transcription still cannot run")
        model.setCommandEnabled(true, command: try XCTUnwrap(HomeCommand.containing(.showTranscriptionPhrase)))
        await model.notificationReplies.shutdown()
    }
    func testRepeatCountDoesNotSwallowTheFollowingDifferentCommandOrReorderItsEffects() async throws {
        let effects = Effects(), model = try model(effects)
        let text = "Go forward two times show live transcription"
        XCTAssertTrue(model.commandFixtureFrame(text, reset: true))
        for _ in 0..<200 where effects.homeShows == 0 { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(effects.buttons, [4, 4]); XCTAssertEqual(effects.homeShows, 1)
        XCTAssertEqual(effects.events, ["Forward", "Forward", "Home"])
        XCTAssertEqual(effects.cues, ["Forward", PhraseSlot.showTranscriptionPhrase.cue.rawValue])
        XCTAssertTrue(model.commandFixtureFrame(text))
        XCTAssertEqual(effects.events.count, 3)
        await model.notificationReplies.shutdown()
    }
    func testArchivedPrefixTraversesSpeechReceiptMouseAndCueOncePerOccurrence() async throws {
        for timed in [false, true] {
            let effects = Effects(), model = try model(effects)
            for (index, text) in ["Go back,", "Go back, go forth,", "Go back, go forth, go forward."].enumerated() {
                let spans = timed ? PhraseMatcher.words(text).enumerated().map { (word: $0.element, start: Double($0.offset) * 0.1, end: Double($0.offset) * 0.1 + 0.08) } : []
                XCTAssertTrue(model.commandFixtureFrame(text, reset: index == 0, timings: spans))
                if index == 0 {
                    XCTAssertTrue(effects.buttons.isEmpty, "Bare Go back is still a prefix of the fixed rewind commands")
                    XCTAssertTrue(effects.cues.isEmpty, "An unresolved prefix has not started")
                    XCTAssertTrue(model.commandFixtureFrame(text, timings: spans, finalized: true))
                }
                XCTAssertEqual(effects.buttons.count, index + 1)
                XCTAssertEqual(effects.cues.count, index + 1)
                XCTAssertTrue(model.lastCommandMessage?.contains(index == 0 ? "Back" : "Forward") == true)
                XCTAssertTrue(model.lastCommandMessage?.contains("Sent") == true)
                XCTAssertTrue(model.commandFixtureFrame(text, timings: spans))
                XCTAssertEqual(effects.buttons.count, index + 1, "Repeated callback cannot replay an occurrence")
            }
            XCTAssertEqual(effects.buttons, [3, 4, 4]); XCTAssertEqual(effects.cues, ["Back", "Forward", "Forward"])
            await model.notificationReplies.shutdown()
        }
    }
    func testCoalescedLiteralCommandsKeepTargetSoundAndListeningGuards() async throws {
        let effects = Effects(), model = try model(effects)
        XCTAssertTrue(model.commandFixtureFrame("Go back, go forth, go forward.", reset: true))
        XCTAssertEqual(effects.buttons, [3, 4, 4]); XCTAssertEqual(effects.cues, ["Back", "Forward", "Forward"])
        for (index, text) in ["I said go back, go forward", "don't go back, go forward", "Go back with the plan, go forward"].enumerated() {
            XCTAssertTrue(model.commandFixtureFrame(text, reset: true))
            let total = 3 + (index + 1) * 2
            XCTAssertEqual(effects.buttons.count, total); XCTAssertEqual(effects.cues.count, total)
            XCTAssertTrue(model.commandFixtureFrame(text))
            XCTAssertEqual(effects.buttons.count, total, "A revised literal occurrence cannot replay")
            XCTAssertEqual(effects.cues.count, total)
        }
        effects.allowTarget = false
        XCTAssertTrue(model.commandFixtureFrame("Go forward", reset: true))
        // OI194 (supersedes the success-time cue): the accepted request started, so its cue
        // played once; the refused reveal is its visible result, and no button was sent.
        XCTAssertEqual(effects.buttons.count, 9); XCTAssertEqual(effects.cues.count, 10)
        XCTAssertEqual(model.lastCommandMessage, PhraseSlot.forwardPhrase.settingsTitle + " · Couldn’t run")
        effects.allowTarget = true
        UserDefaults.standard.set(false, forKey: "soundEffects")
        XCTAssertTrue(model.commandFixtureFrame("Go forward", reset: true))
        XCTAssertEqual(effects.buttons.count, 10); XCTAssertEqual(effects.cues.count, 10, "Saved sound-off is preserved")
        XCTAssertEqual(model.lastCommandMessage, PhraseSlot.forwardPhrase.settingsTitle + " · Sent", "Result publication does not depend on sound settings")
        XCTAssertTrue(model.commandFixtureFrame("Go back", reset: true, enabled: false))
        XCTAssertEqual(effects.buttons.count, 10, "Listening-off cannot dispatch")
        await model.notificationReplies.shutdown()
    }
    func testMusicDirectionPlayDoesNotPauseAlreadyPlayingTrack() async throws {
        let effects = Effects(), model = try model(effects)
        var playing = true
        model.musicPlaybackRead = { _ in MusicPlayback(pid: 18, launch: 45, playing: playing, track: "track-b") }
        effects.onMediaPair = { playing.toggle() }
        XCTAssertTrue(model.commandFixtureFrame("Play music", reset: true))
        for _ in 0..<100 where model.lastCommandMessage?.contains("Confirmed") != true {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(playing)
        XCTAssertEqual(effects.mediaPairs, 0, "Play on a running player must not send Play/Pause")
        XCTAssertTrue(model.lastCommandMessage?.contains("Confirmed") == true)
        await model.notificationReplies.shutdown()
    }

    func testMusicDirectionSkipThenPlayDoesNotPauseTheNewSong() async throws {
        let effects = Effects(), model = try model(effects)
        var reads = 0
        model.musicPlaybackRead = { includeTrack in
            reads += 1
            return MusicPlayback(pid: 18, launch: 45, playing: true,
                                 track: includeTrack ? (reads == 1 ? "old" : "new") : nil)
        }
        XCTAssertTrue(model.commandFixtureFrame("Next track", reset: true))
        for _ in 0..<200 where model.lastCommandMessage?.contains("Confirmed") != true {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(effects.mediaPairs, 1)
        XCTAssertTrue(model.lastCommandMessage?.contains("Confirmed") == true)
        XCTAssertTrue(model.commandFixtureFrame("Play music", reset: true))
        for _ in 0..<100 where reads < 3 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(reads, 3)
        XCTAssertEqual(effects.mediaPairs, 1)
        XCTAssertEqual(effects.cues, ["NextTrack", "MusicPlay"])
        await model.notificationReplies.shutdown()
    }

    func testMusicDirectionMissingPlayerKeepsOneMacKeyAndChainOrder() async throws {
        let effects = Effects(), model = try model(effects)
        var requestedTrack = [Bool]()
        model.musicPlaybackRead = { track in
            requestedTrack.append(track)
            await Task.yield()
            return nil
        }
        var toggleOrder = [Int]()
        effects.onMediaPair = { toggleOrder.append(effects.mediaPairs) }
        XCTAssertTrue(model.commandFixtureFrame("Play music. Next track. Pause music.", reset: true))
        for _ in 0..<200 where effects.mediaPairs < 3 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(effects.mediaPairs, 3)
        XCTAssertEqual(toggleOrder, [1, 3])
        XCTAssertEqual(requestedTrack, [false, true])
        XCTAssertTrue(model.commandFixtureFrame("Play music. Next track. Pause music."))
        XCTAssertEqual(effects.mediaPairs, 3)
        await model.notificationReplies.shutdown()
    }

    func testMusicDirectionReadbackDistinguishesStoppedFromUnchangedAndReplaced() async {
        func sample(_ name: String, playing: Bool = true, launch: UInt64 = 45) -> MusicPlayback {
            MusicPlayback(pid: 18, launch: launch, playing: playing, track: name)
        }
        let initial = sample("old")
        for (after, expected) in [(initial, MusicPlayback.Next.unchanged),
                                  (sample("new", playing: false), .paused),
                                  (sample("new", launch: 50), .unverified),
                                  (sample("new"), .advanced)] {
            let result = await initial.verifyNext(read: { _ in after }, delays: [0, 0])
            XCTAssertEqual(result, expected)
        }
        var index = 0
        let result = await initial.verifyNext(read: { _ in
            index += 1
            return sample("new", playing: index == 2)
        }, delays: [0, 0])
        XCTAssertEqual(result, .advanced)
    }

    func testMusicDirectionExpiredDuringReadDoesNotSendAnything() async throws {
        let effects = Effects(), engine = RepeatedCommands()
        var expired = false
        engine.clock = { expired ? .greatestFiniteMagnitude : 0 }
        let model = try model(effects, repetitions: engine)
        model.musicPlaybackRead = { _ in expired = true; return nil }
        let now = Diagnostics.now
        XCTAssertTrue(model.commandFixtureFrame("Play music", reset: true, capturedAt: now, liveDeadline: now + 2))
        for _ in 0..<100 where engine.hasPendingWork { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(expired)
        XCTAssertEqual(effects.mediaPairs, 0)
        XCTAssertTrue(model.lastCommandMessage?.contains("came too late") == true)
        XCTAssertFalse(engine.hasPendingWork)
        await model.notificationReplies.shutdown()
    }

    func testMusicDirectionPausedThenPlayingSendsOnce() async throws {
        let effects = Effects(), model = try model(effects)
        var playing = false
        var reads = 0
        model.musicPlaybackRead = { _ in
            reads += 1
            return MusicPlayback(pid: 18, launch: 45, playing: playing, track: nil)
        }
        effects.onMediaPair = { playing.toggle() }
        XCTAssertTrue(model.commandFixtureFrame("Play music. Play music.", reset: true))
        for _ in 0..<100 where reads < 2 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(playing)
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(effects.mediaPairs, 1)
        await model.notificationReplies.shutdown()
    }

    func testCoalescedNextTrackAndMusicUseAllActualCallerOccurrences() async throws {
        let effects = Effects(), model = try model(effects)
        XCTAssertTrue(model.commandFixtureFrame("Next track. Next track.", reset: true))
        XCTAssertEqual(effects.mediaPairs, 2); XCTAssertEqual(effects.cues, ["NextTrack", "NextTrack"])
        XCTAssertTrue(model.commandFixtureFrame("Next track. Next track."))
        XCTAssertEqual(effects.mediaPairs, 2)
        XCTAssertTrue(model.commandFixtureFrame("Pause music. Play music.", reset: true))
        XCTAssertEqual(effects.mediaPairs, 4); XCTAssertEqual(effects.cues.suffix(2), ["MusicPause", "MusicPlay"])
        await model.notificationReplies.shutdown()
    }
    func testForwardRepeatKeepsOneCueAndDisabledCommandsStaySilent() async throws {
        let effects = Effects(), model = try model(effects)
        XCTAssertTrue(model.commandFixtureFrame("Go forward two times", reset: true))
        for _ in 0..<200 where effects.buttons.count < 2 { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(effects.buttons, [4, 4]); XCTAssertEqual(effects.cues, ["Forward"])
        model.setCommandEnabled(false, command: try XCTUnwrap(HomeCommand.containing(.forwardPhrase)))
        XCTAssertTrue(model.commandFixtureFrame("Go forward", reset: true))
        XCTAssertEqual(effects.buttons, [4, 4]); XCTAssertEqual(effects.cues, ["Forward"])
        model.setCommandEnabled(true, command: try XCTUnwrap(HomeCommand.containing(.forwardPhrase)))
        await model.notificationReplies.shutdown()
    }
    func testConfiguredPriorCommandCannotPoisonLaterHesitation() async throws {
        let effects = Effects(), model = try model(effects)
        let original = model.nextTrackPhrase
        defer { model.nextTrackPhrase = original }
        model.nextTrackPhrase = "Say next"
        XCTAssertTrue(model.commandFixtureFrame("Say next, um go forward", reset: true))
        XCTAssertEqual(effects.mediaPairs, 1); XCTAssertEqual(effects.buttons, [4])
        XCTAssertEqual(effects.cues, ["NextTrack", "Forward"])
        XCTAssertTrue(model.commandFixtureFrame("I said um go forward", reset: true))
        XCTAssertEqual(effects.buttons, [4, 4]); XCTAssertEqual(effects.cues, ["NextTrack", "Forward", "Forward"])
        XCTAssertTrue(model.commandFixtureFrame("I said um go forward"))
        XCTAssertEqual(effects.buttons, [4, 4], "The same recognition revision cannot replay")
        XCTAssertEqual(effects.mediaPairs, 1)
        await model.notificationReplies.shutdown()
    }
}
#endif
