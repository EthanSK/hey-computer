// Exercise the actual listener reset, GateModel admission and durable receipts in an owned
// test profile. All destinations are deliberately absent; no audio, route, Voice or window
// change is permitted. Run through the existing app integration fixture. — GPT-6.1 Sol
import AppKit
import AVFoundation
import XCTest
import FluidAudio
@testable import HelloChat

#if DEBUG
@MainActor final class PauseContinuationIntegrationTests: XCTestCase {
    func testSentenceDetectionBackWithTimingOffRevisionsPausesTrialAndRapidRepeats() async throws {
        try await withModel { model in
            var runs: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
            let key = PhraseSlot.backPhrase.rawValue
            @MainActor func frame(_ text: String, reset: Bool = true, pause: Bool = false, final: Bool = true) {
                let words = PhraseMatcher.words(text).enumerated().map { index, word in
                    let start = 0.1 + Double(index) * 0.1 + (pause && index >= 2 ? 0.31 : 0)
                    return (word, start, start + 0.1)
                }
                let now = Diagnostics.now
                _ = model.commandFixtureFrame(text, reset: reset, timings: words, finalized: final,
                    capturedAt: now, inputAudioTime: words.last?.2, liveDeadline: now + 5, audioTime: words.last?.2)
            }
            frame("you can go back", final: false)
            frame("you can go back", reset: false)
            XCTAssertTrue(model.lastCommandMessage?.contains("“you can”") == true)
            XCTAssertEqual(model.transcriptDocument?.results.last?.role, "skipped")
            frame("you can’t go back")
            XCTAssertTrue(runs.isEmpty)
            frame("can you go back")
            XCTAssertEqual(runs, [key])
            XCTAssertEqual(model.transcriptDocument?.results.last?.role, "sent")
            frame("you can go back", pause: true)
            XCTAssertEqual(runs, [key, key])
            frame("go back go back")
            XCTAssertEqual(runs.count, 4)
            var entry = model.commandRejectionWords.entry(for: key)
            entry.sentence.mode = .trial
            model.setCommandRejectionWords(entry, key: key)
            frame("you can go back")
            frame("you can go back", reset: false)
            XCTAssertEqual(runs.count, 5)
            XCTAssertEqual(model.sentenceTrials.recent.map(\.match.word), ["you can"])
            frame("to go back")
            XCTAssertEqual(runs.count, 5)
            entry.sentence.mode = .off
            model.setCommandRejectionWords(entry, key: key)
            frame("you can go back")
            XCTAssertEqual(runs.count, 6)
        }
    }
    func testRejectionCheckPreservesOriginalRepeatRevisionOwnership() async throws {
        try await withModel { model in
            var runs: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
            let now = Diagnostics.now
            _ = model.commandFixtureFrame("go forward", reset: true,
                timings: [("go", 0.1, 0.2), ("forward", 0.2, 0.3)], finalized: false,
                capturedAt: now, inputAudioTime: 0.3, liveDeadline: now + 5, audioTime: 0.3)
            XCTAssertEqual(runs, [PhraseSlot.forwardPhrase.rawValue])
            _ = model.commandFixtureFrame("show chat go forward three times", reset: false,
                timings: [("show", 0, 0.05), ("chat", 0.05, 0.1), ("go", 0.1, 0.2), ("forward", 0.2, 0.3), ("three", 0.3, 0.4), ("times", 0.4, 0.5)], finalized: false,
                capturedAt: now, inputAudioTime: 0.5, liveDeadline: now + 5, audioTime: 0.5)
            for _ in 0..<10 { await Task.yield() }
            XCTAssertEqual(runs.filter { $0 == PhraseSlot.forwardPhrase.rawValue }, [PhraseSlot.forwardPhrase.rawValue], "Words now owned by a title cannot add Forward repeats")
        }
    }
    func testRejectionWordsExcludeOnlyTheirCompletedPhysicalOwnerAndExplainTheSkip() async throws {
        try await withModel { model in
            var runs: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
            let key = PhraseSlot.backPhrase.rawValue
            model.setCommandRejectionWords(.init(before: ["to"], after: ["example"]), key: key)
            @MainActor func frame(_ text: String, reset: Bool, base: Double = 0.1) {
                let words = PhraseMatcher.words(text).enumerated().map { ($0.element, base + Double($0.offset) * 0.1, base + Double($0.offset + 1) * 0.1) }
                let now = Diagnostics.now
                _ = model.commandFixtureFrame(text, reset: reset, timings: words, finalized: true,
                    capturedAt: now, inputAudioTime: words.last?.2, liveDeadline: now + 5, audioTime: words.last?.2)
            }
            frame("to go back", reset: true)
            frame("to go back", reset: false)
            XCTAssertTrue(runs.isEmpty, "A complete excluded Back reaches no dispatch")
            XCTAssertTrue(model.lastCommandMessage?.contains("“to”") == true)
            XCTAssertTrue(model.lastCommandMessage?.contains("didn’t run") == true)
            XCTAssertFalse(model.commandOutcomeHighlights.isEmpty, "The exact intentional skip has a transcript mark")
            frame("go back", reset: true)
            XCTAssertEqual(runs, [key], "Standalone Back remains enabled")
            runs.removeAll()
            frame("go back example", reset: true)
            XCTAssertTrue(runs.isEmpty, "The configured following word also excludes it")
            frame("to pause video", reset: true)
            XCTAssertEqual(runs, [PhraseSlot.pauseVideoPhrase.rawValue], "A Back-only word never filters another command")
            model.setCommandRejectionWords(.init(), key: key)
            runs.removeAll()
            frame("to go back", reset: true)
            XCTAssertEqual(runs, [key], "An explicit empty override restores literal Back matching")
        }
    }
    // Ethan wants one or two seconds between required parts of a phrase. Exercise
    // actual quiet callbacks as well as aligned words; a coalesced text-only test
    // would hide early completion or an incorrectly joined second occurrence.
    func testNaturalOneAndTwoSecondPausesInRequiredCommandParts() async throws {
        try await withModel { model in
            var runs: [(String, String, UUID)] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { runs.append(($0, $1, $2)) })
            var desktop = DesktopCommands.Environment()
            desktop.session = { .interactive }
            desktop.running = { [AppCandidate(id: "fixture.editor", names: ["Fixture Editor", "Safari"], url: nil, pid: 123)] }
            desktop.installed = { [] }
            desktop.activate = { _ in XCTFail("No activation"); return false }
            desktop.open = { _ in XCTFail("No launch"); return false }
            model.desktopCommands = DesktopCommands(environment: desktop)
            let cases: [(String, String, String)] = [
                ("Show", "voice", PhraseSlot.showVoicePhrase.rawValue),
                ("Next", "track", PhraseSlot.nextTrackPhrase.rawValue),
                ("Spotify", "volume plus ten", PhraseSlot.spotifyVolumePhrase.rawValue),
                ("Spotify volume", "plus ten", PhraseSlot.spotifyVolumePhrase.rawValue),
                ("Spotify volume plus", "ten", PhraseSlot.spotifyVolumePhrase.rawValue),
                ("Open", "Safari", "app"),
                ("Open app", "Fixture Editor", "app"),
                ("Open app Fixture", "Editor", "app"),
                ("Switch audio", "Computer", "speakerOutput"),
                ("Switch input to", "Scarlett", PhraseSlot.switchInputPhrase.rawValue),
                ("Show chat", "fixture notes", PhraseSlot.showChatPhrase.rawValue)
            ]
            for (left, right, action) in cases {
                for gap in [1.0, 1.5, 2.0] {
                    for mode in ["same", "rollover", "pause"] {
                        runs.removeAll()
                        self.naturalPause(model, left, right, gap: gap, mode: mode)
                        let ready = Diagnostics.now + 2
                        while model.busy, Diagnostics.now < ready { await Task.yield() }
                        XCTAssertEqual(runs.map(\.0), [action], "\(left) | \(right), gap=\(gap), mode=\(mode)")
                        XCTAssertEqual(Set(runs.map(\.2)).count, 1)
                        if action == PhraseSlot.spotifyVolumePhrase.rawValue {
                            XCTAssertEqual(runs.first?.1, "relative:10", "Keep the requested amount")
                        } else if action == "app" {
                            XCTAssertEqual(runs.first?.1, PhraseList.key(left == "Open" ? "safari" : "fixture editor"), "Keep the complete app name key")
                        } else if action == PhraseSlot.showChatPhrase.rawValue {
                            XCTAssertEqual(runs.first?.1, "fixture notes", "Keep the complete chat title")
                        } else if action == PhraseSlot.switchInputPhrase.rawValue {
                            XCTAssertEqual(runs.first?.1.lowercased(), model.switchInputNamedMicrophones.microphones.first?.id.uuidString.lowercased(), "Do not fall back to the bare input action")
                        }
                    }
                }
            }
        }
    }

    func testNaturalPauseUsesRequiredClocksAndLiteralPhrases() async throws {
        try await withModel { model in
            var runs: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
            for mode in ["same", "rollover", "pause"] {
                for (left, right, gap) in [("Show", "voice", 4.1), ("Show.", "voice", 1.5),
                                          ("Do not show", "voice", 2.0), ("I said show", "voice", 2.0),
                                          ("Show", "something else voice", 2.0),
                                          ("Spotify volume plus", "ten", 4.1)] {
                    // Punctuation and quoted/negated lead-ins do not decide intent. Required
                    // word clocks and genuine grammar still decide completeness. — GPT-6.1 Sol
                    runs.removeAll()
                    self.naturalPause(model, left, right, gap: gap, mode: mode)
                    if right == "something else voice" {
                        // This is still a valid bare app request. It must never
                        // be misread as the shorter, unrelated Show Voice action.
                        XCTAssertFalse(runs.contains(PhraseSlot.showVoicePhrase.rawValue))
                    } else if gap <= 2 {
                        XCTAssertEqual(runs, [PhraseSlot.showVoicePhrase.rawValue], "\(left) | \(right), gap=\(gap), mode=\(mode)")
                    } else {
                        XCTAssertTrue(runs.isEmpty, "Excess measured separation still refuses: \(left) | \(right), gap=\(gap), mode=\(mode)")
                    }
                }
            }
            runs.removeAll()
            self.frames(model, ["Next track", "three times"], gap: 2, quiet: 2)
            XCTAssertEqual(runs, [PhraseSlot.nextTrackPhrase.rawValue], "A delayed count must not replay the completed action")
        }
    }

    func testNativeUtteranceEndInsideNaturalPauseKeepsRequiredPrefix() async throws {
        try await withModel { model in
            var runs: [(String, String)] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, target, _ in runs.append((action, target)) })
            var desktop = DesktopCommands.Environment()
            desktop.session = { .interactive }
            desktop.running = { [AppCandidate(id: "fixture.editor", names: ["Fixture Editor", "Safari"], url: nil, pid: 123)] }
            desktop.installed = { [] }
            desktop.activate = { _ in XCTFail("No activation"); return false }
            desktop.open = { _ in XCTFail("No launch"); return false }
            model.desktopCommands = DesktopCommands(environment: desktop)
            for backend in [SpeechModel.nemotron560, .parakeet320, .appleLocal] {
                model.commandFixtureRunningModel(backend)
                for mode in ["same", "rollover", "pause"] {
                    for gap in [1.0, 1.5, 2.0] {
                        for (left, right, action) in [("Show", "voice", "showVoicePhrase"),
                                                      ("Spotify volume plus", "ten", "spotifyVolumePhrase"),
                                                      ("Set volume plus", "ten", "outputVolumePhrase"),
                                                      ("YouTube volume plus", "ten", "youtubeVolumePhrase"),
                                                      ("Set speed", "fast", "setSpeedPhrase"),
                                                      // OI-178/OI-186: Set zoom's amount after a pause. — Claude Opus 5.5
                                                      ("Set zoom", "150", "setZoomPhrase"),
                                                      ("Open", "Safari", "app"),
                                                      ("Open app Fixture", "Editor", "app")] {
                            runs.removeAll()
                            self.naturalPause(model, left, right, gap: gap, mode: mode, endedBeforeSuffix: true)
                            XCTAssertEqual(runs.map(\.0), [action], "Native EOU before \(right), gap\(gap), \(mode), \(backend.rawValue)")
                            if action.hasSuffix("VolumePhrase") { XCTAssertEqual(runs.first?.1, "relative:10") }
                            if action == "setSpeedPhrase" { XCTAssertEqual(runs.first?.1, "fast") }
                            if action == "setZoomPhrase" { XCTAssertEqual(runs.first?.1, "150%") }
                        }
                    }
                }
            }
        }
    }

    func testNaturalPausesKeepConfiguredCustomPhraseFinality() async throws {
        try await withModel { model in
            let original = try XCTUnwrap(model.customCommands)
            let command = CustomScriptPhrases.Command(name: "Fixture canvas pause", phrases: ["Fixture green canvas"],
                executable: "/usr/bin/true", arguments: [], workingDirectory: nil)
            try model.saveCustomCommand(command, at: nil, replacing: original)
            defer { if let current = model.customCommands, let index = current.firstIndex(of: command) {
                try? model.removeCustomCommand(at: index, replacing: current)
            } }
            var runs: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
            for mode in ["same", "rollover", "pause"] {
                for gap in [1.0, 1.5, 2.0] {
                    for left in ["Fixture", "Green. Fixture"] {
                        runs.removeAll()
                        self.naturalPause(model, left, "green canvas", gap: gap, mode: mode, customGrouping: true)
                        XCTAssertEqual(runs, ["customScript"], "\(left), \(gap), \(mode)")
                    }
                    runs.removeAll()
                    self.naturalPause(model, "I said Fixture", "green canvas", gap: gap, mode: mode, customGrouping: true)
                    XCTAssertEqual(runs, ["customScript"], "The complete configured literal phrase retains custom finality")
                }
            }
        }
    }

    func testPendingCatalogNameUsesProductionAdmissionDeadlines() async throws {
        try await withModel { model in
            var runs: [String] = []
            var requestedActions: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, target, _ in runs.append(target); requestedActions.append(action) })
            var desktop = DesktopCommands.Environment()
            desktop.session = { .interactive }
            desktop.running = { [AppCandidate(id: "fixture.editor", names: ["Fixture Editor X", "Show Chat", "Safari"], url: nil, pid: 123)] }
            desktop.installed = { [] }
            desktop.activate = { _ in XCTFail("No activation"); return false }
            desktop.open = { _ in XCTFail("No launch"); return false }
            for rate in [48_000.0, 96_000.0] {
                let horizon = try XCTUnwrap(SpeechFrameFreshness(liveSampleRate: rate).maximumAge)
                for condition in ["fresh", "stale frame", "stale words"] {
                    model.desktopCommands = DesktopCommands(environment: desktop)
                    runs.removeAll()
                    let now = Diagnostics.now
                    let finish = condition == "stale frame" ? now - horizon - 0.1 : now
                    let wait = condition == "stale words" ? 5.0 : 2.2
                    let spoken = finish - wait, words = self.prefixSpans("Open app Fixture Editor")
                    _ = model.commandFixtureFrame("Open app Fixture Editor", reset: true, timings: words,
                        capturedAt: spoken, inputAudioTime: words.last!.end, liveDeadline: spoken + horizon)
                    XCTAssertTrue(runs.isEmpty, "A catalog continuation still has its existing wait")
                    let loaded = Diagnostics.now + 1
                    while model.desktopCommands.nameLookupPending, Diagnostics.now < loaded { await Task.yield() }
                    XCTAssertFalse(model.desktopCommands.nameLookupPending, "The injected catalog completes normally")
                    model.commandFixtureQuiet(seconds: wait, capturedAt: finish,
                        inputTime: words.last!.end + wait, deadline: finish + horizon, nativeCustomGrouping: false)
                    XCTAssertEqual(runs, condition == "fresh" ? ["fixtureeditor"] : [], "\(condition), \(rate)")
                }
            }
            runs.removeAll()
            model.desktopCommands = DesktopCommands(environment: desktop)
            self.naturalPause(model, "Open app", "Show Chat", gap: 1.5, mode: "same")
            XCTAssertEqual(runs, ["showchat"], "A chat phrase inside an explicit app name remains app-name data")
            let warmed = Diagnostics.now + 1
            while model.desktopCommands.nameLookupPending, Diagnostics.now < warmed { await Task.yield() }
            XCTAssertFalse(model.desktopCommands.nameLookupPending)
            runs.removeAll(); requestedActions.removeAll()
            self.naturalPause(model, "Open", "Show Chat", gap: 1.5, mode: "same")
            XCTAssertEqual(runs, ["showchat"], "A warm-catalog bare app name may settle without another text frame")
            runs.removeAll(); requestedActions.removeAll()
            self.naturalPause(model, "Open app Safari.", "Show chat fixture", gap: 1, mode: "same")
            XCTAssertEqual(requestedActions, ["app", PhraseSlot.showChatPhrase.rawValue], "A completed app request must not swallow separate chat navigation")
            let saved = model.showChatPhrase
            defer { model.showChatPhrase = saved }
            model.showChatPhrase = "App Store"
            desktop.running = { [AppCandidate(id: "fixture.store", names: ["App Store"], url: nil, pid: 123)] }
            model.desktopCommands = DesktopCommands(environment: desktop)
            runs.removeAll(); requestedActions.removeAll()
            self.naturalPause(model, "Open app", "store", gap: 1.5, mode: "same")
            let selected = Diagnostics.now + 1
            while (requestedActions.isEmpty || model.desktopCommands.nameLookupPending), Diagnostics.now < selected { await Task.yield() }
            XCTAssertEqual(requestedActions, ["app"], "An edited chat phrase inside an app opener cannot claim that app request")
        }
    }

    func testExpiredChatTitlePrefixReleasesLaterCommands() async throws {
        try await withModel { model in
            var runs: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
            for gap in [0.1, 1.0, 1.5, 2.0, 2.1, 3.0] {
                runs.removeAll()
                self.naturalPause(model, "Show chat.", "Next track", gap: gap, mode: "same", endedBeforeSuffix: true)
                let expected = gap <= 2 ? PhraseSlot.showChatPhrase.rawValue : PhraseSlot.nextTrackPhrase.rawValue
                XCTAssertEqual(runs, [expected], "A required title may continue through two seconds; a later independent command is released")
            }
            for left in ["Show chat", "Show chat\n"] {
                runs.removeAll()
                self.naturalPause(model, left, "Next track", gap: 1.5, mode: "same")
                XCTAssertEqual(runs, [PhraseSlot.showChatPhrase.rawValue], "A genuine title may contain another command's words")
            }
            let command = try XCTUnwrap(HomeCommand.containing(.showChatPhrase))
            model.setCommandEnabled(false, command: command)
            defer { model.setCommandEnabled(true, command: command) }
            for gap in [1.0, 3.0] {
                runs.removeAll()
                self.naturalPause(model, "Show chat.", "Next track", gap: gap, mode: "same", endedBeforeSuffix: true)
                // The separate enabled Show app prefix can still reach admission. That sink is
                // not app activation; only Show Chat is disabled here. — GPT-6.1 Sol
                XCTAssertEqual(runs.filter { $0 != "app" }, [PhraseSlot.nextTrackPhrase.rawValue],
                    "The distinct next-track occurrence survives disabled chat navigation")
                XCTAssertFalse(runs.contains(PhraseSlot.showChatPhrase.rawValue))
            }
            var emptyApps = DesktopCommands.Environment()
            emptyApps.session = { .interactive }
            emptyApps.running = { [] }; emptyApps.installed = { [] }
            emptyApps.activate = { _ in XCTFail("An unresolved candidate must not activate"); return false }
            emptyApps.open = { _ in XCTFail("An unresolved candidate must not launch"); return false }
            let resolver = DesktopCommands(environment: emptyApps)
            for bare in [false, true] {
                let result = await resolver.perform(.init(kind: .openApp, name: "chat", bare: bare, alternateName: nil))
                XCTAssertEqual(result.diagnostic, bare ? "ignored" : "not-resolved",
                    "An admission candidate with no actual app cannot reach activation or launch")
            }
        }
    }

    func testAnAppClaimCannotSeedANewChatPrefix() async throws {
        try await withModel { model in
            var actions: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in actions.append(action) })
            var desktop = DesktopCommands.Environment()
            desktop.session = { .interactive }
            desktop.running = { [AppCandidate(id: "fixture.show", names: ["Show"], url: nil, pid: 123)] }
            desktop.installed = { [] }
            desktop.activate = { _ in XCTFail("No activation"); return false }
            desktop.open = { _ in XCTFail("No launch"); return false }
            model.desktopCommands = DesktopCommands(environment: desktop)
            let now = Diagnostics.now
            let initial: [CommandRecognitionContext.Span] = [("open", 1, 1.2), ("app", 1.3, 1.5), ("show", 3, 3.2)]
            _ = model.commandFixtureFrame("Open app Show", reset: true, timings: initial,
                capturedAt: now - 0.7, inputAudioTime: 3.2, liveDeadline: now + 5)
            XCTAssertEqual(actions, ["app"])
            let later = initial + [("chat", 3.3, 3.5), ("fixture", 3.6, 3.9)]
            _ = model.commandFixtureFrame("Open app Show Chat fixture", timings: later, finalized: true,
                capturedAt: now, inputAudioTime: 3.9, liveDeadline: now + 5)
            _ = model.commandFixtureFrame("Open app Show Chat fixture.", timings: later, finalized: true,
                capturedAt: now, inputAudioTime: 3.9, liveDeadline: now + 5)
            XCTAssertEqual(actions, ["app"], "A prior app's spoken name cannot become a new chat command")
        }
    }

    func testCatalogPrimaryPrecedenceSurvivesAlternateNameWait() async throws {
        for hasPrimary in [false, true] {
            try await withModel { model in
                var selected: [String] = []
                var completion: CheckedContinuation<[AppCandidate], Never>?
                defer { completion?.resume(returning: []) }
                let alternate = AppCandidate(id: "fixture.app-store", names: ["App Store"], url: nil, pid: 123)
                let primary = AppCandidate(id: "fixture.store", names: ["Store"], url: URL(fileURLWithPath: "/absent/Store.app"), pid: nil)
                var desktop = DesktopCommands.Environment()
                desktop.session = { .interactive }
                desktop.running = { [alternate] }
                desktop.installed = { await withCheckedContinuation { completion = $0 } }
                desktop.activate = { app in selected.append(app.id); return true }
                desktop.open = { app in selected.append(app.id); return true }
                desktop.verify = { _ in true }
                desktop.isFrontmost = { selected.last == $0.id }
                desktop.reveal = { _ in true }
                desktop.sleep = { _ in }
                model.desktopCommands = DesktopCommands(environment: desktop)
                self.naturalPause(model, "Open app", "store", gap: 1.5, mode: "same")
                let started = Diagnostics.now + 1
                while completion == nil, Diagnostics.now < started { await Task.yield() }
                let reply = try XCTUnwrap(completion)
                XCTAssertTrue(selected.isEmpty, "A running alternate cannot outrun a still-unknown primary")
                completion = nil
                reply.resume(returning: hasPrimary ? [primary] : [])
                let settled = Diagnostics.now + 2
                while (selected.isEmpty || model.busy), Diagnostics.now < settled { await Task.yield() }
                XCTAssertEqual(selected, [hasPrimary ? primary.id : alternate.id], "Catalog timing must not change primary-name precedence")
            }
        }
    }

    func testColdCatalogDefersNestedTitleUntilAppNameIsKnown() async throws {
        try await withModel { model in
            var actions: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in actions.append(action) })
            let cases: [(String, Bool, Double?)] = [("Open app", true, nil), ("Open", true, nil), ("Open", false, nil),
                ("Open app", true, 1.2), ("Open", true, 1.2), ("Open", false, 1.2)]
            for (opener, matchesApp, gapInsideName) in cases {
                actions.removeAll()
                var completion: CheckedContinuation<[AppCandidate], Never>?
                defer { completion?.resume(returning: []) }
                var desktop = DesktopCommands.Environment()
                desktop.session = { .interactive }
                desktop.running = { [] }
                desktop.installed = { await withCheckedContinuation { completion = $0 } }
                desktop.activate = { _ in XCTFail("No activation"); return false }
                desktop.open = { _ in XCTFail("No launch"); return false }
                model.desktopCommands = DesktopCommands(environment: desktop)
                self.naturalPause(model, opener, "Show Chat Recipes", gap: gapInsideName == nil ? 1.5 : 1,
                    mode: "same", rightInternalGap: gapInsideName)
                XCTAssertFalse(actions.contains(PhraseSlot.showChatPhrase.rawValue), "No title may run while its possible app name is unresolved")
                XCTAssertTrue(actions.isEmpty, "A conflicting app and title wait for the existing catalog lookup")
                let started = Diagnostics.now + 1
                while completion == nil, Diagnostics.now < started { await Task.yield() }
                let reply = try XCTUnwrap(completion)
                completion = nil
                reply.resume(returning: matchesApp ? [AppCandidate(id: "fixture.recipes", names: ["Show Chat Recipes"],
                    url: URL(fileURLWithPath: "/absent/Fixture.app"), pid: nil)] : [])
                let settled = Diagnostics.now + 2
                while (actions.isEmpty || model.desktopCommands.nameLookupPending), Diagnostics.now < settled { await Task.yield() }
                XCTAssertEqual(actions, [matchesApp ? "app" : PhraseSlot.showChatPhrase.rawValue],
                    "The same genuine final selects one resolved owner")
            }
        }
    }

    func testExplicitUnknownAppNameDoesNotBecomeChatNavigationAtEarlyFinal() async throws {
        for backend in [SpeechModel.nemotron560, .parakeet320, .appleLocal] {
            for earlyFinal in [false, true] {
                try await withModel { model in
                    model.commandFixtureRunningModel(backend)
                    var actions: [String] = []
                    XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in actions.append(action) })
                    var desktop = DesktopCommands.Environment()
                    desktop.session = { .interactive }
                    desktop.running = { [] }
                    desktop.installed = { [] }
                    desktop.activate = { _ in XCTFail("No activation"); return false }
                    desktop.open = { _ in XCTFail("No launch"); return false }
                    model.desktopCommands = DesktopCommands(environment: desktop)
                    _ = model.desktopCommands.commandNames(spellings: .init()) {}
                    let loaded = Diagnostics.now + 1
                    while model.desktopCommands.nameLookupPending, Diagnostics.now < loaded { await Task.yield() }
                    XCTAssertFalse(model.desktopCommands.nameLookupPending)
                    let now = Diagnostics.now, left = self.prefixSpans("Open app")
                    let right = self.prefixSpans("Show Chat Recipes")
                    let offset = left.last!.end + 1.5 - right.first!.start
                    let spans = left + right.map { (word: $0.word, start: $0.start + offset, end: $0.end + offset) }
                    let text = "Open app Show Chat Recipes"
                    _ = model.commandFixtureFrame(text, reset: true, timings: spans,
                        capturedAt: now - 0.6, inputAudioTime: spans.last!.end, liveDeadline: now + 5)
                    model.commandFixtureQuiet(seconds: 0.6, capturedAt: now,
                        inputTime: spans.last!.end + 0.6, deadline: now + 5, nativeCustomGrouping: false)
                    if earlyFinal {
                        _ = model.commandFixtureFrame(text, timings: spans, finalized: true,
                            capturedAt: now, inputAudioTime: spans.last!.end + 0.6, liveDeadline: now + 5)
                    }
                    XCTAssertTrue(actions.isEmpty, "An explicit app name keeps its words before settling: \(backend.rawValue)")
                    model.commandFixtureQuiet(seconds: 0.3, capturedAt: now + 0.3,
                        inputTime: spans.last!.end + 0.9, deadline: now + 5, nativeCustomGrouping: false)
                    _ = model.commandFixtureFrame(text, timings: spans, finalized: true,
                        capturedAt: now + 0.3, inputAudioTime: spans.last!.end + 0.9, liveDeadline: now + 5)
                    XCTAssertEqual(actions, ["app"], "Only the explicit app request may be submitted: \(backend.rawValue)")
                }
            }
        }
    }

    func testAppleNativeFinalSegmentsKeepOneUnfinishedCustomPhrase() async throws {
        guard #available(macOS 26.0, *) else { throw XCTSkip("Apple SpeechAnalyzer requires macOS 26") }
        try await withModel { model in
            model.commandFixtureRunningModel(.appleLocal)
            let original = try XCTUnwrap(model.customCommands)
            let command = CustomScriptPhrases.Command(name: "Apple multipart final", phrases: ["Fixture green canvas"],
                executable: "/usr/bin/true", arguments: [], workingDirectory: nil)
            try model.saveCustomCommand(command, at: nil, replacing: original)
            defer { if let current = model.customCommands, let index = current.firstIndex(of: command) {
                try? model.removeCustomCommand(at: index, replacing: current)
            } }
            var runs: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
            let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true))
            for gap in [1.0, 1.5, 2.0, 2.1, 3.0] {
                runs.removeAll()
                let provider = AppleLocalSpeech()
                await provider.commandFixtureInput(format: format, processed: 0.1) {}
                let firstBuffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600))
                firstBuffer.frameLength = 1600
                firstBuffer.int16ChannelData![0].update(repeating: 0, count: 1600)
                await provider.commandFixtureResult("Fixture", timings: [("fixture", 0.1, 0.2)], final: true)
                let first = try await provider.consume(firstBuffer)
                let count = AVAudioFrameCount(((gap + 0.24) * 16_000).rounded())
                let nextBuffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count))
                nextBuffer.frameLength = count
                nextBuffer.int16ChannelData![0].update(repeating: 0, count: Int(count))
                await provider.commandFixtureResult("green canvas", timings: [("green", 0.2 + gap, 0.3 + gap),
                    ("canvas", 0.34 + gap, 0.44 + gap)], final: true)
                let next = try await provider.consume(nextBuffer)
                await provider.close()
                XCTAssertEqual(next.text, "Fixture green canvas")
                XCTAssertEqual(next.completedCommandUtterances.map(\.wordRange), [1..<3])
                let now = Diagnostics.now
                try self.publishApple(first, model, reset: true, host: now - gap - 0.24)
                XCTAssertTrue(runs.isEmpty)
                try self.publishApple(next, model, host: now)
                XCTAssertEqual(runs, gap <= 2 ? ["customScript"] : [], "Native Apple final gap \(gap)")
                try self.publishApple(next, model, host: now)
                XCTAssertEqual(runs, gap <= 2 ? ["customScript"] : [], "A repeated native final must not replay")
            }
            let alias = CustomScriptPhrases.Command(name: "Apple completed alias", phrases: ["Fixture"],
                executable: "/usr/bin/true", arguments: [], workingDirectory: nil)
            try model.saveCustomCommand(alias, at: nil, replacing: try XCTUnwrap(model.customCommands))
            defer { if let current = model.customCommands, let index = current.firstIndex(of: alias) {
                try? model.removeCustomCommand(at: index, replacing: current)
            } }
            let provider = AppleLocalSpeech()
            await provider.commandFixtureInput(format: format, processed: 1.44) {}
            await provider.commandFixtureResult("Fixture", timings: [("fixture", 0.1, 0.2)], final: true)
            await provider.commandFixtureResult("green canvas", timings: [("green", 1.2, 1.3), ("canvas", 1.34, 1.44)], final: true)
            let empty = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1))
            empty.frameLength = 0
            let batch = try await provider.consume(empty)
            await provider.close()
            XCTAssertEqual(batch.completedCommandUtterances.map(\.wordRange), [0..<1, 1..<3])
            runs.removeAll()
            try self.publishApple(batch, model, reset: true, host: Diagnostics.now)
            XCTAssertEqual(runs, ["customScript"], "A complete earlier alias in the same native batch must not also become a longer command")
        }
    }

    func testFinalizedValuePauseCannotReopenOldOrCompletedActions() async throws {
        try await withModel { model in
            var runs: [(String, String)] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, target, _ in runs.append((action, target)) })
            for mode in ["same", "rollover", "pause"] {
                for gap in [2.1, 3.0] {
                    runs.removeAll()
                    self.naturalPause(model, "Spotify volume plus", "ten", gap: gap, mode: mode, endedBeforeSuffix: true)
                    XCTAssertTrue(runs.isEmpty, "Finalized unanswered value expires after real two-second gap: \(gap), \(mode)")
                }
                runs.removeAll()
                self.naturalPause(model, "Spotify volume plus ten", "twenty", gap: 1, mode: mode, endedBeforeSuffix: true)
                XCTAssertEqual(runs.map(\.0), ["spotifyVolumePhrase"], "A completed relative action stays once-only")
                XCTAssertEqual(runs.map(\.1), ["relative:10"], "Later words cannot revise a completed relative action")
            }
        }
    }

    func testAppleSuffixAliasDoesNotReplaceWholeCustomRequest() async throws {
        guard #available(macOS 26.0, *) else { throw XCTSkip("Apple SpeechAnalyzer requires macOS 26") }
        try await withModel { model in
            model.commandFixtureRunningModel(.appleLocal)
            let whole = CustomScriptPhrases.Command(name: "Apple whole request", phrases: ["Fixture green canvas"],
                executable: "/usr/bin/true", arguments: [], workingDirectory: nil)
            let suffix = CustomScriptPhrases.Command(name: "Apple independent suffix", phrases: ["green canvas"],
                executable: "/usr/bin/true", arguments: [], workingDirectory: nil)
            for command in [whole, suffix] {
                try model.saveCustomCommand(command, at: nil, replacing: try XCTUnwrap(model.customCommands))
            }
            defer { for command in [whole, suffix] {
                if let current = model.customCommands, let index = current.firstIndex(of: command) {
                    try? model.removeCustomCommand(at: index, replacing: current)
                }
            } }
            var targets: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, target, _ in
                XCTAssertEqual(action, "customScript"); targets.append(target)
            })
            let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true))
            for coalesced in [false, true] {
                targets.removeAll()
                let provider = AppleLocalSpeech()
                await provider.commandFixtureInput(format: format, processed: 0.1) {}
                await provider.commandFixtureResult("Fixture", timings: [("fixture", 0.1, 0.2)], final: true)
                let now = Diagnostics.now
                if !coalesced {
                    let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600))
                    buffer.frameLength = 1600; buffer.int16ChannelData![0].update(repeating: 0, count: 1600)
                    try self.publishApple(try await provider.consume(buffer), model, reset: true, host: now - 1.24)
                    XCTAssertTrue(targets.isEmpty)
                }
                await provider.commandFixtureResult("green canvas", timings: [("green", 1.2, 1.3), ("canvas", 1.34, 1.44)], final: true)
                let count = AVAudioFrameCount((coalesced ? 1.34 : 1.24) * 16_000)
                let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count))
                buffer.frameLength = count; buffer.int16ChannelData![0].update(repeating: 0, count: Int(count))
                let completed = try await provider.consume(buffer)
                await provider.close()
                try self.publishApple(completed, model, reset: coalesced, host: now)
                XCTAssertEqual(targets, [try whole.soundIdentity.key()], "One whole request wins over its suffix alias, coalesced=\(coalesced)")
            }
        }
    }

    func testMixedCustomPhraseKeepsItsInternalNaturalPause() async throws {
        try await withModel { model in
            let original = try XCTUnwrap(model.customCommands)
            let command = CustomScriptPhrases.Command(name: "Fixture mixed pause", phrases: ["Fixture green canvas"],
                executable: "/usr/bin/true", arguments: [], workingDirectory: nil)
            try model.saveCustomCommand(command, at: nil, replacing: original)
            defer { if let current = model.customCommands, let index = current.firstIndex(of: command) {
                try? model.removeCustomCommand(at: index, replacing: current)
            } }
            var runs: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
            for gap in [1.0, 1.5, 2.0] {
                runs.removeAll()
                let now = Diagnostics.now
                let words = ["ordinary", "fixture", "green", "canvas", "talk"]
                let starts = [0.1, 1.1, 1.2 + gap, 1.4 + gap, 2.4 + gap]
                let spans = zip(words, starts).map { (word: $0.0, start: $0.1, end: $0.1 + 0.1) }
                _ = model.commandFixtureFrame(words.joined(separator: " "), reset: true, timings: spans,
                    capturedAt: now - 0.8, inputAudioTime: spans.last!.end, liveDeadline: now + 5,
                    nativeCustomGrouping: true)
                model.commandFixtureQuiet(seconds: 0.8, capturedAt: now, inputTime: spans.last!.end + 0.8,
                    deadline: now + 5, nativeCustomGrouping: true)
                XCTAssertTrue(runs.isEmpty, "The existing two-second finality delay still applies")
                model.commandFixtureQuiet(seconds: 0.3, capturedAt: now + 0.3, inputTime: spans.last!.end + 1.1,
                    deadline: now + 5, nativeCustomGrouping: true)
                XCTAssertEqual(runs, ["customScript"], "Mixed custom literal, gap=\(gap)")
                model.commandFixtureQuiet(seconds: 0.1, capturedAt: now + 0.4, inputTime: spans.last!.end + 1.2,
                    deadline: now + 5, nativeCustomGrouping: true)
                XCTAssertEqual(runs.count, 1, "Repeated quiet cannot execute it twice")
            }
        }
    }

    private func naturalPause(_ model: GateModel, _ left: String, _ right: String, gap: Double, mode: String,
                              customGrouping: Bool? = nil, endedBeforeSuffix: Bool = false, rightInternalGap: Double? = nil) {
        _ = model.commandFixtureFrame("", reset: true)
        let now = Diagnostics.now - 0.9, old = prefixSpans(left)
        var fresh = prefixSpans(right)
        if let rightInternalGap, fresh.count > 1 {
            let shift = rightInternalGap - (fresh[1].start - fresh[0].end)
            for index in 1..<fresh.count { fresh[index].start += shift; fresh[index].end += shift }
        }
        let duration = fresh.last!.end - fresh.first!.start
        let firstCapture = now - gap - duration
        _ = model.commandFixtureFrame(left, timings: old, capturedAt: firstCapture,
            inputAudioTime: old.last!.end, liveDeadline: now + 5, nativeCustomGrouping: customGrouping)
        model.commandFixtureQuiet(seconds: gap, capturedAt: now - duration,
            inputTime: old.last!.end + gap, deadline: now + 5, nativeCustomGrouping: customGrouping ?? false)
        if endedBeforeSuffix {
            let nativeFinal = model.runningSpeechModel == .appleLocal
            _ = model.commandFixtureFrame(left, timings: old, finalized: true,
                capturedAt: now - duration, inputAudioTime: old.last!.end + gap, liveDeadline: now + 5,
                completedCustom: nativeFinal ? [.init(left)] : [], genuineFinalCount: nativeFinal ? 1 : nil,
                finalizedWordCount: nativeFinal ? old.count : nil)
        }
        if mode != "same" {
            _ = model.commandFixtureBoundary(pause: mode == "pause" ? min(gap, 2) : nil,
                capturedAt: now - duration, inputAudioTime: old.last!.end + gap,
                continuousRollover: mode == "rollover")
        }
        let text = mode == "same" ? left + " " + right : right
        let spans = mode == "same" ? old + fresh.map { (word: $0.word,
            start: old.last!.end + gap + $0.start - fresh.first!.start,
            end: old.last!.end + gap + $0.end - fresh.first!.start) } : fresh
        _ = model.commandFixtureFrame(text, timings: spans, finalized: true,
            capturedAt: now, inputAudioTime: spans.last!.end, liveDeadline: now + 5,
            completedCustom: customGrouping == nil ? [] : [.init(text)], nativeCustomGrouping: customGrouping)
        _ = model.commandFixtureFrame(text + ".", timings: spans, finalized: true,
            capturedAt: now, inputAudioTime: spans.last!.end, liveDeadline: now + 5, nativeCustomGrouping: customGrouping)
        // Bare app names retain their original post-name settling policy. This
        // advances only the inert audio clock; it adds no real sleep or latency.
        model.commandFixtureQuiet(seconds: 0.9, capturedAt: now + 0.9,
            inputTime: spans.last!.end + 0.9, deadline: now + 5,
            nativeCustomGrouping: customGrouping ?? false)
    }

    // Exercise the real listener → GateModel → receipt path with an injected
    // unavailable player, never real Spotify. Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
    func testSpotifyPrefixSurvivesOnlyContinuousRolloverOnce() async throws {
        for continuous in [false, true] {
            try await withModel { model in
                let before = Set(try self.entries().map(\.id)), now = Diagnostics.now
                XCTAssertTrue(model.commandFixtureFrame("Spotify", reset: true,
                    timings: [(word: "spotify", start: 2.3, end: 2.6)],
                    capturedAt: now - 1.2, inputAudioTime: 2.7, liveDeadline: now + 2))
                XCTAssertTrue(model.commandFixtureBoundary(pause: nil, capturedAt: now - 1.2,
                    inputAudioTime: 2.7, continuousRollover: continuous))
                let text = "Volume plus ten"
                let spans: [(word: String, start: Double, end: Double)] = [
                    ("volume", 1, 1.2), ("plus", 1.3, 1.5), ("ten", 1.6, 1.8)]
                XCTAssertTrue(model.commandFixtureFrame(text, timings: spans,
                    capturedAt: now, inputAudioTime: 1.9, liveDeadline: now + 2))
                if continuous {
                    let deadline = Diagnostics.now + 2
                    while try self.newEntries(before).first?.phase != .failedBeforeDispatch, Diagnostics.now < deadline {
                        await Task.yield()
                    }
                }
                let fresh = try self.newEntries(before)
                XCTAssertEqual(fresh.count, continuous ? 1 : 0)
                if continuous {
                    XCTAssertEqual(fresh.first?.action, PhraseSlot.spotifyVolumePhrase.rawValue)
                    XCTAssertEqual(fresh.first?.target, "relative:10")
                    XCTAssertEqual(fresh.first?.phase, .failedBeforeDispatch, "The injected player is unavailable")
                }
                XCTAssertEqual(model.transcript, text, "Keep the actual transcript fragment unchanged")
                XCTAssertTrue(model.commandFixtureFrame(text + ".", timings: spans,
                    capturedAt: now, inputAudioTime: 1.9, liveDeadline: now + 2))
                XCTAssertEqual(try self.newEntries(before).count, continuous ? 1 : 0)
            }
        }
    }
    // Controlled reproduction consistent with the 7 December 23:33:16 miss on build 1245;
    // the historical log did not retain per-update words/loudness. Here a fresh “Show voice”
    // follows a recognizer re-prime on an unfinished command word. The fresh words
    // could not join that word, so every detector was reset, and the streaming model delivered the
    // words on a frame decoded after he had stopped (a quiet frame). The reset had erased the
    // detectors' “speech heard” evidence, so nothing evaluated “Show voice” until the next loud
    // speech about five seconds later, when its admission expired and showed “Couldn't run”.
    // This feeds that controlled frame order through the real listener and admission path for three
    // detector families. Old code: no on-time Show Voice, Zoom In or app request, then an
    // expired receipt when later speech arrives. Fixed: exactly one on-time run, no
    // duplicate and no expired receipt when later speech continues the context.
    // Inert: the dispatch sink records admission only; no Voice, window, app or route changes.
    // — Claude Opus 5.5
    func testShortCommandAfterRefusedJoinRunsWhenItsTextArrivesOnAQuietFrame() async throws {
        try await withModel { model in
            var runs: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
            var desktop = DesktopCommands.Environment()
            desktop.session = { .interactive }
            desktop.running = { [AppCandidate(id: "fixture.editor", names: ["Fixture Editor", "Safari"], url: nil, pid: 123)] }
            desktop.installed = { [] }
            desktop.activate = { _ in XCTFail("No activation"); return false }
            desktop.open = { _ in XCTFail("No launch"); return false }
            model.desktopCommands = DesktopCommands(environment: desktop)
            let cases: [(String, String, String)] = [
                ("Next", "Show voice", PhraseSlot.showVoicePhrase.rawValue),   // StandaloneWake family
                ("Next", "Zoom in", PhraseSlot.zoomInPhrase.rawValue),          // CommandPhraseDetectors family
                // App requests share the cause (old code: no on-time run, then an expired receipt).
                // The held word is “Next”: a held “Show” is itself an open-app verb, so “Show …
                // Open Safari” literally names a second app request, which is a separate question.
                ("Next", "Open Safari", "app")                                  // AppCommandDetector
            ]
            for backend in [SpeechModel.nemotron560, .parakeet320] {
                model.commandFixtureRunningModel(backend)
                for (left, right, action) in cases {
                    runs.removeAll()
                    let before = Set(try self.entries().map(\.id))
                    let label = "\(left) | \(right), \(backend.rawValue)"
                    let now = Diagnostics.now, old = self.prefixSpans(left)
                    // 1. An unfinished command word ends the previous utterance.
                    _ = model.commandFixtureFrame("", reset: true)
                    XCTAssertTrue(model.commandFixtureFrame(left, timings: old, capturedAt: now - 2,
                        inputAudioTime: old.last!.end, liveDeadline: now + 5))
                    model.commandFixtureQuiet(seconds: 1.5, capturedAt: now - 0.5,
                        inputTime: old.last!.end + 1.5, deadline: now + 5)
                    // 2. The recognizer re-primes at the next onset; the old word is kept for a join.
                    XCTAssertTrue(model.commandFixtureBoundary(pause: 1.5, capturedAt: now - 0.5,
                        inputAudioTime: old.last!.end + 1.5))
                    // 3. The new utterance is loud before its words are decoded.
                    model.commandFixtureQuiet(seconds: 0.4, capturedAt: now - 0.1, inputTime: 0.4,
                        deadline: now + 5, level: 0.2)
                    // 4. The words arrive on a quiet frame, decoded after the speaker stopped.
                    let words = PhraseMatcher.words(right)
                    let fresh = words.enumerated().map { (word: $0.element, start: 0.1 + Double($0.offset) * 0.3,
                                                          end: 0.35 + Double($0.offset) * 0.3) }
                    let end = fresh.last!.end, capture = Diagnostics.now
                    XCTAssertTrue(model.commandFixtureFrame(right, timings: fresh, capturedAt: capture,
                        inputAudioTime: end + 0.1, liveDeadline: capture + 5, level: 0))
                    // 5. Ordinary quiet and the model's own utterance end follow.
                    model.commandFixtureQuiet(seconds: 0.5, capturedAt: capture + 0.5, inputTime: end + 0.6, deadline: capture + 5)
                    _ = model.commandFixtureFrame(right, timings: fresh, finalized: true, capturedAt: capture + 0.6,
                        inputAudioTime: end + 0.7, liveDeadline: capture + 5, level: 0)
                    model.commandFixtureQuiet(seconds: 0.9, capturedAt: capture + 1.5, inputTime: end + 1.6, deadline: capture + 5)
                    let ready = Diagnostics.now + 2
                    while model.busy, Diagnostics.now < ready { await Task.yield() }
                    XCTAssertEqual(runs, [action], "Runs on time from its own words: \(label)")
                    // 6. About five seconds later, loud speech continues the same context, as at
                    // 23:33:15. It must not evaluate the old command again or expire it.
                    let later = Diagnostics.now
                    let more = fresh + [(word: "switch", start: end + 4.6, end: end + 4.9)]
                    XCTAssertTrue(model.commandFixtureFrame(right + " switch", timings: more, capturedAt: later,
                        inputAudioTime: end + 5, liveDeadline: later + 2))
                    model.commandFixtureQuiet(seconds: 0.5, capturedAt: later + 0.5, inputTime: end + 5.5, deadline: later + 2)
                    while model.busy, Diagnostics.now < later + 2 { await Task.yield() }
                    XCTAssertEqual(runs, [action], "No duplicate from later speech: \(label)")
                    let failed = try self.newEntries(before).filter { $0.phase == .failedBeforeDispatch }
                    XCTAssertTrue(failed.isEmpty, "No expired “Couldn't run” receipt: \(label) \(failed.map(\.action))")
                }
            }
        }
    }

    // The refused-join fix restores only speech actually MEASURED in the current recognizer
    // segment. Words alone never count as heard speech: if every frame since the boundary was
    // quiet, a quiet unrelated first revision followed by a quiet “Show voice” must not run.
    // (Astra delta review, 8 December: a synthesized level overreached here.) — Claude Opus 5.5
    func testRefusedJoinWithoutMeasuredSpeechInTheSegmentDoesNotRun() async throws {
        try await withModel { model in
            var runs: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
            for backend in [SpeechModel.nemotron560, .parakeet320] {
                model.commandFixtureRunningModel(backend)
                runs.removeAll()
                let now = Diagnostics.now, old = self.prefixSpans("Next")
                _ = model.commandFixtureFrame("", reset: true)
                XCTAssertTrue(model.commandFixtureFrame("Next", timings: old, capturedAt: now - 2,
                    inputAudioTime: old.last!.end, liveDeadline: now + 5))
                model.commandFixtureQuiet(seconds: 1.5, capturedAt: now - 0.5,
                    inputTime: old.last!.end + 1.5, deadline: now + 5)
                XCTAssertTrue(model.commandFixtureBoundary(pause: 1.5, capturedAt: now - 0.5,
                    inputAudioTime: old.last!.end + 1.5))
                // No loud frame after the boundary: the unrelated first revision refuses the join.
                let capture = Diagnostics.now
                XCTAssertTrue(model.commandFixtureFrame("Okay", timings: [(word: "okay", start: 0.1, end: 0.35)],
                    capturedAt: capture, inputAudioTime: 0.45, liveDeadline: capture + 5, level: 0))
                let fresh: [(word: String, start: Double, end: Double)] = [("show", 0.1, 0.35), ("voice", 0.4, 0.65)]
                XCTAssertTrue(model.commandFixtureFrame("Show voice", timings: fresh, capturedAt: capture + 0.3,
                    inputAudioTime: 0.75, liveDeadline: capture + 5, level: 0))
                model.commandFixtureQuiet(seconds: 0.9, capturedAt: capture + 1.2, inputTime: 1.65, deadline: capture + 5)
                _ = model.commandFixtureFrame("Show voice", timings: fresh, finalized: true, capturedAt: capture + 1.3,
                    inputAudioTime: 1.75, liveDeadline: capture + 5, level: 0)
                let ready = Diagnostics.now + 2
                while model.busy, Diagnostics.now < ready { await Task.yield() }
                XCTAssertTrue(runs.isEmpty, "No measured speech in this segment: \(backend.rawValue) \(runs)")
            }
        }
    }

    // A join that succeeded after a real loud onset, then a contradictory revision in the same
    // segment: the revision refuses the join and resets the detectors, but the onset measured
    // in this segment is kept, so the revised complete command runs once, on time. — Claude Opus 5.5
    func testContradictoryRevisionAfterJoinKeepsTheSegmentsMeasuredOnset() async throws {
        try await withModel { model in
            var runs: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
            for backend in [SpeechModel.nemotron560, .parakeet320] {
                model.commandFixtureRunningModel(backend)
                runs.removeAll()
                let before = Set(try self.entries().map(\.id))
                let now = Diagnostics.now, old = self.prefixSpans("Spotify")
                _ = model.commandFixtureFrame("", reset: true)
                XCTAssertTrue(model.commandFixtureFrame("Spotify", timings: old, capturedAt: now - 1.8,
                    inputAudioTime: old.last!.end, liveDeadline: now + 5))
                model.commandFixtureQuiet(seconds: 1.2, capturedAt: now - 0.5,
                    inputTime: old.last!.end + 1.2, deadline: now + 5)
                XCTAssertTrue(model.commandFixtureBoundary(pause: 1.2, capturedAt: now - 0.5,
                    inputAudioTime: old.last!.end + 1.2))
                // The real onset of the new speech, before any words are decoded.
                model.commandFixtureQuiet(seconds: 0.2, capturedAt: now - 0.3, inputTime: 0.2,
                    deadline: now + 5, level: 0.2)
                let capture = Diagnostics.now
                XCTAssertTrue(model.commandFixtureFrame("volume", timings: [(word: "volume", start: 0.1, end: 0.35)],
                    capturedAt: capture, inputAudioTime: 0.45, liveDeadline: capture + 5, level: 0))
                XCTAssertFalse(model.transcriptCommandPrefix.isEmpty, "The first revision joins “Spotify”: \(backend.rawValue)")
                let fresh: [(word: String, start: Double, end: Double)] = [("zoom", 0.1, 0.35), ("in", 0.4, 0.6)]
                XCTAssertTrue(model.commandFixtureFrame("Zoom in", timings: fresh, capturedAt: capture + 0.25,
                    inputAudioTime: 0.7, liveDeadline: capture + 5, level: 0))
                XCTAssertTrue(model.transcriptCommandPrefix.isEmpty, "The contradictory revision refuses the join")
                model.commandFixtureQuiet(seconds: 0.5, capturedAt: capture + 0.75, inputTime: 1.2, deadline: capture + 5)
                _ = model.commandFixtureFrame("Zoom in", timings: fresh, finalized: true, capturedAt: capture + 0.85,
                    inputAudioTime: 1.3, liveDeadline: capture + 5, level: 0)
                model.commandFixtureQuiet(seconds: 0.9, capturedAt: capture + 1.75, inputTime: 2.2, deadline: capture + 5)
                let ready = Diagnostics.now + 2
                while model.busy, Diagnostics.now < ready { await Task.yield() }
                XCTAssertEqual(runs, [PhraseSlot.zoomInPhrase.rawValue], "Runs once on time: \(backend.rawValue)")
                XCTAssertTrue(try self.newEntries(before).filter { $0.phase == .failedBeforeDispatch }.isEmpty)
            }
        }
    }

    func testSplitSpeakerUsesActualBoundaryAndFreshFragmentReceiptOnce() async throws {
        try await withModel { model in
            let before = Set(try self.entries().map(\.id))
            let now = Diagnostics.now
            XCTAssertTrue(model.commandFixtureFrame("Switch audio", reset: true,
                timings: self.prefixSpans("Switch audio"), capturedAt: now - 2.5,
                inputAudioTime: 3, liveDeadline: now + 2))
            XCTAssertTrue(try self.newEntries(before).isEmpty)
            XCTAssertTrue(model.commandFixtureBoundary(pause: 2, capturedAt: now - 0.1, inputAudioTime: 5.4))
            let capture = Diagnostics.now
            XCTAssertTrue(model.commandFixtureFrame("Computer", timings: [(word: "computer", start: 1.3, end: 1.5)],
                capturedAt: capture, inputAudioTime: 1.6, liveDeadline: capture + 2))
            await self.finishSpeaker(model)
            let fresh = try self.newEntries(before)
            XCTAssertEqual(fresh.count, 1)
            let receipt = try XCTUnwrap(fresh.first)
            XCTAssertEqual(receipt.action, "speakerOutput")
            XCTAssertEqual(receipt.phase, .failedBeforeDispatch, "The fixture output is absent; never select a real output")
            let expected = SpeechFrameFreshness.spokenAt(capturedAt: capture, hostNow: Diagnostics.now,
                wallNow: Date().timeIntervalSince1970, modelAge: 0.1)
            XCTAssertEqual(receipt.at, expected, accuracy: 0.05, "Receipt belongs to Computer, not the old prefix")
            XCTAssertEqual(model.transcript, "Computer", "The display/archive keeps the actual new context")
            XCTAssertTrue(model.commandFixtureFrame("Computer.", timings: [(word: "computer", start: 1.3, end: 1.5)],
                capturedAt: capture, inputAudioTime: 1.6, liveDeadline: capture + 2))
            XCTAssertEqual(try self.newEntries(before).count, 1)
        }
    }

    func testNamedInputUsesActualBoundaryWithoutWritingAnUnavailableDevice() async throws {
        try await withModel { model in
            let before = Set(try self.entries().map(\.id)), now = Diagnostics.now
            let pair = try XCTUnwrap(model.switchInputNamedMicrophones.microphones.first)
            // Both model epochs describe one physical 1.5 s required-word gap. The old fixture's
            // mismatched clocks actually made it about 2.28 s, correctly refused. — GPT-6.1 Sol
            let capture = now, suffixStart = capture + 1.3 - 1.6
            let prefix = self.prefixSpans("Switch input to"), prefixAudio = try XCTUnwrap(prefix.last?.end)
            XCTAssertTrue(model.commandFixtureFrame("Switch input to", reset: true,
                timings: prefix, capturedAt: suffixStart - 1.5,
                inputAudioTime: prefixAudio, liveDeadline: now + 2))
            XCTAssertTrue(model.commandFixtureBoundary(pause: 1.5, capturedAt: suffixStart,
                inputAudioTime: prefixAudio + 1.5))
            XCTAssertTrue(model.commandFixtureFrame("Scarlett", timings: [(word: "scarlett", start: 1.3, end: 1.5)],
                capturedAt: capture, inputAudioTime: 1.6, liveDeadline: capture + 2))
            let fresh = try self.newEntries(before)
            XCTAssertEqual(fresh.count, 1)
            XCTAssertEqual(fresh.first?.action, PhraseSlot.switchInputPhrase.rawValue)
            XCTAssertEqual(fresh.first?.target.lowercased(), pair.id.uuidString.lowercased())
            XCTAssertEqual(fresh.first?.phase, .failedBeforeDispatch)
            XCTAssertTrue(model.commandFixtureFrame("Scarlett.", timings: [(word: "scarlett", start: 1.3, end: 1.5)],
                capturedAt: capture, inputAudioTime: 1.6, liveDeadline: capture + 2))
            XCTAssertEqual(try self.newEntries(before).count, 1)
        }
    }

    func testRealResetReplyResetAndDisabledSettingsDiscardThePrefix() async throws {
        for boundary in ["discontinuity", "reply", "disabled"] {
            try await withModel { model in
                let before = Set(try self.entries().map(\.id)), now = Diagnostics.now
                XCTAssertTrue(model.commandFixtureFrame("Switch audio", reset: true,
                    timings: self.prefixSpans("Switch audio"), capturedAt: now - 2.5,
                    inputAudioTime: 3, liveDeadline: now + 2))
                XCTAssertTrue(model.commandFixtureBoundary(pause: boundary == "discontinuity" ? nil : 2,
                    capturedAt: now - 0.1, inputAudioTime: 5.4))
                if boundary == "reply" { model.notificationReplies.resetRecognition?() }
                if boundary == "disabled" { model.setCommandEnabled(false, command: .speakerOutput) }
                XCTAssertTrue(model.commandFixtureFrame("Computer", timings: [(word: "computer", start: 1.3, end: 1.5)],
                    capturedAt: Diagnostics.now, inputAudioTime: 1.6, liveDeadline: Diagnostics.now + 2))
                await self.finishSpeaker(model)
                XCTAssertTrue(try self.newEntries(before).isEmpty, boundary)
            }
        }
    }

    func testWindowNameAtRolloverCanAlsoBeginASavedCommand() async throws {
        try await withModel { model in
            let original = try XCTUnwrap(model.customCommands)
            let script = CustomScriptPhrases.Command(name: "Fixture width", phrases: ["Fixture width half"],
                executable: "/usr/bin/true", arguments: [], workingDirectory: nil)
            try model.saveCustomCommand(script, at: nil, replacing: original)
            defer { if let current = model.customCommands, let index = current.firstIndex(of: script) {
                try? model.removeCustomCommand(at: index, replacing: current)
            } }
            var runs: [(String, String)] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, target, _ in runs.append((action, target)) })
            var desktop = DesktopCommands.Environment()
            desktop.session = { .interactive }
            desktop.running = { [AppCandidate(id: "fixture.editor", names: ["Fixture Editor", "Fixture"], pid: 123)] }
            desktop.installed = { [] }
            desktop.activate = { _ in XCTFail("No activation"); return false }
            desktop.open = { _ in XCTFail("No launch"); return false }
            model.desktopCommands = DesktopCommands(environment: desktop)
            for (parts, expected) in [(["Fixture", "Editor left half"], "leftHalfPhrase"),
                                      (["Fixture", "right half"], "rightHalfPhrase"),
                                      (["Fixture", "window", "right"], "rightHalfPhrase"),
                                      (["Fixture Editor window", "top"], "topHalfPhrase"),
                                      (["Fixture", "Editor", "window bottom"], "bottomHalfPhrase"),
                                      (["Fixture", "Editor", "full screen"], "fullWindowPhrase")] {
                runs.removeAll()
                self.frames(model, parts)
                XCTAssertEqual(runs.map { $0.0 }, [expected], "\(parts)")
                XCTAssertEqual(runs.first?.1, "fixture.editor")
            }
            runs.removeAll()
            self.frames(model, ["Fixture", "Editor right"])
            self.frames(model, ["Fixture", "Editor full"], gap: 5)
            XCTAssertTrue(runs.isEmpty)
            self.frames(model, ["Fixture", "width half"], customGrouping: true)
            XCTAssertEqual(runs.map { $0.0 }, ["customScript"])
            for enabled in [false, true] {
                model.similarPhrases = enabled
                for parts in [["Fixture", "Editor write", "half"], ["Fixture", "writ half"]] {
                    runs.removeAll()
                    self.frames(model, parts)
                    XCTAssertEqual(runs.map { $0.0 }, enabled ? ["rightHalfPhrase"] : [], "\(parts)")
                    if enabled { XCTAssertEqual(runs.first?.1, "fixture.editor") }
                }
            }
        }
    }

    // Exercise every spoken Home slot using the real listener callbacks, detection,
    // reservation and repeat scheduler. The owned fixture takes each scheduled step
    // before native app, audio, Voice, media or input effects can run.
    func testEveryHomeCommandAcrossInternalLineAndModelBoundaries() async throws {
        try await withModel { model in
            var actions: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in actions.append(action) })
            var desktop = DesktopCommands.Environment()
            desktop.session = { .interactive }
            desktop.running = { [AppCandidate(id: "fixture.editor", names: ["Fixture Editor"], url: nil, pid: 123)] }
            desktop.installed = { [] }
            desktop.activate = { _ in XCTFail("No activation"); return false }
            desktop.open = { _ in XCTFail("No launch"); return false }
            model.desktopCommands = DesktopCommands(environment: desktop)
            let slots = HomeCommand.all.flatMap(\.slots)
            XCTAssertEqual(Set(slots), Set(PhraseSlot.allCases.filter { !$0.isRetiredWindowPreset }))
            var utterances = slots.map { slot -> (String, String) in
                var text = slot.defaultText, action = slot.rawValue
                if let audio = VoiceAudioAction.allCases.first(where: { $0.slots.contains(slot) }) { action = audio.rawValue }
                switch slot {
                case .leftHalfPhrase, .rightHalfPhrase, .topHalfPhrase, .bottomHalfPhrase, .fullWindowPhrase: text = "Fixture Editor " + text
                case .switchAppPhrase, .openAppPhrase: text += " Fixture Editor"; action = "app"
                case .spotifyVolumePhrase, .outputVolumePhrase, .youtubeVolumePhrase, .lightBrightnessPhrase: text += " plus ten"
                case .lightColourPhrase: text += " warm white"
                case .setSpeedPhrase: text += " fast"
                // Set zoom alone is unfinished; its amount completes it. — Claude Opus 5.5
                case .setZoomPhrase: text += " 150"
                case .showChatPhrase: text += " project notes"
                default: break
                }
                return (text, action)
            }
            utterances.append(("Switch audio Computer", HomeCommand.speakerOutput.id))
            utterances.append(("Switch input to Scarlett", PhraseSlot.switchInputPhrase.rawValue))
            _ = model.commandFixtureFrame("", reset: true)
            @MainActor func run(_ parts: [String], newline: Bool, action: String) async {
                let now = Diagnostics.now
                _ = model.commandFixtureBoundary(pause: nil, capturedAt: now, inputAudioTime: 0)
                let before = actions.count
                let text = parts.joined(separator: newline ? "\n" : " ")
                if parts.count == 1 || newline {
                    let spans = self.prefixSpans(text)
                    _ = model.commandFixtureFrame(text, timings: spans, finalized: true,
                        capturedAt: now, inputAudioTime: spans.last!.end, liveDeadline: now + 5)
                } else {
                    let left = self.prefixSpans(parts[0]), right = self.prefixSpans(parts[1])
                    let leftEnd = left.last!.end, rightEnd = right.last!.end
                    let capture = now - (rightEnd - right[0].start) - 0.08
                    _ = model.commandFixtureFrame(parts[0], timings: left, capturedAt: capture,
                        inputAudioTime: leftEnd, liveDeadline: now + 5)
                    _ = model.commandFixtureBoundary(pause: nil, capturedAt: capture, inputAudioTime: leftEnd, continuousRollover: true)
                    _ = model.commandFixtureFrame(parts[1], timings: right, finalized: true,
                        capturedAt: now, inputAudioTime: rightEnd, liveDeadline: now + 5)
                    _ = model.commandFixtureFrame(parts[1] + ".", timings: right, finalized: true,
                        capturedAt: now, inputAudioTime: rightEnd, liveDeadline: now + 5)
                }
                if action == PhraseSlot.sendAgentFlowPhrase.rawValue {
                    // Give the optional “new chat” destination its real opportunity
                    // to arrive, including across an internal recognition rollover.
                    try? await Task.sleep(for: .milliseconds(800))
                }
                // Voice audio retires its busy flag asynchronously even when its sink already finished.
                let readyBy = Diagnostics.now + 2
                while model.busy, Diagnostics.now < readyBy { await Task.yield() }
                XCTAssertFalse(model.busy)
                XCTAssertEqual(Array(actions.dropFirst(before)), [action], "\(parts) / newline=\(newline)")
            }
            for (utterance, action) in utterances {
                let words = utterance.split(separator: " ").map(String.init)
                await run([utterance], newline: false, action: action)
                for at in 1..<words.count {
                    let parts = [words[..<at].joined(separator: " "), words[at...].joined(separator: " ")]
                    await run(parts, newline: true, action: action)
                    await run(parts, newline: false, action: action)
                }
            }
        }
    }

    func testRepeatedRelativeAndFixedActionsKeepOneRoot() async throws {
        try await withModel { model in
            var runs: [(String, String, UUID)] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { runs.append(($0, $1, $2)) })
            self.frames(model, ["Next track", "three times"])
            XCTAssertEqual(runs.map(\.0), Array(repeating: PhraseSlot.nextTrackPhrase.rawValue, count: 3))
            XCTAssertEqual(Set(runs.map(\.2)).count, 1)
            runs.removeAll()
            self.frames(model, ["Spotify", "volume plus", "ten"])
            XCTAssertEqual(runs.map(\.1), ["relative:10"])
            runs.removeAll()
            self.frames(model, ["Spot- Spotify", "volume plus ten"])
            XCTAssertEqual(runs.map(\.1), ["relative:10"])
            runs.removeAll()
            self.frames(model, ["Spotify volume plus ten", "volume plus ten"])
            // frames() gives each part distinct captured speech. A new short request
            // has a new output owner; it is not a revision of the earlier Spotify run.
            XCTAssertEqual(runs.map(\.0), [PhraseSlot.spotifyVolumePhrase.rawValue, PhraseSlot.outputVolumePhrase.rawValue])
            XCTAssertEqual(runs.map(\.1), ["relative:10", "relative:10"])
            XCTAssertEqual(Set(runs.map(\.2)).count, 2)
            runs.removeAll()
            self.frames(model, ["volume plus ten"])
            XCTAssertEqual(runs.map(\.0), [PhraseSlot.outputVolumePhrase.rawValue])
            XCTAssertEqual(runs.map(\.1), ["relative:10"])
        }
    }

    func testShortVolumeDoesNotReplayTheSameSpotifyAudioAfterRollover() async throws {
        for suffixOnly in [false, true] {
        try await withModel { model in
            var runs: [(String, String)] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, target, _ in runs.append((action, target)) })
            let now = Diagnostics.now, capture = now - 1.5, words = self.prefixSpans("Spotify volume plus ten")
            _ = model.commandFixtureFrame("Spotify volume plus ten", reset: true, timings: words,
                finalized: true, capturedAt: capture, inputAudioTime: words.last!.end, liveDeadline: now + 3)
            _ = model.commandFixtureBoundary(pause: nil, capturedAt: capture, inputAudioTime: words.last!.end, continuousRollover: true)
            // These are the same captured word times, not a later spoken Volume request.
            // Cropping the leading player word must not dispatch the owned audio again.
            let replayText = suffixOnly ? "Volume plus ten" : "Spotify volume plus ten"
            for text in [replayText, replayText + "."] {
                _ = model.commandFixtureFrame(text, timings: suffixOnly ? Array(words.dropFirst()) : words, finalized: true,
                    capturedAt: capture, inputAudioTime: words.last!.end, liveDeadline: now + 3)
            }
            XCTAssertEqual(runs.map(\.0), [PhraseSlot.spotifyVolumePhrase.rawValue])
            XCTAssertEqual(runs.map(\.1), ["relative:10"])
            let fresh = self.prefixSpans("Volume plus ten")
            _ = model.commandFixtureBoundary(pause: nil, capturedAt: capture, inputAudioTime: words.last!.end, continuousRollover: true)
            let adjacent = capture + fresh.last!.end - fresh.first!.start
            _ = model.commandFixtureFrame("Volume plus ten", timings: fresh, finalized: true,
                capturedAt: adjacent, inputAudioTime: fresh.last!.end, liveDeadline: now + 3)
            XCTAssertEqual(runs.map(\.0), [PhraseSlot.spotifyVolumePhrase.rawValue, PhraseSlot.outputVolumePhrase.rawValue],
                "Adjacent nonoverlapping measured audio is a genuinely fresh output request")
        }
        }
    }

    func testDiscardedRegisteredMediaPrefixRefusesOnlyItsFirstRelatedOutputOccurrence() async throws {
        for (head, phrase, slot, spelling) in [("Spotify", "Spotify volume", PhraseSlot.spotifyVolumePhrase, false),
                                               ("Spot a five", "Spotify volume", .spotifyVolumePhrase, true),
                                               ("Video", "YouTube volume", .youtubeVolumePhrase, false),
                                               ("YouTube", "YouTube volume", .youtubeVolumePhrase, false),
                                               ("Player", "Player volume", .spotifyVolumePhrase, false)] {
            try await withModel { model in
                var runs: [(String, String)] = []
                XCTAssertTrue(model.recordCommandFixtureDispatch { action, target, _ in runs.append((action, target)) })
                let previous = model.spotifyVolumePhrase
                defer { model.spotifyVolumePhrase = previous }
                if slot == .spotifyVolumePhrase { model.spotifyVolumePhrase = phrase }
                model.similarPhrases = spelling
                let now = Diagnostics.now, completion = Diagnostics.now - 1.4
                _ = model.commandFixtureFrame(head, reset: true, capturedAt: completion - 1.2,
                    inputAudioTime: 0.1, liveDeadline: now + 3)
                _ = model.commandFixtureBoundary(pause: nil, capturedAt: completion - 1.2, inputAudioTime: 0.1, continuousRollover: true)
                let whole = self.prefixSpans("Volume plus ten")
                for count in 1...whole.count {
                    let words = Array(whole.prefix(count)), text = words.map(\.word).joined(separator: " ")
                    _ = model.commandFixtureFrame(text, timings: count == 1 ? nil : words,
                        finalized: count == whole.count, capturedAt: completion - whole.last!.end + words.last!.end,
                        inputAudioTime: words.last!.end, liveDeadline: now + 3)
                }
                _ = model.commandFixtureFrame("Volume plus ten.", timings: whole, finalized: true,
                    capturedAt: completion, inputAudioTime: whole.last!.end, liveDeadline: now + 3)
                XCTAssertTrue(runs.isEmpty, "A registered discarded head never changes target: \(head)")
                // A second actual occurrence in this frame has different captured audio.
                let second = self.prefixSpans("Volume minus ten").map { (word: $0.word, start: $0.start + 1.4, end: $0.end + 1.4) }
                _ = model.commandFixtureFrame("Volume plus ten Volume minus ten", timings: whole + second, finalized: true,
                    capturedAt: now, inputAudioTime: second.last!.end, liveDeadline: now + 3)
                XCTAssertEqual(runs.map(\.0), [PhraseSlot.outputVolumePhrase.rawValue], "Only the genuinely separate second request runs")
                XCTAssertEqual(runs.map(\.1), ["relative:-10"])
            }
        }
        for head in ["Wrong", "Weather"] {
            try await withModel { model in
                var runs: [String] = []
                XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
                self.frames(model, [head, "Volume plus ten"])
                XCTAssertEqual(runs, [PhraseSlot.outputVolumePhrase.rawValue], "An actual unknown transcript head never owns Volume")
            }
        }
    }

    func testUnusableSpotifyPrefixTimesStillRefuseWhenNoIndependentOutputCommandIsEnabled() async throws {
        try await withModel { model in
            var runs: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
            model.setCommandEnabled(false, command: try XCTUnwrap(HomeCommand.containing(.outputVolumePhrase)))
            let prefixes: [[CommandRecognitionContext.Span]?] = [nil, [("wrong", 0.1, 0.1)],
                [("spotify", -0.1, -0.1)], [("spotify", -0.2, -0.1)], [("spotify", .nan, .nan)],
                [("spotify", 0.2, 0.1)], [("spotify", 0.1, 0.1)]]
            for (index, prefix) in prefixes.enumerated() {
                runs.removeAll()
                let now = Diagnostics.now
                _ = model.commandFixtureFrame("Spotify", reset: true, timings: prefix,
                    capturedAt: now - 0.56, inputAudioTime: 0.1, liveDeadline: now + 3)
                _ = model.commandFixtureBoundary(pause: nil, capturedAt: now - 0.56, inputAudioTime: 0.1, continuousRollover: true)
                _ = model.commandFixtureFrame("Volume plus ten", timings: [("volume", 1, 1), ("plus", 1.24, 1.24), ("ten", 1.48, 1.48)],
                    finalized: true, capturedAt: now, inputAudioTime: 1.48, liveDeadline: now + 3)
                XCTAssertEqual(runs, index == prefixes.count - 1 ? [PhraseSlot.spotifyVolumePhrase.rawValue] : [],
                    "Only the final valid native prefix can authorize Spotify; there is no enabled short output fallback")
            }
        }
    }

    func testNewRecognitionGroupCannotExtendAnUntimedVolumeRefusalClock() async throws {
        for measuredFirst in [false, true] {
            try await withModel { model in
                var runs: [String] = []
                XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
                let now = Diagnostics.now, old = now - 10, words = self.prefixSpans("Volume plus ten")
                _ = model.commandFixtureFrame("Spotify", reset: true, capturedAt: old - 0.6,
                    inputAudioTime: 0.1, liveDeadline: now + 3)
                _ = model.commandFixtureBoundary(pause: nil, capturedAt: old - 0.6, inputAudioTime: 0.1, continuousRollover: true)
                _ = model.commandFixtureFrame("Volume plus ten", timings: measuredFirst ? words : nil, finalized: true,
                    capturedAt: old, inputAudioTime: words.last!.end, liveDeadline: now + 3, audioTime: words.last!.end)
                XCTAssertTrue(runs.isEmpty)
                XCTAssertGreaterThan(model.commandFixtureContestedVolumeOwnerCount, 0, "The first occurrence really acquired refusal evidence")
                let measured = model.commandFixtureMeasuredContestedVolumeOwnerCount
                XCTAssertEqual(measured > 0, measuredFirst)
                _ = model.commandFixtureBoundary(pause: nil, capturedAt: old, inputAudioTime: words.last!.end, continuousRollover: true)
                _ = model.commandFixtureFrame("Volume plus ten", timings: nil, finalized: true,
                    capturedAt: now, inputAudioTime: words.last!.end, liveDeadline: now + 3, audioTime: words.last!.end)
                XCTAssertEqual(runs, [PhraseSlot.outputVolumePhrase.rawValue], "Either missing clock requires the ORIGINAL bounded refusal window")
                if measuredFirst {
                    XCTAssertEqual(model.commandFixtureMeasuredContestedVolumeOwnerCount, measured, "Untimed republication never erases measured recording identity")
                }
            }
        }
    }

    func testPendingMeasuredMediaHeadBindsTheFirstUntimedRelatedArrivalOnlyForRefusal() async throws {
        for condition in ["untimed revision", "native alignment", "first arrival too late"] {
            try await withModel { model in
                var runs: [(String, String)] = []
                XCTAssertTrue(model.recordCommandFixtureDispatch { action, target, _ in runs.append((action, target)) })
                let now = Diagnostics.now, headAt = now - 3, old = self.prefixSpans("Spotify")
                let fresh = self.prefixSpans("Volume plus ten")
                _ = model.commandFixtureFrame("Spotify", reset: true, timings: old,
                    capturedAt: headAt, inputAudioTime: old.last!.end, liveDeadline: now + 5)
                _ = model.commandFixtureBoundary(pause: nil, capturedAt: headAt,
                    inputAudioTime: old.last!.end, continuousRollover: true)
                if condition != "first arrival too late" {
                    _ = model.commandFixtureFrame("Volume", timings: nil, capturedAt: headAt + 1.9,
                        inputAudioTime: fresh.first!.start, liveDeadline: now + 5)
                    XCTAssertTrue(runs.isEmpty)
                    XCTAssertGreaterThan(model.commandFixtureContestedVolumeOwnerCount, 0,
                        "The pending join must remember the FIRST related arrival without joining words")
                }
                let native = condition == "native alignment"
                // In the native case the real first word is +1.9s after Spotify;
                // the full hypothesis arrives later because its argument is still spoken.
                let completion = native ? headAt + 1.9 + fresh.last!.end - fresh.first!.start : headAt + 2.1
                _ = model.commandFixtureFrame("Volume plus ten", timings: native ? fresh : nil, finalized: true,
                    capturedAt: completion, inputAudioTime: fresh.last!.end, liveDeadline: now + 5)
                _ = model.commandFixtureFrame("Volume plus ten.", timings: native ? fresh : nil, finalized: true,
                    capturedAt: completion, inputAudioTime: fresh.last!.end, liveDeadline: now + 5)
                let expected = condition == "untimed revision" ? [] : [native ? PhraseSlot.spotifyVolumePhrase.rawValue : PhraseSlot.outputVolumePhrase.rawValue]
                XCTAssertEqual(runs.map(\.0), expected, condition)
                XCTAssertEqual(runs.map(\.1), expected.map { _ in "relative:10" }, condition)
            }
        }
    }

    func testProtectedTitleAndAppNameSuffixCannotSeedADiscardedMediaRefusal() async throws {
        for head in ["Show chat Spotify", "Open app Spotify"] {
            try await withModel { model in
                var runs: [(String, String)] = []
                XCTAssertTrue(model.recordCommandFixtureDispatch { action, target, _ in runs.append((action, target)) })
                var desktop = DesktopCommands.Environment()
                desktop.session = { .interactive }; desktop.running = { [] }; desktop.installed = { [] }
                desktop.activate = { _ in XCTFail("No activation"); return false }
                desktop.open = { _ in XCTFail("No launch"); return false }
                model.desktopCommands = DesktopCommands(environment: desktop)
                let now = Diagnostics.now
                _ = model.commandFixtureFrame(head, reset: true, timings: nil, capturedAt: now - 0.8,
                    inputAudioTime: 0.1, liveDeadline: now + 5)
                XCTAssertTrue(runs.isEmpty, "The title/app name is still unfinished")
                _ = model.commandFixtureBoundary(pause: nil, capturedAt: now - 0.8,
                    inputAudioTime: 0.1, continuousRollover: true)
                let fresh = self.prefixSpans("Volume plus ten")
                _ = model.commandFixtureFrame("Volume plus ten", timings: fresh, finalized: true,
                    capturedAt: now, inputAudioTime: fresh.last!.end, liveDeadline: now + 5)
                _ = model.commandFixtureFrame("Volume plus ten.", timings: fresh, finalized: true,
                    capturedAt: now, inputAudioTime: fresh.last!.end, liveDeadline: now + 5)
                XCTAssertEqual(runs.map(\.0), [PhraseSlot.outputVolumePhrase.rawValue], head)
                XCTAssertEqual(runs.map(\.1), ["relative:10"], "No app, chat or media action may leak from old data")
                XCTAssertEqual(model.commandFixtureContestedVolumeOwnerCount, 0, "No media refusal from a protected data suffix")
            }
        }
    }

    func testLateUntimedRevisionKeepsItsRefusalUntilAnActualNewListenerBoundary() async throws {
        for mode in ["single late revision", "three updates", "new listener boundary"] {
            try await withModel { model in
                var runs: [String] = []
                XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
                let now = Diagnostics.now, headAt = now - 5, old = self.prefixSpans("Spotify")
                _ = model.commandFixtureFrame("Spotify", reset: true, timings: old,
                    capturedAt: headAt, inputAudioTime: old.last!.end, liveDeadline: now + 5)
                _ = model.commandFixtureBoundary(pause: nil, capturedAt: headAt,
                    inputAudioTime: old.last!.end, continuousRollover: true)
                _ = model.commandFixtureFrame("Volume", timings: nil, capturedAt: headAt + 1.9,
                    inputAudioTime: 1.9, liveDeadline: now + 5, audioTime: 1.9)
                XCTAssertTrue(runs.isEmpty)
                XCTAssertGreaterThan(model.commandFixtureContestedVolumeOwnerCount, 0)
                if mode != "single late revision" {
                    _ = model.commandFixtureFrame("Volume plus", timings: nil, capturedAt: headAt + 1.99,
                        inputAudioTime: 1.99, liveDeadline: now + 5, audioTime: 1.99)
                    XCTAssertTrue(runs.isEmpty)
                }
                if mode == "new listener boundary" {
                    _ = model.commandFixtureBoundary(pause: nil, capturedAt: headAt + 1.99,
                        inputAudioTime: 1.99, continuousRollover: true)
                }
                // The real SpeechTimingTracker preserves 1.90/1.99 and adds 3.98:
                // both per-word gaps remain within two seconds; only host arrival is late.
                for text in ["Volume plus ten", "Volume plus ten."] {
                    _ = model.commandFixtureFrame(text, timings: nil, finalized: true, capturedAt: headAt + 3.98,
                        inputAudioTime: 3.98, liveDeadline: now + 5, audioTime: 3.98)
                }
                XCTAssertEqual(runs, mode == "new listener boundary" ? [PhraseSlot.outputVolumePhrase.rawValue] : [], mode)
            }
        }
    }

    func testFreshNonoverlappingNativeOutputOccurrenceInOneStreamIsNotAWordPositionVeto() async throws {
        for points in [false, true] {
            try await withModel { model in
                model.commandFixtureRunningModel(points ? .parakeet320 : .nemotron560)
                var runs: [(String, String)] = []
                XCTAssertTrue(model.recordCommandFixtureDispatch { action, target, _ in runs.append((action, target)) })
                let now = Diagnostics.now, headAt = now - 4
                _ = model.commandFixtureFrame("Spotify", reset: true, timings: nil,
                    capturedAt: headAt - 0.8, inputAudioTime: 0.1, liveDeadline: now + 5)
                _ = model.commandFixtureBoundary(pause: nil, capturedAt: headAt - 0.8,
                    inputAudioTime: 0.1, continuousRollover: true)
                let words = self.prefixSpans("Volume plus ten").map { (word: $0.word, start: $0.start, end: points ? $0.start : $0.end) }
                _ = model.commandFixtureFrame("Volume plus ten", timings: words, finalized: true,
                    capturedAt: headAt, inputAudioTime: words.last!.end, liveDeadline: now + 5)
                XCTAssertTrue(runs.isEmpty)
                XCTAssertGreaterThan(model.commandFixtureMeasuredContestedVolumeOwnerCount, 0)
                let fresh = words.map { (word: $0.word, start: $0.start + 3, end: $0.end + 3) }
                _ = model.commandFixtureFrame("Volume plus ten", timings: fresh, finalized: true,
                    capturedAt: headAt + 3, inputAudioTime: fresh.last!.end, liveDeadline: now + 5)
                _ = model.commandFixtureFrame("Volume plus ten.", timings: fresh, finalized: true,
                    capturedAt: headAt + 3, inputAudioTime: fresh.last!.end, liveDeadline: now + 5)
                XCTAssertEqual(runs.map(\.0), [PhraseSlot.outputVolumePhrase.rawValue], "Fresh measured occurrence, points=\(points)")
                XCTAssertEqual(runs.map(\.1), ["relative:10"])
            }
        }
    }

    func testTrueCaptureGenerationClearsDiscardedVolumeContention() async throws {
        try await withModel { model in
            var runs: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
            let now = Diagnostics.now, words = self.prefixSpans("Volume plus ten")
            _ = model.commandFixtureFrame("Spotify", reset: true, capturedAt: now - 0.6,
                inputAudioTime: 0.1, liveDeadline: now + 3)
            _ = model.commandFixtureBoundary(pause: nil, capturedAt: now - 0.6, inputAudioTime: 0.1, continuousRollover: true)
            _ = model.commandFixtureFrame("Volume plus ten", timings: words, finalized: true,
                capturedAt: now, inputAudioTime: words.last!.end, liveDeadline: now + 3)
            XCTAssertTrue(runs.isEmpty)
            XCTAssertGreaterThan(model.commandFixtureContestedVolumeOwnerCount, 0)
            XCTAssertTrue(model.commandFixtureNewCaptureGeneration(), "The fixture changes only the physical-capture identity, not a real microphone")
            XCTAssertEqual(model.commandFixtureContestedVolumeOwnerCount, 0)
            _ = model.commandFixtureFrame("Volume plus ten", timings: words, finalized: true,
                capturedAt: now, inputAudioTime: words.last!.end, liveDeadline: now + 3)
            XCTAssertEqual(runs, [PhraseSlot.outputVolumePhrase.rawValue], "A true new capture starts with no old refusal")
        }
    }

    func testMentionsLongClausesTitlesAndCustomProviderFinalsKeepTheirOwners() async throws {
        try await withModel { model in
            var runs: [(String, String)] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, target, _ in runs.append((action, target)) })
            for protected in [["do not", "next track"], ["I said", "next track"],
                              ["do not\r\nnext track"], ["the phrase\nnext track"],
                              [Array(repeating: "word", count: 85).joined(separator: " ") + " and I said", "next track"]] {
                runs.removeAll()
                self.frames(model, protected)
                XCTAssertEqual(runs.map(\.0), [PhraseSlot.nextTrackPhrase.rawValue], protected.joined(separator: " | "))
            }
            runs.removeAll()
            self.frames(model, ["show chat project", "next track"])
            XCTAssertEqual(runs.map(\.0), [PhraseSlot.showChatPhrase.rawValue])
            XCTAssertEqual(runs.map(\.1), ["project next track"])
            runs.removeAll()
            let original = try XCTUnwrap(model.customCommands)
            let file = CustomScriptPhrases.Command(name: "Fixture canvas", phrases: ["Fixture canvas wide", "Canvas broad"],
                executable: "/usr/bin/true", arguments: [], workingDirectory: nil)
            try model.saveCustomCommand(file, at: nil, replacing: original)
            defer { if let current = model.customCommands, let index = current.firstIndex(of: file) { try? model.removeCustomCommand(at: index, replacing: current) } }
            for timed in [false, true] {
                for parts in [["Fixture canvas", "wide"], ["Canvas\r\nbroad"], ["Canvas", "broad"]] {
                    self.frames(model, parts, customGrouping: timed)
                    XCTAssertEqual(runs.map(\.0), ["customScript"], "timed=\(timed), \(parts)")
                    runs.removeAll()
                }
                self.frames(model, ["I said", "Canvas broad"], customGrouping: timed)
                XCTAssertEqual(runs.map(\.0), ["customScript"])
                runs.removeAll()
            }
        }
    }

    func testRawCommandClocksIndependentSpeechAndSettledAppName() async throws {
        try await withModel { model in
            var runs: [(String, String, UUID)] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { runs.append(($0, $1, $2)) })
            self.frames(model, ["Next track", "three times"], gap: 0.9, quiet: 0.8)
            XCTAssertEqual(runs.map(\.0), [PhraseSlot.nextTrackPhrase.rawValue], "Separate speech cannot attach a count")
            runs.removeAll()
            self.frames(model, ["Spotify volume", "Next track"])
            XCTAssertEqual(runs.map(\.0), [PhraseSlot.nextTrackPhrase.rawValue], "An abandoned value cannot swallow a fresh command")
            runs.removeAll()
            self.frames(model, ["Next", "track"], gap: 4, quiet: 2)
            XCTAssertTrue(runs.isEmpty, "Measured quiet cannot erase excess separation for an ordinary command")
            self.frames(model, ["Next.", "track"])
            XCTAssertEqual(runs.map(\.0), [PhraseSlot.nextTrackPhrase.rawValue], "Punctuation cannot split a complete literal phrase")
            runs.removeAll()
            self.frames(model, ["Open Safari", "thanks"], gap: 0.95, quiet: 0.8)
            XCTAssertEqual(runs.map(\.0), ["app"])
            XCTAssertEqual(runs.map(\.1), ["safari"], "Settling the old name must not absorb the new words")
            runs.removeAll()
            self.frames(model, [Array(repeating: "word", count: 85).joined(separator: " ") + " and I said", "next track. Next track"])
            XCTAssertEqual(runs.map(\.0), Array(repeating: PhraseSlot.nextTrackPhrase.rawValue, count: 2), "Two distinct literal occurrences each dispatch once")
            runs.removeAll()
            self.frames(model, ["Spot- Spotify volume plus ten"])
            XCTAssertEqual(runs.map(\.1), ["relative:10"])
            runs.removeAll()
            self.frames(model, ["Spotify", "Volume plus ten. Oh my god, it went Spotify on a new line and it didn’t trigger just now."], gap: 1)
            XCTAssertEqual(runs.map(\.1), ["relative:10"], "The revised archive fragment has one complete command")
        }
    }

    func testLongOrdinarySpeechRetainsEachOwnersNormalDecisionAcrossRollover() async throws {
        try await withModel { model in
            var runs: [(String, String)] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, target, _ in runs.append((action, target)) })
            let lead = Array(repeating: "green", count: 85).joined(separator: " ")
            for slot: PhraseSlot in [.wakePhrase, .sleepPhrase, .pauseVideoPhrase] {
                for qualifier in ["", " do not", " I said"] {
                    let left = lead + qualifier
                    runs.removeAll()
                    self.frames(model, [left + " " + slot.defaultText])
                    let whole = runs.map(\.0)
                    // The literal phrase counts with or without a quoted/negated lead-in;
                    // rollover must preserve that same occurrence decision. — GPT-6.1 Sol
                    XCTAssertEqual(whole, [slot.rawValue])
                    runs.removeAll()
                    self.frames(model, [left, slot.defaultText])
                    XCTAssertEqual(runs.map(\.0), whole, "Full and split use the same owner: \(slot), \(qualifier)")
                }
            }
            for parts in [[lead + ". Show chat project next track"], [lead + ". Show chat project", "next track"]] {
                runs.removeAll(); self.frames(model, parts)
                XCTAssertEqual(runs.map(\.0), [PhraseSlot.showChatPhrase.rawValue])
                XCTAssertEqual(runs.map(\.1), ["project next track"])
            }
            for parts in [["show chat " + lead + " next track bye chat"],
                          ["show chat " + lead, "next track", "bye chat"]] {
                runs.removeAll(); self.frames(model, parts)
                XCTAssertTrue(runs.isEmpty, "An already-overlong title still owns its words")
            }
            for pause: Double? in [nil, SpeechOnset.pauseSeconds] {
                runs.removeAll()
                self.frames(model, ["show chat " + lead, "next track", "bye chat"], repeatEmptyBoundary: true)
                XCTAssertTrue(runs.isEmpty, "Empty intervening rotations preserve the true title endpoint")
                let now = Diagnostics.now
                _ = model.commandFixtureBoundary(pause: pause, capturedAt: now, inputAudioTime: 1, continuousRollover: pause == nil)
                let words = self.prefixSpans("Next track")
                _ = model.commandFixtureFrame("Next track", timings: words, finalized: true, capturedAt: now,
                    inputAudioTime: words.last!.end, liveDeadline: now + 5)
                XCTAssertEqual(runs.map(\.0), [PhraseSlot.nextTrackPhrase.rawValue], "EOU releases the next utterance at either provider boundary")
            }
        }
    }

    func testScheduledNeuralDrainPublishesRealFinalWordsAndPreservesInputClock() async throws {
        let modelFamilies: [SpeechModel] = [.parakeet160, .parakeet320, .nemotron560, .nemotron35Latin560]
        for model in modelFamilies {
            for genuineEnd in [false, true] {
                let samples = 16_001, realEnd = Double(samples) / 16_000
                let current = SpeechUpdate(text: "old", audioTime: 0.56, utteranceEnded: genuineEnd)
                var clock = SpeechRollover(), events: [String] = []
                let decoded: NeuralRolloverDrain.Decode = ("old words", [("old", 0.3, 0.5), ("words", 0.91, 1.1)])
                func decoder() -> NeuralRolloverDrain {
                    events.append("selected")
                    if model.hasNativeUtteranceEnd {
                        let chunk: StreamingChunkSize = model == .parakeet160 ? .ms160 : .ms320
                        return .overlapping(chunk: chunk.chunkSamples, shift: chunk.shiftSamples, padAndProcess: { padding in
                            var remainder = samples
                            while remainder >= chunk.chunkSamples { remainder -= chunk.shiftSamples }
                            XCTAssertEqual(remainder + padding, chunk.chunkSamples)
                            events.append("drained")
                        }, read: { events.append("read"); return decoded })
                    }
                    return .timedFinish { events.append("drained"); return decoded }
                }
                clock.consumed(seconds: 119.9, quiet: false)
                let before = try await NeuralRolloverDrain.publishIfDue(clock, current: current, realSamples: samples, decoder: decoder)
                XCTAssertNil(before); XCTAssertTrue(events.isEmpty)
                clock.consumed(seconds: 0.11, quiet: false)
                let speaking = try await NeuralRolloverDrain.publishIfDue(clock, current: current, realSamples: samples, decoder: decoder)
                XCTAssertNil(speaking); XCTAssertTrue(events.isEmpty)
                clock.consumed(seconds: SpeechRollover.pauseSeconds, quiet: true)
                let result = try await NeuralRolloverDrain.publishIfDue(clock, current: current, realSamples: samples, decoder: decoder)
                let publication = try XCTUnwrap(result), published = publication.update
                let readback = try XCTUnwrap(publication.notificationFinal(through: realEnd))
                XCTAssertTrue(readback.utteranceEnded); XCTAssertEqual(readback.text, decoded.text)
                XCTAssertEqual(readback.finalizedWordCount, decoded.timings.count)
                XCTAssertNil(try publication.notificationFinal(through: realEnd + 0.1))
                XCTAssertEqual(publication.update.utteranceEnded, genuineEnd)
                XCTAssertEqual(events, model.hasNativeUtteranceEnd ? ["selected", "drained", "read"] : ["selected", "drained"])
                XCTAssertEqual(published.text, decoded.text); XCTAssertFalse(published.reset)
                XCTAssertEqual(published.wordTimings?.last?.end, realEnd)
                XCTAssertEqual(published.inputAudioTime, realEnd); XCTAssertEqual(published.audioTime, realEnd)
                XCTAssertEqual(published.utteranceEnded, genuineEnd)
                XCTAssertEqual(published.completedCommandUtterances.map(\.text), genuineEnd ? [decoded.text] : [])
            }
        }
    }

    func testAlreadyDrainedRecordingFinishIsIdempotentForAppleAndNeural() async {
        var decodes = 0
        func finish() -> String { decodes += 1; return "native final" }
        let first = await DrainedSpeechRollover.finish(nil, or: finish)
        let update = SpeechUpdate(text: nil, audioTime: 120)
        let cached = DrainedSpeechRollover(quiet: 0, text: first, update: update)
        for _ in 0..<2 {
            let eof = await DrainedSpeechRollover.finish(cached, or: finish)
            XCTAssertEqual(eof, "native final")
        }
        XCTAssertEqual(decodes, 1, "An unchanged final hypothesis at EOF still belongs to the original generation")
    }

    func testRecordingListenerClearsTimedCustomGroupingOnItsOwnProviderBoundary() {
        let listener = SpeechListener()
        for words in ["canvas wide", "canvas narrow"] {
            listener.commandFixtureClock(capturedAt: 1, deadline: nil, inputAudioTime: 1, reset: true) { }
            let result = SpeechUpdate(text: words, audioTime: 2, utteranceEnded: true,
                completedCommandUtterances: [CustomCommandUtterance(words)])
            let matches: (String) -> Bool = { ["canvas wide", "canvas narrow"].contains($0) }
            XCTAssertEqual(listener.completedCommandUtterances(result, usesTimedGrouping: true, matches: matches).map(\.text), [words])
            XCTAssertTrue(listener.completedCommandUtterances(result, usesTimedGrouping: true, matches: matches).isEmpty)
        }
        let candidates = [CustomCommandUtterance("canvas wide"), CustomCommandUtterance("canvas narrow")]
        for count: Int? in [nil, 0, 1, 2] {
            let result = SpeechUpdate(text: "canvas wide canvas narrow", audioTime: 2,
                completedCommandUtterances: candidates, genuineFinalCount: count)
            XCTAssertEqual(listener.completedCommandUtterances(result, usesTimedGrouping: false, usesNativeSegments: true,
                matches: { _ in true }), Array(candidates.prefix(count ?? 0)), "Recording certifies only native Apple finals")
        }
    }

    func testCompoundsHesitationsChainsAndProtectedClauseThroughMeasuredReset() async throws {
        try await withModel { model in
            var runs: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
            let original = model.nextTrackPhrase, previousDictionary = model.phraseDictionaries
            defer { model.nextTrackPhrase = original; model.phraseDictionaries = previousDictionary }
            model.nextTrackPhrase = "sunflower garden"
            for similar in [false, true] {
                model.similarPhrases = similar
                if similar { model.phraseDictionaries[PhraseSlot.nextTrackPhrase.spellingKey(for: "sunflower garden")] = ["moonflower garden"] }
                let first = similar ? "moon" : "sun"
                for parts in [[first + " flower garden"], [first, "flower garden"]] {
                    runs.removeAll()
                    self.frames(model, parts, gap: 2.08, quiet: 2)
                    XCTAssertEqual(runs, [PhraseSlot.nextTrackPhrase.rawValue], "\(parts) similar=\(similar)")
                }
            }
            model.nextTrackPhrase = original; model.similarPhrases = false
            for parts in [["you tube volume ten"], ["you", "tube volume ten"]] {
                runs.removeAll(); self.frames(model, parts, gap: 2.08, quiet: 2)
                XCTAssertEqual(runs, [PhraseSlot.youtubeVolumePhrase.rawValue])
            }
            for parts in [["um next track"], ["um next", "track"]] {
                runs.removeAll(); self.frames(model, parts, gap: 2.08, quiet: 2)
                XCTAssertEqual(runs, [PhraseSlot.nextTrackPhrase.rawValue])
            }
            for parts in [["go back and um next track"], ["go back and um next", "track"]] {
                runs.removeAll(); self.frames(model, parts, gap: 2.08, quiet: 2)
                XCTAssertEqual(runs, [PhraseSlot.backPhrase.rawValue, PhraseSlot.nextTrackPhrase.rawValue], "Both complete literal commands own their separate words")
            }
            runs.removeAll(); self.frames(model, ["Go back, go forward."])
            XCTAssertEqual(runs, [PhraseSlot.backPhrase.rawValue, PhraseSlot.forwardPhrase.rawValue])
            for firstComplete in [false, true] {
                for rotated in [false, true] {
                    runs.removeAll()
                    let now = Diagnostics.now, all = self.prefixSpans("Go back, go forward.")
                    let left = Array(all.prefix(3)), last = all[3]
                    _ = model.commandFixtureFrame("", reset: true)
                    if firstComplete {
                        _ = model.commandFixtureFrame("Go back,", timings: Array(left.prefix(2)),
                            capturedAt: now - last.end + left[1].end, inputAudioTime: left[1].end, liveDeadline: now + 5)
                    }
                    _ = model.commandFixtureFrame("Go back, go", timings: left, capturedAt: now - last.end + left[2].end,
                        inputAudioTime: left[2].end, liveDeadline: now + 5)
                    if rotated {
                        _ = model.commandFixtureBoundary(pause: nil, capturedAt: now - last.end + left[2].end,
                            inputAudioTime: left[2].end, continuousRollover: true)
                    }
                    _ = model.commandFixtureFrame(rotated ? "forward." : "Go back, go forward.",
                        timings: rotated ? [last] : all, finalized: true, capturedAt: now, inputAudioTime: last.end, liveDeadline: now + 5)
                    let expected = [PhraseSlot.backPhrase.rawValue, PhraseSlot.forwardPhrase.rawValue]
                    XCTAssertEqual(runs, expected, "Same editable hypotheses, rotated=\(rotated), first complete=\(firstComplete)")
                }
            }
            let lead = "I said " + Array(repeating: "green", count: 75).joined(separator: " ")
            for parts in [[lead + " um next track"], [lead, "um next track"]] {
                runs.removeAll(); self.frames(model, parts)
                XCTAssertEqual(runs, [PhraseSlot.nextTrackPhrase.rawValue], "Earlier narration cannot veto the complete literal command")
            }
            for parts in [[lead + ". Um next track"], [lead + ".", "um next track"]] {
                runs.removeAll(); self.frames(model, parts)
                XCTAssertEqual(runs, [PhraseSlot.nextTrackPhrase.rawValue], "The same literal occurrence also works with punctuation")
            }
        }
    }

    func testValueCorrectionsCountsAndRelativeRetirementUseTheOriginalPlayerRequest() async throws {
        let lock = NSLock()
        var volume = 50, writes: [Int] = []
        let player = SpotifyVolumeSession.Access(read: { lock.withLock { volume } },
            write: { value, expected, _ in lock.withLock {
                XCTAssertEqual(volume, expected); volume = value; writes.append(value); return value
            } }, load: { nil }, save: { _ in })
        try await withModel(spotifyAccess: player) { model in
            for rotated in [false, true] {
                for (left, suffix, gap, expected, target) in [
                    ("Spotify volume forty", "five", 0.08, [40, 45], "45"),
                    ("Spotify volume plus ten", "three times", 0.08, [60, 70, 80], "relative:10"),
                    ("Spotify volume plus ten", "three times", 0.9, [60], "relative:10"),
                    ("Spotify volume plus forty", "five three times", 0.08, [90], "relative:40"),
                    ("Spotify volume plus ten", "dollars three times", 0.08, [60], "relative:10")] {
                    lock.withLock { volume = 50; writes = [] }
                    let prior = Set(try self.entries().map(\.id))
                    let now = Diagnostics.now, old = self.prefixSpans(left), next = self.prefixSpans(suffix)
                    let oldEnd = old.last!.end, newEnd = next.last!.end, firstNew = next.first!.start
                    let oldHost = now - gap - newEnd + firstNew
                    _ = model.commandFixtureFrame(left, reset: true, timings: old, capturedAt: oldHost,
                        inputAudioTime: oldEnd, liveDeadline: now + 5)
                    let ready = Diagnostics.now + 2
                    while try self.newEntries(prior).first?.phase != .confirmed, Diagnostics.now < ready { await Task.yield() }
                    XCTAssertEqual(lock.withLock { writes.count }, 1)
                    let raw: String, spans: [(word: String, start: Double, end: Double)]
                    if rotated {
                        _ = model.commandFixtureBoundary(pause: nil, capturedAt: oldHost, inputAudioTime: oldEnd, continuousRollover: true)
                        raw = suffix; spans = next
                    } else {
                        raw = left + " " + suffix
                        let offset = oldEnd + gap - firstNew
                        spans = old + next.map { ($0.word, $0.start + offset, $0.end + offset) }
                    }
                    _ = model.commandFixtureFrame(raw, timings: spans, finalized: true, capturedAt: now,
                        inputAudioTime: spans.last!.end, liveDeadline: now + 5)
                    let until = Diagnostics.now + 2
                    while lock.withLock({ writes.count < expected.count }), Diagnostics.now < until { await Task.yield() }
                    _ = model.commandFixtureFrame(raw + ".", timings: spans, finalized: true, capturedAt: now,
                        inputAudioTime: spans.last!.end, liveDeadline: now + 5)
                    let entries = try self.newEntries(prior)
                    XCTAssertEqual(entries.count, 1, "\(left) | \(suffix), rotated=\(rotated)")
                    XCTAssertEqual(entries.first?.target, target)
                    XCTAssertEqual(lock.withLock { writes }, expected, "\(left) | \(suffix), gap=\(gap), rotated=\(rotated)")
                }
            }
        }
    }

    func testSpecialEndUsesOnlyTheEntireGenuinelyFinalizedUtterance() async throws {
        try await withModel { model in
            model.similarPhrases = true
            model.commandFixtureVoicePresence(.active, session: "fixture-active-call")
            var runs: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
            for parts in [["pie chart"], ["pie", "chart"]] {
                runs.removeAll(); self.frames(model, parts)
                XCTAssertEqual(runs, [PhraseSlot.sleepPhrase.rawValue])
            }
            for parts in [["I said", "pie chart"], ["these are my", "pie chart"], ["Spotify", "pie chart"],
                          [Array(repeating: "green", count: 85).joined(separator: " "), "pie chart"]] {
                runs.removeAll(); self.frames(model, parts)
                XCTAssertTrue(runs.isEmpty, "Only the entire known final can end the fixture call")
            }
            for count in [0, 1, 2] {
                runs.removeAll()
                let text = "green. Pie chart.", words = self.prefixSpans(text), now = Diagnostics.now
                _ = model.commandFixtureFrame(text, reset: true, timings: words, finalized: count > 0, capturedAt: now,
                    inputAudioTime: words.last!.end, liveDeadline: now + 5,
                    completedCustom: [.init("green.", wordRange: 0..<1), .init("Pie chart.", wordRange: 1..<3)],
                    genuineFinalCount: count)
                XCTAssertEqual(runs, count == 2 ? [PhraseSlot.sleepPhrase.rawValue] : [], "Native preflush segment count \(count)")
            }
        }
    }

    func testContinuousRolloverCompletesPendingOwnersOnQuietWithoutNewText() async throws {
        try await withModel { model in
            var runs: [(String, String)] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, target, _ in runs.append((action, target)) })
            let oldCustom = try XCTUnwrap(model.customCommands)
            let script = CustomScriptPhrases.Command(name: "Fixture quiet", phrases: ["Fixture green canvas"],
                executable: "/usr/bin/true", arguments: [], workingDirectory: nil)
            try model.saveCustomCommand(script, at: nil, replacing: oldCustom)
            defer { if let current = model.customCommands, let i = current.firstIndex(of: script) { try? model.removeCustomCommand(at: i, replacing: current) } }
            model.similarPhrases = true
            for (text, action) in [("Fixture green canvas", "customScript"), ("Open Safari", "app"),
                                   ("Show chat fixture kitchen", PhraseSlot.showChatPhrase.rawValue),
                                   ("Rewind video", PhraseSlot.rewindVideoPhrase.rawValue),
                                   ("Unmute", VoiceAudioAction.unsilenceSpeakers.rawValue)] {
                runs.removeAll()
                let now = Diagnostics.now, words = self.prefixSpans(text), last = words.last!.end
                _ = model.commandFixtureFrame(text, reset: true, timings: words, capturedAt: now - 2.5,
                    inputAudioTime: last, liveDeadline: now + 5, nativeCustomGrouping: true)
                XCTAssertTrue(runs.isEmpty, "The owner is still pending: \(text)")
                _ = model.commandFixtureBoundary(pause: 0.8, capturedAt: now - 1.7,
                    inputAudioTime: last + 0.8, continuousRollover: true)
                model.commandFixtureQuiet(seconds: 1.7, capturedAt: now, inputTime: 1.7, deadline: now + 5)
                model.commandFixtureQuiet(seconds: 0.1, capturedAt: now + 0.1, inputTime: 1.8, deadline: now + 5)
                XCTAssertEqual(runs.map(\.0), [action], text)
                let fresh = self.prefixSpans("ordinary speech")
                _ = model.commandFixtureFrame("ordinary speech", timings: fresh, finalized: true,
                    capturedAt: now + 0.3, inputAudioTime: fresh.last!.end, liveDeadline: now + 5)
                XCTAssertEqual(runs.map(\.0), [action], "No replay: \(text)")
            }
        }
    }

    func testPendingQuietUsesTheOriginalLiveFrameHorizonAcrossBackends() async throws {
        try await withModel { model in
            var actions: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in actions.append(action) })
            model.similarPhrases = true
            let original = try XCTUnwrap(model.customCommands)
            let script = CustomScriptPhrases.Command(name: "Production quiet deadline", phrases: ["Fixture green canvas"],
                executable: "/usr/bin/true", arguments: [], workingDirectory: nil)
            try model.saveCustomCommand(script, at: nil, replacing: original)
            defer { if let current = model.customCommands, let i = current.firstIndex(of: script) { try? model.removeCustomCommand(at: i, replacing: current) } }
            let families = [("Show chat fixture kitchen", PhraseSlot.showChatPhrase.rawValue),
                            ("Rewind video", PhraseSlot.rewindVideoPhrase.rawValue),
                            ("Unmute", VoiceAudioAction.unsilenceSpeakers.rawValue), ("Switch input", PhraseSlot.switchInputPhrase.rawValue),
                            ("Fixture green canvas", "customScript")]
            for (backend, rate) in [(SpeechModel.nemotron560, 44_100.0), (.appleLocal, 48_000.0), (.parakeet320, 96_000.0)] {
                model.commandFixtureRunningModel(backend)
                XCTAssertEqual(model.runningSpeechModel, backend)
                let horizon = try XCTUnwrap(SpeechFrameFreshness(liveSampleRate: rate).maximumAge)
                let timed = backend.usesTimedCommandGrouping
                for (phrase, action) in families {
                    for condition in ["continuous quiet", "stale frame", "stale words", "speech resumed"] {
                        actions.removeAll()
                        let old = self.prefixSpans(phrase), last = old.last!.end
                        let age = condition == "stale words" ? SpeechOnset.pauseSeconds + horizon + 0.5 : (condition == "speech resumed" ? 3.1 : 2.5)
                        let at = Diagnostics.now
                        let finish = condition == "stale frame" ? at - horizon - 0.2 : at
                        let spoken = finish - age
                        _ = model.commandFixtureFrame(phrase, reset: true, timings: old, capturedAt: spoken,
                            inputAudioTime: last, liveDeadline: spoken + horizon, nativeCustomGrouping: timed,
                            genuineFinalCount: 0, finalizedWordCount: old.count)
                        XCTAssertTrue(actions.isEmpty)
                        _ = model.commandFixtureBoundary(pause: 0.8, capturedAt: spoken + 0.8,
                            inputAudioTime: last + 0.8, continuousRollover: true)
                        if condition == "speech resumed" {
                            model.commandFixtureQuiet(seconds: 0.1, capturedAt: spoken + 0.9, inputTime: 0.1,
                                deadline: spoken + 0.9 + horizon, nativeCustomGrouping: timed, level: 0.2)
                        }
                        model.commandFixtureQuiet(seconds: age - 0.8, capturedAt: finish, inputTime: age - 0.8,
                            deadline: finish + horizon, nativeCustomGrouping: timed)
                        model.commandFixtureQuiet(seconds: 0.05, capturedAt: finish + 0.05, inputTime: age - 0.75,
                            deadline: finish + 0.05 + horizon, nativeCustomGrouping: timed)
                        XCTAssertEqual(actions, condition == "continuous quiet" ? [action] : [], "\(backend) / \(rate) Hz / \(phrase) / \(condition)")
                        // A Voice audio owner clears its synchronous busy flag on its
                        // task, including when the private sink handled every action.
                        let ready = Diagnostics.now + 2
                        while model.busy, Diagnostics.now < ready { await Task.yield() }
                        XCTAssertFalse(model.busy)
                    }
                }
            }
        }
    }

    func testAppleFinalTriviaPreservesNewlinesAndOpeningQuotesAcrossRotation() async throws {
        try await withModel { model in
            model.commandFixtureRunningModel(.appleLocal)
            model.commandFixtureVoicePresence(.active, session: "fixture-active-call")
            model.similarPhrases = true
            var actions: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in actions.append(action) })
            let original = try XCTUnwrap(model.customCommands)
            let script = CustomScriptPhrases.Command(name: "Native LF continuation", phrases: ["Fixture green canvas"],
                executable: "/usr/bin/true", arguments: [], workingDirectory: nil)
            try model.saveCustomCommand(script, at: nil, replacing: original)
            defer { if let current = model.customCommands, let i = current.firstIndex(of: script) { try? model.removeCustomCommand(at: i, replacing: current) } }
            for newline in ["\n", "\r\n", "\u{2028}"] {
                let prior = "Green." + newline
                for opening in ["", "“"] {
                    actions.removeAll()
                    let (partial, retired) = try await self.appleRetirement(earlierFinal: prior, tail: opening + "Pie")
                    let host = Diagnostics.now - 0.4
                    try self.publishApple(partial, model, reset: true, host: host - 0.1)
                    try self.publishApple(retired, model, host: host)
                    XCTAssertTrue(actions.isEmpty)
                    _ = model.commandFixtureBoundary(pause: nil, capturedAt: host, inputAudioTime: retired.inputAudioTime!, continuousRollover: true)
                    let right = self.prefixSpans("chart")
                    _ = model.commandFixtureFrame("chart.", timings: right, finalized: true, capturedAt: host + 0.2,
                        inputAudioTime: right.last!.end, liveDeadline: host + 5, completedCustom: [.init("chart.")],
                        nativeCustomGrouping: false, genuineFinalCount: 1, finalizedWordCount: 1)
                    XCTAssertEqual(actions, opening.isEmpty ? [PhraseSlot.sleepPhrase.rawValue] : [])
                }
                actions.removeAll()
                let host = Diagnostics.now - 2.8
                let (partial, retired) = try await self.appleRetirement(earlierFinal: prior, tail: "Fixture" + newline + "green")
                try self.publishApple(partial, model, reset: true, host: host - 0.1)
                try self.publishApple(retired, model, host: host)
                _ = model.commandFixtureBoundary(pause: nil, capturedAt: host, inputAudioTime: retired.inputAudioTime!, continuousRollover: true)
                let right = self.prefixSpans("canvas")
                _ = model.commandFixtureFrame("canvas", timings: right, capturedAt: host + 0.2,
                    inputAudioTime: right.last!.end, liveDeadline: host + 5, nativeCustomGrouping: false, genuineFinalCount: 0, finalizedWordCount: 1)
                XCTAssertTrue(actions.isEmpty)
                _ = model.commandFixtureBoundary(pause: 0.8, capturedAt: host + 1.0, inputAudioTime: right.last!.end + 0.8, continuousRollover: true)
                for offset in [0.0, 0.05] {
                    model.commandFixtureQuiet(seconds: offset == 0 ? 1.7 : 0.05, capturedAt: host + 2.7 + offset,
                        inputTime: 1.7 + offset, deadline: host + 5, nativeCustomGrouping: false)
                }
                XCTAssertEqual(actions, ["customScript"], "Fully proven native words following the prior final keep the literal script open until quiet")
            }
        }
    }

    func testNativePointTimestampsSurviveRolloverWithoutTrustingArrivalFallbacks() async throws {
        for hasHostClock in [true, false] {
            var view = CommandRecognitionContext(), tracker = SpeechTimingTracker()
            let listener = SpeechListener()
            listener.onText = { [weak listener] text, aligned in
                let input = aligned.last?.end ?? 0
                _ = view.update(text, timings: aligned, capturedAt: hasHostClock ? 100 + input : nil,
                    inputTime: hasHostClock ? input : nil, nativePoints: listener?.hasAlignedNativeWordTimes == true)
            }
            let spans: [CommandRecognitionContext.Span] = [("bad", -0.2, -0.1), ("real", 0.1, 0.3), ("point", 0.4, 0.4)]
            listener.deliverCommandText("Bad real point", aligned: tracker.update("Bad real point", at: 0.5, supplied: spans), native: spans)
            let measured = view.occurrenceTimings
            XCTAssertFalse(measured.hasMeasuredWords(in: 0..<1), "Rebasing cannot validate a negative SDK duration")
            XCTAssertTrue(measured.hasMeasuredWords(in: 1..<3), "Independent native duration and point retain their own clocks")
            listener.deliverCommandText("same text", aligned: tracker.update("same text", at: 0.7, supplied: nil), native: nil)
            XCTAssertFalse(view.occurrenceTimings.hasMeasuredWords(in: 0..<2))
            XCTAssertNotNil(view.occurrenceTimings.audioRange(in: 0..<2), "Same-context provisional point keeps the old positional fallback")
        }
        try await withModel { model in
            var runs: [(String, String)] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, target, _ in runs.append((action, target)) })
            for supplied in [false, true] {
                runs.removeAll()
                let now = Diagnostics.now, left: [CommandRecognitionContext.Span]? = supplied ? [("spotify", 0.1, 0.1)] : nil
                _ = model.commandFixtureFrame("Spotify", reset: true, timings: left,
                    capturedAt: now - 0.56, inputAudioTime: 0.1, liveDeadline: now + 3)
                _ = model.commandFixtureBoundary(pause: nil, capturedAt: now - 0.56, inputAudioTime: 0.1, continuousRollover: true)
                let points: [CommandRecognitionContext.Span] = [("volume", 1, 1), ("plus", 1.24, 1.24), ("ten", 1.48, 1.48)]
                for text in ["Volume plus ten", "Volume plus ten."] {
                    _ = model.commandFixtureFrame(text, timings: points, finalized: true,
                        capturedAt: now, inputAudioTime: 1.48, liveDeadline: now + 3)
                }
                XCTAssertEqual(runs.map(\.0), supplied ? [PhraseSlot.spotifyVolumePhrase.rawValue] : [],
                    "Only aligned native point times carry Spotify; a discarded adjacent target never becomes Output")
                XCTAssertEqual(runs.map(\.1), supplied ? ["relative:10"] : [])
            }
            let now = Diagnostics.now
            let invalidPrefixes: [[CommandRecognitionContext.Span]] = [
                [("wrong", 0.1, 0.1)], [("spotify", -0.1, -0.1)], [("spotify", -0.2, -0.1)], [("spotify", .nan, .nan)],
                [("spotify", 0.2, 0.1)]
            ]
            for prefix in invalidPrefixes {
                runs.removeAll()
                _ = model.commandFixtureFrame("Spotify", reset: true, timings: prefix,
                    capturedAt: now - 0.56, inputAudioTime: 0.1, liveDeadline: now + 3)
                _ = model.commandFixtureBoundary(pause: nil, capturedAt: now - 0.56, inputAudioTime: 0.1, continuousRollover: true)
                _ = model.commandFixtureFrame("Volume plus ten", timings: [("volume", 1, 1), ("plus", 1.24, 1.24), ("ten", 1.48, 1.48)],
                    finalized: true, capturedAt: now, inputAudioTime: 1.48, liveDeadline: now + 3)
                XCTAssertTrue(runs.isEmpty, "Unusable old Spotify word clock cannot authorize a join or change the target to Output")
            }
            for gap in [0.08, 0.9] {
                runs.removeAll()
                let now = Diagnostics.now
                let prefix: [CommandRecognitionContext.Span] = [("next", 1, 1), ("track", 1.24, 1.24)]
                let suffix: [CommandRecognitionContext.Span] = [("three", 1, 1), ("times", 1.24, 1.24)]
                _ = model.commandFixtureFrame("Next track", reset: true, timings: prefix, capturedAt: now - gap - 0.24,
                    inputAudioTime: 1.24, liveDeadline: now + 3)
                _ = model.commandFixtureBoundary(pause: nil, capturedAt: now - gap - 0.24, inputAudioTime: 1.24, continuousRollover: true)
                _ = model.commandFixtureFrame("three times", timings: suffix, finalized: true,
                    capturedAt: now, inputAudioTime: 1.24, liveDeadline: now + 3)
                XCTAssertEqual(runs.map(\.0), Array(repeating: PhraseSlot.nextTrackPhrase.rawValue, count: gap < 0.35 ? 3 : 1))
            }
        }
    }

    func testDiscardedTimingStaleAudioAndOpeningQuotesCannotAuthorizeEnd() async throws {
        try await withModel { model in
            model.similarPhrases = true
            model.commandFixtureVoicePresence(.active, session: "fixture-active-call")
            var actions: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in actions.append(action) })
            for oldWasComplete in [false, true] {
                for discardedAudio in [false, true] {
                    actions.removeAll()
                    let now = Diagnostics.now, old = self.prefixSpans("make a"), fresh = self.prefixSpans("Pie chart.")
                    _ = model.commandFixtureFrame("make a", reset: true, timings: nil, finalized: oldWasComplete,
                        capturedAt: now - 1, inputAudioTime: old.last!.end, liveDeadline: now + 5)
                    if discardedAudio { model.commandFixtureDiscardAndRecoverStaleFrame() }
                    else {
                        _ = model.commandFixtureBoundary(pause: nil, capturedAt: now - 1, inputAudioTime: old.last!.end, continuousRollover: true)
                    }
                    _ = model.commandFixtureFrame("Pie chart.", timings: fresh, finalized: true,
                        capturedAt: now, inputAudioTime: fresh.last!.end, liveDeadline: now + 5)
                    XCTAssertEqual(actions, oldWasComplete && !discardedAudio ? [PhraseSlot.sleepPhrase.rawValue] : [])
                    actions.removeAll()
                    _ = model.commandFixtureBoundary(pause: nil, capturedAt: now, inputAudioTime: fresh.last!.end, continuousRollover: true)
                    _ = model.commandFixtureFrame("Pie chart.", timings: fresh, finalized: true, capturedAt: now + 1,
                        inputAudioTime: fresh.last!.end, liveDeadline: now + 5)
                    XCTAssertEqual(actions, [PhraseSlot.sleepPhrase.rawValue], "Genuine end restores the next utterance's known start")
                }
            }
            for opening in ["", "“", "\""] {
                actions.removeAll()
                let now = Diagnostics.now, old = self.prefixSpans("Green Pie"), fresh = self.prefixSpans("chart.")
                _ = model.commandFixtureFrame("Green. " + opening + "Pie", reset: true, timings: old, finalized: true,
                    capturedAt: now - 0.4, inputAudioTime: old.last!.end, liveDeadline: now + 5,
                    completedCustom: [.init("Green.", wordRange: 0..<1)], genuineFinalCount: 1)
                _ = model.commandFixtureBoundary(pause: nil, capturedAt: now - 0.4, inputAudioTime: old.last!.end, continuousRollover: true)
                _ = model.commandFixtureFrame("chart.", timings: fresh, finalized: true, capturedAt: now,
                    inputAudioTime: fresh.last!.end, liveDeadline: now + 5,
                    completedCustom: [.init("chart.", wordRange: 0..<1)], genuineFinalCount: 1)
                XCTAssertEqual(actions, opening.isEmpty ? [PhraseSlot.sleepPhrase.rawValue] : [], "Preserve actual opening punctuation")
            }
        }
    }

    func testNativeRetiredCustomPhraseFinishesOnlyOnUninterruptedQuiet() async throws {
        try await withModel { model in
            let original = try XCTUnwrap(model.customCommands)
            let script = CustomScriptPhrases.Command(name: "Native quiet", phrases: ["Fixture green canvas"],
                executable: "/usr/bin/true", arguments: [], workingDirectory: nil)
            try model.saveCustomCommand(script, at: nil, replacing: original)
            defer { if let current = model.customCommands, let i = current.firstIndex(of: script) { try? model.removeCustomCommand(at: i, replacing: current) } }
            var actions: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in actions.append(action) })
            for hasValidTimes in [true, false] {
                for speechResumes in [false, true] {
                    actions.removeAll()
                    let now = Diagnostics.now, text = "Fixture green canvas"
                    let points: [CommandRecognitionContext.Span] = [("fixture", 0.1, 0.1), ("green", 0.4, 0.4), ("canvas", 0.6, 0.6)]
                    var clock = SpeechRollover()
                    clock.consumed(seconds: 45, quiet: true)
                    let chunk = StreamingChunkSize.ms320
                    let drained = try await NeuralRolloverDrain.publishIfDue(clock, current: .init(text: text, audioTime: 0.7),
                        realSamples: 11_200) {
                            .overlapping(chunk: chunk.chunkSamples, shift: chunk.shiftSamples, padAndProcess: { _ in },
                                read: { (text, hasValidTimes ? points : []) })
                        }
                    let frame = try XCTUnwrap(drained?.update)
                    XCTAssertFalse(frame.utteranceEnded); XCTAssertTrue(frame.completedCommandUtterances.isEmpty)
                    _ = model.commandFixtureFrame(try XCTUnwrap(frame.text), reset: true, timings: frame.wordTimings,
                        capturedAt: now - 2.4, inputAudioTime: frame.inputAudioTime, liveDeadline: now + 3,
                        nativeCustomGrouping: false, finalizedWordCount: frame.finalizedWordCount)
                    _ = model.commandFixtureBoundary(pause: 0.8, capturedAt: now - 1.6, inputAudioTime: 1.5, continuousRollover: true)
                    if speechResumes { model.commandFixtureQuiet(seconds: 0.1, capturedAt: now - 1.5, inputTime: 0.1,
                        deadline: now + 3, nativeCustomGrouping: false, level: 0.2) }
                    model.commandFixtureQuiet(seconds: 2.1, capturedAt: now + 0.5, inputTime: 2.1, deadline: now + 3, nativeCustomGrouping: false)
                    model.commandFixtureQuiet(seconds: 0.1, capturedAt: now + 0.6, inputTime: 2.2, deadline: now + 3, nativeCustomGrouping: false)
                    XCTAssertEqual(actions, hasValidTimes && !speechResumes ? ["customScript"] : [])
                }
            }
            for oldWasProven in [false, true] {
                actions.removeAll()
                let now = Diagnostics.now
                let old: [CommandRecognitionContext.Span] = [("fixture", 0.1, 0.1), ("green", 0.4, 0.4)]
                _ = model.commandFixtureFrame("Fixture green", reset: true, timings: old, capturedAt: now - 2.8,
                    inputAudioTime: 0.5, liveDeadline: now + 3, nativeCustomGrouping: false, finalizedWordCount: oldWasProven ? 2 : nil)
                _ = model.commandFixtureBoundary(pause: nil, capturedAt: now - 2.8, inputAudioTime: 0.5, continuousRollover: true)
                _ = model.commandFixtureFrame("canvas", timings: [("canvas", 0.3, 0.3)], capturedAt: now - 2.5,
                    inputAudioTime: 0.4, liveDeadline: now + 3, nativeCustomGrouping: false, finalizedWordCount: 1)
                _ = model.commandFixtureBoundary(pause: 0.8, capturedAt: now - 1.7, inputAudioTime: 1.2, continuousRollover: true)
                model.commandFixtureQuiet(seconds: 2.1, capturedAt: now + 0.5, inputTime: 2.1, deadline: now + 3, nativeCustomGrouping: false)
                XCTAssertEqual(actions, oldWasProven ? ["customScript"] : [], "Native proof must cover every part of the saved phrase")
            }
        }
    }

    func testAppleCustomFinalNeedsANativeEndOrStableRetiredWordsAndActualQuiet() async throws {
        try await withModel { model in
            let original = try XCTUnwrap(model.customCommands)
            let script = CustomScriptPhrases.Command(name: "Apple custom final", phrases: ["Fixture green canvas"],
                executable: "/usr/bin/true", arguments: [], workingDirectory: nil)
            try model.saveCustomCommand(script, at: nil, replacing: original)
            defer { if let current = model.customCommands, let i = current.firstIndex(of: script) { try? model.removeCustomCommand(at: i, replacing: current) } }
            var actions: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in actions.append(action) })
            for nativeFinal in [false, true] {
                for continuesSpeaking in [false, true] {
                    actions.removeAll()
                    let now = Diagnostics.now, host = now - 2.2
                    let (partial, retired) = try await self.appleRetirement(tail: "Fixture green canvas", genuineTail: nativeFinal)
                    XCTAssertEqual(partial.text, retired.text)
                    XCTAssertEqual(retired.wordTimings?.count, 3)
                    XCTAssertEqual(retired.genuineFinalCount, nativeFinal ? 1 : 0)
                    XCTAssertEqual(retired.utteranceEnded, nativeFinal)
                    try self.publishApple(partial, model, reset: true, host: host - 0.1)
                    try self.publishApple(retired, model, host: host)
                    XCTAssertEqual(actions, nativeFinal ? ["customScript"] : [])
                    _ = model.commandFixtureBoundary(pause: nil, capturedAt: host, inputAudioTime: retired.inputAudioTime!, continuousRollover: true)
                    if continuesSpeaking {
                        let right = self.prefixSpans("looks blue")
                        _ = model.commandFixtureFrame("looks blue", timings: right, finalized: true, capturedAt: host + 0.25,
                            inputAudioTime: right.last!.end, liveDeadline: now + 3, completedCustom: [.init("looks blue")],
                            nativeCustomGrouping: false, genuineFinalCount: 1, finalizedWordCount: right.count)
                    }
                    model.commandFixtureQuiet(seconds: 2.1, capturedAt: now + 0.5, inputTime: 2.1, deadline: now + 3, nativeCustomGrouping: false)
                    XCTAssertEqual(actions, nativeFinal || !continuesSpeaking ? ["customScript"] : [])
                }
            }
        }
    }

    func testAppleEarlierNativeFinalLeavesTheEditableTitleAndAbsoluteValueOpen() async throws {
        let lock = NSLock()
        var volume = 50, writes: [Int] = []
        let player = SpotifyVolumeSession.Access(read: { lock.withLock { volume } },
            write: { value, expected, _ in lock.withLock {
                XCTAssertEqual(volume, expected); volume = value; writes.append(value); return value
            } }, load: { nil }, save: { _ in })
        try await withModel(spotifyAccess: player) { model in
            let prior = Set(try self.entries().map(\.id))
            let (partial, retired) = try await self.appleRetirement(earlierFinal: "Green.", tail: "Spotify volume forty")
            let host = Diagnostics.now - 0.25
            XCTAssertEqual(retired.text, "Green. Spotify volume forty")
            XCTAssertEqual(retired.genuineFinalCount, 1)
            XCTAssertFalse(retired.utteranceEnded)
            try self.publishApple(partial, model, reset: true, host: host - 0.1)
            try self.publishApple(retired, model, host: host)
            let ready = Diagnostics.now + 2
            while try self.newEntries(prior).first?.phase != .confirmed, Diagnostics.now < ready { await Task.yield() }
            XCTAssertEqual(lock.withLock { writes }, [40])
            _ = model.commandFixtureBoundary(pause: nil, capturedAt: host, inputAudioTime: retired.inputAudioTime!, continuousRollover: true)
            let right = self.prefixSpans("five")
            _ = model.commandFixtureFrame("five.", timings: right, finalized: true, capturedAt: host + 0.2,
                inputAudioTime: right.last!.end, liveDeadline: host + 5)
            let settled = Diagnostics.now + 2
            while lock.withLock({ writes.count < 2 }), Diagnostics.now < settled { await Task.yield() }
            XCTAssertEqual(lock.withLock { writes }, [40, 45])
            XCTAssertEqual(try self.newEntries(prior).count, 1)
        }
        try await withModel { model in
            var titles: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { _, target, _ in titles.append(target) })
            for genuineTail in [false, true] {
                titles.removeAll()
                let (partial, retired) = try await self.appleRetirement(earlierFinal: "Green.", tail: "Show chat fixture", genuineTail: genuineTail)
                let host = Diagnostics.now - 0.3
                XCTAssertEqual(retired.completedCommandUtterances.map(\.text), ["Green.", "Show chat fixture"])
                XCTAssertEqual(retired.genuineFinalCount, genuineTail ? 2 : 1)
                XCTAssertEqual(retired.utteranceEnded, genuineTail)
                try self.publishApple(partial, model, reset: true, host: host - 0.1)
                try self.publishApple(retired, model, host: host)
                XCTAssertEqual(titles, genuineTail ? ["fixture"] : [])
                if !genuineTail {
                    _ = model.commandFixtureBoundary(pause: nil, capturedAt: host, inputAudioTime: retired.inputAudioTime!, continuousRollover: true)
                    let right = self.prefixSpans("kitchen")
                    for _ in 0..<2 {
                        _ = model.commandFixtureFrame("kitchen.", timings: right, finalized: true, capturedAt: host + 0.2,
                            inputAudioTime: right.last!.end, liveDeadline: host + 5, completedCustom: [.init("kitchen.")],
                            nativeCustomGrouping: false, genuineFinalCount: 1, finalizedWordCount: 1)
                    }
                    XCTAssertEqual(titles, ["fixture kitchen"])
                }
            }
        }
    }

    func testOneWordNativeRepeatRootRelocatesAcrossCroppedBatch() async throws {
        try await withModel { model in
            let priorForward = model.forwardPhrase
            defer { model.forwardPhrase = priorForward }
            model.forwardPhrase = "Forward"
            var roots: [UUID] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, id in
                XCTAssertEqual(action, PhraseSlot.forwardPhrase.rawValue); roots.append(id)
            })
            for long in [false, true] {
                for rotates in [false, true] {
                    for gap in [0.2, 0.9] {
                        roots.removeAll()
                        let head = Array(repeating: "green", count: long ? 85 : 1).joined(separator: " ") + ". Forward"
                        let old: [CommandRecognitionContext.Span] = PhraseMatcher.words(head).enumerated().map {
                            let time = 0.1 + Double($0.offset) * 0.05
                            return ($0.element, time, time)
                        }
                        let suffix: [CommandRecognitionContext.Span] = [("three", 0.1, 0.1), ("times", 0.3, 0.3)]
                        let last = old.last!.end, now = Diagnostics.now, host = now - 0.2 - gap
                        _ = model.commandFixtureFrame(head, reset: true, timings: old, capturedAt: host,
                            inputAudioTime: last, liveDeadline: now + 5)
                        XCTAssertEqual(roots.count, 1)
                        let text: String, spans: [CommandRecognitionContext.Span]
                        if rotates {
                            _ = model.commandFixtureBoundary(pause: nil, capturedAt: host, inputAudioTime: last, continuousRollover: true)
                            text = "three times"; spans = suffix
                        } else {
                            text = head + " three times"
                            spans = old + suffix.map { ($0.word, last + gap + $0.start - 0.1, last + gap + $0.end - 0.1) }
                        }
                        for _ in 0..<2 {
                            _ = model.commandFixtureFrame(text, timings: spans, finalized: true, capturedAt: now,
                                inputAudioTime: spans.last!.end, liveDeadline: now + 5)
                        }
                        XCTAssertEqual(roots.count, gap < 0.35 ? 3 : 1, "long=\(long), rotates=\(rotates), gap=\(gap)")
                        XCTAssertEqual(Set(roots).count, 1)
                    }
                }
            }
        }
    }

    func testAppleWaitsForQuietPastTwoMinutes() async throws {
        guard #available(macOS 26.0, *) else { throw XCTSkip("Apple SpeechAnalyzer requires macOS 26") }
        let provider = AppleLocalSpeech()
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let input = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8_000))
        input.frameLength = 8_000
        let samples = try XCTUnwrap(input.floatChannelData?[0])
        let native = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true))
        await provider.commandFixtureInput(format: native, processed: 119.8) {
            await provider.commandFixtureResult("done", timings: [("done", 119.8, 120.3)], final: true)
        }
        samples.update(repeating: 0.1, count: 8_000)
        let speaking = try await provider.consume(input)
        XCTAssertNil(speaking.text)
        samples.update(repeating: 0, count: 8_000)
        let shortPause = try await provider.consume(input)
        XCTAssertNil(shortPause.text)
        let settled = try await provider.consume(input)
        XCTAssertEqual(settled.text, "done")
        XCTAssertEqual(settled.finalizedWordCount, 1)
        await provider.close()
    }

    private func appleRetirement(earlierFinal: String? = nil, tail: String, genuineTail: Bool = false) async throws -> (SpeechUpdate, SpeechUpdate) {
        guard #available(macOS 26.0, *) else { throw XCTSkip("Apple SpeechAnalyzer requires macOS 26") }
        let provider = AppleLocalSpeech()
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600))
        buffer.frameLength = 1600
        buffer.int16ChannelData![0].update(repeating: 0, count: 1600)
        func spans(_ text: String, from base: Double) -> [SpeechOccurrenceTimings.Span] {
            PhraseMatcher.words(text).enumerated().map {
                let start = base + Double($0.offset) * 0.14
                return ($0.element, start, start + 0.1)
            }
        }
        let old = spans(earlierFinal ?? tail, from: earlierFinal == nil ? 119.4 : 118)
        let current = spans(tail, from: 119.4)
        await provider.commandFixtureInput(format: format, processed: 119.85) {
            if !genuineTail { await provider.commandFixtureResult(tail, timings: current, final: true) }
        }
        await provider.commandFixtureResult(earlierFinal ?? tail, timings: old, final: false)
        let partial = try await provider.consume(buffer)
        if let earlierFinal {
            await provider.commandFixtureResult(earlierFinal, timings: old, final: true)
            await provider.commandFixtureResult(tail, timings: current, final: false)
        }
        if genuineTail { await provider.commandFixtureResult(tail, timings: current, final: true) }
        let frames = AVAudioFrameCount(SpeechRollover.pauseSeconds * format.sampleRate)
        let pause = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        pause.frameLength = frames
        pause.int16ChannelData![0].update(repeating: 0, count: Int(frames))
        let retired = try await provider.consume(pause)
        await provider.close()
        return (partial, retired)
    }

    private func publishApple(_ update: SpeechUpdate, _ model: GateModel, reset: Bool = false, host: Double) throws {
        _ = model.commandFixtureFrame(try XCTUnwrap(update.text), reset: reset, timings: update.wordTimings,
            finalized: update.utteranceEnded, capturedAt: host, inputAudioTime: update.inputAudioTime,
            liveDeadline: host + 5, completedCustom: update.completedCommandUtterances, nativeCustomGrouping: false,
            genuineFinalCount: update.genuineFinalCount, finalizedWordCount: update.finalizedWordCount)
    }

    func testNativeCustomOwnershipFollowsCapturedSpeechWhenEditableWordsMove() async throws {
        var view = CommandRecognitionContext()
        let previous: [CommandRecognitionContext.Span] = [("next", 80, 80.2), ("track", 80.3, 80.5)]
        _ = view.update("Next track", timings: previous, capturedAt: 180.5, inputTime: 80.5)
        view.claim(0..<2)
        let lead: [CommandRecognitionContext.Span] = (0..<80).map { ("green", Double($0), Double($0) + 0.1) }
        let revised = lead + previous + [("canvas", 80.8, 81.0), ("green", 81.2, 81.4)]
        _ = view.update(revised.map(\.word).joined(separator: " "), timings: revised, capturedAt: 181.4, inputTime: 81.4)
        XCTAssertTrue(view.boundary(rollover: true, quiet: nil, forms: []))
        let start = try XCTUnwrap(view.spans.firstIndex { $0.word == "next" })
        XCTAssertTrue(view.claimedByBuiltIn(in: start..<(start + 2)), "A crop retains the claim at the shifted recording")
        XCTAssertFalse(view.claimedByBuiltIn(in: (start + 2)..<(start + 4)), "Nearby fresh words use another recording")
        try await withModel { model in
            let original = try XCTUnwrap(model.customCommands)
            let script = CustomScriptPhrases.Command(name: "Native acoustic ownership", phrases: ["Canvas green"],
                executable: "/usr/bin/true", arguments: [], workingDirectory: nil)
            try model.saveCustomCommand(script, at: nil, replacing: original)
            defer { if let current = model.customCommands, let i = current.firstIndex(of: script) { try? model.removeCustomCommand(at: i, replacing: current) } }
            var actions: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in actions.append(action) })
            for sameRecording in [false, true] {
                actions.removeAll()
                let now = Diagnostics.now
                let first: [CommandRecognitionContext.Span] = [("please", 0, 0.2), ("just", 0.25, 0.5),
                    ("next", 0.55, 0.75), ("track", 0.85, 1.1)]
                _ = model.commandFixtureFrame("Please just next track", reset: true, timings: first, capturedAt: now - 0.6,
                    inputAudioTime: 1.1, liveDeadline: now + 3)
                XCTAssertEqual(actions, [PhraseSlot.nextTrackPhrase.rawValue])
                let next: [CommandRecognitionContext.Span] = sameRecording ? [("canvas", 0.55, 0.75), ("green", 0.85, 1.1)]
                    : Array(first.suffix(2)) + [("canvas", 1.2, 1.4), ("green", 1.5, 1.7)]
                let text = sameRecording ? "Canvas green." : "Next track. Canvas green."
                _ = model.commandFixtureFrame(text, timings: next, finalized: true, capturedAt: now, inputAudioTime: 1.7,
                    liveDeadline: now + 3, completedCustom: [.init("Canvas green.", wordRange: (next.count - 2)..<next.count)],
                    nativeCustomGrouping: false, genuineFinalCount: 1)
                XCTAssertEqual(actions, sameRecording ? [PhraseSlot.nextTrackPhrase.rawValue]
                    : [PhraseSlot.nextTrackPhrase.rawValue, "customScript"])
            }
        }
    }

    func testLongNativePointBatchesKeepFreshFixedAppAndValueCommandsAfterCrop() async throws {
        try await withModel { model in
            model.commandFixtureVoicePresence(.active, session: "fixture-active-call")
            var desktop = DesktopCommands.Environment()
            desktop.session = { .interactive }; desktop.running = { [AppCandidate(id: "fixture.editor", names: ["Fixture Editor"], url: nil, pid: 123)] }
            desktop.installed = { [] }; desktop.activate = { _ in XCTFail("No activation"); return false }
            desktop.open = { _ in XCTFail("No launch"); return false }; model.desktopCommands = DesktopCommands(environment: desktop)
            var runs: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
            for duration in [0.0, 0.08] {
                func spans(_ text: String) -> [CommandRecognitionContext.Span] {
                    PhraseMatcher.words(text).enumerated().map { word in
                        let start = 0.1 + Double(word.offset) * 0.18
                        return (word.element, start, start + duration)
                    }
                }
                for (phrase, action) in [("Next track", PhraseSlot.nextTrackPhrase.rawValue),
                                         ("Bye Chat", PhraseSlot.sleepPhrase.rawValue), ("Open app Fixture Editor", "app"),
                                         ("Spotify volume ten", PhraseSlot.spotifyVolumePhrase.rawValue)] {
                    for earlierAccepted in [false, true] {
                        runs.removeAll()
                        let first = earlierAccepted ? phrase + "." : "I said " + phrase + "."
                        let old = first + " " + Array(repeating: "green", count: 85).joined(separator: " ") + "."
                        let prefix = spans(first), all = spans(old), fresh = spans(phrase), now = Diagnostics.now
                        let host = now - fresh.last!.end + fresh[0].start - 0.08
                        _ = model.commandFixtureFrame(first, reset: true, timings: prefix, finalized: true,
                            capturedAt: host - all.last!.end + prefix.last!.end, inputAudioTime: prefix.last!.end, liveDeadline: now + 30)
                        XCTAssertEqual(runs, [action], "Original literal occurrence: \(first)")
                        _ = model.commandFixtureFrame(old, timings: all, capturedAt: host, inputAudioTime: all.last!.end, liveDeadline: now + 30)
                        XCTAssertEqual(runs, [action], "No re-execution in the editable old batch")
                        _ = model.commandFixtureBoundary(pause: nil, capturedAt: host, inputAudioTime: all.last!.end, continuousRollover: true)
                        for freshText in [phrase, phrase + "."] {
                            _ = model.commandFixtureFrame(freshText, timings: fresh, finalized: true, capturedAt: now,
                                inputAudioTime: fresh.last!.end, liveDeadline: now + 30)
                        }
                        XCTAssertEqual(runs, Array(repeating: action, count: 2),
                            "Fresh occurrence after crop: \(phrase), duration=\(duration), earlierAccepted=\(earlierAccepted)")
                    }
                }
            }
        }
    }

    func testPendingRewindCountsKeepTheirPhysicalGapAtAQuietRollover() async throws {
        try await withModel { model in
            var runs: [String] = []
            XCTAssertTrue(model.recordCommandFixtureDispatch { action, _, _ in runs.append(action) })
            self.frames(model, ["Rewind video three times"])
            XCTAssertEqual(runs, Array(repeating: PhraseSlot.rewindVideoPhrase.rawValue, count: 3), "Established whole-command control")
            for (quiet, gap, count): (Double?, Double, Int) in [(0.8, 1.0, 1), (nil, 0.2, 3)] {
                runs.removeAll(); self.frames(model, ["Rewind video", "three times"], gap: gap, quiet: quiet)
                XCTAssertEqual(runs, Array(repeating: PhraseSlot.rewindVideoPhrase.rawValue, count: count))
            }
            for slot in [PhraseSlot.forwardPhrase, PhraseSlot.rewindVideoPhrase] {
                let key = HomeCommand.forAction(slot.rawValue)?.id ?? slot.rawValue
                let wasEnabled = CommandRepetition.enabled(key)
                defer { CommandRepetition.setEnabled(wasEnabled, command: key) }
                for repeats in [true, false] {
                    CommandRepetition.setEnabled(repeats, command: key)
                    for gap in [0.2, 1.0] {
                        var baseline: [String] = []
                        for rotated in [false, true] {
                            runs.removeAll()
                            let now = Diagnostics.now, left = self.prefixSpans(slot.defaultText), right = self.prefixSpans("three times")
                            let offset = left.last!.end + gap - right[0].start
                            let full = left + right.map { (word: $0.word, start: $0.start + offset, end: $0.end + offset) }
                            let host = now - right.last!.end + right[0].start - gap
                            _ = model.commandFixtureFrame(slot.defaultText, reset: true, timings: left, capturedAt: host,
                                inputAudioTime: left.last!.end, liveDeadline: now + 5)
                            if rotated { _ = model.commandFixtureBoundary(pause: gap > 0.8 ? 0.8 : nil, capturedAt: host,
                                inputAudioTime: left.last!.end, continuousRollover: true) }
                            _ = model.commandFixtureFrame(rotated ? "three times" : slot.defaultText + " three times",
                                timings: rotated ? right : full, finalized: true, capturedAt: now,
                                inputAudioTime: rotated ? right.last!.end : full.last!.end, liveDeadline: now + 5)
                            if !rotated {
                                baseline = runs
                                XCTAssertEqual(baseline, Array(repeating: slot.rawValue, count: repeats && gap <= 0.35 ? 3 : 1))
                            } else { XCTAssertEqual(runs, baseline, "Same owner, acoustic gap and repeat setting across reset") }
                        }
                    }
                }
            }
            let now = Diagnostics.now
            let old = self.prefixSpans("Rewind video"), last = self.prefixSpans("three times")
            for expired in [true, false] {
                runs.removeAll()
                let leftHost = now - last.last!.end + last[0].start - 0.2, deadline = expired ? now - 1 : now + 5
                _ = model.commandFixtureFrame("Rewind video", reset: true, timings: old, finalized: !expired,
                    capturedAt: leftHost, inputAudioTime: old.last!.end, liveDeadline: deadline)
                _ = model.commandFixtureBoundary(pause: nil, capturedAt: leftHost, inputAudioTime: old.last!.end, continuousRollover: true)
                for text in ["three times", "three times."] {
                    _ = model.commandFixtureFrame(text, timings: last, finalized: true, capturedAt: now,
                        inputAudioTime: last.last!.end, liveDeadline: deadline)
                }
                // A genuine prior final closes its count root. An expired old root
                // cannot acquire a later occurrence merely from the count words.
                XCTAssertEqual(runs, expired ? [] : [PhraseSlot.rewindVideoPhrase.rawValue])
            }
        }
    }

    private func frames(_ model: GateModel, _ parts: [String], customGrouping: Bool? = nil, gap: Double = 0.08, quiet: Double? = nil, repeatEmptyBoundary: Bool = false) {
        let now = Diagnostics.now
        let spans = parts.map { text in
            if PhraseMatcher.words(text).count <= 14 { return prefixSpans(text) }
            return PhraseMatcher.words(text).enumerated().map { (word: $0.element, start: 2.3 + Double($0.offset) * 0.16,
                end: 2.43 + Double($0.offset) * 0.16) }
        }
        let durations = spans.map { $0.last!.end - $0.first!.start }
        var hostEnd = now - durations.reduce(0, +) - Double(parts.count - 1) * gap
        _ = model.commandFixtureFrame("", reset: true)
        for index in parts.indices {
            let words = spans[index], localEnd = words.last!.end
            hostEnd += durations[index]
            let final = index == parts.count - 1
            let native = final && customGrouping != nil ? [CustomCommandUtterance(parts[index])] : []
            _ = model.commandFixtureFrame(parts[index], timings: words, finalized: final,
                capturedAt: hostEnd, inputAudioTime: localEnd, liveDeadline: now + 5,
                completedCustom: native, nativeCustomGrouping: customGrouping)
            if !final {
                _ = model.commandFixtureBoundary(pause: quiet, capturedAt: hostEnd, inputAudioTime: localEnd, continuousRollover: true)
                if repeatEmptyBoundary {
                    _ = model.commandFixtureBoundary(pause: nil, capturedAt: hostEnd, inputAudioTime: 0, continuousRollover: true)
                }
                hostEnd += gap
            } else {
                _ = model.commandFixtureFrame(parts[index] + ".", timings: words, finalized: true,
                    capturedAt: hostEnd, inputAudioTime: localEnd, liveDeadline: now + 5,
                    completedCustom: [], nativeCustomGrouping: customGrouping)
            }
        }
    }

    private func prefixSpans(_ text: String) -> [(word: String, start: Double, end: Double)] {
        PhraseMatcher.words(text).enumerated().map { (word: $0.element, start: 2.3 + Double($0.offset) * 0.36,
                                                     end: 2.6 + Double($0.offset) * 0.36) }
    }
    private func entries() throws -> [SpokenCommandJournal.Entry] {
        let file = AppPaths.support.appendingPathComponent("CommandReceipts/recent.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return try JSONDecoder().decode([SpokenCommandJournal.Entry].self, from: Data(contentsOf: file))
    }
    private func newEntries(_ old: Set<UUID>) throws -> [SpokenCommandJournal.Entry] {
        try entries().filter { !old.contains($0.id) }
    }
    private func finishSpeaker(_ model: GateModel) async {
        let deadline = Diagnostics.now + 2
        while model.switchingSpeakerOutput, Diagnostics.now < deadline {
            await Task.yield()
        }
        XCTAssertFalse(model.switchingSpeakerOutput, "Await only this fixture's finite unavailable-output result")
    }
    private func withModel(spotifyAccess: SpotifyVolumeSession.Access? = nil, _ body: (GateModel) async throws -> Void) async throws {
        guard let home = ProcessInfo.processInfo.environment["HCHAT_CONTROL_FIXTURE_HOME"],
              home == ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path == URL(fileURLWithPath: home).resolvingSymlinksInPath().path,
              FileManager.default.fileExists(atPath: home + "/control-fixture-owner") else { throw XCTSkip("Needs the owned isolated app profile") }
        let defaults = UserDefaults.standard
        let keys = [CommandRejectionWords.preferenceKey, CommandRejectionWords.sentencePreferenceKey, CommandTimingSettings.enabledPreferenceKey, CommandTimingSettings.preferenceKey, SpeakerOutputSettings.defaultsKey, SwitchInputNamedMicrophones.defaultsKey,
                    CommandAvailability.preferenceKey, "soundEffects", "bringHomeForward", "similarPhrases"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, saved) { defaults.set(value, forKey: key) } }
        defaults.removeObject(forKey: CommandAvailability.preferenceKey)
        defaults.removeObject(forKey: CommandRejectionWords.preferenceKey)
        defaults.removeObject(forKey: CommandRejectionWords.sentencePreferenceKey)
        // These parser/rollover witnesses explicitly select the supported literal mode.
        defaults.set(false, forKey: CommandTimingSettings.enabledPreferenceKey)
        defaults.removeObject(forKey: CommandTimingSettings.preferenceKey)
        defaults.set(false, forKey: "soundEffects")
        let voice = NativeVoice(transport: .init(snapshot: {
            VoiceSnapshot(pid: nil, inputRunning: false, recorderRunning: false, microphone: nil, accessibilityAllowed: true)
        },
            send: { _, _ in XCTFail("No Voice shortcut"); throw CancellationError() },
            activate: { _ in XCTFail("No activation"); throw CancellationError() },
            requestEnd: { XCTFail("No End"); throw CancellationError() },
            startSession: { .interactive }, audioTargetPID: { nil }, physicalInput: { [0] }))
        let model = GateModel(enableSpotifyControl: false, voice: voice,
            spotifyVolumeAccess: spotifyAccess ?? .init(read: { throw SpotifyControlError.unavailable },
                write: { _, _, _ in XCTFail("No real Spotify write"); throw SpotifyControlError.unavailable },
                load: { nil }, save: { _ in }),
            spotifyAuthorization: { XCTFail("No Spotify authorization") })
        XCTAssertTrue(model.commandFixtureRefuseOutputVolumeDevice(), "No parser regression may touch the Mini's output hardware")
        model.bringHomeForward = false; model.openHome = { XCTFail("No window action") }
        model.similarPhrases = false
        var desktop = DesktopCommands.Environment()
        desktop.session = { .interactive }; desktop.running = { [] }
        desktop.isFrontmost = { _ in false }; desktop.reveal = { _ in false }
        desktop.activate = { _ in XCTFail("No activation"); return false }
        desktop.open = { _ in XCTFail("No app launch"); return false }
        model.desktopCommands = DesktopCommands(environment: desktop)
        let output = "HChat unavailable fixture " + UUID().uuidString
        XCTAssertFalse(SpeakerOutput.helperInstalled, "No real helper exists in this private profile")
        XCTAssertFalse(SpeakerOutput.available().contains(output))
        var speaker = SpeakerOutputSettings()
        speaker.destinations = [.init(names: "Computer", output: output)]
        XCTAssertTrue(model.saveSpeakerOutputSettings(speaker))
        let uid = "hchat-absent-fixture-" + UUID().uuidString
        XCTAssertFalse(MicrophoneInputs.available().contains { $0.uid == uid })
        model.switchInputNamedMicrophones = .init(microphones: [.init(names: ["Scarlett", "Scarlet"], uid: uid, deviceName: "Absent fixture")])
        do { try await body(model) }
        catch { await model.notificationReplies.shutdown(); throw error }
        await model.notificationReplies.shutdown()
    }
}
#endif
