// Exercise the real app coordinator with fixture origins, a simulated clock and injected delivery; never capture or queue live speech. — GPT-6.1 Sol
import Foundation
import CryptoKit
import AppKit
import SQLite3
import XCTest
import SwiftUI
@testable import HelloChat

@MainActor final class NotificationReplyIntegrationTests: XCTestCase {
    // Reproduce the real origin-change -> audio-start -> spoken-stop order with
    // the production file observer and no live audio/Voice ports. — GPT-6.1 Sol
    func testStaleReplyOriginRetainsOnlyItsNegotiatedSpeechDismissal() async throws {
        for beforeAudio in [true, false] {
            for phrase in ["Shut up", "Go away", "Be quiet"] {
                let f = try fixture(), m = f.coordinator, event = UUID()
                m.commandForms = { .init(stopSpeakingSpellings: ["Go away", "Be quiet"]) }
                _ = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
                    spokenText: "Original notification remains visible.", manualFinish: true, stopSpeaking: true)
                if !beforeAudio {
                    f.clock.time = 100.1
                    _ = try m.audioStarted(event: event, instance: m.instance, uptime: f.clock.time, wall: f.clock.wallBase + f.clock.time)
                }
                let handle = try FileHandle(forWritingTo: f.origin.rollout)
                try handle.seekToEnd()
                try handle.write(contentsOf: Data("{\"type\":\"event_msg\",\"payload\":{\"type\":\"user_message\",\"message\":\"newer fixture input\"}}\n".utf8))
                try handle.close()
                for _ in 0..<200 {
                    if try m.status(event: event, instance: m.instance)["interruptionReason"] as? String == "originStale" { break }
                    try await Task.sleep(for: .milliseconds(10))
                }
                let stale = try m.status(event: event, instance: m.instance)
                XCTAssertEqual(stale["interruptionReason"] as? String, "originStale")
                XCTAssertEqual(stale["phase"] as? String, beforeAudio ? "preparing" : "announcing")
                XCTAssertEqual(stale["canSayReply"] as? Bool, false)
                XCTAssertTrue(m.interceptsSpeech, "The same notification still owns dismissal before ambient Voice")
                XCTAssertEqual(m.lifecycleCounts.watchers, 0, "A rejected reply origin needs no further watch")
                if beforeAudio {
                    f.clock.time = 100.2
                    _ = try m.audioStarted(event: event, instance: m.instance, uptime: f.clock.time, wall: f.clock.wallBase + f.clock.time)
                }
                f.clock.time = 101
                m.recognized(.init(batch: UUID(), text: "Reply", words: [.init(text: "reply", start: 100.5, end: 100.7)], stableWords: 1))
                m.beginTyping(event: event)
                XCTAssertFalse(m.isComposing, "Loss of reply permission must never be repaired by dismissal ownership")
                m.currentReadiness = { .voiceActive }
                m.currentDismissalReadiness = { .ready }
                f.clock.time = 102
                m.recognized(.init(batch: UUID(), text: phrase, words: phrase.lowercased().split(separator: " ").enumerated().map {
                    .init(text: String($0.element), start: 101.2 + Double($0.offset) * 0.2, end: 101.3 + Double($0.offset) * 0.2)
                }, stableWords: 2))
                let stopped = try m.status(event: event, instance: m.instance)
                XCTAssertEqual(stopped["reason"] as? String, "user-stop-speaking")
                XCTAssertEqual(stopped["releaseRequested"] as? Bool, true)
                XCTAssertEqual(stopped["canSayReply"] as? Bool, false)
                XCTAssertFalse(m.interceptsSpeech)
                XCTAssertNil(m.presentedChatEvent)
                XCTAssertEqual(f.calls.count, 0, "No stale Reply, Voice action or replay is dispatched")
                await m.shutdown()
            }
        }
    }

    func testUnavailableReplyOriginCanPrepareOnlyNegotiatedSpeechDismissal() async throws {
        for negotiated in [false, true] {
            let f = try fixture(), m = f.coordinator, event = UUID()
            m.captureOrigin = { _, _, _ in throw NotificationReplyOrigin.Failure.originStale }
            let prepared = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
                spokenText: "Original notification.", manualFinish: true, stopSpeaking: negotiated)
            XCTAssertEqual(prepared["phase"] as? String, negotiated ? "preparing" : "unavailable")
            if negotiated {
                XCTAssertEqual(prepared["canSayReply"] as? Bool, false)
                XCTAssertEqual(prepared["interruptionReason"] as? String, "originStale")
                m.dismiss(event: event)
                XCTAssertEqual(try m.status(event: event, instance: m.instance)["reason"] as? String, "user-stop-speaking")
            }
            XCTAssertEqual(f.calls.count, 0)
            await m.shutdown()
        }
    }

    func testOriginDismissalRetentionStillLosesCaptureAndSetupAtOriginalBounds() async throws {
        for cause in ["capture", "setup-expired"] {
            let f = try fixture(), m = f.coordinator, event = UUID()
            m.captureOrigin = { _, _, _ in throw NotificationReplyOrigin.Failure.originStale }
            _ = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
                spokenText: "Original notification.", manualFinish: true, stopSpeaking: true)
            if cause == "capture" { m.currentReadiness = { .listenerUnavailable } }
            else { f.clock.time = 281 }
            m.checkBounds()
            XCTAssertFalse(m.interceptsSpeech)
            XCTAssertNotEqual(try m.status(event: event, instance: m.instance)["reason"] as? String, "user-stop-speaking")
            XCTAssertEqual(f.calls.count, 0)
            await m.shutdown()
        }
    }

    func testAfterWordsUseActualQuietAndDecodedProgressNotForcedCommandFinals() async throws {
        for stale in [false, true] {
            let f = try fixture(), m = f.coordinator, event = UUID()
            m.commandRejectionWords = { .init(overrides: [NotificationReplyControl.stop.spellingKey: .init(after: ["example"])]) }
            var quiet = 0.0
            m.commandQuietSeconds = { quiet }
            _ = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
                spokenText: "Notification fixture.", manualFinish: true, stopSpeaking: true)
            f.clock.time = 100.1
            _ = try m.audioStarted(event: event, instance: m.instance, uptime: 100.1, wall: f.clock.wallBase + 100.1)
            var adapter = NotificationReplySpeech()
            let recognition = try XCTUnwrap(adapter.observe(text: "go away", timings: [("go", 1, 1.1), ("away", 1.1, 1.2)],
                inputTime: 1.4, capturedAt: 101.4, finalWords: 2, ended: true, commandFinal: true))
            f.clock.time = 101.4
            m.processed(through: 101.4); m.recognized(recognition)
            XCTAssertEqual(try m.status(event: event, instance: m.instance)["phase"] as? String, "announcing", "An owned native flush is not silence")
            quiet = 0.3; m.checkBounds()
            XCTAssertEqual(try m.status(event: event, instance: m.instance)["phase"] as? String, "announcing", "Quiet without enough decoded progress cannot admit it")
            f.clock.time = stale ? 107 : 101.5
            m.processed(through: stale ? 107 : 101.5); m.checkBounds()
            let result = try m.status(event: event, instance: m.instance)
            XCTAssertEqual(result["phase"] as? String, stale ? "announcing" : "cancelled")
            if !stale { XCTAssertEqual(result["reason"] as? String, "user-stop-speaking") }
            m.cancelAll("fixture-complete")
        }
    }
    func testNotificationRejectionRetainsOverlappingNativeOccurrenceAcrossRevisedTiming() async throws {
        let f = try fixture(), m = f.coordinator, event = UUID(), nativeClock = UUID()
        m.commandRejectionWords = { .init(overrides: [NotificationReplyControl.stop.spellingKey: .init(before: ["dont"])]) }
        _ = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
            spokenText: "Notification fixture.", manualFinish: true, stopSpeaking: true)
        f.clock.time = 100.1
        _ = try m.audioStarted(event: event, instance: m.instance, uptime: 100.1, wall: f.clock.wallBase + 100.1)
        f.clock.time = 101.5
        m.recognized(.init(batch: UUID(), text: "dont go away", words: [
            .init(text: "dont", start: 101, end: 101.1, nativeStart: 1, nativeEnd: 1.1, nativeClock: nativeClock),
            .init(text: "go", start: 101.1, end: 101.2, nativeStart: 1.1, nativeEnd: 1.2, nativeClock: nativeClock),
            .init(text: "away", start: 101.2, end: 101.3, nativeStart: 1.2, nativeEnd: 1.3, nativeClock: nativeClock)], stableWords: 3))
        m.recognized(.init(batch: UUID(), text: "go away", words: [
            .init(text: "go", start: 101.11, end: 101.21, nativeStart: 1.11, nativeEnd: 1.21, nativeClock: nativeClock),
            .init(text: "away", start: 101.21, end: 101.31, nativeStart: 1.21, nativeEnd: 1.31, nativeClock: nativeClock)], stableWords: 2))
        XCTAssertEqual(try m.status(event: event, instance: m.instance)["phase"] as? String, "announcing", "Cropping a rejection word and revising measured timing cannot make the same recording a fresh Stop")
        f.clock.time = 102.3
        m.recognized(.init(batch: UUID(), text: "go away", words: [
            .init(text: "go", start: 102, end: 102.1, nativeStart: 2, nativeEnd: 2.1, nativeClock: nativeClock),
            .init(text: "away", start: 102.1, end: 102.2, nativeStart: 2.1, nativeEnd: 2.2, nativeClock: nativeClock)], stableWords: 2))
        XCTAssertEqual(try m.status(event: event, instance: m.instance)["phase"] as? String, "cancelled", "A genuinely later nonoverlapping Stop remains independent")
        m.cancelAll("fixture-complete")
    }
    func testConfiguredRejectionWordsKeepNotificationControlOwnershipAndTypedDraft() async throws {
        for phase in ["announcing", "typed"] {
            let f = try fixture(), m = f.coordinator, event = UUID()
            let key = NotificationReplyControl.stop.spellingKey
            m.commandRejectionWords = { .init(overrides: [key: .init(before: ["dont"], after: ["example"])]) }
            _ = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
                spokenText: "Notification fixture.", manualFinish: true, stopSpeaking: true)
            f.clock.time = 100.1
            _ = try m.audioStarted(event: event, instance: m.instance, uptime: 100.1, wall: f.clock.wallBase + 100.1)
            if phase == "typed" {
                f.clock.time = 100.5
                _ = try m.audioEnded(event: event, instance: m.instance, uptime: 100.5, wall: f.clock.wallBase + 100.5, completed: true)
                m.beginTyping(event: event)
                m.updateTypedText(event: event, text: "Keep my draft")
            }
            @MainActor func recognize(_ text: String, batch: UUID, base: Double, ended: Bool) {
                let words = text.split(separator: " ").enumerated().map { NotificationReplyCore.Word(text: String($0.element), start: base + Double($0.offset) * 0.1, end: base + Double($0.offset + 1) * 0.1) }
                f.clock.time = base + Double(words.count) * 0.1 + 0.1
                m.recognized(.init(batch: batch, text: text, words: words, stableWords: words.count, utteranceEnded: ended))
            }
            recognize("dont go away", batch: UUID(), base: 101, ended: true)
            XCTAssertNotEqual(try m.status(event: event, instance: m.instance)["phase"] as? String, "cancelled")
            recognize("go away example", batch: UUID(), base: 102, ended: true)
            XCTAssertNotEqual(try m.status(event: event, instance: m.instance)["phase"] as? String, "cancelled")
            let tail = UUID()
            recognize("go away", batch: tail, base: 103, ended: false)
            XCTAssertNotEqual(try m.status(event: event, instance: m.instance)["phase"] as? String, "cancelled", "After words need their next word or a real final")
            recognize("go away", batch: tail, base: 103, ended: true)
            let final = try m.status(event: event, instance: m.instance)
            XCTAssertEqual(final["phase"] as? String, "cancelled")
            XCTAssertEqual(final["reason"] as? String, phase == "announcing" ? "user-stop-speaking" : "user-dismissed")
            XCTAssertEqual(f.calls.count, 0, "Dismissal never submits a reply")
            await m.shutdown()
        }
    }
    func testMCPDismissUsesTheExactPresentedNotificationAndReportsOnlyAStopRequest() async throws {
        guard let home = ProcessInfo.processInfo.environment["HCHAT_CONTROL_FIXTURE_HOME"],
              home == ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path == URL(fileURLWithPath: home).resolvingSymlinksInPath().path,
              FileManager.default.fileExists(atPath: home + "/control-fixture-owner") else { throw XCTSkip("Needs the owned isolated profile") }
        let oldSound = UserDefaults.standard.object(forKey: "soundEffects")
        defer { UserDefaults.standard.set(oldSound, forKey: "soundEffects") }
        UserDefaults.standard.set(false, forKey: "soundEffects")
        let model = GateModel(enableSpotifyControl: false)
        let f = try fixture(coordinator: model.notificationReplies), m = f.coordinator, event = UUID()
        let api = HAgentControl(model, zoom: InterfaceZoom(), updater: AppUpdater())
        func request(_ name: String, _ args: [String: Any] = [:]) throws -> HControlRequest {
            try HControlRequest(JSONSerialization.data(withJSONObject: ["version": 1, "id": UUID().uuidString,
                "expiresAt": Date().timeIntervalSince1970 + 20, "operation": name, "arguments": args]))
        }
        _ = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
            spokenText: "Private original fixture.", manualFinish: true, stopSpeaking: true)
        f.clock.time = 100.1
        _ = try m.audioStarted(event: event, instance: m.instance, uptime: 100.1, wall: f.clock.wallBase + 100.1)
        let read = try await api.handle(request("notification.read"))
        let state = try XCTUnwrap(read.result as? [String: Any])
        XCTAssertEqual(state["event"] as? String, event.uuidString.lowercased())
        XCTAssertEqual(state["readiness"] as? String, "ready")
        XCTAssertNil(state["spokenText"])
        do { _ = try await api.handle(request("notification.dismiss", ["event": UUID().uuidString])); XCTFail("A stale event dismissed the current notification") }
        catch HControlFailure.unavailable {}
        XCTAssertEqual(try m.status(event: event, instance: m.instance)["phase"] as? String, "announcing")
        let dismissed = try await api.handle(request("notification.dismiss", ["event": event.uuidString]))
        let result = try XCTUnwrap(dismissed.result as? [String: Any])
        XCTAssertEqual(dismissed.state, .confirmed)
        XCTAssertEqual(result["dismissed"] as? Bool, true)
        XCTAssertEqual(result["speechStopRequested"] as? Bool, true)
        XCTAssertNil(result["speechStopped"], "A request is not child-cleanup proof")
        XCTAssertEqual(result["replySentByDismissal"] as? Bool, false)
        XCTAssertEqual(result["sendMayStillComplete"] as? Bool, false)
        XCTAssertEqual(f.calls.count, 0)
        await m.shutdown()
    }
    func testPanelDismissStopsOnlyItsNotificationWithoutSpokenCueOrReply() async throws {
        for activeVoice in [false, true] {
            let f = try fixture(), m = f.coordinator, event = UUID()
            m.currentReadiness = { activeVoice ? .voiceActive : .ready }
            m.currentDismissalReadiness = { .ready }
            var cues: [NotificationReplyControl] = []
            let hud = NotificationReplyHUD(showsWindows: false)
            hud.onDismiss = { m.dismiss(event: $0) }
            m.showPresentation = { hud.show($0) }
            m.acceptedControl = { control, _ in cues.append(control) }
            m.openOrigin = { _, _ in XCTFail("Dismissal cannot navigate or control Voice"); return false }
            _ = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
                spokenText: "Silent owned notification fixture.", manualFinish: true, stopSpeaking: true)
            f.clock.time = 100.1
            _ = try m.audioStarted(event: event, instance: m.instance, uptime: 100.1, wall: f.clock.wallBase + 100.1)
            m.dismiss(event: UUID())
            XCTAssertEqual(try m.status(event: event, instance: m.instance)["phase"] as? String, "announcing", "A different panel event cannot stop this speaker")
            hud.dismissCurrent()
            let stopped = try m.status(event: event, instance: m.instance)
            XCTAssertEqual(stopped["phase"] as? String, "cancelled")
            XCTAssertEqual(stopped["reason"] as? String, "user-stop-speaking")
            XCTAssertEqual(stopped["stopSpeaking"] as? Bool, true)
            XCTAssertEqual(stopped["releaseRequested"] as? Bool, true)
            XCTAssertTrue(hud.panels.isEmpty)
            XCTAssertTrue(cues.isEmpty, "A Dismiss click is not a recognized spoken command")
            let cleanup = try m.cancel(event: event, instance: m.instance, reason: "native-cleanup")
            XCTAssertEqual(cleanup["reason"] as? String, "user-stop-speaking")
            m.dismiss(event: event)
            XCTAssertEqual(f.calls.count, 0)
            XCTAssertTrue(cues.isEmpty)
            await m.shutdown()
        }
    }
    func testPanelDismissBeforeAudioLatchesOnlyItsExactNotification() async throws {
        for activeVoice in [false, true] {
            let f = try fixture(), m = f.coordinator, event = UUID()
            m.currentReadiness = { activeVoice ? .voiceActive : .ready }
            m.currentDismissalReadiness = { .ready }
            var cues: [NotificationReplyControl] = []
            let hud = NotificationReplyHUD(showsWindows: false)
            hud.onDismiss = { m.dismiss(event: $0) }
            m.showPresentation = { hud.show($0) }
            m.acceptedControl = { control, _ in cues.append(control) }
            m.openOrigin = { _, _ in XCTFail("Pending dismissal must not control Voice or navigate"); return false }
            _ = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
                spokenText: "Silent pending fixture.", manualFinish: true, stopSpeaking: true)
            m.dismiss(event: UUID())
            XCTAssertEqual(try m.status(event: event, instance: m.instance)["phase"] as? String, "preparing")
            hud.dismissCurrent()
            f.clock.time = 100.2
            for status in [try m.status(event: event, instance: m.instance),
                           try m.audioStarted(event: event, instance: m.instance, uptime: 100.1, wall: f.clock.wallBase + 100.1),
                           try m.audioEnded(event: event, instance: m.instance, uptime: 100.2, wall: f.clock.wallBase + 100.2, completed: true)] {
                XCTAssertEqual(status["phase"] as? String, "cancelled")
                XCTAssertEqual(status["reason"] as? String, "user-stop-speaking")
                XCTAssertEqual(status["releaseRequested"] as? Bool, true)
            }
            XCTAssertTrue(hud.panels.isEmpty)
            XCTAssertTrue(cues.isEmpty)
            XCTAssertEqual(f.calls.count, 0)
            await m.shutdown()
        }
    }
    // A real verified download must wait through a reply's held media lease,
    // then switch on its completion publication, without a polling delay.
    // Only one-byte fixture assets are installed; listening stays off. — GPT-6.1 Sol
    func testDownloadedSpeechModelWaitsForReplyReleaseThenSwitchesWithoutPolling() async throws {
        guard ProcessInfo.processInfo.environment["HCHAT_CONTROL_FIXTURE_HOME"] != nil else {
            throw XCTSkip("Requires the isolated control fixture profile")
        }
        let previous = UserDefaults.standard.object(forKey: "speechModel")
        defer { UserDefaults.standard.set(previous, forKey: "speechModel") }
        UserDefaults.standard.set(SpeechModel.nemotron560.rawValue, forKey: "speechModel")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("HChatModelSwitch-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let data = Data([42]), hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        func asset(_ subdirectory: String) -> [String: Any] {
            ["repository": "FluidInference/fixture-model", "revision": String(repeating: "a", count: 40),
             "subdirectory": subdirectory, "files": ["model.bin": hash], "sizes": ["model.bin": 1]]
        }
        var json = asset("default")
        json["id"] = "nemotron560"; json["bundled"] = ["nemotron560"]
        json["variants"] = ["parakeet160": asset("optional")]
        let catalog = try SpeechModelCatalog(data: JSONSerialization.data(withJSONObject: json))
        let bundle = root.appendingPathComponent("bundle")
        try FileManager.default.createDirectory(at: bundle.appendingPathComponent("nemotron560"), withIntermediateDirectories: true)
        try data.write(to: bundle.appendingPathComponent("nemotron560/model.bin"))
        var store = SpeechModelStore(catalog: catalog, bundleRoot: bundle, cacheRoot: root.appendingPathComponent("cache"))
        store.availableCapacity = { _ in 1 << 40 }
        struct Transport: SpeechModelTransport {
            func send(_ request: URLRequest) async throws -> SpeechModelHTTPResponse {
                .init(status: 200, headers: ["content-length": "1"], body: AsyncThrowingStream { continuation in
                    continuation.yield(Data([42])); continuation.finish()
                })
            }
        }
        let library = SpeechModelLibrary(store: store, downloader: .init(transport: Transport()), cleanUp: false)
        let model = GateModel(enableSpotifyControl: false, speechModels: library)
        let f = try fixture(coordinator: model.notificationReplies), event = UUID()
        defer { try? FileManager.default.removeItem(at: f.root) }
        _ = try await prepare(f, event: event)
        XCTAssertTrue(model.notificationReplies.hasOpenAttempt)
        let installed = expectation(description: "verified fixture install delivered")
        let callback = library.onInstalled
        library.onInstalled = { value in callback?(value); installed.fulfill() }
        model.downloadSpeechModel(.parakeet160, select: true)
        await fulfillment(of: [installed], timeout: 3)
        XCTAssertEqual(model.speechModel, .parakeet160)
        XCTAssertEqual(model.runningSpeechModel, .nemotron560)
        XCTAssertTrue(model.speechModelSwitchWaiting)
        _ = try f.coordinator.cancel(event: event, instance: f.coordinator.instance, reason: "fixture")
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(model.runningSpeechModel, .nemotron560, "Cancel alone does not release the owned media lease")
        _ = try await f.coordinator.mediaReleased(event: event, instance: f.coordinator.instance, released: true)
        for _ in 0..<100 where model.speechModelSwitchWaiting { await Task.yield() }
        XCTAssertEqual(model.runningSpeechModel, .parakeet160)
        XCTAssertFalse(model.speechModelSwitchWaiting)
        XCTAssertFalse(model.enabled, "A model selection check must never capture audio")
        await library.cancelAll()
        await model.notificationReplies.shutdown()
    }
    private final class SilentWakeCue: FeedbackPlayback {
        var currentTime = 0.0
        var volume: Float = 0
        var duration = 0.01
        func play() -> Bool { true }
        func stop() {}
    }
    // The real coordinator must release only a complete standalone wake. The
    // same microphone frame then reaches ordinary command admission once.
    // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
    func testUnacceptedReplyYieldsCompleteWakeWithoutDiscardingItsFrame() async throws {
        let f = try fixture(), c = f.coordinator, event = UUID()
        var resets = 0
        c.resetRecognition = { resets += 1 }
        c.matchesWake = { text, mode in
            let words = PhraseMatcher.words(text)
            if mode == .prefix { return !words.isEmpty && ["hello", "chat"].starts(with: words) }
            return mode == .whole ? words == ["hello", "chat"] : words.joined(separator: " ").contains("hello chat")
        }
        _ = try await prepare(f, event: event)
        XCTAssertEqual(resets, 1)
        _ = try c.audioStarted(event: event, instance: c.instance, uptime: 100, wall: f.clock.wallBase + 100)
        f.clock.time = 101
        _ = try c.audioEnded(event: event, instance: c.instance, uptime: 101, wall: f.clock.wallBase + 101, completed: true)
        f.clock.time = 103
        let wake = NotificationReplyCore.Recognition(batch: UUID(), text: "Hello chat", words: [
            .init(text: "hello", start: 102, end: 102.2), .init(text: "chat", start: 102.2, end: 102.5)], stableWords: 0)
        let configuredMatcher = c.matchesWake
        c.matchesWake = nil
        c.recognized(wake)
        XCTAssertTrue(c.interceptsSpeech, "Old wiring swallowed the exact same wake as reply context")
        c.matchesWake = configuredMatcher
        c.recognized(wake)
        let state = try c.status(event: event, instance: c.instance)
        XCTAssertEqual(state["phase"] as? String, "cancelled")
        XCTAssertEqual(state["reason"] as? String, "start-voice-command")
        XCTAssertFalse(c.interceptsSpeech)
        XCTAssertEqual(resets, 1, "The new command frame must not be discarded at release")
        XCTAssertEqual(f.calls.count, 0, "Never send the wake as a notification reply")
        c.recognized(wake)
        XCTAssertEqual(resets, 1, "A repeated callback cannot release another frame")
        await c.shutdown()
    }

    // The timer must not discard fresh wake-prefix words at an unused Reply expiry.
    // No timeout is extended; later words still need ordinary command admission.
    // Found by Claude Opus 5.5. Fixed by GPT-6.1 Sol.
    func testReplyExpiryPreservesOnlyUnclaimedWakePrefix() async throws {
        for scenario in ["wake", "unrelated", "reply", "echo", "pre-exit"] {
            let f = try fixture(), c = f.coordinator, event = UUID()
            var resets = 0
            c.resetRecognition = { resets += 1 }
            c.matchesWake = { text, mode in
                let words = PhraseMatcher.words(text)
                if mode == .prefix { return !words.isEmpty && ["hello", "chat"].starts(with: words) }
                return mode == .whole ? words == ["hello", "chat"] : words.joined(separator: " ").contains("hello chat")
            }
            _ = try await c.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
                spokenText: scenario == "echo" ? "Say hello chat to continue." : "Fixture notification ready.", manualFinish: true)
            _ = try c.audioStarted(event: event, instance: c.instance, uptime: 100, wall: f.clock.wallBase + 100)
            f.clock.time = 101
            _ = try c.audioEnded(event: event, instance: c.instance, uptime: 101, wall: f.clock.wallBase + 101, completed: true)
            let text = scenario == "reply" ? "Reply" : scenario == "unrelated" ? "Weather" : "Hello"
            f.clock.time = 109
            c.recognized(.init(batch: UUID(), text: text, words: [.init(text: text.lowercased(),
                start: scenario == "pre-exit" ? 100 : 107.9, end: 108)], stableWords: 0))
            c.processed(through: 109)
            f.clock.time = 110.6
            c.checkBounds()
            XCTAssertEqual(try c.status(event: event, instance: c.instance)["reason"] as? String,
                scenario == "reply" ? "reply-command-unconfirmed" : "no-command", scenario)
            XCTAssertEqual(resets, scenario == "wake" ? 1 : 2, scenario)
            XCTAssertFalse(c.interceptsSpeech)
            XCTAssertEqual(f.calls.count, 0)
            await c.shutdown()
        }
    }

    func testDeletedShortVolumeAliasReportsNoActionThroughActualFrame() async throws {
        guard ProcessInfo.processInfo.environment["HCHAT_CONTROL_FIXTURE_HOME"] != nil else {
            throw XCTSkip("Requires the isolated control fixture profile")
        }
        let model = GateModel(enableSpotifyControl: false)
        model.openHome = {}; model.bringHomeForward = false
        // Keep the near-miss path under the supported deleted-row state. The normal
        // default-profile counterpart is strict fixture OVOL-SHORT-LITERAL.
        let keys = [PhraseList.defaultsKey, "phraseDictionaries", PhraseSlot.outputVolumePhrase.rawValue]
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        defer { for (key, value) in zip(keys, saved) { UserDefaults.standard.set(value, forKey: key) } }
        model.outputVolumePhrase = "Set volume" // An explicit supported legacy primary, with the short wording deleted.
        for row in model.phraseAliases[.outputVolumePhrase] ?? [] where ["volume", "setvolume"].contains(PhraseList.key(row.text)) {
            model.removePhraseRow(.outputVolumePhrase, id: row.id)
        }
        XCTAssertTrue(model.commandAvailability.isEnabled(.outputVolumePhrase))
        XCTAssertFalse(model.patterns(for: .outputVolumePhrase).contains { PhraseList.key($0.text) == "volume" })
        XCTAssertTrue(model.commandFixtureFrame("", reset: true))
        let priorMessage = model.lastCommandMessage, priorDetail = model.lastCommandDetail
        XCTAssertTrue(model.commandFixtureFrame("So yeah, I got volume plus fifteen", finalized: true,
            capturedAt: Diagnostics.now, liveDeadline: Diagnostics.now + 2))
        XCTAssertEqual(model.lastCommandMessage, priorMessage)
        XCTAssertEqual(model.lastCommandDetail, priorDetail)
        XCTAssertEqual(model.lastEvent, "", "No command receipt or action was manufactured")
        await model.notificationReplies.shutdown()
    }

    func testGateModelRoutesReleasedWakeThroughNormalAdmissionOnce() async throws {
        guard ProcessInfo.processInfo.environment["HCHAT_CONTROL_FIXTURE_HOME"] != nil else {
            throw XCTSkip("Requires the isolated control fixture profile")
        }
        var sends = 0
        let native = NativeVoice(transport: .init(snapshot: {
            VoiceSnapshot(pid: 123, inputRunning: false, recorderRunning: false,
                microphone: .listening, accessibilityAllowed: true)
        }, send: { _, _ in sends += 1; XCTFail("The existing fixture call must not be restarted") },
            activate: { _ in XCTFail("No live activation") },
            requestEnd: { XCTFail("No live End"); throw CancellationError() }, startSession: { .interactive }, physicalInput: { [0] }))
        let feedback = FeedbackSounds(locate: { URL(fileURLWithPath: "/fixture/" + $0.rawValue) },
            createPlayer: { _ in SilentWakeCue() },
            playbackExecutor: FeedbackPlaybackExecutor(submit: { $0() }), record: { _, _, _ in })
        // This witness tests the Reply-to-literal-Wake handoff, independently of timing.
        UserDefaults.standard.set(false, forKey: CommandTimingSettings.enabledPreferenceKey)
        let model = GateModel(enableSpotifyControl: false, voice: native, feedback: feedback)
        model.openHome = {}; model.bringHomeForward = false
        XCTAssertTrue(model.commandFixtureFrame("", reset: true))
        let f = try fixture(coordinator: model.notificationReplies), c = f.coordinator, event = UUID()
        _ = try await prepare(f, event: event)
        _ = try c.audioStarted(event: event, instance: c.instance, uptime: 100, wall: f.clock.wallBase + 100)
        f.clock.time = 101
        _ = try c.audioEnded(event: event, instance: c.instance, uptime: 101, wall: f.clock.wallBase + 101, completed: true)
        f.clock.time = 103
        let recognition = NotificationReplyCore.Recognition(batch: UUID(), text: "Hello chat", words: [
            .init(text: "hello", start: 102, end: 102.2), .init(text: "chat", start: 102.2, end: 102.5)], stableWords: 0)
        XCTAssertTrue(model.commandFixtureFrame("Hello chat", capturedAt: Diagnostics.now,
            liveDeadline: Diagnostics.now + 2, replyRecognition: recognition))
        XCTAssertFalse(c.interceptsSpeech)
        for _ in 0..<20 {
            XCTAssertTrue(model.commandFixtureFrame("Hello chat", capturedAt: Diagnostics.now, liveDeadline: Diagnostics.now + 2))
            await Task.yield()
        }
        for _ in 0..<100 where model.busy { await Task.yield() }
        XCTAssertEqual(sends, 0)
        XCTAssertEqual(model.lastEvent, "Heard Hello Chat")
        XCTAssertTrue(model.lastCommandMessage?.contains("Confirmed") == true)
        XCTAssertEqual(f.calls.count, 0)
        await c.shutdown()
    }

    func testNotificationWakeHandoffKeepsReplyAndEchoGuards() async throws {
        for scenario in ["partial", "mention", "echo", "composing", "typed", "pre-exit"] {
            let f = try fixture(), c = f.coordinator, event = UUID()
            c.matchesWake = { text, mode in
                let words = PhraseMatcher.words(text)
                if mode == .prefix { return !words.isEmpty && ["hello", "chat"].starts(with: words) }
                return mode == .whole ? words == ["hello", "chat"] : words.joined(separator: " ").contains("hello chat")
            }
            _ = try await c.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
                spokenText: scenario == "echo" ? "Say hello chat to continue." : "Fixture notification ready.", manualFinish: true)
            _ = try c.audioStarted(event: event, instance: c.instance, uptime: 100, wall: f.clock.wallBase + 100)
            f.clock.time = 101
            _ = try c.audioEnded(event: event, instance: c.instance, uptime: 101, wall: f.clock.wallBase + 101, completed: true)
            f.clock.time = 103
            if scenario == "composing" {
                c.recognized(.init(batch: UUID(), text: "Reply", words: [.init(text: "reply", start: 102, end: 102.2)], stableWords: 1))
            }
            if scenario == "typed" { c.beginTyping(event: event) }
            let text = scenario == "mention" ? "I said hello chat" : scenario == "partial" ? "Hello" : "Hello chat"
            let words = PhraseMatcher.words(text).enumerated().map {
                NotificationReplyCore.Word(text: $0.element, start: (scenario == "pre-exit" ? 99 : 102) + Double($0.offset) * 0.2,
                    end: (scenario == "pre-exit" ? 99 : 102) + Double($0.offset) * 0.2 + 0.1)
            }
            c.recognized(.init(batch: UUID(), text: text, words: words, stableWords: scenario == "partial" ? 1 : words.count))
            XCTAssertTrue(c.interceptsSpeech, scenario)
            XCTAssertNotEqual(try c.status(event: event, instance: c.instance)["reason"] as? String, "start-voice-command", scenario)
            XCTAssertEqual(f.calls.count, 0)
            await c.shutdown()
        }
    }

    private final class Clock { var time = 100.0; let wallBase = 1_795_500_000.0 }
    private final class Calls: @unchecked Sendable {
        let lock = NSLock(); private var values: [NotificationReplyBridge.Request] = []
        func append(_ value: NotificationReplyBridge.Request) { lock.lock(); values.append(value); lock.unlock() }
        var count: Int { lock.lock(); defer { lock.unlock() }; return values.count }
    }
    private final class Relays: @unchecked Sendable {
        struct Relay { let thread: UUID; let request: NotificationReplyBridge.Request }
        private let lock = NSLock()
        private var value: Relay?
        func set(_ request: NotificationReplyBridge.Request) { lock.lock(); value = .init(thread: UUID(), request: request); lock.unlock() }
        var latest: Relay? { lock.lock(); defer { lock.unlock() }; return value }
    }
    private final class ReplyVideo: NotificationReplyVideoHolding {
        var state: NotificationReplyCoordinator.MediaHold = .none
        var automaticRelease = true
        var acquired: [UUID] = [], renewed: [UUID] = [], released: [UUID] = []
        private var outcomes: [UUID: Bool] = [:]
        private var waiters: [(UUID, (Bool) -> Void)] = []
        var waitingCount: Int { waiters.count }
        func acquire(_ owner: UUID, changed: @escaping (NotificationReplyCoordinator.MediaHold) -> Void) {
            acquired.append(owner); changed(state)
        }
        func renew(_ owner: UUID) { renewed.append(owner) }
        func release(_ owner: UUID, completion: @escaping (Bool) -> Void) {
            if let outcome = outcomes[owner] { completion(outcome); return }
            if !released.contains(owner) { released.append(owner) }
            if automaticRelease { outcomes[owner] = true; completion(true) }
            else { waiters.append((owner, completion)) }
        }
        func complete(_ clean: Bool) {
            let callbacks = waiters; waiters.removeAll()
            for (owner, callback) in callbacks { outcomes[owner] = clean; callback(clean) }
        }
    }
    private struct Fixture {
        let coordinator: NotificationReplyCoordinator
        let origin: NotificationReplyOrigin
        let clock: Clock
        let calls: Calls
        let relays: Relays
        let root: URL
    }
    private func fixture(coordinator supplied: NotificationReplyCoordinator? = nil) throws -> Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("HChatNotificationIntegration-" + UUID().uuidString)
        let home = root.appendingPathComponent("home"), codex = home.appendingPathComponent(".codex")
        let sessions = codex.appendingPathComponent("sessions")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        let thread = UUID(), file = sessions.appendingPathComponent("fixture.jsonl")
        try Data().write(to: file)
        let database = codex.appendingPathComponent("state_5.sqlite")
        var db: OpaquePointer?; sqlite3_open(database.path, &db)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, "CREATE TABLE threads (id TEXT PRIMARY KEY, rollout_path TEXT, archived INTEGER NOT NULL DEFAULT 0); INSERT INTO threads(id,rollout_path) VALUES ('\(thread.uuidString.lowercased())','\(file.path)');", nil, nil, nil), SQLITE_OK)
        let origin = try NotificationReplyOrigin.capture(thread: thread, turn: nil, question: "", home: home)
        let name = "HChatNotificationTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        let settings = NotificationReplySettings(defaults: defaults); settings.enabled = true
        let coordinator = supplied ?? NotificationReplyCoordinator(settings: settings, directory: root.appendingPathComponent("status"))
        // Keep actual GateModel outcome wiring, but never order its live HUD panels
        // onto Ethan's displays from these isolated coordinator fixtures. — GPT-6.1 Sol
        coordinator.showPresentation = { _ in }
        coordinator.compositionVideo = ReplyVideo()
        coordinator.settings.enabled = true
        let clock = Clock(), calls = Calls(), relays = Relays()
        coordinator.physicalInputCounters = { [] }
        coordinator.clock = { clock.time }; coordinator.wallClock = { clock.wallBase + clock.time }
        coordinator.currentReadiness = { .ready }
        coordinator.captureOrigin = { _, _, _ in origin }
        coordinator.currentDesktop = { (URL(fileURLWithPath: "/fixture/codex"), getpid()) }
        coordinator.submitRelay = { request in
            calls.append(request); relays.set(request)
            return .init(id: request.id, state: .unknown)
        }
        coordinator.openOrigin = { _, _ in false } // Never open a real app in coordinator tests.
        addTeardownBlock { defaults.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: root) }
        return .init(coordinator: coordinator, origin: origin, clock: clock, calls: calls, relays: relays, root: root)
    }
    func testPrepareRefreshesCachedUnknownAndRechecksAllAdmissionGuards() async throws {
        for resolved in [NotificationReplyCoordinator.Readiness.ready, .voiceUnknown, .voiceActive, .desktopUnavailable, .codexUnavailable, .disabled] {
            let f = try fixture(), m = f.coordinator
            var readiness: NotificationReplyCoordinator.Readiness = .voiceUnknown
            var refreshes = 0
            m.currentReadiness = { readiness }
            m.refreshAdmissionReadiness = { refreshes += 1; readiness = resolved }
            let event = UUID()
            let result = try await prepare(f, event: event)
            XCTAssertEqual(refreshes, 1)
            XCTAssertEqual(result["phase"] as? String, resolved == .ready ? "preparing" : "unavailable")
            if resolved != .ready { XCTAssertEqual(result["reason"] as? String, resolved.rawValue) }
            _ = try await prepare(f, event: event)
            XCTAssertEqual(refreshes, 1, "Same-event prepare is idempotent and never reopens an unavailable attempt")
            await m.shutdown()
        }
    }
    func testPrepareRefreshAndOriginCannotOutliveTheOriginalRequestExpiry() async throws {
        for expireDuringRefresh in [true, false] {
            let f = try fixture(), m = f.coordinator
            let expires = f.clock.wallBase + f.clock.time + 3
            var readiness: NotificationReplyCoordinator.Readiness = expireDuringRefresh ? .voiceUnknown : .ready
            m.currentReadiness = { readiness }
            m.refreshAdmissionReadiness = { f.clock.time += 4; readiness = .ready }
            m.captureOrigin = { _, _, _ in f.clock.time += 4; return f.origin }
            do {
                let result = try await m.prepare(event: UUID(), thread: f.origin.thread, turn: nil, question: "",
                    spokenText: "Original fixture.", manualFinish: true, expiresAt: expires)
                XCTAssertFalse(expireDuringRefresh)
                XCTAssertEqual(result["phase"] as? String, "unavailable")
                XCTAssertEqual(result["reason"] as? String, "prepare-expired")
            } catch NotificationReplyCoordinator.Failure.unavailable {
                XCTAssertTrue(expireDuringRefresh)
                XCTAssertFalse(m.hasOpenAttempt)
            }
            XCTAssertFalse(m.interceptsSpeech)
            XCTAssertEqual(f.calls.count, 0)
            await m.shutdown()
        }
    }
    func testPrepareRechecksExpiryAtTheStatusPublicationBoundary() async throws {
        let f = try fixture(), m = f.coordinator
        let expires = f.clock.wallBase + f.clock.time + 3
        let clock = f.clock, origin = f.origin
        var postOriginWallReads = 0
        // The unchanged preparing presentation is deduplicated. Drive the two authority
        // checkpoints after origin capture directly: before flush is valid; after it expires.
        // Comment author: Codex installation agent; model unverified.
        m.captureOrigin = { [weak m] _, _, _ in
            m?.wallClock = {
                postOriginWallReads += 1
                return clock.wallBase + clock.time + (postOriginWallReads > 1 ? 4 : 0)
            }
            return origin
        }
        let result = try await m.prepare(event: UUID(), thread: f.origin.thread, turn: nil, question: "",
            spokenText: "Original fixture.", manualFinish: true, expiresAt: expires)
        XCTAssertEqual(postOriginWallReads, 2)
        XCTAssertEqual(result["phase"] as? String, "unavailable")
        XCTAssertEqual(result["reason"] as? String, "prepare-expired")
        XCTAssertFalse(m.interceptsSpeech)
        XCTAssertEqual(f.calls.count, 0)
        await m.shutdown()
    }
    func testListeningOffDoesNotRefreshVoiceToOfferTyping() async throws {
        let f = try fixture(), m = f.coordinator
        var shared: NotificationReplyCoordinator.Readiness = .voiceUnknown
        var refreshes = 0
        m.currentReadiness = { .listeningOff }
        m.currentTypedReadiness = { shared }
        m.refreshAdmissionReadiness = { refreshes += 1; shared = .ready }
        let result = try await m.prepare(event: UUID(), thread: f.origin.thread, turn: nil, question: "",
                                         spokenText: "Original fixture.", manualFinish: true)
        XCTAssertEqual(refreshes, 0)
        XCTAssertEqual(result["phase"] as? String, "unavailable")
        XCTAssertEqual(result["reason"] as? String, "listeningOff")
        XCTAssertNil(m.presentedChatEvent)
        await m.shutdown()
    }
    func testCachedUnknownRefreshRechecksDisabledState() async throws {
        let f = try fixture(), m = f.coordinator, event = UUID()
        var readiness: NotificationReplyCoordinator.Readiness = .voiceUnknown
        var refreshed = false
        m.currentReadiness = { readiness }
        m.refreshAdmissionReadiness = {
            refreshed = true
            readiness = .ready
            m.settings.enabled = false
        }
        let result = try await prepare(f, event: event)
        XCTAssertTrue(refreshed)
        XCTAssertEqual(result["reason"] as? String, "disabled")
        XCTAssertFalse(m.interceptsSpeech)
        XCTAssertEqual(f.calls.count, 0)
        await m.shutdown()
    }
    private func claim(_ f: Fixture, event: UUID) async throws -> [String: Any] {
        let relay = try XCTUnwrap(f.relays.latest)
        let deadline = f.clock.wallBase + f.clock.time + 2
        _ = try await f.coordinator.authorizeBridgeSend(event: event, instance: f.coordinator.instance,
            request: relay.request.id, relayThread: relay.thread, expiresAt: deadline, preview: true)
        var grant = try await f.coordinator.authorizeBridgeSend(event: event, instance: f.coordinator.instance,
            request: relay.request.id, relayThread: relay.thread, expiresAt: deadline)
        let digest = SHA256.hash(data: Data(relay.request.prompt.utf8)).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(grant["messageSHA256"] as? String, digest)
        XCTAssertNil(grant["message"], "The signed app's control mailbox never contains the reply")
        grant["message"] = relay.request.prompt
        return grant
    }
    private func arrive(_ f: Fixture, event: UUID, envelope: [String: Any]) async throws {
        let relay = try XCTUnwrap(f.relays.latest), message = try XCTUnwrap(envelope["message"] as? String)
        let escaped = message.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        let output = "<codex_delegation>\n  <source_thread_id>\(relay.thread.uuidString.lowercased())</source_thread_id>\n  <input>" + escaped + "</input>\n</codex_delegation>"
        let row: [String: Any] = ["type": "response_item", "payload": ["type": "function_call_output", "namespace": "codex_app",
            "name": "send_message_to_thread", "id": "fco_fixture", "output": output]]
        let delivered = expectation(description: "exact saved relay arrival"), previous = f.coordinator.outcome
        f.coordinator.outcome = { id, phase, reason, first in
            previous?(id, phase, reason, first)
            if id == event && phase == .delivered { delivered.fulfill() }
        }
        let handle = try FileHandle(forWritingTo: f.origin.rollout)
        try handle.seekToEnd(); try handle.write(contentsOf: JSONSerialization.data(withJSONObject: row) + Data([10])); try handle.close()
        await fulfillment(of: [delivered], timeout: 3)
        f.coordinator.outcome = previous
    }
    private func prepare(_ fixture: Fixture, event: UUID) async throws -> [String: Any] {
        try await fixture.coordinator.prepare(event: event, thread: fixture.origin.thread, turn: nil, question: "", spokenText: "Fixture notification ready.")
    }
    private func finish(_ fixture: Fixture, event: UUID) throws {
        let model = fixture.coordinator, clock = fixture.clock
        let start = clock.time
        clock.time = start + 0.1
        _ = try model.audioStarted(event: event, instance: model.instance, uptime: clock.time, wall: clock.wallBase + clock.time)
        clock.time = start + 0.2
        _ = try model.audioEnded(event: event, instance: model.instance, uptime: clock.time, wall: clock.wallBase + clock.time, completed: true)
        clock.time = start + 2
        model.recognized(.init(batch: UUID(), text: "Reply yes End reply", words: [
            .init(text: "reply", start: start + 1, end: start + 1.1), .init(text: "yes", start: start + 1.2, end: start + 1.3),
            .init(text: "end", start: start + 1.5, end: start + 1.6), .init(text: "reply", start: start + 1.7, end: start + 1.8)], stableWords: 4))
    }
    private func fallback(_ f: Fixture, event: UUID, delivery: Double = 90) async throws -> [String: Any] {
        try await f.coordinator.fallbackReady(event: event, instance: f.coordinator.instance,
            deliveredUptime: delivery, deliveredWall: f.clock.wallBase + delivery,
            skipReason: "agent-flow-speech-denied", expiresAt: f.clock.wallBase + f.clock.time + 3)
    }
    private func composing(_ f: Fixture, event: UUID, visual: Bool) async throws {
        let m = f.coordinator, start = f.clock.time
        _ = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
            spokenText: "Original fixture.", manualFinish: true)
        if visual { _ = try await fallback(f, event: event) }
        else {
            f.clock.time += 0.1
            _ = try m.audioStarted(event: event, instance: m.instance, uptime: f.clock.time, wall: f.clock.wallBase + f.clock.time)
            f.clock.time += 0.1
            _ = try m.audioEnded(event: event, instance: m.instance, uptime: f.clock.time, wall: f.clock.wallBase + f.clock.time, completed: true)
        }
        f.clock.time = start + 1.5
        m.recognized(.init(batch: UUID(), text: "Reply yes", words: [
            .init(text: "reply", start: start + 1, end: start + 1.1), .init(text: "yes", start: start + 1.2, end: start + 1.3)], stableWords: 2))
        XCTAssertTrue(m.isComposing)
    }
    func testAcceptedAudioAndVisualRepliesOwnVideoUntilTheirTerminalCleanup() async throws {
        for visual in [false, true] {
            for terminal in ["end", "cancel", "guard", "close", "native-unconfirmed"] {
                for clean in [true, false] {
                    let f = try fixture(), m = f.coordinator, event = UUID(), video = ReplyVideo()
                    video.state = .paused; video.automaticRelease = false; m.compositionVideo = video
                    var shown: [NotificationReplyCoordinator.Presentation] = []
                    m.showPresentation = { if let value = $0 { shown.append(value) } }
                    _ = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
                        spokenText: "Original fixture.", manualFinish: true)
                    XCTAssertTrue(video.acquired.isEmpty, "Preparing never pauses for a Reply")
                    try await composing(f, event: event, visual: visual)
                    XCTAssertEqual(video.acquired.count, 1)
                    XCTAssertEqual(shown.last?.media, .paused)
                    _ = try m.status(event: event, instance: m.instance)
                    XCTAssertEqual(video.renewed.count, 1, "Only the existing status heartbeat renews ownership")
                    f.clock.time = 102.5
                    if terminal == "guard" { m.interrupted("recognition-audio-gap") }
                    else if terminal == "close" { m.dismiss(event: event) }
                    else {
                        let word = terminal == "cancel" ? "Cancel" : "End"
                        m.recognized(.init(batch: UUID(), text: word + " reply", words: [
                            .init(text: word.lowercased(), start: 102, end: 102.1), .init(text: "reply", start: 102.2, end: 102.3)], stableWords: 2))
                    }
                    XCTAssertEqual(video.released.count, 1)
                    let expiry = f.clock.wallBase + f.clock.time + 3
                    let acknowledgement = Task { try await m.mediaReleased(event: event, instance: m.instance,
                        released: terminal != "native-unconfirmed", expiresAt: expiry) }
                    for _ in 0..<100 where video.waitingCount < 2 { await Task.yield() }
                    XCTAssertEqual(f.calls.count, 0, "Literal FIFO proof cannot bypass the composing video owner")
                    XCTAssertTrue(m.hasOpenAttempt)
                    video.complete(clean)
                    _ = try await acknowledgement.value
                    await m.waitForPendingDelivery()
                    XCTAssertEqual(f.calls.count, terminal == "end" && clean ? 1 : 0)
                    XCTAssertEqual(video.acquired.count, 1)
                    XCTAssertEqual(video.released.count, 1)
                    if terminal == "guard" { XCTAssertEqual(m.lastReason, "recognition-audio-gap") }
                    if terminal == "cancel" { XCTAssertEqual(m.lastReason, "cancel-reply") }
                    if terminal == "close" { XCTAssertEqual(m.lastReason, "user-dismissed") }
                    await m.shutdown()
                }
            }
        }
    }
    func testVideoCleanupCannotExtendTheOriginalReleaseRequestOrOutliveShutdown() async throws {
        for shutdown in [false, true] {
            let f = try fixture(), m = f.coordinator, event = UUID(), video = ReplyVideo()
            video.automaticRelease = false; m.compositionVideo = video
            try await composing(f, event: event, visual: true)
            if shutdown {
                let closing = Task { await m.shutdown() }
                for _ in 0..<100 where video.waitingCount < 2 { await Task.yield() }
                XCTAssertEqual(video.released.count, 1)
                video.complete(true); await closing.value
                XCTAssertEqual(f.calls.count, 0)
            } else {
                f.clock.time = 102.5
                m.recognized(.init(batch: UUID(), text: "End reply", words: [
                    .init(text: "end", start: 102, end: 102.1), .init(text: "reply", start: 102.2, end: 102.3)], stableWords: 2))
                let expiry = f.clock.wallBase + f.clock.time + 3
                let releasing = Task { try await m.mediaReleased(event: event, instance: m.instance, released: true, expiresAt: expiry) }
                for _ in 0..<100 where video.waitingCount < 2 { await Task.yield() }
                f.clock.time += 3.1; video.complete(true)
                _ = try await releasing.value
                await m.waitForPendingDelivery()
                XCTAssertEqual(f.calls.count, 0)
                XCTAssertEqual(m.lastReason, "media-release-request-expired")
                XCTAssertFalse(m.hasOpenAttempt)
                await m.shutdown()
            }
        }
    }

    // Real file-watcher notifications retain the audio-end boundary while the writer
    // finishes a row. Found by Claude Opus 5.5. Regression by GPT-6.1 Sol.
    func testIncompleteAppendDoesNotCancelOrStartTheReplyWindow() async throws {
        let f = try fixture(), event = UUID(), m = f.coordinator
        _ = try await prepare(f, event: event)
        _ = try m.audioStarted(event: event, instance: m.instance, uptime: f.clock.time, wall: f.clock.wallBase + f.clock.time)
        let pending = expectation(description: "actual watcher read an unfinished append")
        let complete = expectation(description: "actual watcher read its completed row")
        // Filesystem notifications can repeat the same observation. These waits
        // establish that each state was seen, not a one-callback contract. — GPT-6.1 Sol
        pending.assertForOverFulfill = false
        complete.assertForOverFulfill = false
        let observe = m.observeOrigin
        m.observeOrigin = { origin, reply, arrival in
            let result = try observe(origin, reply, arrival)
            if result == .pendingAppend { pending.fulfill() }
            if result == .unchanged { complete.fulfill() }
            return result
        }
        let writer = try FileHandle(forWritingTo: f.origin.rollout); defer { try? writer.close() }
        try writer.seekToEnd()
        try writer.write(contentsOf: Data("{\"type\":\"event_msg\",\"payload\":{\"type\":\"agent_message\",\"message\":\"hel".utf8))
        await fulfillment(of: [pending], timeout: 3)
        var status = try m.status(event: event, instance: m.instance)
        XCTAssertEqual(status["phase"] as? String, "announcing")
        XCTAssertTrue(status["opportunityUptime"] is NSNull, "An unfinished log append does not invent completed audio")
        try writer.write(contentsOf: Data("lo\"}}\n".utf8))
        await fulfillment(of: [complete], timeout: 3)
        f.clock.time = 120
        _ = try m.audioEnded(event: event, instance: m.instance, uptime: 120, wall: f.clock.wallBase + 120, completed: true)
        f.clock.time = 124.9; m.checkBounds()
        status = try m.status(event: event, instance: m.instance)
        XCTAssertEqual(status["phase"] as? String, "waiting")
        XCTAssertEqual(status["opportunityUptime"] as? Double, 120)
        XCTAssertEqual(f.calls.count, 0)
        await m.shutdown()
    }

    func testCompleteNewHumanRowWinsOverTrailingIncompleteAppend() async throws {
        let f = try fixture(), event = UUID(), m = f.coordinator
        _ = try await prepare(f, event: event)
        _ = try m.audioStarted(event: event, instance: m.instance, uptime: f.clock.time, wall: f.clock.wallBase + f.clock.time)
        let cancelled = expectation(description: "a complete newer instruction still cancels")
        m.outcome = { id, phase, reason, _ in
            if id == event && phase == .cancelled && reason == "originStale" { cancelled.fulfill() }
        }
        let human: [String: Any] = ["type": "event_msg", "payload": ["type": "user_message", "message": "A newer instruction"]]
        let data = try JSONSerialization.data(withJSONObject: human) + Data([10]) + Data("{\"type\":\"event_msg\"".utf8)
        let writer = try FileHandle(forWritingTo: f.origin.rollout); defer { try? writer.close() }
        try writer.seekToEnd(); try writer.write(contentsOf: data)
        await fulfillment(of: [cancelled], timeout: 3)
        let status = try m.status(event: event, instance: m.instance)
        XCTAssertEqual(status["phase"] as? String, "cancelled")
        XCTAssertEqual(status["reason"] as? String, "originStale")
        _ = try m.audioEnded(event: event, instance: m.instance, uptime: f.clock.time, wall: f.clock.wallBase + f.clock.time, completed: true)
        XCTAssertEqual(try m.status(event: event, instance: m.instance)["phase"] as? String, "cancelled", "Completing audio never revives the cancelled origin")
        XCTAssertEqual(f.calls.count, 0)
        await m.shutdown()
    }

    func testClaimedArrivalWaitsForItsTrailingAppendWithoutResending() async throws {
        let f = try fixture(), event = UUID(), m = f.coordinator
        _ = try await prepare(f, event: event); try finish(f, event: event)
        _ = try await m.mediaReleased(event: event, instance: m.instance, released: true)
        await m.waitForPendingDelivery()
        let envelope = try await claim(f, event: event), relay = try XCTUnwrap(f.relays.latest)
        let message = try XCTUnwrap(envelope["message"] as? String)
        let escaped = message.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        let output = "<codex_delegation>\n  <source_thread_id>\(relay.thread.uuidString.lowercased())</source_thread_id>\n  <input>" + escaped + "</input>\n</codex_delegation>"
        let row: [String: Any] = ["type": "response_item", "payload": ["type": "function_call_output", "namespace": "codex_app", "name": "send_message_to_thread", "id": "fco_partial_fixture", "output": output]]
        let pending = expectation(description: "claimed arrival sees unfinished following row")
        pending.assertForOverFulfill = false
        let delivered = expectation(description: "completed append confirms the exact host arrival")
        let observe = m.observeOrigin
        m.observeOrigin = { origin, reply, arrival in
            let result = try observe(origin, reply, arrival)
            if result == .pendingAppend { pending.fulfill() }
            return result
        }
        m.outcome = { id, phase, _, _ in if id == event && phase == .delivered { delivered.fulfill() } }
        let writer = try FileHandle(forWritingTo: f.origin.rollout); defer { try? writer.close() }
        try writer.seekToEnd()
        try writer.write(contentsOf: JSONSerialization.data(withJSONObject: row) + Data([10]) + Data("{\"type\":\"event_msg\"".utf8))
        await fulfillment(of: [pending], timeout: 3)
        XCTAssertEqual(try m.status(event: event, instance: m.instance)["phase"] as? String, "releasing")
        try writer.write(contentsOf: Data(",\"payload\":{\"type\":\"agent_message\",\"message\":\"done\"}}\n".utf8))
        await fulfillment(of: [delivered], timeout: 3)
        XCTAssertEqual(f.calls.count, 1, "A pending file append does not create another broker or send")
        await m.shutdown()
    }
    func testVoiceRestoreDoesNotCancelTheSpeakingNotification() async throws {
        for text in ["D shut up", "D-E shut up", "dee shut up", "De-shut up", "un shut up"] {
            let f = try fixture(), m = f.coordinator, event = UUID()
            _ = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
                spokenText: "Fixture notification ready.", manualFinish: true, stopSpeaking: true)
            f.clock.time = 100.1
            _ = try m.audioStarted(event: event, instance: m.instance, uptime: f.clock.time, wall: f.clock.wallBase + f.clock.time)
            let words = PhraseMatcher.words(text).enumerated().map { index, word -> NotificationReplyCore.Word in
                let time = 100.3 + Double(index) * 0.15
                return .init(text: word, start: time, end: time + 0.1)
            }
            f.clock.time = 101.1
            m.recognized(.init(batch: UUID(), text: text, words: words, stableWords: words.count))
            XCTAssertEqual(try m.status(event: event, instance: m.instance)["phase"] as? String, "announcing", text)
            XCTAssertEqual(f.calls.count, 0)
            await m.shutdown()
        }
    }
    func testStopSpeakingUsesNegotiatedAudioAndNeverDispatches() async throws {
        for supported in [false, true] {
            let f = try fixture(), event = UUID(), m = f.coordinator
            var finalizations: [Double] = [], cues: [NotificationReplyControl] = []
            m.acceptedControl = { control, _ in cues.append(control) }
            m.finalizeRecognition = { finalizations.append($0) }
            m.openOrigin = { _, _ in XCTFail("Stopping speech must not navigate"); return false }
            let initial = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
                spokenText: "Fixture notification ready.", manualFinish: true, stopSpeaking: supported)
            XCTAssertEqual(initial["stopSpeaking"] as? Bool, supported)
            f.clock.time = 100.1
            _ = try m.audioStarted(event: event, instance: m.instance, uptime: f.clock.time, wall: f.clock.wallBase + f.clock.time)
            let batch = UUID(), words: [NotificationReplyCore.Word] = [
                .init(text: "shut", start: 100.5, end: 100.65), .init(text: "up", start: 100.7, end: 100.85)]
            f.clock.time = 101
            m.recognized(.init(batch: batch, text: "Shut up", words: words, stableWords: 0))
            XCTAssertEqual(try m.status(event: event, instance: m.instance)["phase"] as? String, "announcing")
            XCTAssertEqual(finalizations.isEmpty, !supported, "Partial stop requests native confirmation only after negotiation")
            m.recognized(.init(batch: batch, text: "Shut up", words: words, stableWords: 2))
            let result = try m.status(event: event, instance: m.instance)
            XCTAssertEqual(result["phase"] as? String, supported ? "cancelled" : "announcing")
            XCTAssertEqual(result["reason"] as? String, supported ? "user-stop-speaking" : "")
            // OI194 (supersedes the 2026-12 cleanup-time cue): Stop cues once at genuine core
            // acceptance, like Reply/End/Cancel; an unsupported partial stop is not accepted.
            XCTAssertEqual(cues, supported ? [.stop] : [], "Stop cues once when genuinely accepted")
            if supported {
                let cleanup = try m.cancel(event: event, instance: m.instance, reason: "native-owner-cleanup")
                XCTAssertEqual(cleanup["phase"] as? String, "cancelled")
                XCTAssertEqual(cleanup["reason"] as? String, "user-stop-speaking", "Generic client cleanup cannot erase the exact native stop before its next read")
                await m.waitForPendingDelivery()
                let persisted = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: try XCTUnwrap(initial["statusFile"] as? String)))) as? [String: Any]
                XCTAssertEqual(persisted?["reason"] as? String, "user-stop-speaking")
                _ = try await m.mediaReleased(event: event, instance: m.instance, released: true)
                XCTAssertEqual(cues, [.stop])
                _ = try await m.mediaReleased(event: event, instance: m.instance, released: true)
                XCTAssertEqual(cues, [.stop], "Repeated lifecycle facts cannot replay the cue")
                f.clock.time = 101.2
                let late = try m.audioEnded(event: event, instance: m.instance, uptime: f.clock.time,
                    wall: f.clock.wallBase + f.clock.time, completed: true)
                XCTAssertEqual(late["phase"] as? String, "cancelled", "Late audio completion cannot reopen Reply")
                XCTAssertEqual(late["reason"] as? String, "user-stop-speaking")
            }
            await m.waitForPendingDelivery()
            XCTAssertEqual(f.calls.count, 0)
            await m.shutdown()
        }
    }
    func testNotificationControlCuesStayOnceAndDoNotTurnCancellationIntoACommand() async throws {
        let f = try fixture(), event = UUID(), m = f.coordinator
        var cues: [NotificationReplyControl] = []
        m.acceptedControl = { control, _ in cues.append(control) }
        _ = try await prepare(f, event: event)
        try finish(f, event: event)
        XCTAssertEqual(cues, [.reply, .end], "One final batch retains both accepted controls")
        let replyAttempt = try XCTUnwrap(m.controlAttempt(event: event, control: .reply))
        let endAttempt = try XCTUnwrap(m.controlAttempt(event: event, control: .end))
        XCTAssertNotEqual(replyAttempt.id, endAttempt.id, "Reply and End share transport, not a display receipt")
        XCTAssertEqual(replyAttempt.event, event); XCTAssertEqual(endAttempt.event, event)
        XCTAssertLessThanOrEqual(replyAttempt.startedAt, endAttempt.startedAt)
        _ = try m.status(event: event, instance: m.instance)
        m.interrupted("cancel-reply")
        XCTAssertEqual(cues, [.reply, .end], "A later guard cannot manufacture the Cancel phrase")
        XCTAssertEqual(m.controlAttempt(event: event, control: .end), endAttempt, "Later phases keep the control's original identity and start time")
        XCTAssertEqual(f.calls.count, 0)
        await m.shutdown()

        let cancel = try fixture(), cancelEvent = UUID(), c = cancel.coordinator
        var cancelCues: [NotificationReplyControl] = []
        c.acceptedControl = { control, _ in cancelCues.append(control) }
        _ = try await prepare(cancel, event: cancelEvent)
        cancel.clock.time = 100.1
        _ = try c.audioStarted(event: cancelEvent, instance: c.instance, uptime: 100.1, wall: cancel.clock.wallBase + 100.1)
        cancel.clock.time = 100.2
        _ = try c.audioEnded(event: cancelEvent, instance: c.instance, uptime: 100.2, wall: cancel.clock.wallBase + 100.2, completed: true)
        cancel.clock.time = 102
        c.recognized(.init(batch: UUID(), text: "Reply yes Cancel reply", words: [
            .init(text: "reply", start: 101, end: 101.1), .init(text: "yes", start: 101.2, end: 101.3),
            .init(text: "cancel", start: 101.5, end: 101.6), .init(text: "reply", start: 101.7, end: 101.8)], stableWords: 4))
        XCTAssertEqual(cancelCues, [.reply, .cancel])
        _ = try c.status(event: cancelEvent, instance: c.instance)
        _ = try await c.mediaReleased(event: cancelEvent, instance: c.instance, released: true)
        XCTAssertEqual(cancelCues, [.reply, .cancel])
        XCTAssertEqual(cancel.calls.count, 0)
        await c.shutdown()
    }
    func testStopCueRefusesUnknownExpiredAndSupersededCleanup() async throws {
        for boundary in ["unknown", "expired", "newer-attempt", "voice-active"] {
            let f = try fixture(), event = UUID(), m = f.coordinator
            var cues: [NotificationReplyControl] = []
            var cleanup: [(UUID, Bool?)] = []
            m.acceptedControl = { control, _ in cues.append(control) }
            m.commandOutcome = { attempt, _, _, released in cleanup.append((attempt.id, released)) }
            _ = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
                spokenText: "Fixture notification ready.", manualFinish: true, stopSpeaking: true)
            f.clock.time = 100.1
            _ = try m.audioStarted(event: event, instance: m.instance, uptime: 100.1, wall: f.clock.wallBase + 100.1)
            f.clock.time = 101
            m.recognized(.init(batch: UUID(), text: "Shut up", words: [
                .init(text: "shut", start: 100.5, end: 100.65), .init(text: "up", start: 100.7, end: 100.85)], stableWords: 2))
            XCTAssertEqual(cues, [.stop], "The genuinely accepted control cues at start, before cleanup")
            let stopAttempt = try XCTUnwrap(m.controlAttempt(event: event, control: .stop))
            XCTAssertNil(cleanup.last?.1, "Acceptance does not confirm cleanup")
            if boundary == "newer-attempt" { _ = try await prepare(f, event: UUID()) }
            if boundary == "voice-active" { m.currentReadiness = { .voiceActive } }
            let expires = boundary == "expired" ? f.clock.wallBase + f.clock.time - 1 : .infinity
            _ = try await m.mediaReleased(event: event, instance: m.instance, released: boundary != "unknown", expiresAt: expires)
            XCTAssertEqual(cues, [.stop], boundary)
            if boundary == "unknown" {
                XCTAssertEqual(cleanup.last?.0, stopAttempt.id)
                XCTAssertEqual(cleanup.last?.1, false, "An acknowledged failure remains unconfirmed cleanup")
            }
            _ = try await m.mediaReleased(event: event, instance: m.instance, released: true)
            XCTAssertEqual(cues, [.stop], "Cleanup never requests a second start cue")
            XCTAssertEqual(f.calls.count, 0)
            await m.shutdown()
        }
    }
    func testStopSpeakingPrepareCannotChangeNegotiationOnReplay() async throws {
        let f = try fixture(), event = UUID(), m = f.coordinator
        let first = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
            spokenText: "Original fixture.", stopSpeaking: true)
        let repeated = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
            spokenText: "Original fixture.", stopSpeaking: true)
        XCTAssertEqual(first["instance"] as? String, repeated["instance"] as? String)
        do {
            _ = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
                spokenText: "Original fixture.", stopSpeaking: false)
            XCTFail("A duplicate event must not change its stop contract")
        } catch let error as NotificationReplyCoordinator.Failure {
            XCTAssertEqual(error.rawValue, NotificationReplyCoordinator.Failure.invalidEvent.rawValue)
        }
        await m.shutdown()
    }
    func testStopHintAndRecognitionFollowLiteralPolicyRegardlessOfAnnouncementText() async throws {
        for ownText in ["Ordinary fixture.", "The Shut up command is available."] {
            let f = try fixture(), event = UUID(), m = f.coordinator
            var shown: [NotificationReplyCoordinator.Presentation] = []
            m.showPresentation = { if let presentation = $0 { shown.append(presentation) } }
            _ = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
                spokenText: ownText, manualFinish: true, stopSpeaking: true)
            f.clock.time = 100.1
            _ = try m.audioStarted(event: event, instance: m.instance, uptime: f.clock.time, wall: f.clock.wallBase + f.clock.time)
            XCTAssertEqual(shown.last?.canSayStopSpeaking, true)
            f.clock.time = 101
            m.recognized(.init(batch: UUID(), text: "Shut up", words: [
                .init(text: "shut", start: 100.5, end: 100.65), .init(text: "up", start: 100.7, end: 100.85)], stableWords: 2))
            XCTAssertEqual(try m.status(event: event, instance: m.instance)["reason"] as? String, "user-stop-speaking",
                "Text in our announcement is not proof of who spoke this timed command")
            XCTAssertEqual(try m.status(event: event, instance: m.instance)["stopSpeaking"] as? Bool, true,
                "Negotiated support remains distinct from this event's usable main phrase")
            await m.shutdown()
        }
    }
    // Exercise the real app's Voice policy through an actual accepted Reply. A lost
    // native reading must keep the draft, while a confirmed call/start still cancels.
    // No live Voice, microphone, audio or delivery is used.
    // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
    func testAppUnknownVoiceDoesNotDiscardAnOrdinaryReply() async throws {
        for pendingStart in [false, true] {
            let f = try fixture(), event = UUID(), m = f.coordinator
            var presence: VoiceCallPresence = .unknown
            var starting = false
            var presentation: NotificationReplyCoordinator.Presentation?
            m.showPresentation = { presentation = $0 }
            m.currentReadiness = {
                GateModel.notificationReplyVoiceReadiness(presence: presence, startPending: starting)
            }
            _ = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
                spokenText: "Original fixture.", manualFinish: true)
            _ = try await fallback(f, event: event)
            f.clock.time = 102
            m.recognized(.init(batch: UUID(), text: "Reply keep it closed", words: [
                .init(text: "reply", start: 101, end: 101.1),
                .init(text: "keep", start: 101.2, end: 101.3),
                .init(text: "it", start: 101.4, end: 101.5),
                .init(text: "closed", start: 101.6, end: 101.7)], stableWords: 4))
            XCTAssertTrue(m.isComposing)
            let draft = try XCTUnwrap(presentation?.replyText)
            XCTAssertTrue(draft.contains("keep it closed"))
            for observed in [VoiceCallPresence.inactive, .unknown] {
                presence = observed
                m.checkBounds()
                XCTAssertTrue(m.isComposing, "A missing Voice reading is independent of this reply")
                XCTAssertEqual(presentation?.replyText, draft)
                XCTAssertEqual(f.calls.count, 0)
            }
            starting = pendingStart
            if !pendingStart { presence = .active }
            m.checkBounds()
            XCTAssertFalse(m.isComposing)
            XCTAssertEqual(try m.status(event: event, instance: m.instance)["reason"] as? String, "voiceActive")
            XCTAssertEqual(f.calls.count, 0, "An actual call conflict cannot deliver the captured answer")
            await m.shutdown()
        }
    }

    func testStopSpeakingStillHonoursVoiceGuard() async throws {
        let f = try fixture(), event = UUID(), m = f.coordinator
        _ = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
            spokenText: "Original fixture.", manualFinish: true, stopSpeaking: true)
        f.clock.time = 100.1
        _ = try m.audioStarted(event: event, instance: m.instance, uptime: f.clock.time, wall: f.clock.wallBase + f.clock.time)
        m.currentReadiness = { .voiceActive }
        f.clock.time = 101
        m.recognized(.init(batch: UUID(), text: "Shut up", words: [
            .init(text: "shut", start: 100.5, end: 100.65), .init(text: "up", start: 100.7, end: 100.85)], stableWords: 2))
        XCTAssertEqual(try m.status(event: event, instance: m.instance)["reason"] as? String, "voiceActive")
        XCTAssertEqual(f.calls.count, 0)
        await m.shutdown()
    }
    // Ethan, 8 December: notification dismissal owns these words even during Voice.
    // Every real Voice/shortcut/submit port remains the fixture's inert refusal. — GPT-6.1 Sol
    func testNotificationDismissalDuringActiveVoiceNeverAcquiresReplyOrVoiceAuthority() async throws {
        for initiallyActive in [false, true] {
            let f = try fixture(), m = f.coordinator, event = UUID()
            m.currentReadiness = { initiallyActive ? .voiceActive : .ready }
            m.currentDismissalReadiness = { .ready }
            var presentations: [NotificationReplyCoordinator.Presentation?] = [], cues: [NotificationReplyControl] = []
            m.showPresentation = { presentations.append($0) }
            m.acceptedControl = { control, _ in cues.append(control) }
            m.openOrigin = { _, _ in XCTFail("Dismissal must not navigate or change Voice"); return false }
            let initial = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
                spokenText: "Original fixture.", manualFinish: true, stopSpeaking: true)
            XCTAssertEqual(initial["phase"] as? String, "preparing")
            XCTAssertEqual(initial["canSayReply"] as? Bool, !initiallyActive)
            f.clock.time = 100.1
            _ = try m.audioStarted(event: event, instance: m.instance, uptime: f.clock.time, wall: f.clock.wallBase + f.clock.time)
            m.currentReadiness = { .voiceActive }
            m.checkBounds()
            XCTAssertEqual(try m.status(event: event, instance: m.instance)["phase"] as? String, "announcing")
            f.clock.time = 101
            m.recognized(.init(batch: UUID(), text: "Go away", words: [
                .init(text: "go", start: 100.5, end: 100.65), .init(text: "away", start: 100.7, end: 100.85)], stableWords: 2))
            let stopped = try m.status(event: event, instance: m.instance)
            XCTAssertEqual(stopped["reason"] as? String, "user-stop-speaking")
            XCTAssertEqual(cues, [.stop]); XCTAssertFalse(m.interceptsSpeech)
            XCTAssertTrue(presentations.last.map { $0 == nil } == true, "Accepted Stop hides the active panel immediately")
            XCTAssertEqual(f.calls.count, 0, "Neither active Voice nor notification dismissal authorizes any reply submission")
            let cancelled = try m.cancel(event: event, instance: m.instance, reason: "native-cleanup")
            XCTAssertEqual(cancelled["reason"] as? String, "user-stop-speaking")
            await m.waitForPendingDelivery(); await m.shutdown()
        }
    }

    func testNotificationDismissalCannotBypassListenerOrDesktopGuards() async throws {
        for blocked: NotificationReplyCoordinator.Readiness in [.disabled, .listeningOff, .listenerUnavailable, .desktopUnavailable, .codexUnavailable, .voiceActive] {
            let f = try fixture(), m = f.coordinator, event = UUID()
            m.currentReadiness = { .voiceActive }; m.currentDismissalReadiness = { blocked }
            let result = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
                spokenText: "Original fixture.", manualFinish: true, stopSpeaking: true)
            XCTAssertEqual(result["reason"] as? String, "voiceActive")
            XCTAssertFalse(m.interceptsSpeech); XCTAssertEqual(f.calls.count, 0)
            await m.shutdown()
        }
    }

    func testPostAudioDismissalUsesOrdinaryCancellationAndPermanentlyHidesPanel() async throws {
        for phrase in ["Shut up", "Go away"] {
            let f = try fixture(), m = f.coordinator, event = UUID()
            var presentations: [NotificationReplyCoordinator.Presentation?] = [], cues: [NotificationReplyControl] = []
            m.showPresentation = { presentations.append($0) }; m.acceptedControl = { control, _ in cues.append(control) }
            _ = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
                spokenText: "Original fixture.", manualFinish: true, stopSpeaking: true)
            f.clock.time = 100.1
            _ = try m.audioStarted(event: event, instance: m.instance, uptime: f.clock.time, wall: f.clock.wallBase + f.clock.time)
            f.clock.time = 100.4
            _ = try m.audioEnded(event: event, instance: m.instance, uptime: f.clock.time, wall: f.clock.wallBase + f.clock.time, completed: true)
            let words = phrase.lowercased().split(separator: " ").enumerated().map { i, word in
                NotificationReplyCore.Word(text: String(word), start: 100.5 + Double(i) * 0.2, end: 100.65 + Double(i) * 0.2)
            }
            f.clock.time = 101
            m.recognized(.init(batch: UUID(), text: phrase, words: words, stableWords: words.count))
            let result = try m.status(event: event, instance: m.instance)
            XCTAssertEqual(result["reason"] as? String, "user-dismissed", "Completed audio must not fabricate a native Stop proof")
            XCTAssertEqual(cues, [.stop]); XCTAssertTrue(presentations.last.map { $0 == nil } == true)
            _ = try await m.mediaReleased(event: event, instance: m.instance, released: true)
            m.checkBounds()
            XCTAssertTrue(presentations.last.map { $0 == nil } == true, "Cleanup cannot resurrect the dismissed event")
            XCTAssertEqual(cues, [.stop]); XCTAssertEqual(f.calls.count, 0)
            await m.waitForPendingDelivery(); await m.shutdown()
        }
    }

    func testDismissalOnlyPanelDoesNotPromiseTypingOrReply() {
        let value = NotificationReplyCoordinator.Presentation(event: UUID(), phase: .waiting, reason: "",
            spokenText: "Original fixture.", canSayStopSpeaking: true, canSayReply: false)
        let content = NotificationReplyHUDContent(presentation: value)
        XCTAssertEqual(content.title, "Notification")
        XCTAssertEqual(content.detail, "Say Shut up to dismiss.")
        let announcing = NotificationReplyHUDContent(presentation: .init(event: UUID(), phase: .announcing, reason: "",
            spokenText: "Original fixture.", canSayStopSpeaking: true, canSayReply: false))
        XCTAssertEqual(announcing.detail, "Say Shut up to stop speaking.")
    }

    func testStaleOriginAfterAudioCannotBecomeAStopRequest() async throws {
        let f = try fixture(), event = UUID(), m = f.coordinator
        _ = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
            spokenText: "Original fixture.", manualFinish: true, stopSpeaking: true)
        f.clock.time = 100.1
        _ = try m.audioStarted(event: event, instance: m.instance, uptime: f.clock.time, wall: f.clock.wallBase + f.clock.time)
        // Once audio really ended, origin loss keeps ordinary cancellation;
        // the new pending/playing retention cannot invent an interruption. — GPT-6.1 Sol
        f.clock.time = 100.2
        _ = try m.audioEnded(event: event, instance: m.instance, uptime: f.clock.time, wall: f.clock.wallBase + f.clock.time, completed: true)
        let changed = expectation(description: "The real origin watcher rejects newer user input")
        var observed = false
        m.outcome = { _, _, reason, _ in
            if reason == "originStale", !observed { observed = true; changed.fulfill() }
        }
        let handle = try FileHandle(forWritingTo: f.origin.rollout)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"type\":\"event_msg\",\"payload\":{\"type\":\"user_message\",\"message\":\"A newer fixture instruction\"}}\n".utf8))
        try handle.close()
        await fulfillment(of: [changed], timeout: 3)
        f.clock.time = 101
        m.recognized(.init(batch: UUID(), text: "Shut up", words: [
            .init(text: "shut", start: 100.5, end: 100.65), .init(text: "up", start: 100.7, end: 100.85)], stableWords: 2))
        XCTAssertEqual(try m.status(event: event, instance: m.instance)["reason"] as? String, "originStale")
        _ = try await m.mediaReleased(event: event, instance: m.instance, released: true)
        await m.waitForPendingDelivery()
        XCTAssertEqual(f.calls.count, 0)
        await m.shutdown()
    }
    func testManualCaptureRenewsPastOldLimitsAndCleansFromDecision() async throws {
        let f = try fixture(), event = UUID(), m = f.coordinator
        let first = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "", spokenText: "Original fixture.", manualFinish: true)
        XCTAssertEqual(first["manualFinish"] as? Bool, true)
        XCTAssertEqual(first["ownerLeaseSeconds"] as? Double, 10)
        XCTAssertTrue(first["ownerLeaseExpiresUptime"] is NSNull)
        _ = try await fallback(f, event: event)
        f.clock.time = 101.5
        m.recognized(.init(batch: UUID(), text: "Reply yes", words: [.init(text: "reply", start: 101, end: 101.1), .init(text: "yes", start: 101.2, end: 101.3)], stableWords: 2))
        for time in stride(from: 102.0, through: 1902.0, by: 1) {
            f.clock.time = time
            let status = try m.status(event: event, instance: m.instance)
            XCTAssertEqual(status["ownerLeaseExpiresUptime"] as? Double, time + 10)
            m.checkBounds()
        }
        XCTAssertTrue(m.isComposing, "Normal silence persists past old idle/total/initial limits")
        f.clock.time = 1903
        m.recognized(.init(batch: UUID(), text: "End reply", words: [.init(text: "end", start: 1902.1, end: 1902.2), .init(text: "reply", start: 1902.3, end: 1902.4)], stableWords: 2))
        XCTAssertEqual(try m.status(event: event, instance: m.instance)["phase"] as? String, "releasing")
        f.clock.time = 1909; m.checkBounds()
        XCTAssertTrue(m.hasOpenAttempt, "Cleanup uses the first decision, not an expired initial audio anchor")
        _ = try await m.mediaReleased(event: event, instance: m.instance, released: true)
        await m.waitForPendingDelivery()
        XCTAssertEqual(f.calls.count, 1)
        await m.shutdown()
    }
    func testMissingManualCleanupEndsUnconfirmedAndCannotSendLate() async throws {
        let f = try fixture(), event = UUID(), m = f.coordinator
        _ = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
            spokenText: "Fixture notification ready.", manualFinish: true)
        try finish(f, event: event)
        XCTAssertEqual(m.lastPhase, .releasing)
        XCTAssertEqual(f.calls.count, 0)
        f.clock.time += 7.1
        m.checkBounds()
        let expired = try m.status(event: event, instance: m.instance)
        XCTAssertTrue(["cancelled", "unavailable"].contains(expired["phase"] as? String ?? ""),
            "Missing cleanup must record a terminal outcome")
        XCTAssertEqual(expired["reason"] as? String, "media-release-unconfirmed")
        XCTAssertEqual(m.lifecycleCounts.textBytes, 0)
        XCTAssertEqual(m.lifecycleCounts.watchers, 0)
        XCTAssertFalse(m.lifecycleCounts.checkingBounds)
        XCTAssertFalse(m.hasOpenAttempt)
        _ = try await m.mediaReleased(event: event, instance: m.instance, released: true,
            expiresAt: f.clock.wallBase + f.clock.time + 3)
        await m.waitForPendingDelivery()
        XCTAssertEqual(f.calls.count, 0, "A late cleanup acknowledgement cannot send the expired reply")
        XCTAssertEqual(m.lastReason, "media-release-unconfirmed")
        await m.shutdown()
    }
    func testAcceptedManualReplySurvivesDiscoveryGapOnlyWhileBoundDesktopLives() async throws {
        for replacement in ["same", "missing", "new-start", "unknown-at-admission", "wrong-bundle", "wrong-executable", "terminated", "missing-process", "missing-tool"] {
            let f = try fixture(), event = UUID(), m = f.coordinator
            let original = Date(timeIntervalSince1970: 1000)
            let bundle = f.root.appendingPathComponent("Codex.app")
            let executable = bundle.appendingPathComponent("Contents/MacOS/Codex").path
            let tool = bundle.appendingPathComponent("Contents/Resources/codex")
            try FileManager.default.createDirectory(at: tool.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: tool)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tool.path)
            var epoch: Date? = replacement == "unknown-at-admission" ? nil : original
            var current = false
            m.currentDesktop = { (tool, getpid()) }
            m.readDesktopProcess = { _ in
                if current && replacement == "missing-process" { return nil }
                return .init(bundleIdentifier: current && replacement == "wrong-bundle" ? "another.app" : "com.openai.codex",
                    bundle: bundle, reportedExecutable: executable,
                    actualExecutable: current && replacement == "wrong-executable" ? "/another/executable" : executable,
                    launched: epoch, terminated: current && replacement == "terminated")
            }
            // Use the REAL bundle-relative executable resolver, not a replaced lifetime callback.
            // An accidental global lookup fails for this fixture's non-Codex PID. — GPT-6.1 Sol
            _ = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
                spokenText: "Original fixture.", manualFinish: true)
            _ = try await fallback(f, event: event)
            f.clock.time = 101.5
            m.recognized(.init(batch: UUID(), text: "Reply yes", words: [
                .init(text: "reply", start: 101, end: 101.1), .init(text: "yes", start: 101.2, end: 101.3)], stableWords: 2))
            XCTAssertTrue(m.isComposing)
            current = true
            epoch = replacement == "missing" ? nil : replacement == "new-start" ? original.addingTimeInterval(1) : original
            if replacement == "missing-tool" { try FileManager.default.removeItem(at: tool) }
            m.currentDesktop = { XCTFail("Local capture must not rediscover Codex globally"); return nil }
            let live = replacement == "same"
            m.currentReadiness = { .codexUnavailable }
            f.clock.time = 102
            _ = try m.status(event: event, instance: m.instance)
            m.checkBounds()
            XCTAssertEqual(m.isComposing, live, replacement)
            XCTAssertEqual(f.calls.count, 0)
            if live {
                m.recognized(.init(batch: UUID(), text: "more words", words: [
                    .init(text: "more", start: 101.6, end: 101.7), .init(text: "words", start: 101.8, end: 101.9)], stableWords: 2))
                XCTAssertTrue(m.isComposing)
                m.currentReadiness = { .voiceUnknown }
                _ = try m.status(event: event, instance: m.instance)
                XCTAssertFalse(m.isComposing, "Unknown Voice remains a genuine capture guard")
            }
            _ = try await m.mediaReleased(event: event, instance: m.instance, released: true)
            XCTAssertEqual(f.calls.count, 0)
            await m.shutdown()
        }
    }
    func testCleanupTimeoutPreservesAnExistingTerminalCauseAndCannotSendLate() async throws {
        for reason in ["recognition-audio-gap", "cancel-reply"] {
            let f = try fixture(), event = UUID(), m = f.coordinator
            _ = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
                spokenText: "Original fixture.", manualFinish: true)
            _ = try await fallback(f, event: event)
            f.clock.time = 101.5
            m.recognized(.init(batch: UUID(), text: "Reply yes", words: [
                .init(text: "reply", start: 101, end: 101.1), .init(text: "yes", start: 101.2, end: 101.3)], stableWords: 2))
            f.clock.time = 102
            if reason == "cancel-reply" {
                m.recognized(.init(batch: UUID(), text: "Cancel reply", words: [
                    .init(text: "cancel", start: 101.6, end: 101.7), .init(text: "reply", start: 101.8, end: 101.9)], stableWords: 2))
            } else { m.interrupted(reason) }
            XCTAssertEqual(m.lastReason, reason)
            f.clock.time += 7.1
            m.checkBounds()
            XCTAssertEqual(try m.status(event: event, instance: m.instance)["reason"] as? String, reason)
            XCTAssertEqual(m.lifecycleCounts.textBytes, 0)
            XCTAssertEqual(m.lifecycleCounts.watchers, 0)
            XCTAssertFalse(m.lifecycleCounts.checkingBounds)
            XCTAssertFalse(m.hasOpenAttempt)
            _ = try await m.mediaReleased(event: event, instance: m.instance, released: true)
            await m.waitForPendingDelivery()
            XCTAssertEqual(m.lastReason, reason)
            XCTAssertEqual(f.calls.count, 0)
            await m.shutdown()
        }
    }
    func testDiscoveryGapStillBlocksUnacceptedReplyAndFinalSend() async throws {
        let f = try fixture(), event = UUID(), m = f.coordinator
        _ = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
            spokenText: "Original fixture.", manualFinish: true)
        try finish(f, event: event)
        m.currentReadiness = { .codexUnavailable }
        _ = try await m.mediaReleased(event: event, instance: m.instance, released: true)
        await m.waitForPendingDelivery()
        XCTAssertEqual(f.calls.count, 0, "Local draft continuity never grants send authority")
        let next = UUID()
        _ = try await m.prepare(event: next, thread: f.origin.thread, turn: nil, question: "", spokenText: "Next.", manualFinish: true)
        XCTAssertEqual(m.lastReason, "codexUnavailable")
        XCTAssertFalse(m.isComposing)
        await m.shutdown()
    }
    func testExpiredManualOwnerAndSpokenCancelStayUnsent() async throws {
        for expired in [true, false] {
            let f = try fixture(), event = UUID(), m = f.coordinator
            _ = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "", spokenText: "Original fixture.", manualFinish: true)
            _ = try await fallback(f, event: event)
            f.clock.time = 101.5
            m.recognized(.init(batch: UUID(), text: "Reply yes", words: [.init(text: "reply", start: 101, end: 101.1), .init(text: "yes", start: 101.2, end: 101.3)], stableWords: 2))
            if expired { f.clock.time = 111.5 }
            else {
                f.clock.time = 102.5
                m.recognized(.init(batch: UUID(), text: "Cancel reply", words: [.init(text: "cancel", start: 102, end: 102.1), .init(text: "reply", start: 102.2, end: 102.3)], stableWords: 2))
            }
            let result = try m.status(event: event, instance: m.instance)
            XCTAssertEqual(result["reason"] as? String, expired ? "owner-lost" : "cancel-reply")
            XCTAssertTrue(result["ownerLeaseExpiresUptime"] is NSNull)
            _ = try await m.mediaReleased(event: event, instance: m.instance, released: true)
            await m.waitForPendingDelivery()
            XCTAssertEqual(f.calls.count, 0)
            await m.shutdown()
        }
    }
    func testInitialNativeConfirmationKeepsReferenceAndPendingHint() async throws {
        let f = try fixture(), event = UUID(), m = f.coordinator
        var shown: [NotificationReplyCoordinator.Presentation] = [], finalizations: [Double] = []
        m.showPresentation = { if let value = $0 { shown.append(value) } }
        m.finalizeRecognition = { finalizations.append($0) }
        _ = try await prepare(f, event: event)
        _ = try await fallback(f, event: event)
        let batch = UUID()
        f.clock.time = 108.9; m.processed(through: 108)
        let words: [NotificationReplyCore.Word] = [.init(text: "reply", start: 106.9, end: 107), .init(text: "yes", start: 107.2, end: 107.3)]
        m.recognized(.init(batch: batch, text: "Reply yes", words: words, stableWords: 0))
        XCTAssertEqual(shown.last?.confirmingReply, true)
        XCTAssertEqual(finalizations.count, 1, "Initial Reply requests the actual selected provider's native finalizer")
        f.clock.time = 109.1; m.checkBounds()
        XCTAssertEqual(shown.last?.confirmingReply, true)
        m.recognized(.init(batch: batch, text: "Reply yes", words: words, stableWords: 2))
        XCTAssertEqual(shown.last?.phase, .composing)
        XCTAssertEqual(shown.last?.replyText, "yes")
        m.interrupted("recognition-audio-gap")
        XCTAssertEqual(shown.last?.phase, .cancelled)
        XCTAssertTrue(shown.allSatisfy { $0.spokenText == "Fixture notification ready." }, "Every displayed phase keeps the exact event reference")
        XCTAssertEqual(m.lifecycleCounts.textBytes, 0, "Terminal heavy state retires after the final value presentation")
        XCTAssertEqual(f.calls.count, 0)
        await m.shutdown()
    }
    func testConflictingFinishSpellingsLeaveAmbientRecognitionUntouched() async throws {
        let f = try fixture(), m = f.coordinator
        var resets = 0, origins = 0
        m.resetRecognition = { resets += 1 }
        m.captureOrigin = { _, _, _ in origins += 1; return f.origin }
        m.commandForms = { .init(endReplySpellings: ["Cancel"]) }
        let result = try await prepare(f, event: UUID())
        XCTAssertEqual(result["phase"] as? String, "unavailable")
        XCTAssertEqual(result["reason"] as? String, "command-spellings-conflict")
        XCTAssertFalse(m.interceptsSpeech)
        XCTAssertEqual(resets, 0, "Rejected admission cannot discard ambient input")
        XCTAssertEqual(origins, 0)
        XCTAssertEqual(f.calls.count, 0)
        await m.shutdown()
    }
    func testPrepareOptionalManualAndStopSchemasKeepLegacyAndStrictValidation() async throws {
        let model = GateModel(enableSpotifyControl: false)
        let f = try fixture(coordinator: model.notificationReplies)
        let control = HAgentControl(model, zoom: InterfaceZoom(), updater: AppUpdater())
        let operation = try XCTUnwrap(control.operations["notificationReply.prepare"])
        XCTAssertEqual(operation.optionalFields.keys.sorted(), ["manualFinish", "stopSpeaking"])
        XCTAssertNil(operation.fields["manualFinish"])
        XCTAssertNil(operation.fields["stopSpeaking"])
        func request(_ args: [String: Any]) throws -> HControlRequest {
            try HControlRequest(JSONSerialization.data(withJSONObject: ["version": 1, "id": UUID().uuidString, "expiresAt": Date().timeIntervalSince1970 + 10, "operation": "notificationReply.prepare", "arguments": args]))
        }
        for flag in [nil, false, true] as [Bool?] {
          for stopFlag in [nil, false, true] as [Bool?] {
            let event = UUID()
            var args: [String: Any] = ["eventID": event.uuidString, "threadID": f.origin.thread.uuidString, "turnID": "", "questionID": "", "spokenText": "Fixture notification ready."]
            if let flag { args["manualFinish"] = flag }
            if let stopFlag { args["stopSpeaking"] = stopFlag }
            let result = try await control.handle(request(args))
            XCTAssertEqual((result.result as? [String: Any])?["manualFinish"] as? Bool, flag ?? false)
            XCTAssertEqual((result.result as? [String: Any])?["stopSpeaking"] as? Bool, stopFlag ?? false)
            _ = try f.coordinator.cancel(event: event, instance: f.coordinator.instance, reason: "fixture")
            _ = try await f.coordinator.mediaReleased(event: event, instance: f.coordinator.instance, released: false)
            for bad in [1, "true"] as [Any] {
                for key in ["manualFinish", "stopSpeaking"] {
                    var invalid = args; invalid[key] = bad
                    do { _ = try await control.handle(request(invalid)); XCTFail("Invalid optional Boolean accepted: \(key)") } catch HControlFailure.invalid { }
                }
            }
            args.removeValue(forKey: "manualFinish"); args["extra"] = true
            do { _ = try await control.handle(request(args)); XCTFail("Unknown prepare field accepted") } catch HControlFailure.invalid { }
          }
        }
        for (name, other) in control.operations where name != "notificationReply.prepare" {
            if name == "input.selectConfigured" {
                // Named microphone selection deliberately adds one optional UUID; retain the
                // strict check for every other field and operation. — GPT-6.1 Sol
                XCTAssertEqual(other.optionalFields.keys.sorted(), ["microphone"])
                XCTAssertEqual(other.optionalFields["microphone"]?.schema["format"] as? String, "uuid")
                XCTAssertTrue(other.fields.isEmpty)
            } else if name == "commands.list" {
                XCTAssertEqual(other.kind, "read")
                XCTAssertTrue(other.fields.isEmpty)
                XCTAssertEqual(other.optionalFields.keys.sorted(), ["cursor", "profile", "view"])
                XCTAssertEqual(other.optionalFields["profile"]?.schema["enum"] as? [String], ["local-private", "shareable"])
                XCTAssertEqual(other.optionalFields["view"]?.schema["enum"] as? [String], ["json", "voice"])
                XCTAssertEqual(other.optionalFields["cursor"]?.schema["type"] as? String, "string")
            } else if name == "app.quit" {
                // Only the explicit prepared-update UUID is new; the ordinary
                // empty Quit request and every other strict schema stay valid.
                XCTAssertEqual(other.optionalFields.keys.sorted(), ["localUpdateTransaction"])
                XCTAssertEqual(other.optionalFields["localUpdateTransaction"]?.schema["format"] as? String, "uuid")
                XCTAssertTrue(other.fields.isEmpty)
            } else if name == "lumaBeat.set" {
                // Music lights can change one setting without resetting the others.
                XCTAssertEqual(other.kind, "action")
                XCTAssertTrue(other.fields.isEmpty)
                XCTAssertEqual(other.optionalFields.keys.sorted(), ["leadMs", "mic", "music", "replies", "room"])
                for key in ["mic", "music", "replies"] {
                    XCTAssertEqual(other.optionalFields[key]?.schema["type"] as? String, "boolean")
                }
                XCTAssertEqual(other.optionalFields["room"]?.schema["type"] as? String, "string")
                XCTAssertEqual(other.optionalFields["leadMs"]?.schema["minimum"] as? Int, -200)
                XCTAssertEqual(other.optionalFields["leadMs"]?.schema["maximum"] as? Int, 400)
            } else if name == "video.control" {
                XCTAssertEqual(other.optionalFields.keys.sorted(), ["seconds"])
                XCTAssertEqual(other.optionalFields["seconds"]?.schema["minimum"] as? Int, 1)
                XCTAssertEqual(other.optionalFields["seconds"]?.schema["maximum"] as? Int, 3600)
                XCTAssertEqual(other.fields.keys.sorted(), ["command"])
            } else {
                XCTAssertTrue(other.optionalFields.isEmpty, "Existing strict schema changed: \(name)")
            }
        }
        await f.coordinator.shutdown()
    }
    func testBrokerQueueDoesNotClaimDeliveryOrOpenOrigin() async throws {
        let f = try fixture(), event = UUID()
        var opened: [(Int32, UUID)] = []
        f.coordinator.openOrigin = { opened.append(($0, $1)); return true }
        _ = try await prepare(f, event: event); try finish(f, event: event)
        _ = try await f.coordinator.mediaReleased(event: event, instance: f.coordinator.instance, released: true)
        await f.coordinator.waitForPendingDelivery()
        XCTAssertEqual(f.calls.count, 1); XCTAssertTrue(opened.isEmpty)
        XCTAssertEqual(try f.coordinator.status(event: event, instance: f.coordinator.instance)["phase"] as? String, "releasing")
        let envelope = try await claim(f, event: event)
        XCTAssertEqual(envelope["threadID"] as? String, f.origin.thread.uuidString.lowercased())
        try await arrive(f, event: event, envelope: envelope)
        XCTAssertEqual(opened.count, 1)
        XCTAssertEqual(opened.first?.0, getpid()); XCTAssertEqual(opened.first?.1, f.origin.thread)
        XCTAssertEqual(try f.coordinator.status(event: event, instance: f.coordinator.instance)["phase"] as? String, "delivered")
        _ = try await f.coordinator.mediaReleased(event: event, instance: f.coordinator.instance, released: true)
        XCTAssertEqual(opened.count, 1); XCTAssertEqual(f.calls.count, 1)
        await f.coordinator.shutdown()
    }
    func testExactHostArrivalBeforeBrokerQueueReturnsStillOpens() async throws {
        let f = try fixture(), event = UUID()
        let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        var opens = 0
        f.coordinator.openOrigin = { _, thread in XCTAssertEqual(thread, f.origin.thread); opens += 1; return true }
        let submit = f.coordinator.submitRelay
        f.coordinator.submitRelay = { request in
            let receipt = try submit(request); entered.signal()
            guard release.wait(timeout: .now() + 5) == .success else { throw NotificationReplyBridge.Failure.unknown }
            return receipt
        }
        _ = try await prepare(f, event: event); try finish(f, event: event)
        _ = try await f.coordinator.mediaReleased(event: event, instance: f.coordinator.instance, released: true)
        let running = await Task.detached { entered.wait(timeout: .now() + 3) == .success }.value
        XCTAssertTrue(running)
        let envelope = try await claim(f, event: event)
        try await arrive(f, event: event, envelope: envelope)
        XCTAssertEqual(opens, 1, "Actual target arrival is authoritative even before broker runner returns")
        release.signal(); await f.coordinator.waitForPendingDelivery()
        XCTAssertEqual(opens, 1); XCTAssertEqual(f.calls.count, 1)
        await f.coordinator.shutdown()
    }
    func testNavigationFailureNeverResendsOrChangesDeliveredOutcome() async throws {
        let f = try fixture(), event = UUID()
        var opens = 0
        f.coordinator.openOrigin = { _, _ in opens += 1; return false }
        _ = try await prepare(f, event: event); try finish(f, event: event)
        _ = try await f.coordinator.mediaReleased(event: event, instance: f.coordinator.instance, released: true)
        await f.coordinator.waitForPendingDelivery()
        try await arrive(f, event: event, envelope: claim(f, event: event))
        XCTAssertEqual(opens, 1); XCTAssertEqual(f.calls.count, 1)
        XCTAssertEqual(try f.coordinator.status(event: event, instance: f.coordinator.instance)["phase"] as? String, "delivered")
        _ = try await f.coordinator.mediaReleased(event: event, instance: f.coordinator.instance, released: true)
        XCTAssertEqual(opens, 1); XCTAssertEqual(f.calls.count, 1)
        await f.coordinator.shutdown()
    }
    func testFreshRelayGuardRejectsCancellationNewInputAndChangedDesktop() async throws {
        for reason in ["settings-changed", "recognition-audio-gap", "voiceActive", "new-user-input", "desktop-replaced", "desktop-pid", "user-dismissed", "expired"] {
            let f = try fixture(), event = UUID()
            var opens = 0
            f.coordinator.openOrigin = { _, _ in opens += 1; return true }
            _ = try await prepare(f, event: event); try finish(f, event: event)
            _ = try await f.coordinator.mediaReleased(event: event, instance: f.coordinator.instance, released: true)
            await f.coordinator.waitForPendingDelivery()
            if reason == "new-user-input" {
                let handle = try FileHandle(forWritingTo: f.origin.rollout); defer { try? handle.close() }
                try handle.seekToEnd(); try handle.write(contentsOf: Data("{\"type\":\"event_msg\",\"payload\":{\"type\":\"user_message\",\"message\":\"A genuinely newer instruction\"}}\n".utf8))
            } else if reason == "desktop-replaced" { f.coordinator.currentDesktop = { (URL(fileURLWithPath: "/other/codex"), getpid()) } }
            else if reason == "desktop-pid" { f.coordinator.currentDesktop = { (URL(fileURLWithPath: "/fixture/codex"), getpid() + 1) } }
            else if reason == "user-dismissed" { f.coordinator.dismiss(event: event) }
            else if reason == "expired" { f.clock.time += 61 }
            else { f.coordinator.interrupted(reason) }
            do { _ = try await claim(f, event: event); XCTFail("A cancelled/stale relay must not obtain the body: " + reason) } catch {}
            XCTAssertEqual(opens, 0); XCTAssertEqual(f.calls.count, 1)
            _ = try await f.coordinator.mediaReleased(event: event, instance: f.coordinator.instance, released: true)
            XCTAssertEqual(f.calls.count, 1, "No original-queue or second-relay fallback")
            await f.coordinator.shutdown()
        }
    }
    func testCancellationDuringRelayClaimValidationPreventsBodyDisclosure() async throws {
        let f = try fixture(), event = UUID()
        _ = try await prepare(f, event: event); try finish(f, event: event)
        _ = try await f.coordinator.mediaReleased(event: event, instance: f.coordinator.instance, released: true)
        await f.coordinator.waitForPendingDelivery()
        let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        f.coordinator.validateSubmittedOrigin = { origin, reply in
            try origin.validate(reply: reply); entered.signal()
            guard release.wait(timeout: .now() + 4) == .success else { throw NotificationReplyOrigin.Failure.originUnavailable }
        }
        let task = Task { try await claim(f, event: event) }
        let validating = await Task.detached { entered.wait(timeout: .now() + 2) == .success }.value
        XCTAssertTrue(validating)
        f.coordinator.interrupted("recognition-audio-gap"); release.signal()
        do { _ = try await task.value; XCTFail("No envelope after cancellation during the current guard") } catch {}
        XCTAssertEqual(f.calls.count, 1)
        await f.coordinator.shutdown()
    }
    func testClaimIsOnceOnlyAndLateCancellationDoesNotRetractArrival() async throws {
        let f = try fixture(), event = UUID()
        var opens = 0
        f.coordinator.openOrigin = { _, _ in opens += 1; return true }
        _ = try await prepare(f, event: event); try finish(f, event: event)
        _ = try await f.coordinator.mediaReleased(event: event, instance: f.coordinator.instance, released: true)
        await f.coordinator.waitForPendingDelivery()
        let envelope = try await claim(f, event: event)
        do { _ = try await claim(f, event: event); XCTFail("A new request ID cannot reclaim the same event") } catch {}
        f.coordinator.interrupted("voiceActive")
        XCTAssertEqual(try f.coordinator.status(event: event, instance: f.coordinator.instance)["reason"] as? String, "relay-send-unconfirmed")
        XCTAssertEqual(try f.coordinator.status(event: event, instance: f.coordinator.instance)["interruptionReason"] as? String, "voiceActive", "Keep the original guard cause after a claimed send")
        try await arrive(f, event: event, envelope: envelope)
        XCTAssertEqual(try f.coordinator.status(event: event, instance: f.coordinator.instance)["phase"] as? String, "delivered")
        XCTAssertEqual(opens, 0, "The cancellation still suppresses navigation")
        XCTAssertEqual(f.calls.count, 1)
        await f.coordinator.shutdown()
    }
    func testAdmittedHandoffOutlivesOldCallbackButFreshGuardStillExpires() async throws {
        let f = try fixture(), event = UUID()
        let original = f.coordinator.submitRelay, entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        f.coordinator.submitRelay = { request in
            let receipt = try original(request); entered.signal()
            guard release.wait(timeout: .now() + 4) == .success else { throw NotificationReplyBridge.Failure.unknown }
            return receipt
        }
        _ = try await prepare(f, event: event); try finish(f, event: event)
        _ = try await f.coordinator.mediaReleased(event: event, instance: f.coordinator.instance, released: true, expiresAt: f.clock.wallBase + f.clock.time + 1)
        let reserved = await Task.detached { entered.wait(timeout: .now() + 2) == .success }.value
        XCTAssertTrue(reserved)
        f.clock.time += 4; release.signal(); await f.coordinator.waitForPendingDelivery()
        XCTAssertEqual(f.calls.count, 1, "An admitted app-owned stage does not reuse the old expired callback")
        let validating = DispatchSemaphore(value: 0), finishValidation = DispatchSemaphore(value: 0)
        f.coordinator.validateSubmittedOrigin = { origin, reply in
            try origin.validate(reply: reply); validating.signal()
            guard finishValidation.wait(timeout: .now() + 4) == .success else { throw NotificationReplyOrigin.Failure.originUnavailable }
        }
        let fresh = Task { try await claim(f, event: event) }
        let begun = await Task.detached { validating.wait(timeout: .now() + 2) == .success }.value
        XCTAssertTrue(begun); f.clock.time += 3; finishValidation.signal()
        do { _ = try await fresh.value; XCTFail("The new request's own expiry still gates disclosure after validation") } catch {}
        await f.coordinator.shutdown()
    }
    func testRelayClaimNeedsExactInstanceIdentityAndFinalFIFO() async throws {
        let f = try fixture(), event = UUID()
        _ = try await prepare(f, event: event); try finish(f, event: event)
        do {
            _ = try await f.coordinator.authorizeBridgeSend(event: event, instance: f.coordinator.instance, request: UUID(), relayThread: UUID(), expiresAt: f.clock.wallBase + f.clock.time + 1)
            XCTFail("No body before final FIFO acknowledgement")
        } catch {}
        XCTAssertEqual(f.calls.count, 0); XCTAssertNil(f.relays.latest)
        _ = try await f.coordinator.mediaReleased(event: event, instance: f.coordinator.instance, released: true)
        await f.coordinator.waitForPendingDelivery()
        let relay = try XCTUnwrap(f.relays.latest)
        for (instance, request, thread) in [(UUID(), relay.request.id, relay.thread),
                                             (f.coordinator.instance, UUID(), relay.thread),
                                             (f.coordinator.instance, relay.request.id, f.origin.thread)] {
            do {
                _ = try await f.coordinator.authorizeBridgeSend(event: event, instance: instance, request: request, relayThread: thread, expiresAt: f.clock.wallBase + f.clock.time + 1)
                XCTFail("Mismatched identity cannot disclose the envelope")
            } catch {}
        }
        XCTAssertEqual(f.calls.count, 1)
        await f.coordinator.shutdown()
    }
    private func nativeAccepted(_ f: Fixture, event: UUID, envelope: [String: Any]) async throws {
        let relay = try XCTUnwrap(f.relays.latest), message = try XCTUnwrap(envelope["message"] as? String)
        XCTAssertEqual(relay.request.prompt, message)
        f.coordinator.receiveBridgeReceipt(.init(id: relay.request.id, state: .accepted, thread: f.origin.thread,
            relay: relay.thread, acceptedAt: f.clock.wallBase + f.clock.time), event: event)
        XCTAssertEqual(try f.coordinator.status(event: event, instance: f.coordinator.instance)["phase"] as? String, "queued")
    }
    func testNativeAcceptedReplyWaitsForLaterBusyDestinationWithoutResend() async throws {
        let f = try fixture(), event = UUID()
        _ = try await prepare(f, event: event); try finish(f, event: event)
        _ = try await f.coordinator.mediaReleased(event: event, instance: f.coordinator.instance, released: true)
        await f.coordinator.waitForPendingDelivery()
        let before = try f.coordinator.status(event: event, instance: f.coordinator.instance)
        let sendDeadline = try XCTUnwrap((before["delivery"] as? [String: Any])?["sendBeforeWall"] as? Double)
        XCTAssertTrue((before["delivery"] as? [String: Any])?["observeBeforeWall"] is NSNull,
                      "Publish the one immutable observation deadline only after native acceptance")
        f.clock.time += 18
        let envelope = try await claim(f, event: event)
        let claimed = try f.coordinator.status(event: event, instance: f.coordinator.instance)
        XCTAssertTrue((claimed["delivery"] as? [String: Any])?["observeBeforeWall"] is NSNull)
        try await nativeAccepted(f, event: event, envelope: envelope)
        let queued = try f.coordinator.status(event: event, instance: f.coordinator.instance)
        XCTAssertEqual(queued["phase"] as? String, "queued")
        XCTAssertEqual(queued["outcomeProtocolVersion"] as? Int, 1)
        XCTAssertEqual(queued["turnID"] as? String, ""); XCTAssertEqual(queued["questionID"] as? String, "")
        XCTAssertEqual(queued["threadID"] as? String, f.origin.thread.uuidString.lowercased())
        let delivery = try XCTUnwrap(queued["delivery"] as? [String: Any])
        XCTAssertEqual(delivery["state"] as? String, "pending")
        XCTAssertEqual(delivery["sendBeforeWall"] as? Double, sendDeadline, "Read-only arrival recovery never extends the action deadline")
        XCTAssertEqual(delivery["observeBeforeWall"] as? Double, f.clock.wallBase + f.clock.time + 60)
        XCTAssertTrue(f.coordinator.hasOpenAttempt)
        f.clock.time += 45; XCTAssertGreaterThan(f.clock.wallBase + f.clock.time, sendDeadline)
        f.coordinator.checkBounds()
        XCTAssertEqual(try f.coordinator.status(event: event, instance: f.coordinator.instance)["phase"] as? String, "queued")
        XCTAssertTrue(f.coordinator.hasOpenAttempt, "Keep the actual pending arrival observer past action expiry")
        try await arrive(f, event: event, envelope: envelope)
        let arrived = try f.coordinator.status(event: event, instance: f.coordinator.instance)
        XCTAssertEqual((arrived["delivery"] as? [String: Any])?["state"] as? String, "arrived")
        XCTAssertEqual(f.calls.count, 1, "No second broker, original queue or duplicate native send")
        XCTAssertFalse(f.coordinator.hasOpenAttempt)
        await f.coordinator.shutdown()
    }
    func testTypedAudioAndVisualRepliesShareOneExactDraftCleanupAndClaim() async throws {
        for visual in [false, true] {
            let f = try fixture(), event = UUID()
            var presented: NotificationReplyCoordinator.Presentation?
            f.coordinator.showPresentation = { presented = $0 }
            _ = try await f.coordinator.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
                spokenText: "May I proceed?", manualFinish: true)
            if visual { _ = try await fallback(f, event: event) }
            else {
                f.clock.time += 0.1
                _ = try f.coordinator.audioStarted(event: event, instance: f.coordinator.instance, uptime: f.clock.time, wall: f.clock.wallBase + f.clock.time)
                f.clock.time += 0.1
                _ = try f.coordinator.audioEnded(event: event, instance: f.coordinator.instance, uptime: f.clock.time, wall: f.clock.wallBase + f.clock.time, completed: true)
            }
            XCTAssertEqual(presented?.canTypeReply, true); XCTAssertEqual(presented?.typingReply, false)
            f.coordinator.beginTyping(event: UUID())
            XCTAssertEqual(presented?.typingReply, false, "An unrelated panel identity cannot enter editing")
            f.coordinator.beginTyping(event: event)
            XCTAssertEqual(presented?.typingReply, true); XCTAssertEqual(presented?.canSubmitTypedReply, false)
            XCTAssertFalse(f.coordinator.canUseSpokenReply(event: event), "Typing owns the draft even when speech was initially available")
            let body = "Yes, you may. End reply and Cancel reply are literal labels."
            f.coordinator.updateTypedText(event: event, text: body)
            f.coordinator.updateTypedText(event: event, text: String(repeating: "é", count: 16_385))
            XCTAssertEqual(presented?.replyText, body); XCTAssertNotNil(presented?.typingError)
            XCTAssertEqual(presented?.canSubmitTypedReply, false)
            f.coordinator.submitTypedReply(event: event)
            XCTAssertEqual(presented?.phase, .composing, "A rejected edit cannot submit the preceding draft")
            f.coordinator.updateTypedText(event: event, text: body)
            XCTAssertNil(presented?.typingError); XCTAssertEqual(presented?.canSubmitTypedReply, true)
            f.coordinator.currentReadiness = { .listenerUnavailable }
            f.coordinator.currentTypedReadiness = { .ready }
            f.coordinator.interrupted("recognition-audio-gap")
            f.coordinator.recognized(.init(batch: UUID(), text: "Cancel reply", words: [], stableWords: 0))
            XCTAssertEqual(presented?.replyText, body); XCTAssertEqual(presented?.phase, .composing)
            f.coordinator.submitTypedReply(event: event); f.coordinator.submitTypedReply(event: event)
            XCTAssertEqual(presented?.phase, .releasing); XCTAssertEqual(f.calls.count, 0, "Button waits for the real final FIFO/media boundary")
            _ = try await f.coordinator.mediaReleased(event: event, instance: f.coordinator.instance, released: true)
            await f.coordinator.waitForPendingDelivery()
            let envelope = try await claim(f, event: event), message = try XCTUnwrap(envelope["message"] as? String)
            let context = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(message.components(separatedBy: "\n").last!.utf8)) as? [String: String])
            XCTAssertEqual(context["inputKind"], "typed"); XCTAssertEqual(context["finish"], "reply-button")
            XCTAssertEqual(context["observedReply"], body); XCTAssertEqual(context["spokenMessage"], "May I proceed?")
            XCTAssertFalse(message.contains("recognizer heard")); XCTAssertEqual(f.calls.count, 1)
            try await arrive(f, event: event, envelope: envelope)
            XCTAssertEqual(try f.coordinator.status(event: event, instance: f.coordinator.instance)["phase"] as? String, "delivered")
            await f.coordinator.shutdown()
        }
    }
    func testHomeSummaryDistinguishesTypedAndSpokenComposition() async throws {
        let model = GateModel(enableSpotifyControl: false)
        let f = try fixture(coordinator: model.notificationReplies), event = UUID()
        defer { try? FileManager.default.removeItem(at: f.root) }
        try await composing(f, event: event, visual: true)
        XCTAssertEqual(model.lastCommandMessage, NotificationReplyControl.reply.title + " · Listening to your reply")
        XCTAssertTrue(model.notificationReplies.canUseSpokenReply(event: event))
        let attempt = try XCTUnwrap(model.notificationReplies.controlAttempt(event: event, control: .reply))
        model.notificationReplies.beginTyping(event: event)
        XCTAssertEqual(model.lastCommandMessage, NotificationReplyControl.reply.title + " · Type reply")
        XCTAssertEqual(model.notificationReplies.controlAttempt(event: event, control: .reply), attempt,
            "Changing to typing keeps the original accepted Reply and does not start another command")
        XCTAssertFalse(model.notificationReplies.canUseSpokenReply(event: event))
        await model.notificationReplies.shutdown()
    }
    func testTypedDraftRetainsVoiceDesktopAndExplicitCancelGuards() async throws {
        for blocked: NotificationReplyCoordinator.Readiness in [.voiceActive, .voiceUnknown, .desktopUnavailable, .codexUnavailable, .disabled] {
            let f = try fixture(), event = UUID()
            _ = try await f.coordinator.prepare(event: event, thread: f.origin.thread, turn: nil, question: "", spokenText: "Ready?", manualFinish: true)
            _ = try await fallback(f, event: event)
            f.coordinator.beginTyping(event: event); f.coordinator.updateTypedText(event: event, text: "Yes")
            f.coordinator.currentTypedReadiness = { blocked }
            f.coordinator.submitTypedReply(event: event)
            let state = try f.coordinator.status(event: event, instance: f.coordinator.instance)
            XCTAssertEqual(state["phase"] as? String, "cancelled"); XCTAssertEqual(state["reason"] as? String, blocked.rawValue)
            XCTAssertEqual(f.calls.count, 0); XCTAssertEqual(f.coordinator.lifecycleCounts.textBytes, 0)
            await f.coordinator.shutdown()
        }
        let f = try fixture(), event = UUID()
        _ = try await f.coordinator.prepare(event: event, thread: f.origin.thread, turn: nil, question: "", spokenText: "Ready?", manualFinish: true)
        _ = try await fallback(f, event: event)
        f.coordinator.beginTyping(event: event); f.coordinator.updateTypedText(event: event, text: "Discard me")
        f.coordinator.dismiss(event: event); f.coordinator.submitTypedReply(event: event)
        XCTAssertEqual(f.calls.count, 0); XCTAssertEqual(f.coordinator.lifecycleCounts.textBytes, 0)
        await f.coordinator.shutdown()
    }
    func testReplyListenerUsesAutomaticDockConditionAndRunningCaptureTogether() {
        for power in [false, true] {
            for count in [0, 1, 2] {
                let dock = DockMonitor(fixedOnPower: power, externalDisplays: count)
                var policy = ListeningPolicy()
                let automatic = policy.shouldListen(automatic: true, onPower: power, externalDisplay: count > 0)
                for listening in [false, true] {
                    for running in [false, true] {
                        let result = GateModel.replyListenerReadiness(dock: dock, listening: listening, available: running)
                        XCTAssertEqual(result == .ready, automatic && listening && running)
                        XCTAssertEqual(GateModel.replyListenerReadiness(dock: dock, listening: listening,
                            available: running, dismissalOnly: true) == .ready, listening && running)
                    }
                }
            }
        }
    }
    func testUnavailableNotificationsCannotOfferTypingOrResurfaceAfterRedocking() async throws {
        for missing: NotificationReplyCoordinator.Readiness in [.undocked, .listeningOff, .listenerUnavailable, .disabled] {
            for manual in [false, true] {
                let f = try fixture(), m = f.coordinator, event = UUID()
                m.currentReadiness = { missing }; m.currentTypedReadiness = { .ready }
                m.currentDismissalReadiness = { missing }
                var panelUpdates = 0
                m.showPresentation = { value in
                    XCTAssertNil(value, "Unavailable events never display a panel")
                    panelUpdates += 1
                }
                m.captureOrigin = { _, _, _ in XCTFail("No chat access"); return f.origin }
                m.resetRecognition = { XCTFail("No interference with manual commands") }
                func start() async throws -> [String: Any] {
                    try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
                        spokenText: "Ready?", manualFinish: manual, stopSpeaking: manual)
                }
                let prepared = try await start()
                XCTAssertEqual(prepared["phase"] as? String, "unavailable")
                XCTAssertEqual(prepared["reason"] as? String, missing.rawValue)
                XCTAssertEqual(prepared["releaseRequested"] as? Bool, true)
                XCTAssertEqual(prepared["canSayReply"] as? Bool, false)
                m.currentReadiness = { .ready }
                let duplicate = try await start()
                XCTAssertEqual(duplicate["phase"] as? String, "unavailable")
                m.beginTyping(event: event)
                XCTAssertFalse(m.interceptsSpeech); XCTAssertNil(m.presentedChatEvent)
                XCTAssertEqual(m.lifecycleCounts.watchers, 0); XCTAssertEqual(f.calls.count, 0)
                XCTAssertEqual(panelUpdates, 0, "Do not even clear another panel")
                await m.shutdown()
                XCTAssertEqual(panelUpdates, 1, "Coordinator shutdown clears its UI exactly once")
            }
        }
    }
    func testUndockedManualListeningCanOnlyStopCurrentSpeech() async throws {
        for scenario in ["visual", "finished", "stop", "unplug"] {
            let f = try fixture(), m = f.coordinator, event = UUID()
            let unplug = scenario == "unplug"
            m.currentReadiness = { unplug ? .ready : .undocked }
            m.currentDismissalReadiness = { .ready }
            var panels = 0, resets = 0
            m.showPresentation = { if $0 != nil { panels += 1 } }
            m.resetRecognition = { resets += 1 }
            m.openOrigin = { _, _ in XCTFail("Hidden speech cannot navigate"); return false }
            let prepared = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
                spokenText: "Ready?", manualFinish: true, stopSpeaking: true)
            XCTAssertEqual(prepared["canSayReply"] as? Bool, unplug)
            XCTAssertEqual(m.interceptsSpeech, unplug)
            if !unplug { XCTAssertEqual(resets, 0); XCTAssertEqual(m.lifecycleCounts.watchers, 0) }
            if scenario == "visual" {
                let visual = try await fallback(f, event: event)
                XCTAssertEqual(visual["phase"] as? String, "cancelled")
                XCTAssertEqual(resets, 0)
            } else {
                f.clock.time = 100.1
                _ = try m.audioStarted(event: event, instance: m.instance, uptime: f.clock.time, wall: f.clock.wallBase + f.clock.time)
                if unplug {
                    XCTAssertEqual(m.presentedChatEvent, event)
                    m.currentReadiness = { .undocked }; m.didUndock()
                    panels = 0
                }
                XCTAssertTrue(m.interceptsSpeech)
                XCTAssertNil(m.presentedChatEvent)
                XCTAssertFalse(m.canUseSpokenReply(event: event))
                m.currentReadiness = { .ready }
                f.clock.time = 101
                if scenario == "finished" {
                    _ = try m.audioEnded(event: event, instance: m.instance, uptime: f.clock.time, wall: f.clock.wallBase + f.clock.time, completed: true)
                } else {
                    m.recognized(.init(batch: UUID(), text: "Shut up", words: [
                        .init(text: "shut", start: 100.5, end: 100.65), .init(text: "up", start: 100.7, end: 100.85)], stableWords: 2))
                }
            }
            let state = try m.status(event: event, instance: m.instance)
            XCTAssertEqual(state["reason"] as? String, ["stop", "unplug"].contains(scenario) ? "user-stop-speaking" : "undocked")
            XCTAssertEqual(state["releaseRequested"] as? Bool, true)
            XCTAssertEqual(panels, 0); XCTAssertFalse(m.interceptsSpeech); XCTAssertNil(m.presentedChatEvent)
            XCTAssertEqual(f.calls.count, 0)
            await m.shutdown()
        }
    }
    func testUnplugWithdrawsOnlyUnclaimedOfferAndPreservesTypedDraft() async throws {
        for scenario in ["unplug", "stopped", "editing"] {
            let f = try fixture(), m = f.coordinator, event = UUID()
            var panel: NotificationReplyCoordinator.Presentation?
            m.showPresentation = { panel = $0 }
            _ = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "",
                spokenText: "Ready?", manualFinish: true, stopSpeaking: true)
            _ = try await fallback(f, event: event)
            XCTAssertEqual(panel?.canTypeReply, true)
            if scenario == "editing" { m.beginTyping(event: event); m.updateTypedText(event: event, text: "Keep this") }
            m.currentTypedReadiness = { .ready }
            if scenario == "stopped" { m.currentReadiness = { .listeningOff }; m.interrupted("listening-stopped") }
            else { m.currentReadiness = { .undocked }; m.didUndock() }
            m.checkBounds()
            if scenario == "editing" {
                XCTAssertEqual(panel?.replyText, "Keep this")
                XCTAssertEqual(panel?.phase, .composing)
            } else {
                XCTAssertNil(panel); XCTAssertNil(m.presentedChatEvent); XCTAssertFalse(m.interceptsSpeech)
            }
            XCTAssertEqual(f.calls.count, 0)
            await m.shutdown()
        }
    }
    func testNativeAcceptedArrivalObservationExpiresWithoutRetryOrHeavyState() async throws {
        let f = try fixture(), event = UUID()
        _ = try await prepare(f, event: event); try finish(f, event: event)
        _ = try await f.coordinator.mediaReleased(event: event, instance: f.coordinator.instance, released: true)
        await f.coordinator.waitForPendingDelivery()
        f.clock.time += 18; let envelope = try await claim(f, event: event)
        try await nativeAccepted(f, event: event, envelope: envelope)
        f.clock.time += 61; f.coordinator.checkBounds(); await f.coordinator.waitForPendingDelivery()
        let expired = try f.coordinator.status(event: event, instance: f.coordinator.instance)
        XCTAssertEqual(expired["phase"] as? String, "unavailable")
        XCTAssertEqual(expired["reason"] as? String, "relay-send-unconfirmed")
        XCTAssertEqual((expired["delivery"] as? [String: Any])?["state"] as? String, "unconfirmed")
        XCTAssertFalse(f.coordinator.hasOpenAttempt)
        XCTAssertEqual(f.coordinator.lifecycleCounts.watchers, 0); XCTAssertEqual(f.coordinator.lifecycleCounts.textBytes, 0)
        XCTAssertFalse(f.coordinator.lifecycleCounts.checkingBounds)
        XCTAssertEqual(f.calls.count, 1)
        await f.coordinator.shutdown()
    }
    func testBridgeReceiptNeedsExactClaimAndAcceptsOnlyTheMatchingRelay() async throws {
        let f = try fixture(), event = UUID()
        _ = try await prepare(f, event: event); try finish(f, event: event)
        _ = try await f.coordinator.mediaReleased(event: event, instance: f.coordinator.instance, released: true)
        await f.coordinator.waitForPendingDelivery()
        let relay = try XCTUnwrap(f.relays.latest), wall = f.clock.wallBase + f.clock.time
        for (id, source) in [(relay.request.id, relay.thread), (UUID(), relay.thread)] {
            f.coordinator.receiveBridgeReceipt(.init(id: id, state: .accepted, thread: f.origin.thread, relay: source, acceptedAt: wall), event: event)
        }
        XCTAssertEqual(try f.coordinator.status(event: event, instance: f.coordinator.instance)["phase"] as? String, "releasing")
        let envelope = try await claim(f, event: event)
        f.coordinator.receiveBridgeReceipt(.init(id: relay.request.id, state: .accepted, thread: f.origin.thread, relay: UUID(), acceptedAt: wall), event: event)
        XCTAssertEqual(try f.coordinator.status(event: event, instance: f.coordinator.instance)["phase"] as? String, "releasing")
        try await nativeAccepted(f, event: event, envelope: envelope)
        XCTAssertEqual(f.calls.count, 1)
        try await arrive(f, event: event, envelope: envelope)
        await f.coordinator.shutdown()
    }
    func testVisualFallbackStartsAtNewHUDAndFinalizesOnce() async throws {
        let f = try fixture(), event = UUID()
        var panels: [NotificationReplyCoordinator.Presentation] = []
        f.coordinator.showPresentation = { if let value = $0 { panels.append(value) } }
        _ = try await prepare(f, event: event)
        let first = try await fallback(f, event: event)
        XCTAssertEqual(first["opportunityKind"] as? String, "visual")
        XCTAssertEqual(first["visualDeliveredUptime"] as? Double, 90)
        XCTAssertEqual(first["opportunityUptime"] as? Double, 100, "An old delivered notice does not consume the new first HUD opportunity")
        XCTAssertEqual(panels.last?.phase, .waiting)
        XCTAssertEqual(panels.last?.commandSeconds, 7)
        f.clock.time = 106.5
        let duplicate = try await fallback(f, event: event)
        XCTAssertEqual(duplicate["opportunityUptime"] as? Double, 100)
        XCTAssertThrowsError(try f.coordinator.audioStarted(event: event, instance: f.coordinator.instance, uptime: 106.5, wall: f.clock.wallBase + 106.5))
        XCTAssertThrowsError(try f.coordinator.audioEnded(event: event, instance: f.coordinator.instance, uptime: 106.5, wall: f.clock.wallBase + 106.5, completed: true))
        f.coordinator.recognized(.init(batch: UUID(), text: "Reply yes End reply", words: [
            .init(text: "reply", start: 106.5, end: 106.6), .init(text: "yes", start: 106.7, end: 106.8),
            .init(text: "end", start: 107, end: 107.1), .init(text: "reply", start: 107.2, end: 107.3)], stableWords: 4))
        XCTAssertEqual(f.calls.count, 0, "Capture cannot submit before actual no-media/FIFO cleanup")
        _ = try await f.coordinator.mediaReleased(event: event, instance: f.coordinator.instance, released: true)
        await f.coordinator.waitForPendingDelivery()
        _ = try await f.coordinator.mediaReleased(event: event, instance: f.coordinator.instance, released: true)
        XCTAssertEqual(f.calls.count, 1)
        await f.coordinator.shutdown()
    }
    func testVisualFallbackNeverRevivesSpeechStalenessOrLostFrames() async throws {
        let f = try fixture(), event = UUID()
        _ = try await prepare(f, event: event)
        _ = try f.coordinator.audioStarted(event: event, instance: f.coordinator.instance, uptime: 100, wall: f.clock.wallBase + 100)
        do { _ = try await fallback(f, event: event); XCTFail("Started audio cannot become visual fallback") } catch {}
        _ = try f.coordinator.cancel(event: event, instance: f.coordinator.instance, reason: "done")
        _ = try await f.coordinator.mediaReleased(event: event, instance: f.coordinator.instance, released: false)
        let stale = UUID(); _ = try await prepare(f, event: stale)
        let handle = try FileHandle(forWritingTo: f.origin.rollout)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"type\":\"event_msg\",\"payload\":{\"type\":\"user_message\",\"message\":\"<send_user_message_question_reply>Yes</send_user_message_question_reply>\"}}\n".utf8))
        try handle.close()
        let result = try await fallback(f, event: stale)
        XCTAssertEqual(result["reason"] as? String, "originStale")
        XCTAssertNotEqual(result["phase"] as? String, "waiting")
        XCTAssertEqual(f.calls.count, 0)
        await f.coordinator.shutdown()
        let fresh = try fixture(), gap = UUID()
        _ = try await prepare(fresh, event: gap); _ = try await fallback(fresh, event: gap)
        fresh.coordinator.interrupted("recognition-audio-gap")
        XCTAssertEqual(try fresh.coordinator.status(event: gap, instance: fresh.coordinator.instance)["reason"] as? String, "recognition-audio-gap")
        XCTAssertThrowsError(try fresh.coordinator.audioStarted(event: gap, instance: fresh.coordinator.instance, uptime: 100, wall: fresh.clock.wallBase + 100))
        XCTAssertEqual(fresh.calls.count, 0)
        await fresh.coordinator.shutdown()
    }
    func testVisualFallbackKeepsReadinessInstanceClockAndExpiryGuards() async throws {
        for readiness: NotificationReplyCoordinator.Readiness in [.disabled, .listeningOff, .listenerUnavailable, .voiceActive, .voiceUnknown, .desktopUnavailable] {
            let f = try fixture(), event = UUID()
            f.coordinator.currentReadiness = { readiness }
            _ = try await prepare(f, event: event)
            do { _ = try await fallback(f, event: event); XCTFail("Unavailable reply cannot fall back") } catch {}
            XCTAssertEqual(f.calls.count, 0)
            await f.coordinator.shutdown()
        }
        let f = try fixture(), event = UUID()
        _ = try await prepare(f, event: event)
        do {
            _ = try await f.coordinator.fallbackReady(event: event, instance: UUID(), deliveredUptime: 90,
                deliveredWall: f.clock.wallBase + 90, skipReason: "agent-flow-speech-denied", expiresAt: .infinity)
            XCTFail("Different app instance must fail")
        } catch {}
        for (stamp, reason) in [(101.0, "agent-flow-speech-denied"), (90.0, "unknown")] {
            do {
                _ = try await f.coordinator.fallbackReady(event: event, instance: f.coordinator.instance, deliveredUptime: stamp,
                    deliveredWall: f.clock.wallBase + stamp, skipReason: reason, expiresAt: .infinity)
                XCTFail("Unknown skip or future clock must fail")
            } catch {}
        }
        let expired = try await f.coordinator.fallbackReady(event: event, instance: f.coordinator.instance, deliveredUptime: 90,
            deliveredWall: f.clock.wallBase + 90, skipReason: "agent-flow-speech-denied", expiresAt: f.clock.wallBase + 99)
        XCTAssertEqual(expired["reason"] as? String, "fallback-request-expired")
        XCTAssertEqual(f.calls.count, 0)
        await f.coordinator.shutdown()
    }
    func testProviderFailureFallbackAndExpiredAsyncValidation() async throws {
        let f = try fixture(), event = UUID()
        _ = try await prepare(f, event: event)
        let result = try await f.coordinator.fallbackReady(event: event, instance: f.coordinator.instance,
            deliveredUptime: 90, deliveredWall: f.clock.wallBase + 90,
            skipReason: "audio-unavailable-before-start", expiresAt: f.clock.wallBase + 103)
        XCTAssertEqual(result["opportunityKind"] as? String, "visual")
        f.clock.time = 107.2
        f.coordinator.recognized(.init(batch: UUID(), text: "Reply yes", words: [
            .init(text: "reply", start: 107.2, end: 107.3), .init(text: "yes", start: 107.4, end: 107.5)], stableWords: 2))
        XCTAssertEqual(try f.coordinator.status(event: event, instance: f.coordinator.instance)["phase"] as? String, "waiting", "Speech beyond seven seconds cannot activate")
        f.coordinator.processed(through: 108); f.clock.time = 109.6; f.coordinator.checkBounds()
        XCTAssertEqual(try f.coordinator.status(event: event, instance: f.coordinator.instance)["reason"] as? String, "no-command")
        XCTAssertEqual(f.calls.count, 0)
        await f.coordinator.shutdown()
        let g = try fixture(), pending = UUID()
        _ = try await prepare(g, event: pending)
        let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        g.coordinator.validateOrigin = { origin in
            try origin.validate(); entered.signal()
            guard release.wait(timeout: .now() + 3) == .success else { throw NotificationReplyOrigin.Failure.originUnavailable }
        }
        let task = Task { try await self.fallback(g, event: pending) }
        let validating = await Task.detached { entered.wait(timeout: .now() + 2) == .success }.value
        XCTAssertTrue(validating)
        g.clock.time += 4; release.signal()
        let expired = try await task.value
        XCTAssertEqual(expired["reason"] as? String, "fallback-request-expired")
        XCTAssertTrue(expired["opportunityUptime"] is NSNull)
        XCTAssertEqual(g.calls.count, 0)
        await g.coordinator.shutdown()
    }
    func testExactReleaseAndNextPrepareAreIndependent() async throws {
        let f = try fixture(), first = UUID(), second = UUID()
        var latest: UUID?
        f.coordinator.outcome = { event, _, _, isFirst in if isFirst { latest = event } }
        let response = try await prepare(f, event: first)
        let path = URL(fileURLWithPath: try XCTUnwrap(response["statusFile"] as? String))
        let attributes = try FileManager.default.attributesOfItem(atPath: path.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        let text = try String(contentsOf: path, encoding: .utf8)
        XCTAssertFalse(text.contains("Fixture notification ready."))
        try finish(f, event: first)
        XCTAssertEqual(f.calls.count, 0)
        XCTAssertFalse(f.coordinator.interceptsSpeech)
        _ = try await prepare(f, event: second)
        _ = try await f.coordinator.mediaReleased(event: first, instance: f.coordinator.instance, released: true)
        await f.coordinator.waitForPendingDelivery()
        XCTAssertEqual(f.calls.count, 1)
        XCTAssertEqual(try f.coordinator.status(event: first, instance: f.coordinator.instance)["phase"] as? String, "releasing")
        XCTAssertEqual(try f.coordinator.status(event: second, instance: f.coordinator.instance)["phase"] as? String, "preparing")
        XCTAssertEqual(latest, second, "An older pending delivery must not take over the newest command outcome")
        _ = try await f.coordinator.mediaReleased(event: first, instance: f.coordinator.instance, released: true)
        XCTAssertEqual(f.calls.count, 1)
        await f.coordinator.shutdown()
    }
    func testLiveDraftUsesCoreWithoutWritingSpeechToMetadata() async throws {
        let f = try fixture(), event = UUID(), batch = UUID()
        var presentations: [NotificationReplyCoordinator.Presentation] = []
        f.coordinator.showPresentation = { if let value = $0 { presentations.append(value) } }
        let response = try await prepare(f, event: event)
        f.clock.time += 0.1
        _ = try f.coordinator.audioStarted(event: event, instance: f.coordinator.instance, uptime: f.clock.time, wall: f.clock.wallBase + f.clock.time)
        f.clock.time += 0.1
        _ = try f.coordinator.audioEnded(event: event, instance: f.coordinator.instance, uptime: f.clock.time, wall: f.clock.wallBase + f.clock.time, completed: true)
        f.clock.time += 1
        let first = NotificationReplyCore.Recognition(batch: batch, text: "Reply private answer", words: [
            .init(text: "reply", start: 100.5, end: 100.6), .init(text: "private", start: 100.7, end: 100.8),
            .init(text: "answer", start: 100.9, end: 101)], stableWords: 1)
        f.coordinator.recognized(first)
        XCTAssertEqual(presentations.last?.replyText, "private answer")
        let count = presentations.count
        f.coordinator.recognized(first)
        XCTAssertEqual(presentations.count, count, "No-text frames do not rebuild native panels.")
        let path = try XCTUnwrap(response["statusFile"] as? String)
        await f.coordinator.waitForPendingDelivery()
        XCTAssertFalse(try String(contentsOfFile: path).contains("private answer"))
        XCTAssertEqual(presentations.last?.spokenText, "Fixture notification ready.")
        await f.coordinator.shutdown()
    }
    func testExpiredUnclaimedRelayRetiresItsObserverWithoutAnotherNotification() async throws {
        let f = try fixture(), event = UUID()
        _ = try await prepare(f, event: event); try finish(f, event: event)
        _ = try await f.coordinator.mediaReleased(event: event, instance: f.coordinator.instance, released: true)
        await f.coordinator.waitForPendingDelivery()
        XCTAssertGreaterThan(f.coordinator.lifecycleCounts.textBytes, 0, "Body stays app-owned until the relay claims or expires")
        XCTAssertGreaterThan(f.coordinator.lifecycleCounts.watchers, 0)
        f.coordinator.checkBounds()
        XCTAssertTrue(f.coordinator.lifecycleCounts.checkingBounds)
        f.clock.time += 61; f.coordinator.checkBounds()
        await Task.yield()
        XCTAssertEqual(f.coordinator.lifecycleCounts.watchers, 0)
        XCTAssertFalse(f.coordinator.lifecycleCounts.checkingBounds)
        XCTAssertEqual(try f.coordinator.status(event: event, instance: f.coordinator.instance)["phase"] as? String, "cancelled")
        await f.coordinator.shutdown()
    }
    func testUnavailableAttemptLeavesAmbientRecognitionAlone() async throws {
        let f = try fixture(), event = UUID()
        f.coordinator.settings.enabled = false
        var resets = 0; f.coordinator.resetRecognition = { resets += 1 }
        let status = try await prepare(f, event: event)
        XCTAssertEqual(status["phase"] as? String, "unavailable")
        XCTAssertEqual(resets, 0)
        XCTAssertFalse(f.coordinator.interceptsSpeech)
        f.clock.time += 11; f.coordinator.checkBounds()
        XCTAssertFalse(f.coordinator.hasOpenAttempt)
        await f.coordinator.shutdown()
    }
    func testSharedSpellingEditsCancelOnlyAffectedUnsentAttempt() async throws {
        guard let expected = ProcessInfo.processInfo.environment["HCHAT_CONTROL_FIXTURE_HOME"],
              expected == ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path == URL(fileURLWithPath: expected).resolvingSymlinksInPath().path,
              FileManager.default.fileExists(atPath: URL(fileURLWithPath: expected).appendingPathComponent("control-fixture-owner").path)
        else { throw XCTSkip("Run scripts/test-control-integration.sh to supply an isolated home.") }
        let saved = UserDefaults.standard.object(forKey: "phraseDictionaries")
        let similar = UserDefaults.standard.object(forKey: "similarPhrases")
        defer {
            UserDefaults.standard.set(saved, forKey: "phraseDictionaries")
            UserDefaults.standard.set(similar, forKey: "similarPhrases")
        }
        let model = GateModel(enableSpotifyControl: false)
        let f = try fixture(coordinator: model.notificationReplies), first = UUID(), second = UUID()
        model.similarPhrases = true
        _ = try await prepare(f, event: first)
        XCTAssertNotNil(model.notificationReplies.presentedChatEvent)
        let cachedForms = model.notificationReplies.commandForms()
        let builds = model.notificationCommandBuildCount
        for _ in 0..<256 {
            XCTAssertEqual(model.notificationReplies.commandForms(), cachedForms)
            XCTAssertTrue(model.phrasePatterns.contains { $0.ownerKey == "notificationOpenChat" })
        }
        XCTAssertEqual(model.notificationCommandBuildCount, builds, "Speech/display reads must not rebuild configured notification forms or patterns")
        model.phraseDictionaries["unrelated-fixture-key"] = ["fixture spelling"]
        XCTAssertEqual(try f.coordinator.status(event: first, instance: f.coordinator.instance)["phase"] as? String, "preparing")
        model.phraseDictionaries[NotificationReplyCore.Commands.endReplySpellingKey] = ["Finish response"]
        XCTAssertEqual(try f.coordinator.status(event: first, instance: f.coordinator.instance)["reason"] as? String, "settings-changed")
        _ = try await f.coordinator.mediaReleased(event: first, instance: f.coordinator.instance, released: true)
        _ = try await prepare(f, event: second)
        model.similarPhrases = false
        XCTAssertEqual(try f.coordinator.status(event: second, instance: f.coordinator.instance)["reason"] as? String, "settings-changed")
        XCTAssertEqual(f.calls.count, 0)
        _ = try await f.coordinator.mediaReleased(event: second, instance: f.coordinator.instance, released: true)
        model.similarPhrases = true
        let spellings: [(NotificationReplyControl, String)] = [
            (.reply, "Answer notice"), (.end, "Finish response"), (.cancel, "Discard response"),
            (.stop, "Quiet notification"), (.openChat, "Visit notification fixture")]
        for (control, spelling) in spellings {
            let before = model.notificationCommandBuildCount
            model.phraseDictionaries[control.spellingKey] = [spelling]
            XCTAssertGreaterThan(model.notificationCommandBuildCount, before)
            let actual = model.notificationReplies.commandForms()
            let forms: [[String]]
            switch control {
            case .reply: forms = actual.replyForms
            case .end: forms = actual.endReplyForms
            case .cancel: forms = actual.cancelReplyForms
            case .stop: forms = actual.stopSpeakingForms
            case .openChat: forms = actual.openChatForms
            }
            XCTAssertTrue(forms.contains(PhraseMatcher.words(spelling)), "The edited spelling is available synchronously")
        }
        model.similarPhrases = false
        XCTAssertEqual(model.notificationReplies.commandForms(), .init(alternateSpellings: false))
        model.similarPhrases = true
        let alias = "Visit notification fixture"
        @MainActor func hasAlias() -> Bool {
            model.phrasePatterns.contains { $0.ownerKey == "notificationOpenChat" && $0.kind(for: alias) != nil }
        }
        XCTAssertTrue(hasAlias())
        let file = CustomScriptPhrases.file, savedFile = try? Data(contentsOf: CustomScriptPhrases.file)
        defer {
            if let savedFile { try? savedFile.write(to: file) }
            else { try? FileManager.default.removeItem(at: file) }
        }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let custom = CustomScriptPhrases.Command(name: "Cached notice fixture", phrases: [alias],
            executable: "/usr/bin/true", arguments: [], workingDirectory: nil)
        try JSONEncoder().encode([custom]).write(to: file)
        model.loadCustomScriptPhrases()
        XCTAssertFalse(hasAlias(), "A reloaded custom literal immediately keeps its existing priority")
        let customBuilds = model.notificationCommandBuildCount
        model.loadCustomScriptPhrases()
        XCTAssertEqual(model.notificationCommandBuildCount, customBuilds, "An unchanged custom file does not rebuild notification patterns")
        try Data("[".utf8).write(to: file)
        model.loadCustomScriptPhrases()
        XCTAssertTrue(hasAlias(), "Removing invalid custom ownership restores the configured notification pattern immediately")
        model.notificationReplies.settings.enabled = false
        XCTAssertFalse(hasAlias())
        model.notificationReplies.settings.enabled = true
        XCTAssertTrue(hasAlias(), "Enabling replies restores the current cached forms in the same turn")
        XCTAssertEqual(f.calls.count, 0, "Configuration checks never submit a reply")
        await f.coordinator.shutdown()
    }
    func testIntentionalCaptureCutKeepsReplyHUDUntilGenuinePostCutLoss() async throws {
        let f = try fixture(), event = UUID()
        let cursor = SpeechCaptureCursor(clock: { f.clock.time })
        var boundary = SpeechContextBoundary(), continuity = SpeechContinuity()
        var phases: [NotificationReplyCore.Phase] = []
        f.coordinator.showPresentation = { if let value = $0 { phases.append(value.phase) } }
        let consumed = cursor.capture()
        XCTAssertFalse(try XCTUnwrap(continuity.admit(sequence: consumed.sequence, capturedAt: consumed.capturedAt, boundary: &boundary)).audioGap)
        let queued = [cursor.capture(), cursor.capture()]
        f.coordinator.resetRecognition = {
            let cut = cursor.boundary()
            boundary.invalidate(at: cut.capturedAt, nextSequence: cut.sequence)
        }
        _ = try await prepare(f, event: event)
        for frame in queued {
            XCTAssertNil(continuity.admit(sequence: frame.sequence, capturedAt: frame.capturedAt, boundary: &boundary))
        }
        let fresh = cursor.capture()
        let admitted = try XCTUnwrap(continuity.admit(sequence: fresh.sequence, capturedAt: fresh.capturedAt, boundary: &boundary))
        XCTAssertTrue(admitted.contextReset); XCTAssertFalse(admitted.audioGap)
        // This is the listener's actual interruption predicate, using the same
        // shared admission policy and real coordinator; no model/capture is started.
        if admitted.audioGap { f.coordinator.interrupted("recognition-audio-gap") }
        XCTAssertEqual(try f.coordinator.status(event: event, instance: f.coordinator.instance)["phase"] as? String, "preparing")
        f.clock.time = 100.1
        _ = try f.coordinator.audioStarted(event: event, instance: f.coordinator.instance, uptime: f.clock.time, wall: f.clock.wallBase + f.clock.time)
        f.clock.time = 100.2
        _ = try f.coordinator.audioEnded(event: event, instance: f.coordinator.instance, uptime: f.clock.time, wall: f.clock.wallBase + f.clock.time, completed: true)
        f.clock.time = 101
        f.coordinator.recognized(.init(batch: UUID(), text: "Reply yes", words: [
            .init(text: "reply", start: 100.5, end: 100.6), .init(text: "yes", start: 100.7, end: 100.8)], stableWords: 1))
        XCTAssertEqual(phases.suffix(4), [.preparing, .announcing, .waiting, .composing])
        XCTAssertTrue(f.coordinator.interceptsSpeech)
        _ = cursor.capture() // One genuinely missing post-boundary buffer.
        let afterLoss = cursor.capture()
        let lost = try XCTUnwrap(continuity.admit(sequence: afterLoss.sequence, capturedAt: afterLoss.capturedAt, boundary: &boundary))
        XCTAssertTrue(lost.audioGap)
        if lost.audioGap { f.coordinator.interrupted("recognition-audio-gap") }
        let status = try f.coordinator.status(event: event, instance: f.coordinator.instance)
        XCTAssertEqual(status["phase"] as? String, "cancelled")
        XCTAssertEqual(status["reason"] as? String, "recognition-audio-gap")
        XCTAssertFalse(f.coordinator.interceptsSpeech); XCTAssertEqual(f.calls.count, 0)
        _ = try await f.coordinator.mediaReleased(event: event, instance: f.coordinator.instance, released: true)
        await f.coordinator.shutdown()
    }
    func testFirstMissingPostCutBufferStillCancelsBeforeAnnouncement() async throws {
        let f = try fixture(), event = UUID()
        var boundary = SpeechContextBoundary(), continuity = SpeechContinuity()
        f.coordinator.resetRecognition = { boundary.invalidate(at: f.clock.time, nextSequence: 3) }
        _ = try await prepare(f, event: event)
        let admitted = try XCTUnwrap(continuity.admit(sequence: 5, capturedAt: f.clock.time + 0.1, boundary: &boundary))
        XCTAssertTrue(admitted.contextReset); XCTAssertTrue(admitted.audioGap)
        XCTAssertEqual(continuity.missingFrames, 2)
        if admitted.audioGap { f.coordinator.interrupted("recognition-audio-gap") }
        XCTAssertEqual(try f.coordinator.status(event: event, instance: f.coordinator.instance)["reason"] as? String, "recognition-audio-gap")
        XCTAssertEqual(f.calls.count, 0)
        await f.coordinator.shutdown()
    }
    func testReplySettingsShareSavedValuesAndCancelAnUnsentAttempt() async throws {
        let f = try fixture(), event = UUID(), settings = f.coordinator.settings
        _ = try await prepare(f, event: event)
        settings.replySeconds = 180
        XCTAssertEqual(settings.limits.replySeconds, 180)
        XCTAssertEqual(try f.coordinator.status(event: event, instance: f.coordinator.instance)["reason"] as? String, "settings-changed")
        settings.idleSeconds = 1; XCTAssertEqual(settings.idleSeconds, 10)
        settings.replySeconds = 999; XCTAssertEqual(settings.replySeconds, 180)
        settings.enabled = false
        XCTAssertEqual(f.coordinator.readiness, .disabled)
        XCTAssertEqual(f.calls.count, 0)
        _ = try await f.coordinator.mediaReleased(event: event, instance: f.coordinator.instance, released: false)
        await f.coordinator.shutdown()
    }
    func testNativeHUDIsCompactKeepsPlacementAndDismissesUnsentWithoutShowingWindows() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("No native displays available for inert panel layout") }
        let f = try fixture(), event = UUID()
        let name = "HChatHUDTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let active = NSApplication.shared.isActive
        let hud = NotificationReplyHUD(defaults: defaults, showsWindows: false)
        hud.onDismiss = { f.coordinator.dismiss(event: $0) }
        f.coordinator.showPresentation = { hud.show($0) }
        _ = try await prepare(f, event: event)
        XCTAssertEqual(hud.panels.count, NSScreen.screens.count)
        let panel = try XCTUnwrap(hud.panels.values.first)
        XCTAssertFalse(panel.isVisible)
        XCTAssertFalse(panel.canBecomeKey); XCTAssertFalse(panel.canBecomeMain)
        XCTAssertTrue(panel.isMovable, "The actual borderless native panel must permit a header drag")
        XCTAssertFalse(panel.ignoresMouseEvents)
        XCTAssertTrue(panel.host.acceptsFirstMouse(for: nil))
        let moved = panel.frame.offsetBy(dx: 12, dy: -12)
        panel.setFrame(moved, display: false)
        panel.windowDidMove(Notification(name: NSWindow.didMoveNotification, object: panel))
        hud.show(.init(event: event, phase: .composing, reason: "", spokenText: String(repeating: "Original notification stays complete. ", count: 55), replyText: String(repeating: "These are the live reply words. ", count: 30)))
        XCTAssertEqual(panel.frame.minX, moved.minX, accuracy: 0.1)
        XCTAssertEqual(panel.frame.maxY, moved.maxY, accuracy: 0.1)
        XCTAssertLessThanOrEqual(panel.frame.height, 260)
        let longHeight = panel.frame.height
        XCTAssertLessThanOrEqual(panel.host.fittingSize.height, panel.frame.height + 1, "Both scroll areas must fit without cropping the controls")
        try captureInertPanel(panel, name: "long-reply")
        hud.show(.init(event: event, phase: .composing, reason: "", spokenText: "Ready.", replyText: "Yes."))
        XCTAssertLessThan(panel.frame.height, longHeight, "Short content must fit instead of forcing the height cap")
        XCTAssertLessThanOrEqual(panel.frame.height, 208)
        XCTAssertEqual(panel.frame.maxY, moved.maxY, accuracy: 0.1)
        try captureInertPanel(panel, name: "short-reply")
        hud.show(.init(event: event, phase: .waiting, reason: "", spokenText: "Ready."))
        XCTAssertLessThanOrEqual(panel.host.fittingSize.height, panel.frame.height + 1)
        try captureInertPanel(panel, name: "waiting-seven-seconds")
        // Each phase is its own fixture event: the panel keeps an event's first outcome. — Claude Opus 5.5
        for phase in [NotificationReplyCore.Phase.preparing, .announcing, .waiting, .composing, .releasing, .cancelled, .unavailable, .queued, .delivered] {
            hud.show(.init(event: UUID(), phase: phase, reason: "", spokenText: "Exact original notification remains readable.", replyText: phase == .composing ? "Reply draft." : ""))
            XCTAssertLessThanOrEqual(panel.host.fittingSize.height, panel.frame.height + 1)
            try captureInertPanel(panel, name: "reference-" + phase.rawValue)
        }
        hud.show(.init(event: event, phase: .waiting, reason: "", spokenText: "Exact original notification remains readable.", confirmingReply: true))
        XCTAssertLessThanOrEqual(panel.host.fittingSize.height, panel.frame.height + 1)
        try captureInertPanel(panel, name: "reference-confirming")
        hud.show(.init(event: event, phase: .announcing, reason: "", spokenText: "Exact original notification remains readable.", canSayStopSpeaking: true))
        XCTAssertLessThanOrEqual(panel.host.fittingSize.height, panel.frame.height + 1)
        try captureInertPanel(panel, name: "announcing-stop-speaking")
        hud.show(.init(event: event, phase: .cancelled, reason: "user-stop-speaking", spokenText: "Exact original notification remains readable."))
        try captureInertPanel(panel, name: "stop-requested")
        hud.show(.init(event: event, phase: .releasing, reason: "end-reply", spokenText: "Exact original notification remains readable.", deliveryPending: true))
        try captureInertPanel(panel, name: "delivery-pending")
        let unconfirmed = NotificationReplyCoordinator.Presentation(event: event, phase: .unavailable, reason: "relay-send-unconfirmed", spokenText: "Exact original notification remains readable.")
        XCTAssertEqual(NotificationReplyHUDContent.statusTitle(unconfirmed.phase, reason: unconfirmed.reason), "Delivery unconfirmed")
        XCTAssertEqual(NotificationReplyHUDContent(presentation: unconfirmed).detail, "Check the original chat. It won't be sent again.")
        hud.show(unconfirmed)
        try captureInertPanel(panel, name: "relay-delivery-unconfirmed")
        XCTAssertFalse(panel.isVisible)
        hud.dismissCurrent()
        XCTAssertTrue(hud.panels.isEmpty)
        XCTAssertFalse(f.coordinator.interceptsSpeech)
        let result = try f.coordinator.status(event: event, instance: f.coordinator.instance)
        XCTAssertEqual(result["reason"] as? String, "user-dismissed")
        XCTAssertEqual(result["releaseRequested"] as? Bool, true)
        hud.show(.init(event: event, phase: .cancelled, reason: "user-dismissed", spokenText: ""))
        XCTAssertTrue(hud.panels.isEmpty, "A later update cannot reopen a dismissed event")
        XCTAssertEqual(f.calls.count, 0)
        XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, front)
        XCTAssertEqual(NSApplication.shared.isActive, active)
        await f.coordinator.shutdown()
    }
    // Ethan was mid-reply and only saw "Reply cancelled". Endings now say why, from the recorded
    // reason, and Nothing sent appears only where the send was never claimed. — Claude Opus 5.5
    func testReplyOutcomeWordingNamesCauseAndNeverClaimsUnsentAfterClaim() {
        typealias P = NotificationReplyCoordinator.Presentation
        func text(_ value: P) -> (String, String) {
            let content = NotificationReplyHUDContent(presentation: value)
            return (content.title, content.detail)
        }
        let reference = "Exact original notification remains readable."
        let cases: [(P, String, String)] = [
            (P(event: UUID(), phase: .cancelled, reason: "recognition-audio-gap", spokenText: reference, replyAccepted: true),
             "Reply interrupted", "Microphone audio was interrupted. Nothing sent."),
            (P(event: UUID(), phase: .cancelled, reason: "idle-safety-limit", spokenText: reference, replyAccepted: true),
             "Reply interrupted", "Stopped after a long pause. Nothing sent."),
            (P(event: UUID(), phase: .cancelled, reason: "end-command-unconfirmed", spokenText: reference, replyAccepted: true),
             "Reply interrupted", "End reply wasn't confirmed. Nothing sent."),
            (P(event: UUID(), phase: .cancelled, reason: "cancel-reply", spokenText: reference, replyAccepted: true),
             "Reply cancelled", "Nothing sent."),
            (P(event: UUID(), phase: .cancelled, reason: "reply-command-unconfirmed", spokenText: reference),
             "Reply not started", "Reply wasn't confirmed. Nothing sent."),
            (P(event: UUID(), phase: .cancelled, reason: "no-command", spokenText: reference), "No reply", "Nothing sent."),
            // A Start Voice Phrase heard instead of Reply is a quiet No reply, never a warning.
            // Found and fixed by Claude Opus 5.5. — Claude Opus 5.5
            (P(event: UUID(), phase: .cancelled, reason: "start-voice-command", spokenText: reference),
             "No reply", "No reply was started. Nothing sent."),
            (P(event: UUID(), phase: .unavailable, reason: "voiceActive", spokenText: reference), "Reply unavailable", "Available after Codex Voice ends."),
            (P(event: UUID(), phase: .cancelled, reason: "voiceActive", spokenText: reference, replyAccepted: true),
             "Reply interrupted", "Codex Voice took priority. Nothing sent."),
            (P(event: UUID(), phase: .cancelled, reason: "an-unlisted-reason", spokenText: reference, replyAccepted: true), "Reply interrupted", "Nothing sent."),
            (P(event: UUID(), phase: .cancelled, reason: "codexUnavailable", spokenText: reference, replyAccepted: true),
             "Reply interrupted", "Couldn't verify Codex. Nothing sent."),
            (P(event: UUID(), phase: .unavailable, reason: "codexUnavailable", spokenText: reference),
             "Reply unavailable", "Couldn't verify Codex."),
            (P(event: UUID(), phase: .cancelled, reason: "owner-lost", spokenText: reference, deliveryCommitted: true, replyAccepted: true),
             "Delivery unconfirmed", "Check the original chat. It won't be sent again."),
            (P(event: UUID(), phase: .releasing, reason: "end-reply", spokenText: reference, replyAccepted: true), "Sending reply…", "Getting ready to send."),
            (P(event: UUID(), phase: .releasing, reason: "end-reply", spokenText: reference, deliveryPending: true, replyAccepted: true),
             "Sending reply…", "Sending to the original chat."),
            (P(event: UUID(), phase: .composing, reason: "", spokenText: reference, replyAccepted: true, manualFinish: true),
             "Listening to your reply", "Pauses keep listening."),
            (P(event: UUID(), phase: .composing, reason: "", spokenText: reference, replyAccepted: true, media: .unconfirmed),
             "Listening to your reply", "Couldn't confirm the browser video paused."),
            (P(event: UUID(), phase: .cancelled, reason: "recognition-audio-gap", spokenText: reference),
             "Reply unavailable", "Microphone audio was interrupted. Nothing sent."),
            (P(event: UUID(), phase: .cancelled, reason: "media-release-before-dispatch", spokenText: reference, replyAccepted: true),
             "Reply interrupted", "The reply connection ended early. Nothing sent."),
            (P(event: UUID(), phase: .cancelled, reason: "cancel-command-unconfirmed", spokenText: reference, replyAccepted: true),
             "Reply interrupted", "Cancel reply wasn't confirmed. Nothing sent."),
        ]
        for (value, title, detail) in cases {
            XCTAssertEqual(text(value).0, title, value.reason)
            XCTAssertEqual(text(value).1, detail, value.reason)
        }
        XCTAssertEqual(NotificationReplyHUDContent.statusTitle(.cancelled, reason: "recognition-audio-gap"), "Reply interrupted",
            "Last command never calls an unrequested ending Reply cancelled")
        XCTAssertEqual(NotificationReplyHUDContent.statusTitle(.cancelled, reason: "start-voice-command"), "No reply",
            "Last command and history don't call the wake hand-off an interruption")
        XCTAssertFalse(NotificationReplyHUDContent.warns(P(event: UUID(), phase: .cancelled, reason: "start-voice-command", spokenText: reference)),
            "The wake hand-off keeps the quiet No reply styling")
        XCTAssertEqual(NotificationReplyHUDContent.statusTitle(.releasing, reason: "end-reply"), "Sending reply…")
        XCTAssertEqual(NotificationReplyCoordinator.Readiness.codexUnavailable.message, "Couldn't verify Codex.")
        let pending = P(event: UUID(), phase: .composing, reason: "", spokenText: reference, replyText: "yes", replyAccepted: true, confirmingFinish: .end)
        XCTAssertEqual(NotificationReplyHUDContent(presentation: pending).title, "Confirming End reply…")
        XCTAssertEqual(NotificationReplyHUDContent(presentation: pending).detail, "", "A pending End reply shows no other note")
        XCTAssertEqual(NotificationReplyHUD.readSeconds(cases[0].0), 10, "An interrupted reply gets time to read")
        XCTAssertEqual(NotificationReplyHUD.readSeconds(cases[3].0), 3, "A chosen Cancel reply keeps the old read time")
        XCTAssertEqual(NotificationReplyHUD.readSeconds(cases[6].0), 3, "A reply that never started keeps the old read time")
        XCTAssertEqual(NotificationReplyHUD.readSeconds(cases[4].0), 10, "A Reply that was heard but not confirmed is a warning")
    }
    func testPendingFinishAndVideoReceiptLayoutWithoutShowingWindows() throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("No native displays for inert layout") }
        let name = "HChatPendingControls." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let hud = NotificationReplyHUD(defaults: defaults, showsWindows: false)
        defer { hud.clear() }
        let reference = "The exact original notification remains readable."
        for finish in [NotificationReplyControl.end, .cancel] {
            let value = NotificationReplyCoordinator.Presentation(event: UUID(), phase: .composing, reason: "",
                spokenText: reference, replyText: "Keep these reply words visible.", replyAccepted: true,
                manualFinish: true, confirmingFinish: finish)
            XCTAssertEqual(NotificationReplyHUDContent(presentation: value).title, "Confirming \(finish.phrase)…")
            hud.show(value)
            let panel = try XCTUnwrap(hud.panels.values.first)
            XCTAssertLessThanOrEqual(panel.host.fittingSize.height, panel.frame.height + 1)
            try captureInertPanel(panel, name: "pending-" + finish.rawValue)
        }
        for media in [NotificationReplyCoordinator.MediaHold.paused, .unconfirmed] {
            let value = NotificationReplyCoordinator.Presentation(event: UUID(), phase: .composing, reason: "",
                spokenText: reference, replyText: "Keep these reply words visible.", replyAccepted: true,
                manualFinish: true, media: media)
            hud.show(value)
            let panel = try XCTUnwrap(hud.panels.values.first)
            XCTAssertLessThanOrEqual(panel.host.fittingSize.height, panel.frame.height + 1)
            try captureInertPanel(panel, name: media == .paused ? "video-paused-receipt" : "video-pause-unconfirmed")
        }
        let unfinished = UUID()
        hud.show(.init(event: unfinished, phase: .composing, reason: "", spokenText: reference,
            replyText: "These words were not deliberately discarded.", replyAccepted: true))
        hud.show(.init(event: unfinished, phase: .cancelled, reason: "cancel-command-unconfirmed", spokenText: "", replyAccepted: true))
        XCTAssertEqual(hud.presentation?.replyText, "These words were not deliberately discarded.")
        XCTAssertEqual(NotificationReplyHUD.readSeconds(try XCTUnwrap(hud.presentation)), 10)
        let panel = try XCTUnwrap(hud.panels.values.first)
        XCTAssertLessThanOrEqual(panel.host.fittingSize.height, panel.frame.height + 1)
        try captureInertPanel(panel, name: "cancel-unconfirmed")
    }
    // The panel keeps the first outcome, the exact reference and the words that didn't go, for its own
    // finite read time, even though the coordinator hides at release. Display only. — Claude Opus 5.5
    func testInterruptedReplyStaysReadableAfterReleaseHide() throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("No native displays available for inert panel layout") }
        let name = "HChatHUDOutcomeTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let hud = NotificationReplyHUD(defaults: defaults, showsWindows: false)
        let event = UUID(), reference = "Exact original notification remains readable."
        // Manual composition adds a detail line; the words, reference and hint must still fit.
        hud.show(.init(event: UUID(), phase: .composing, reason: "", spokenText: String(repeating: "Original notification stays complete. ", count: 55),
            replyText: String(repeating: "These are the live reply words. ", count: 30), replyAccepted: true, manualFinish: true))
        if let panel = hud.panels.values.first {
            XCTAssertLessThanOrEqual(panel.host.fittingSize.height, panel.frame.height + 1, "Manual composition must not crop the hint")
            try captureInertPanel(panel, name: "manual-long-reply")
        }
        hud.show(.init(event: UUID(), phase: .cancelled, reason: "finalized-recognition-changed", spokenText: String(repeating: "Original notification stays complete. ", count: 55),
            replyText: String(repeating: "These are the live reply words. ", count: 30), replyAccepted: true))
        if let panel = hud.panels.values.first {
            XCTAssertLessThanOrEqual(panel.host.fittingSize.height, panel.frame.height + 1, "An outcome's cause and kept words must not crop the reference")
        }
        hud.show(.init(event: event, phase: .composing, reason: "", spokenText: reference, replyText: "Ship it after the", replyAccepted: true))
        hud.show(.init(event: event, phase: .cancelled, reason: "recognition-audio-gap", spokenText: "", replyAccepted: true))
        hud.show(nil)
        XCTAssertFalse(hud.panels.isEmpty, "An interrupted reply outlives the release hide")
        XCTAssertEqual(hud.presentation?.reason, "recognition-audio-gap")
        XCTAssertEqual(hud.presentation?.spokenText, reference, "The exact reference stays readable after retirement")
        XCTAssertEqual(hud.presentation?.replyText, "Ship it after the", "The words that didn't go stay visible")
        if let panel = hud.panels.values.first {
            XCTAssertLessThanOrEqual(panel.host.fittingSize.height, panel.frame.height + 1)
            try captureInertPanel(panel, name: "reply-interrupted")
        }
        hud.show(.init(event: event, phase: .cancelled, reason: "owner-lost", spokenText: "", replyAccepted: true))
        XCTAssertEqual(hud.presentation?.reason, "recognition-audio-gap", "A later re-cancel can't replace the actual cause")
        hud.clear()
        XCTAssertTrue(hud.panels.isEmpty)
        let cancelled = UUID()
        hud.show(.init(event: cancelled, phase: .composing, reason: "", spokenText: reference, replyText: "Never mind", replyAccepted: true))
        hud.show(.init(event: cancelled, phase: .cancelled, reason: "cancel-reply", spokenText: "", replyAccepted: true))
        XCTAssertEqual(hud.presentation?.replyText, "", "A reply Ethan cancelled doesn't show its discarded words")
        XCTAssertEqual(hud.presentation?.spokenText, reference)
        let missed = UUID()
        hud.show(.init(event: missed, phase: .waiting, reason: "", spokenText: reference))
        hud.show(.init(event: missed, phase: .cancelled, reason: "no-command", spokenText: ""))
        hud.show(nil)
        XCTAssertTrue(hud.panels.isEmpty, "An unanswered notification still hides at release")
        let sent = UUID()
        hud.show(.init(event: sent, phase: .unavailable, reason: "relay-send-unconfirmed", spokenText: reference, replyText: "yes", deliveryCommitted: true, replyAccepted: true))
        hud.show(.init(event: sent, phase: .delivered, reason: "end-reply", spokenText: "", replyAccepted: true))
        XCTAssertEqual(hud.presentation?.phase, .delivered, "An actual arrival may replace Delivery unconfirmed")
        XCTAssertEqual(hud.presentation?.replyText, "yes")
        hud.show(nil)
        XCTAssertFalse(hud.panels.isEmpty, "Reply sent stays for its own read time")
        hud.clear()
    }
    // Ethan's accepted reply used to vanish at release: sent, unconfirmed and failed looked alike.
    // Its first outcome now reaches the panel that showed it; the coordinator still hides after. — Claude Opus 5.5
    func testAcceptedReplyOutcomeReachesItsPanelAfterRelease() async throws {
        for delivered in [true, false] {
            let f = try fixture(), event = UUID()
            var shown: [NotificationReplyCoordinator.Presentation?] = []
            f.coordinator.showPresentation = { shown.append($0) }
            _ = try await prepare(f, event: event); try finish(f, event: event)
            XCTAssertEqual(shown.compactMap { $0 }.last?.phase, .releasing)
            XCTAssertEqual(shown.compactMap { $0 }.last?.replyText, "yes", "Releasing shows the exact words being sent")
            _ = try await f.coordinator.mediaReleased(event: event, instance: f.coordinator.instance, released: true)
            await f.coordinator.waitForPendingDelivery()
            XCTAssertEqual(shown.compactMap { $0 }.last?.deliveryPending, true)
            if delivered { try await arrive(f, event: event, envelope: claim(f, event: event)) }
            else { f.coordinator.interrupted("recognition-audio-gap") }
            let last = try XCTUnwrap(shown.compactMap { $0 }.last)
            XCTAssertEqual(last.phase, delivered ? .delivered : .cancelled)
            XCTAssertTrue(last.replyAccepted)
            XCTAssertEqual(last.spokenText, "Fixture notification ready.")
            if delivered { XCTAssertTrue(last.deliveryCommitted) }
            else { XCTAssertEqual(NotificationReplyHUDContent(presentation: last).detail, "Microphone audio was interrupted. Nothing sent.") }
            if case .some(.none) = shown.last {} else { XCTFail("The coordinator still hides at release; the panel owns the read time") }
            XCTAssertEqual(f.calls.count, 1)
            await f.coordinator.shutdown()
        }
    }
    // A speaker that releases mid-reply used to hide the panel before its cancellation, so Ethan
    // saw it vanish with no cause. The cancellation now shows before the usual hide. — Claude Opus 5.5
    func testSpeakerReleaseDuringAcceptedReplyShowsItsCause() async throws {
        for released in [true, false] {
            let f = try fixture(), event = UUID(), m = f.coordinator
            var shown: [NotificationReplyCoordinator.Presentation?] = []
            m.showPresentation = { shown.append($0) }
            _ = try await prepare(f, event: event)
            let start = f.clock.time
            f.clock.time = start + 0.1
            _ = try m.audioStarted(event: event, instance: m.instance, uptime: f.clock.time, wall: f.clock.wallBase + f.clock.time)
            f.clock.time = start + 0.2
            _ = try m.audioEnded(event: event, instance: m.instance, uptime: f.clock.time, wall: f.clock.wallBase + f.clock.time, completed: true)
            f.clock.time = start + 2
            m.recognized(.init(batch: UUID(), text: "Reply yes", words: [
                .init(text: "reply", start: start + 1, end: start + 1.1), .init(text: "yes", start: start + 1.2, end: start + 1.3)], stableWords: 2))
            XCTAssertEqual(shown.compactMap { $0 }.last?.phase, .composing)
            _ = try await m.mediaReleased(event: event, instance: m.instance, released: released)
            let last = try XCTUnwrap(shown.compactMap { $0 }.last)
            XCTAssertEqual(last.phase, .cancelled)
            XCTAssertEqual(last.reason, released ? "media-release-before-dispatch" : "media-release-unconfirmed")
            XCTAssertTrue(last.replyAccepted)
            XCTAssertEqual(last.spokenText, "Fixture notification ready.")
            if case .some(.none) = shown.last {} else { XCTFail("The coordinator still hides after showing the cause") }
            XCTAssertEqual(f.calls.count, 0)
            await m.shutdown()
        }
    }
    // A heard End reply stays visibly pending until its native final; nothing shows as sending early. — Claude Opus 5.5
    func testPendingEndReplyShowsConfirmingUntilNativeFinal() async throws {
        let f = try fixture(), event = UUID(), batch = UUID(), m = f.coordinator
        var shown: [NotificationReplyCoordinator.Presentation] = []
        m.showPresentation = { if let value = $0 { shown.append(value) } }
        _ = try await prepare(f, event: event)
        let start = f.clock.time
        f.clock.time = start + 0.1
        _ = try m.audioStarted(event: event, instance: m.instance, uptime: f.clock.time, wall: f.clock.wallBase + f.clock.time)
        f.clock.time = start + 0.2
        _ = try m.audioEnded(event: event, instance: m.instance, uptime: f.clock.time, wall: f.clock.wallBase + f.clock.time, completed: true)
        f.clock.time = start + 2
        let words: [NotificationReplyCore.Word] = [.init(text: "reply", start: start + 1, end: start + 1.1), .init(text: "yes", start: start + 1.2, end: start + 1.3),
            .init(text: "end", start: start + 1.5, end: start + 1.6), .init(text: "reply", start: start + 1.7, end: start + 1.8)]
        m.recognized(.init(batch: batch, text: "Reply yes", words: Array(words.prefix(2)), stableWords: 2))
        XCTAssertEqual(shown.last?.phase, .composing)
        XCTAssertNil(shown.last?.confirmingFinish)
        m.recognized(.init(batch: batch, text: "Reply yes End reply", words: words, stableWords: 2))
        let pending = try XCTUnwrap(shown.last)
        XCTAssertEqual(pending.phase, .composing)
        XCTAssertEqual(pending.confirmingFinish, .end)
        XCTAssertEqual(pending.replyText, "yes")
        XCTAssertTrue(pending.replyAccepted)
        m.recognized(.init(batch: batch, text: "Reply yes End reply", words: words, stableWords: 4))
        XCTAssertEqual(shown.last?.phase, .releasing)
        XCTAssertEqual(shown.last?.replyText, "yes")
        XCTAssertNil(shown.last?.confirmingFinish)
        XCTAssertEqual(f.calls.count, 0)
        _ = try await m.mediaReleased(event: event, instance: m.instance, released: false)
        await m.shutdown()
    }
    func testNotificationSpellingSettingsRenderWithoutShowingWindows() throws {
        let name = "HChatSpellingSettingsTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = NotificationReplySettings(defaults: defaults); settings.enabled = true
        var reply: [String]?, end: [String]?, cancel: [String]?, stop: [String]?
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 720, height: 480), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(rootView: Form {
            NotificationReplySettingsSection(settings: settings,
                replySpellings: Binding(get: { reply }, set: { reply = $0 }),
                endReplySpellings: Binding(get: { end }, set: { end = $0 }),
                cancelReplySpellings: Binding(get: { cancel }, set: { cancel = $0 }),
                stopSpeakingSpellings: Binding(get: { stop }, set: { stop = $0 }),
                similar: true, readiness: { .ready }, preview: nil)
        }.formStyle(.grouped))
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        XCTAssertFalse(window.isVisible)
        try captureInertView(view, name: "notification-spellings-settings")
        XCTAssertFalse(window.isVisible, "Settings visual QC must not cover a working screen")
        XCTAssertNil(reply); XCTAssertNil(end); XCTAssertNil(cancel, "Rendering must not save a default over the user's spelling choice")
        XCTAssertNil(stop, "Rendering must not save a stop-control override")
    }
    private func captureInertPanel(_ panel: NotificationReplyHUD.Panel, name: String) throws {
        XCTAssertFalse(panel.isVisible)
        let view = try XCTUnwrap(panel.contentView)
        try captureInertView(view, name: name)
        XCTAssertFalse(panel.isVisible, "An offscreen visual check must never show a working-screen panel")
    }
    // The existing offscreen panel renderer also captures the actual Settings view. — GPT-6.1 Sol
    private func captureInertView(_ view: NSView, name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["HCHAT_NOTIFICATION_HUD_CAPTURE_DIR"] else { return }
        view.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let root = URL(fileURLWithPath: directory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try data.write(to: root.appendingPathComponent(name + ".png"))
    }
    func testEarlyMediaReleaseAndStaleOriginNeverSend() async throws {
        let f = try fixture(), early = UUID()
        _ = try await prepare(f, event: early)
        _ = try await f.coordinator.mediaReleased(event: early, instance: f.coordinator.instance, released: true)
        XCTAssertFalse(f.coordinator.interceptsSpeech)
        XCTAssertEqual(f.calls.count, 0)
        let event = UUID(); _ = try await prepare(f, event: event); try finish(f, event: event)
        let handle = try FileHandle(forWritingTo: f.origin.rollout)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"type\":\"event_msg\",\"payload\":{\"type\":\"user_message\",\"message\":\"newer typed input\"}}\n".utf8))
        try handle.close()
        _ = try await f.coordinator.mediaReleased(event: event, instance: f.coordinator.instance, released: true)
        await f.coordinator.waitForPendingDelivery()
        XCTAssertEqual(f.calls.count, 0)
        await f.coordinator.shutdown()
    }
    func testRepeatedCancellationHasBoundedMetadataAndNoObservers() async throws {
        let f = try fixture()
        for _ in 0..<125 {
            let event = UUID(); _ = try await prepare(f, event: event)
            _ = try f.coordinator.cancel(event: event, instance: f.coordinator.instance, reason: "fixture")
            _ = try await f.coordinator.mediaReleased(event: event, instance: f.coordinator.instance, released: false)
        }
        XCTAssertLessThanOrEqual(f.coordinator.lifecycleCounts.sessions, 97)
        XCTAssertEqual(f.coordinator.lifecycleCounts.watchers, 0)
        XCTAssertEqual(f.coordinator.lifecycleCounts.textBytes, 0)
        XCTAssertEqual(f.calls.count, 0)
        await f.coordinator.shutdown()
    }
    func testSharedListenerAudioLossCancelsUnsentReply() async throws {
        let f = try fixture(), event = UUID()
        _ = try await prepare(f, event: event)
        f.coordinator.interrupted("recognition-audio-gap")
        _ = try await f.coordinator.mediaReleased(event: event, instance: f.coordinator.instance, released: true)
        await f.coordinator.waitForPendingDelivery()
        XCTAssertEqual(f.calls.count, 0)
        XCTAssertEqual(try f.coordinator.status(event: event, instance: f.coordinator.instance)["reason"] as? String, "recognition-audio-gap")
        XCTAssertEqual(f.coordinator.lifecycleCounts.watchers, 0)
        await f.coordinator.shutdown()
    }
    func testPriorityDuringBrokerQueueNeverSendsReplyOrRetries() async throws {
        let f = try fixture(), event = UUID()
        let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0), submit = f.coordinator.submitRelay
        f.coordinator.submitRelay = { request in
            let receipt = try submit(request); entered.signal()
            guard release.wait(timeout: .now() + 5) == .success else { throw NotificationReplyBridge.Failure.unknown }
            return receipt
        }
        _ = try await prepare(f, event: event); try finish(f, event: event)
        _ = try await f.coordinator.mediaReleased(event: event, instance: f.coordinator.instance, released: true)
        let running = await Task.detached { entered.wait(timeout: .now() + 3) == .success }.value
        XCTAssertTrue(running)
        f.coordinator.interrupted("voiceActive")
        XCTAssertNotEqual(try f.coordinator.status(event: event, instance: f.coordinator.instance)["phase"] as? String, "cancelled")
        release.signal()
        await f.coordinator.waitForPendingDelivery()
        XCTAssertEqual(try f.coordinator.status(event: event, instance: f.coordinator.instance)["phase"] as? String, "unavailable")
        _ = try await f.coordinator.mediaReleased(event: event, instance: f.coordinator.instance, released: true)
        XCTAssertEqual(f.calls.count, 1)
        await f.coordinator.shutdown()
    }
    func testLostPrepareResponseExpiresWithoutOwner() async throws {
        let f = try fixture(), event = UUID()
        _ = try await prepare(f, event: event)
        f.clock.time += 11; f.coordinator.checkBounds()
        XCTAssertFalse(f.coordinator.hasOpenAttempt)
        XCTAssertFalse(f.coordinator.interceptsSpeech)
        XCTAssertEqual(try f.coordinator.status(event: event, instance: f.coordinator.instance)["reason"] as? String, "announcement-not-started")
        XCTAssertEqual(f.calls.count, 0)
        await f.coordinator.shutdown()
    }
    func testRequestExpiresDuringOriginValidationWithoutQueuing() async throws {
        let f = try fixture(), event = UUID()
        let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        f.coordinator.validateOrigin = { origin in
            try origin.validate(); entered.signal()
            guard release.wait(timeout: .now() + 5) == .success else { throw NotificationReplyOrigin.Failure.originUnavailable }
        }
        _ = try await prepare(f, event: event); try finish(f, event: event)
        let expiry = f.clock.wallBase + f.clock.time + 1
        _ = try await f.coordinator.mediaReleased(event: event, instance: f.coordinator.instance, released: true, expiresAt: expiry)
        let validating = await Task.detached { entered.wait(timeout: .now() + 3) == .success }.value
        XCTAssertTrue(validating)
        f.clock.time += 2; release.signal()
        await f.coordinator.waitForPendingDelivery()
        XCTAssertEqual(f.calls.count, 0)
        XCTAssertEqual(try f.coordinator.status(event: event, instance: f.coordinator.instance)["phase"] as? String, "unavailable")
        await f.coordinator.shutdown()
    }
    func testLiveSetupRemainsFiniteAndLostOwnerExpires() async throws {
        let f = try fixture(), event = UUID()
        _ = try await prepare(f, event: event)
        for step in stride(from: 109.0, through: 279.0, by: 9) {
            f.clock.time = step
            _ = try f.coordinator.status(event: event, instance: f.coordinator.instance)
            f.coordinator.checkBounds()
        }
        f.clock.time = 281; f.coordinator.checkBounds()
        XCTAssertEqual(try f.coordinator.status(event: event, instance: f.coordinator.instance)["reason"] as? String, "announcement-setup-limit")
        let lost = UUID(); _ = try await prepare(f, event: lost)
        _ = try f.coordinator.status(event: lost, instance: f.coordinator.instance)
        f.clock.time += 11; f.coordinator.checkBounds()
        XCTAssertEqual(try f.coordinator.status(event: lost, instance: f.coordinator.instance)["reason"] as? String, "announcement-not-started")
        XCTAssertEqual(f.calls.count, 0)
        await f.coordinator.shutdown()
    }
    func testLiveOwnerAllowsDelayedSetupAndAnchorsToActualAudioExit() async throws {
        let f = try fixture(), event = UUID(), model = f.coordinator
        _ = try await prepare(f, event: event)
        for at in [104.0, 108.0, 112.0] {
            f.clock.time = at
            _ = try model.status(event: event, instance: model.instance)
            model.checkBounds()
        }
        XCTAssertEqual(try model.status(event: event, instance: model.instance)["phase"] as? String, "preparing")
        f.clock.time = 112.1
        _ = try model.audioStarted(event: event, instance: model.instance, uptime: f.clock.time, wall: f.clock.wallBase + f.clock.time)
        f.clock.time = 115
        _ = try model.audioEnded(event: event, instance: model.instance, uptime: f.clock.time, wall: f.clock.wallBase + f.clock.time, completed: true)
        f.clock.time = 118
        model.recognized(.init(batch: UUID(), text: "Reply yes End reply", words: [
            .init(text: "reply", start: 116, end: 116.1), .init(text: "yes", start: 116.2, end: 116.3),
            .init(text: "end", start: 117, end: 117.1), .init(text: "reply", start: 117.2, end: 117.3)], stableWords: 4))
        _ = try await model.mediaReleased(event: event, instance: model.instance, released: true)
        await model.waitForPendingDelivery()
        XCTAssertEqual(f.calls.count, 1)
        XCTAssertEqual(try model.status(event: event, instance: model.instance)["phase"] as? String, "releasing")
        await model.shutdown()
    }

    // Reuse the coordinator's existing process/executable validator with a tiny
    // inert Codex-shaped bundle; this helper never executes that file. — GPT-6.1 Sol
    private func bindOpenChatDesktop(_ f: Fixture) throws -> (bundle: URL, tool: URL, executable: String, launched: Date) {
        let bundle = f.root.appendingPathComponent("NavigationCodex.app")
        let executable = bundle.appendingPathComponent("Contents/MacOS/Codex").path
        let tool = bundle.appendingPathComponent("Contents/Resources/codex")
        try FileManager.default.createDirectory(at: tool.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: tool)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tool.path)
        let launched = Date(timeIntervalSince1970: 1000)
        f.coordinator.currentDesktop = { (tool, getpid()) }
        f.coordinator.readDesktopProcess = { _ in
            .init(bundleIdentifier: "com.openai.codex", bundle: bundle, reportedExecutable: executable,
                  actualExecutable: executable, launched: launched, terminated: false)
        }
        return (bundle, tool, executable, launched)
    }
    func testSpokenNavigationUsesTheOriginalNotificationWithoutExternalVerification() async throws {
        for phrase in ["Show notification chat", "Open chat"] {
            let f = try fixture(), event = UUID(), m = f.coordinator
            _ = try bindOpenChatDesktop(f)
            var opened: [UUID] = [], controls: [NotificationReplyControl] = []
            var presented: NotificationReplyCoordinator.Presentation?
            m.showPresentation = { presented = $0 }
            m.openOrigin = { _, thread in opened.append(thread); return true }
            m.acceptedControl = { control, _ in controls.append(control) }
            _ = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "", spokenText: "Fixture notification.", manualFinish: true, stopSpeaking: true)
            f.clock.time = 100.1
            _ = try m.audioStarted(event: event, instance: m.instance, uptime: 100.1, wall: f.clock.wallBase + 100.1)
            f.clock.time = 101
            var adapter = NotificationReplySpeech()
            let words = PhraseMatcher.words(phrase)
            let times = words.enumerated().map { (word: $0.element, start: 0.2 + Double($0.offset) * 0.1, end: 0.3 + Double($0.offset) * 0.1) }
            let frame = try XCTUnwrap(adapter.observe(text: phrase, timings: times, inputTime: 0.7,
                capturedAt: 101, finalWords: words.count, ended: true))
            m.recognized(frame)
            for _ in 0..<1000 where opened.isEmpty { await Task.yield() }
            XCTAssertEqual(opened, [f.origin.thread])
            XCTAssertEqual(controls, [.openChat])
            XCTAssertEqual(f.calls.count, 0, "Opening a chat cannot submit a reply")
            XCTAssertEqual(presented?.phase, .announcing, "Navigation keeps the notification's speech owner")
            await m.shutdown()
            try? FileManager.default.removeItem(at: f.root)
        }
    }
    func testOpenChatUsesRenderedEventWithoutChangingTypedDraft() async throws {
        let f = try fixture(), event = UUID(), m = f.coordinator
        _ = try bindOpenChatDesktop(f)
        var presented: NotificationReplyCoordinator.Presentation?
        m.showPresentation = { presented = $0 }
        _ = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "", spokenText: "Original fixture.", manualFinish: true)
        _ = try await fallback(f, event: event)
        m.beginTyping(event: event); m.updateTypedText(event: event, text: "Keep my exact draft")
        let before = try m.status(event: event, instance: m.instance)
        XCTAssertEqual(presented?.canOpenChat, true)
        var opened: [(Int32, UUID)] = []
        m.openOrigin = { pid, thread in opened.append((pid, thread)); return true }
        let unrelated = await m.openPresentedOrigin(event: UUID())
        XCTAssertFalse(unrelated); XCTAssertTrue(opened.isEmpty)
        let result = await m.openPresentedOrigin(event: event)
        XCTAssertTrue(result); XCTAssertEqual(opened.count, 1)
        XCTAssertEqual(opened.first?.0, getpid()); XCTAssertEqual(opened.first?.1, f.origin.thread)
        let after = try m.status(event: event, instance: m.instance)
        XCTAssertEqual(try JSONSerialization.data(withJSONObject: before, options: .sortedKeys),
                       try JSONSerialization.data(withJSONObject: after, options: .sortedKeys))
        XCTAssertEqual(presented?.replyText, "Keep my exact draft"); XCTAssertEqual(presented?.phase, .composing)
        XCTAssertEqual(f.calls.count, 0)
        await m.shutdown()
    }
    func testOpenChatSurvivesHeavyRetirementButRejectsReplacedAndDismissedPanels() async throws {
        let f = try fixture(), event = UUID(), m = f.coordinator
        _ = try bindOpenChatDesktop(f)
        _ = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "", spokenText: "Original fixture.", manualFinish: true)
        _ = try await fallback(f, event: event); m.beginTyping(event: event)
        m.updateTypedText(event: event, text: "Never send this")
        _ = try m.cancel(event: event, instance: m.instance, reason: "fixture-cancel")
        _ = try await m.mediaReleased(event: event, instance: m.instance, released: true)
        var opened: [UUID] = []
        m.openOrigin = { _, thread in opened.append(thread); return true }
        m.currentReadiness = { .voiceActive }
        let terminal = await m.openPresentedOrigin(event: event)
        XCTAssertTrue(terminal, "Explicit reference navigation needs no new Reply/Voice eligibility")
        XCTAssertEqual(opened, [f.origin.thread]); XCTAssertEqual(f.calls.count, 0)
        m.currentReadiness = { .ready }
        let next = UUID()
        _ = try await m.prepare(event: next, thread: f.origin.thread, turn: nil, question: "", spokenText: "New reference.", manualFinish: true)
        let stale = await m.openPresentedOrigin(event: event)
        XCTAssertFalse(stale); XCTAssertEqual(opened.count, 1)
        m.dismiss(event: next)
        let dismissed = await m.openPresentedOrigin(event: next)
        XCTAssertFalse(dismissed); XCTAssertEqual(opened.count, 1)
        await m.shutdown()
    }
    func testOpenChatRefusesUnavailableOrUnverifiedDesktopAndDuplicateInflightClick() async throws {
        for unavailable in ["desktop", "missing", "identity"] {
            let f = try fixture(), event = UUID(), m = f.coordinator
            _ = try bindOpenChatDesktop(f)
            _ = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "", spokenText: "Original fixture.", manualFinish: true)
            if unavailable == "desktop" { m.currentReadiness = { .desktopUnavailable } }
            if unavailable == "missing" { m.currentDesktop = { nil } }
            if unavailable == "identity" { m.readDesktopProcess = { _ in nil } }
            m.openOrigin = { _, _ in XCTFail("No navigation without exact current process proof"); return false }
            let result = await m.openPresentedOrigin(event: event)
            XCTAssertFalse(result); XCTAssertEqual(f.calls.count, 0)
            await m.shutdown()
        }
        let f = try fixture(), event = UUID(), m = f.coordinator
        _ = try bindOpenChatDesktop(f)
        _ = try await m.prepare(event: event, thread: f.origin.thread, turn: nil, question: "", spokenText: "Original fixture.", manualFinish: true)
        let entered = expectation(description: "one explicit navigation admitted")
        var finish: CheckedContinuation<Bool, Never>?, opens = 0
        m.openOrigin = { _, _ in
            opens += 1
            return await withCheckedContinuation { finish = $0; entered.fulfill() }
        }
        let first = Task { await m.openPresentedOrigin(event: event) }
        await fulfillment(of: [entered], timeout: 2)
        let duplicate = await m.openPresentedOrigin(event: event)
        XCTAssertFalse(duplicate); XCTAssertEqual(opens, 1)
        finish?.resume(returning: true)
        let done = await first.value
        XCTAssertTrue(done); XCTAssertEqual(f.calls.count, 0)
        await m.shutdown()
    }
}
