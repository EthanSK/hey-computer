// Actual model/store/editor ownership, with no recognition capture or native actions. — GPT-6.1 Sol
import AppKit
import Foundation
import XCTest
import SwiftUI
@testable import HelloChat

@MainActor final class CommandAvailabilityIntegrationTests: XCTestCase {
    private func isolatedHome() throws {
        guard let expected = ProcessInfo.processInfo.environment["HCHAT_CONTROL_FIXTURE_HOME"],
              expected == ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path == URL(fileURLWithPath: expected).resolvingSymlinksInPath().path,
              FileManager.default.fileExists(atPath: expected + "/control-fixture-owner")
        else { throw XCTSkip("Run scripts/test-control-integration.sh with its isolated home.") }
        // Preserve this fixture’s literal admission checks; timing has paired owner tests.
        UserDefaults.standard.set(false, forKey: CommandTimingSettings.enabledPreferenceKey)
        UserDefaults.standard.removeObject(forKey: CommandTimingSettings.preferenceKey)
    }
    // Stock names must appear in the same launch that migrates them; never touch live routes. — GPT-6.1 Sol
    func testLiveTranscriptionRequestKeepsTranscriptAndUsesOnlySingletonOpener() async throws {
        try isolatedHome()
        let model = GateModel(enableSpotifyControl: false)
        let transcript = model.transcript
        XCTAssertFalse(model.revealLiveTranscription(), "An absent Home opener reports unavailable without losing state")
        XCTAssertNil(model.homeRevealRequest)
        var openings = 0
        model.openHome = { openings += 1 }
        XCTAssertTrue(model.revealLiveTranscription())
        let first = try XCTUnwrap(model.homeRevealRequest)
        XCTAssertEqual(first.section, .liveTranscription)
        XCTAssertEqual(openings, 1)
        XCTAssertTrue(model.revealLiveTranscription())
        let second = try XCTUnwrap(model.homeRevealRequest)
        XCTAssertNotEqual(first, second, "A repeated explicit request can scroll an already-open Home again")
        model.didRevealHome(first)
        XCTAssertEqual(model.homeRevealRequest, second, "An older view update cannot consume the next request")
        model.didRevealHome(second)
        XCTAssertNil(model.homeRevealRequest)
        XCTAssertEqual(model.transcript, transcript, "Showing transcription never clears it")
        XCTAssertEqual(openings, 2)
        XCTAssertTrue(model.revealHome(.speechModel))
        let destination = try XCTUnwrap(model.homeRevealRequest)
        XCTAssertEqual(destination.section, .speechModel)
        model.didRevealHome(second)
        XCTAssertEqual(model.homeRevealRequest, destination, "An old transcription acknowledgement cannot consume Settings navigation")
        XCTAssertTrue(model.revealHome(.commands))
        let newerDestination = try XCTUnwrap(model.homeRevealRequest)
        model.didRevealHome(destination)
        XCTAssertEqual(model.homeRevealRequest, newerDestination, "Only the matching destination request can be consumed")
        model.didRevealHome(newerDestination)
        XCTAssertNil(model.homeRevealRequest)
        await model.notificationReplies.shutdown()
    }

    func testFreshSpeakerGearListsNativeOutputsWithoutPrivateSetup() async throws {
        try isolatedHome()
        _ = NSApplication.shared
        XCTAssertFalse(SpeakerOutput.helperInstalled, "The disposable profile has no personal routing helper")
        let names = SpeakerOutput.available()
        XCTAssertEqual(Set(names).count, names.count, "Native choices exclude ambiguous duplicate names; a headless host may have none")
        let initial = SpeakerOutputSettings(destinations: [.init(names: "This Mac", output: names.first ?? "Example output")])
        XCTAssertEqual(initial.prefixes, SpeakerOutputSettings.defaultPrefixes)
        XCTAssertTrue(initial.commands(alternateSpellings: false).contains { $0.pattern.text.lowercased().hasPrefix("switch audio") })
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 600, height: 1100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.appearance = NSAppearance(named: .darkAqua)
        let view = NSHostingView(rootView: SpeakerOutputEditor(initial: initial, otherPatterns: [], preview: { _ in XCTFail("Never play a cue during the fixture") }, save: { _ in XCTFail("Never save or route during the fixture"); return false }).environment(\.colorScheme, .dark).background(Color(nsColor: .windowBackgroundColor)))
        window.contentView = view
        for _ in 0..<20 { view.layoutSubtreeIfNeeded(); try await Task.sleep(nanoseconds: 10_000_000) }
        if let directory = ProcessInfo.processInfo.environment["HCHAT_COMMAND_SETTINGS_CAPTURE_DIR"] {
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            let destination = URL(fileURLWithPath: directory)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            try data.write(to: destination.appendingPathComponent("fresh-speaker-routing.png"))
        }
        XCTAssertFalse(window.isVisible)
    }

    func testExistingCustomCommandKeepsTheNewTranscriptionPhrase() async throws {
        try isolatedHome()
        let file = CustomScriptPhrases.file
        let previous = try? Data(contentsOf: file)
        defer { if let previous { try? previous.write(to: file) } else { try? FileManager.default.removeItem(at: file) } }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let command = CustomScriptPhrases.Command(name: "Existing words", phrases: ["Show live transcription"], executable: "/usr/bin/true", arguments: [], workingDirectory: nil)
        try JSONEncoder().encode([command]).write(to: file)
        let model = GateModel(enableSpotifyControl: false)
        model.loadCustomScriptPhrases()
        XCTAssertTrue(model.transcriptionPhraseConflict)
        XCTAssertTrue(model.patterns(for: .showTranscriptionPhrase).isEmpty, "A new stock command cannot steal a saved custom phrase")
        XCTAssertEqual(model.customCommands, [command])
        XCTAssertEqual(try JSONDecoder().decode([CustomScriptPhrases.Command].self, from: Data(contentsOf: file)), [command])
        await model.notificationReplies.shutdown()
    }

    func testSavedScriptsRetainNewZoomWordsAndTheirPriorRewindOwner() async throws {
        try isolatedHome()
        let file = CustomScriptPhrases.file, previous = try? Data(contentsOf: CustomScriptPhrases.file)
        defer { if let previous { try? previous.write(to: file) } else { try? FileManager.default.removeItem(at: file) } }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let command = CustomScriptPhrases.Command(name: "Existing zoom words", phrases: ["Zoom 150 demo", "Please zoom 200", "Rewind video seven seconds zoom 150"],
            executable: "/usr/bin/true", arguments: [], workingDirectory: nil)
        let data = try JSONEncoder().encode([command]); try data.write(to: file)
        let model = GateModel(enableSpotifyControl: false)
        model.loadCustomScriptPhrases()
        for phrase in command.phrases { XCTAssertFalse(model.reservesCustomPhrase(phrase), "New zoom cannot steal an existing saved script: " + phrase) }
        XCTAssertTrue(model.reservesCustomPhrase("Rewind video five seconds zoom 150"), "Pre-existing fixed Five seconds keeps its established priority")
        var detector = SetZoomPhrase()
        detector.audio(level: 0.2, seconds: 0.1, at: 0)
        detector.update("Zoom 150", at: 1, timings: nil)
        XCTAssertTrue(detector.poll(at: 1, prefixes: model.patterns(for: .setZoomPhrase)).isEmpty, "An unfinished saved script keeps ownership")
        XCTAssertEqual(try Data(contentsOf: file), data)
        XCTAssertFalse(model.runningCustomScript)
        await model.notificationReplies.shutdown()
    }

    func testSavedScriptRetainsNewVideoVolumeWordsWithoutRunningIt() async throws {
        try isolatedHome()
        let file = CustomScriptPhrases.file
        let previous = try? Data(contentsOf: file)
        defer { if let previous { try? previous.write(to: file) } else { try? FileManager.default.removeItem(at: file) } }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let command = CustomScriptPhrases.Command(name: "Existing video words", phrases: ["Video volume fifty", "Video volume forty and save", "Please video volume twenty and save"],
            executable: "/usr/bin/true", arguments: [], workingDirectory: nil)
        let data = try JSONEncoder().encode([command])
        try data.write(to: file)
        let model = GateModel(enableSpotifyControl: false)
        model.loadCustomScriptPhrases()
        let patterns = model.patterns(for: .youtubeVolumePhrase)
        XCTAssertTrue(patterns.contains { PhraseList.key($0.text) == "videovolume" })
        var detector = VolumeCommandPhrase()
        detector.audio(level: 0.2, seconds: 0.1, at: 0)
        detector.update("Video volume forty", at: 1, timings: nil)
        XCTAssertTrue(detector.poll(at: 1, prefixes: patterns).isEmpty, "The earlier valid number waits for the saved script's continuation")
        detector.reset(); detector.audio(level: 0.2, seconds: 0.1, at: 2)
        detector.update("Please video volume twenty", at: 3, timings: nil)
        XCTAssertTrue(detector.poll(at: 3, prefixes: patterns).isEmpty, "A polite leading word cannot let the new alias steal the saved script")
        for phrase in command.phrases {
            XCTAssertFalse(model.reservesCustomPhrase(phrase), "A newly shipped alias cannot block an existing script at final dispatch")
        }
        XCTAssertEqual(model.customCommands, [command])
        XCTAssertEqual(try Data(contentsOf: file), data, "Ownership changes never rewrite the saved script")
        XCTAssertFalse(model.runningCustomScript)
        await model.notificationReplies.shutdown()
    }

    func testVolumePrimaryPromotionIsPublishedInTheSameConstructor() async throws {
        try isolatedHome()
        let defaults = UserDefaults.standard
        let keys = [PhraseSlot.outputVolumePhrase.rawValue, PhraseList.defaultsKey,
                    PhraseList.outputVolumePrimaryDefaultsKey, PhraseList.outputVolumeShortPhraseDefaultsKey, "phraseDictionaries"]
        let saved = keys.map { defaults.object(forKey: $0) }
        let file = CustomScriptPhrases.file, previous = try? Data(contentsOf: file)
        defer {
            for (key, value) in zip(keys, saved) { defaults.set(value, forKey: key) }
            if let previous { try? previous.write(to: file) } else { try? FileManager.default.removeItem(at: file) }
        }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode([CustomScriptPhrases.Command]()).write(to: file)
        defaults.set("Set volume", forKey: PhraseSlot.outputVolumePhrase.rawValue)
        defaults.removeObject(forKey: PhraseList.outputVolumePrimaryDefaultsKey)
        defaults.removeObject(forKey: PhraseList.outputVolumeShortPhraseDefaultsKey)
        var aliases = PhraseList.decode(defaults.object(forKey: PhraseList.defaultsKey))
        aliases[.outputVolumePhrase] = ["Loudness"]
        defaults.set(PhraseList.encode(aliases, preserving: defaults.object(forKey: PhraseList.defaultsKey)), forKey: PhraseList.defaultsKey)
        defaults.set(["outputVolumePhrase": ["Old level"]], forKey: "phraseDictionaries")
        let model = GateModel(enableSpotifyControl: false)
        XCTAssertEqual(model.outputVolumePhrase, "Volume", "The first running model publishes the migrated primary")
        XCTAssertEqual(model.phraseAliases[.outputVolumePhrase]?.map(\.text), ["Loudness", "Set volume"])
        XCTAssertEqual(model.phraseDictionaries["outputVolumePhrase:setvolume"], ["Old level"], "The legacy row keeps its own spelling choice")
        let patterns = model.patterns(for: .outputVolumePhrase)
        XCTAssertTrue(patterns.contains { $0.text == "Volume" })
        XCTAssertTrue(patterns.contains { $0.text == "Set volume" })
        XCTAssertFalse(model.runningCustomScript)
        await model.notificationReplies.shutdown()
    }

    func testVideoPlayingBadgeUpdatesActualHomeAtNarrowWidth() async throws {
        try isolatedHome()
        _ = NSApplication.shared
        final class Transport: VideoBridgeTransport {
            var onReply: (@MainActor (VideoBridgeReply) -> Void)?
            var request: String?
            func post(requestId: String, action: String, issuedAt: Int, seconds: Int?, volumePercent: Int?) {
                XCTAssertEqual(action, "playbackStatus")
                request = requestId
            }
        }
        let transport = Transport()
        let bridge = VideoBridge(transport: transport, now: { 1000 }, schedule: { _, _ in {} })
        let model = GateModel(enableSpotifyControl: false, videoBridge: bridge)
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 380, height: 520),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { bridge.stop(); window.close() }
        let view = NSHostingView(rootView: MainView(model: model, zoom: InterfaceZoom(), updater: AppUpdater()))
        window.contentView = view
        let original = model.transcript
        func layout() async throws {
            for _ in 0..<6 { view.layoutSubtreeIfNeeded(); try await Task.sleep(nanoseconds: 20_000_000) }
            XCTAssertFalse(window.isVisible)
        }
        try await layout()
        XCTAssertNil(transport.request, "Hidden Home does no player work")
        bridge.setHomeVisible(true)
        for (name, playing, width) in [("paused", false, 380), ("playing", true, 380),
                                       ("wide", true, 560), ("stopped", false, 380)] {
            window.setContentSize(NSSize(width: width, height: 520))
            if name != "paused" { bridge.readPlayback { _ in } }
            let id = try XCTUnwrap(transport.request)
            transport.onReply?(.init(requestId: id, action: "playbackStatus", state: "done", changed: false,
                protocolVersion: 1, capabilities: ["videoPlaybackStateV1","hostVideoPlaybackStateV1","relayVideoPlaybackStateV1"],
                playing: playing, paused: !playing, confirmed: true, observedAt: 1000))
            try await layout()
            XCTAssertEqual(bridge.showsVideoPlaying, playing)
            XCTAssertEqual(model.transcript, original)
            if let directory = ProcessInfo.processInfo.environment["HCHAT_COMMAND_SETTINGS_CAPTURE_DIR"] {
                let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                let destination = URL(fileURLWithPath: directory)
                try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
                try png.write(to: destination.appendingPathComponent("badge-\(name).png"))
            }
        }
        await model.notificationReplies.shutdown()
    }

    func testLiveTranscriptionScrollsActualHomeWithoutShowingAWindow() async throws {
        try isolatedHome()
        _ = NSApplication.shared
        let model = GateModel(enableSpotifyControl: false)
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 480, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(rootView: MainView(model: model, zoom: InterfaceZoom(), updater: AppUpdater()))
        window.contentView = view
        func scrollView(in view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView { return scroll }
            return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
        }
        // Wait only for this offscreen SwiftUI layout; never raise or activate it.
        for _ in 0..<30 { view.layoutSubtreeIfNeeded(); if scrollView(in: view) != nil { break }; try await Task.sleep(nanoseconds: 10_000_000) }
        let scroll = try XCTUnwrap(scrollView(in: view))
        let document = try XCTUnwrap(scroll.documentView)
        let bottom = max(0, document.bounds.height - scroll.contentView.bounds.height)
        XCTAssertGreaterThan(bottom, 200, "Use the real long Home, not a matching implementation stub")
        scroll.contentView.scroll(to: NSPoint(x: 0, y: bottom)); scroll.reflectScrolledClipView(scroll.contentView)
        let before = scroll.contentView.bounds.minY
        model.openHome = {} // Keep the physical user window and focus untouched.
        XCTAssertTrue(model.revealLiveTranscription())
        for _ in 0..<30 { try await Task.sleep(nanoseconds: 10_000_000); view.layoutSubtreeIfNeeded(); if model.homeRevealRequest == nil { break } }
        XCTAssertNil(model.homeRevealRequest)
        XCTAssertLessThan(scroll.contentView.bounds.minY, before)
        // A missing or edited startup skill adds a section before Live transcription.
        // Check the anchored region again after visiting both lower destinations.
        let transcriptY = scroll.contentView.bounds.minY
        if StartupSpeechSkillInstaller.bundledState() == .available {
            XCTAssertLessThanOrEqual(transcriptY, 50, "Installed skill leaves Live transcription at the top")
        } else {
            XCTAssertGreaterThan(transcriptY, 50, "Reveal scrolls past the startup section")
            XCTAssertLessThan(transcriptY, 300, "Only the startup section precedes Live transcription")
        }
        // Exercise the real Home anchors from the same retained request used by Settings.
        // No physical window is shown and no model or command is selected. — GPT-6.1 Sol
        var targetPositions: [CGFloat] = []
        for section in [GateModel.HomeSection.speechModel, .commands] {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: bottom)); scroll.reflectScrolledClipView(scroll.contentView)
            XCTAssertTrue(model.revealHome(section))
            for _ in 0..<30 {
                try await Task.sleep(nanoseconds: 10_000_000); view.layoutSubtreeIfNeeded()
                if model.homeRevealRequest == nil { break }
            }
            XCTAssertNil(model.homeRevealRequest)
            XCTAssertLessThan(scroll.contentView.bounds.minY, before - 100, "Settings must reveal \(section), not retain the bottom position")
            XCTAssertGreaterThan(scroll.contentView.bounds.minY, transcriptY + 50, "The requested lower section must not silently use Live transcription")
            targetPositions.append(scroll.contentView.bounds.minY)
        }
        XCTAssertGreaterThan(targetPositions[1], targetPositions[0], "Commands and Speech model are distinct destinations")
        XCTAssertTrue(model.revealLiveTranscription())
        for _ in 0..<30 { try await Task.sleep(nanoseconds: 10_000_000); view.layoutSubtreeIfNeeded(); if model.homeRevealRequest == nil { break } }
        XCTAssertEqual(scroll.contentView.bounds.minY, transcriptY, accuracy: 3, "Return to the same transcription anchor")
        if let directory = ProcessInfo.processInfo.environment["HCHAT_COMMAND_SETTINGS_CAPTURE_DIR"] {
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            let destination = URL(fileURLWithPath: directory)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            try png.write(to: destination.appendingPathComponent("home-transcription-revealed.png"))
        }
        XCTAssertFalse(window.isVisible)
        await model.notificationReplies.shutdown()
    }

    func testRenamedVoiceDefaultsLoadImmediatelyAndPreserveCustomDictionaries() async throws {
        try isolatedHome()
        let defaults = UserDefaults.standard
        let keys = ["silentPhrase", "silencePhrase", "unsilencePhrase", "voicePrimaryNames20261128", "voiceLegacyNames20261128", PhraseList.defaultsKey, "phraseDictionaries"]
        let before = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, before) { defaults.set(value, forKey: key) } }
        defaults.removeObject(forKey: "voicePrimaryNames20261128")
        defaults.removeObject(forKey: "voiceLegacyNames20261128")
        defaults.set("Silent Chat", forKey: "silentPhrase")
        defaults.set("Silence Chat", forKey: "silencePhrase")
        defaults.set("Unsilence Chat", forKey: "unsilencePhrase")
        defaults.set(["silentPhrase": ["Quiet please"]], forKey: PhraseList.defaultsKey)
        defaults.set(["silentPhrase": ["Quiet alternate"]], forKey: "phraseDictionaries")
        let model = GateModel(enableSpotifyControl: false)
        XCTAssertEqual(model.silentPhrase, "Silence Voice")
        XCTAssertEqual(model.unsilencePhrase, "Unsilence Voice")
        XCTAssertEqual(model.phraseConfiguration.phrases(for: .silentPhrase).prefix(3), ["Silence Voice", "Quiet please", "Silent Chat"])
        XCTAssertEqual(model.phraseDictionaries["silentPhrase:silentchat"], ["Quiet alternate"])
        XCTAssertTrue(model.patterns(for: .silentPhrase).contains { $0.kind(for: "Silence Voice") == .exact })
        XCTAssertTrue(model.patterns(for: .silentPhrase).contains { $0.kind(for: "Quiet alternate") != nil })
        await model.notificationReplies.shutdown()
    }
    func testRemoveAndRestoreAcrossAllHeadingsWithoutEditingAnyPhrase() async throws {
        try isolatedHome()
        let defaults = UserDefaults.standard
        let keys = [CommandAvailability.preferenceKey] + HomeIntegration.allCases.map(\.savedGroup)
        let saved = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, saved) { defaults.set(value, forKey: key) } }
        keys.forEach { defaults.removeObject(forKey: $0) }
        let model = GateModel(enableSpotifyControl: false)
        let before = model.phraseConfiguration
        let spellings = model.phraseDictionaries
        let all = CommandSection.allBuiltIns
        XCTAssertTrue(CommandSection.custom.builtIns.isEmpty)
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        XCTAssertEqual(Set(all.map(\.id)).intersection(HomeCommand.all.map(\.id)).count, HomeCommand.all.count)
        XCTAssertEqual(CommandSection.notifications.builtIns.count, NotificationReplyControl.allCases.count)
        XCTAssertEqual(CommandSection.lighting.builtIns.count, 10)
        for section in CommandSection.choices where section != .custom {
            XCTAssertFalse(section.builtIns.isEmpty, section.title)
            for item in section.builtIns {
                model.setBuiltIn(item, enabled: false)
                XCTAssertTrue(CommandAvailability.load().removedIDs.contains(item.id))
                XCTAssertTrue(model.commandAvailability.disabledIDs.contains(item.id))
                if let group = HomeIntegration(rawValue: section.id) {
                    let fields = PhraseFields(model: model, configuration: before, slots: group.commands.flatMap(\.slots), integration: group)
                    XCTAssertFalse(fields.visibleGroups.contains { $0.id == item.id })
                    model.setIntegration(group, enabled: false)
                    model.setIntegration(group, enabled: true)
                    XCTAssertTrue(model.commandAvailability.disabledIDs.contains(item.id))
                }
                if let home = HomeCommand.all.first(where: { $0.id == item.id }) {
                    XCTAssertFalse(model.isCommandListed(home, on: .home))
                    for slot in home.slots { XCTAssertTrue(model.patterns(for: slot).isEmpty, item.title) }
                }
                model.setBuiltIn(item, enabled: true)
                XCTAssertEqual(CommandAvailability.load(), .init())
                XCTAssertEqual(before, model.phraseConfiguration)
                XCTAssertEqual(spellings, model.phraseDictionaries)
            }
        }
        let end = try XCTUnwrap(CommandSection.notifications.builtIns.first { $0.id == NotificationReplyControl.end.spellingKey })
        model.setBuiltIn(end, enabled: false)
        let noSend = model.notificationReplies.commandForms()
        XCTAssertTrue(noSend.endReplyForms.isEmpty)
        XCTAssertFalse(NotificationReplyCore(at: 0, commands: noSend).canSayReply)
        model.setBuiltIn(end, enabled: true)
        XCTAssertTrue(NotificationReplyCore(at: 0, commands: model.notificationReplies.commandForms()).canSayReply)
        let stop = try XCTUnwrap(CommandSection.notifications.builtIns.first { $0.id == NotificationReplyControl.stop.spellingKey })
        model.setBuiltIn(stop, enabled: false)
        let restarted = GateModel(enableSpotifyControl: false)
        XCTAssertTrue(restarted.notificationReplies.commandForms().stopSpeakingForms.isEmpty)
        XCTAssertFalse(restarted.notificationReplies.commandForms().replyForms.isEmpty)
        restarted.setBuiltIn(stop, enabled: true)
        XCTAssertFalse(restarted.notificationReplies.commandForms().stopSpeakingForms.isEmpty)
        XCTAssertTrue(CommandAvailability.load().removedIDs.isEmpty)
        await restarted.notificationReplies.shutdown()
        await model.notificationReplies.shutdown()
    }

    func testRemovedLightingCommandCannotRunItsShorterOppositeOrAlias() async throws {
        try isolatedHome()
        let defaults = UserDefaults.standard
        let original = defaults.object(forKey: CommandAvailability.preferenceKey)
        defer { defaults.set(original, forKey: CommandAvailability.preferenceKey) }
        defaults.removeObject(forKey: CommandAvailability.preferenceKey)
        let model = GateModel(enableSpotifyControl: false)
        model.fixtureLightSwitches(LumaBeatBridge { _,_ in XCTFail("No real controller"); throw LumaBeatBridge.Failure.unavailable })
        var runs = [String]()
        XCTAssertTrue(model.recordCommandFixtureDispatch { key, _, _ in runs.append(key) })
        _ = try XCTUnwrap(model.armCommandFixtureIsolation())
        model.commandFixtureRunningModel(.nemotron560)
        let stop = MicLightAction.Target.source(.music, false)
        let originalActions = model.lightActions
        let key = try XCTUnwrap(originalActions.first { $0.target == stop }).builtInID
        let row = try XCTUnwrap(CommandSection.lighting.builtIns.first { $0.id == key })
        model.setBuiltIn(row, enabled: false)
        XCTAssertFalse(model.lightActions.contains { $0.target == stop })
        XCTAssertTrue(model.lightActions.contains { $0.target == .pause })
        for phrase in ["stop lights action music", "stop mic light spotify", "mod mic music off"] {
            XCTAssertTrue(model.commandFixtureFrame(phrase, reset: true, finalized: true))
            await model.commandFixtureEndingTask?.value
            XCTAssertEqual(runs, [], phrase)
        }
        model.setBuiltIn(row, enabled: true)
        XCTAssertEqual(model.lightActions, originalActions)
        XCTAssertTrue(model.commandFixtureFrame("stop lights action music", reset: true, finalized: true))
        await model.commandFixtureEndingTask?.value
        XCTAssertEqual(runs, [MicLightAction.key])
        _ = await model.commandFixtureTeardown()
        await model.notificationReplies.shutdown()
    }

    func testAllCommandsStopMatchingAndKeepTheirSavedSettings() async throws {
        try isolatedHome()
        let defaults = UserDefaults.standard
        let original = defaults.object(forKey: CommandAvailability.preferenceKey)
        defer { defaults.set(original, forKey: CommandAvailability.preferenceKey) }
        defaults.removeObject(forKey: CommandAvailability.preferenceKey)
        let model = GateModel(enableSpotifyControl: false)
        let configuration = model.phraseConfiguration
        let dictionaries = model.phraseDictionaries
        let speaker = model.speakerOutputSettings
        let initialPatterns = Dictionary(uniqueKeysWithValues: PhraseSlot.allCases.map { ($0, model.patterns(for: $0).map(\.text)) })
        let otherSettings = defaults.dictionaryRepresentation().filter { $0.key != CommandAvailability.preferenceKey }
        for command in HomeCommand.all {
            model.setCommandEnabled(false, command: command)
            XCTAssertTrue(model.disabledCommands.contains(command))
            XCTAssertFalse(model.isCommandListed(command, on: .home))
            for slot in command.slots {
                XCTAssertTrue(model.patterns(for: slot).isEmpty, slot.rawValue)
                XCTAssertNil(model.reserveSpeech(slot.rawValue, range: 0..<1, repeatAction: { _ in XCTFail("Disabled commands cannot dispatch") }))
            }
        }
        XCTAssertTrue(model.phrasePatterns.isEmpty)
        XCTAssertTrue(model.controlPhrases.isEmpty)
        XCTAssertNil(model.reserveSpeech("speakerOutput", range: 0..<1, repeatAction: { _ in XCTFail() }))
        XCTAssertEqual(model.phraseConfiguration, configuration, "Disabled commands retain phrase ownership and conflict validation")
        XCTAssertEqual(model.phraseDictionaries, dictionaries)
        XCTAssertEqual(model.speakerOutputSettings, speaker)
        let restarted = GateModel(enableSpotifyControl: false)
        XCTAssertEqual(restarted.disabledCommands, HomeCommand.all)
        for command in HomeCommand.all { model.setCommandEnabled(true, command: command) }
        XCTAssertTrue(model.disabledCommands.isEmpty)
        for slot in PhraseSlot.allCases { XCTAssertEqual(model.patterns(for: slot).map(\.text), initialPatterns[slot]) }
        XCTAssertEqual(defaults.dictionaryRepresentation().filter { $0.key != CommandAvailability.preferenceKey } as NSDictionary, otherSettings as NSDictionary,
            "Switches do not rewrite phrases, spellings, repeat settings, cues, values, model or microphone")
        await model.notificationReplies.shutdown(); await restarted.notificationReplies.shutdown()
    }
    func testOneEditorKeepsItsRowUntilDoneAndSettingsUsesSameGroup() async throws {
        try isolatedHome()
        let original = UserDefaults.standard.object(forKey: CommandAvailability.preferenceKey)
        defer { UserDefaults.standard.set(original, forKey: CommandAvailability.preferenceKey) }
        UserDefaults.standard.removeObject(forKey: CommandAvailability.preferenceKey)
        let model = GateModel(enableSpotifyControl: false)
        let command = try XCTUnwrap(HomeCommand.containing(.zoomInPhrase))
        model.openCommandSettings(command, from: .home)
        model.setCommandEnabled(false, command: command)
        XCTAssertTrue(model.isCommandListed(command, on: .home), "Hiding a row cannot destroy its sheet")
        XCTAssertFalse(model.disabledCommands.contains(command))
        model.openCommandSettings(.speakerOutput, from: .settings)
        XCTAssertEqual(model.commandEditor?.command, command, "The other window cannot open a concurrent editor")
        model.closeCommandSettings(from: .settings)
        XCTAssertEqual(model.commandEditor?.origin, .home)
        model.closeCommandSettings(from: .home)
        XCTAssertFalse(model.isCommandListed(command, on: .home)); XCTAssertTrue(model.disabledCommands.contains(command))
        model.openCommandSettings(command, from: .settings)
        model.setCommandEnabled(true, command: command)
        XCTAssertTrue(model.disabledCommands.contains(command), "Re-enabling also keeps the open editor stable")
        model.closeCommandSettings(from: .settings)
        XCTAssertTrue(model.isCommandListed(command, on: .home)); XCTAssertTrue(model.disabledCommands.isEmpty)
        await model.notificationReplies.shutdown()
    }
    func testReadbackAndRevisionUseTheSameAvailabilityStore() async throws {
        try isolatedHome()
        let original = UserDefaults.standard.object(forKey: CommandAvailability.preferenceKey)
        defer { UserDefaults.standard.set(original, forKey: CommandAvailability.preferenceKey) }
        UserDefaults.standard.removeObject(forKey: CommandAvailability.preferenceKey)
        let model = GateModel(enableSpotifyControl: false)
        let control = HAgentControl(model, zoom: InterfaceZoom(), updater: AppUpdater())
        func request(_ operation: String, _ arguments: [String: Any] = [:]) async throws -> [String: Any] {
            let outcome = try await control.handle(HControlRequest(JSONSerialization.data(withJSONObject: ["version": 1, "id": UUID().uuidString,
                "expiresAt": Date().timeIntervalSince1970 + 20, "operation": operation, "arguments": arguments])))
            XCTAssertEqual(outcome.state, .confirmed)
            return try XCTUnwrap(outcome.result as? [String: Any])
        }
        let before = try await request("settings.read"), revision = try XCTUnwrap(before["revision"] as? String)
        _ = try await request("settings.commandEnabled", ["command": "speakerOutput", "enabled": false, "revision": revision])
        XCTAssertFalse(model.commandAvailability.isEnabled(.speakerOutput))
        let after = try await request("settings.read")
        let settings = try XCTUnwrap(after["settings"] as? [String: Any])
        XCTAssertEqual((settings["commands"] as? [String: Bool])?["speakerOutput"], false)
        XCTAssertEqual(Set((settings["commands"] as? [String: Bool] ?? [:]).keys), Set(CommandSection.allBuiltIns.map(\.id)))
        let key = try XCTUnwrap(CommandSection.lighting.builtIns.first).id
        let latest = try XCTUnwrap(after["revision"] as? String)
        _ = try await request("settings.commandEnabled", ["command":key, "enabled":false, "revision":latest])
        let removed = try await request("settings.read")
        let current = try XCTUnwrap(removed["settings"] as? [String: Any])
        XCTAssertEqual(current["removedBuiltInCommands"] as? [String], [key])
        _ = try await request("settings.commandEnabled", ["command":key, "enabled":true, "revision":try XCTUnwrap(removed["revision"] as? String)])
        XCTAssertNotEqual(after["revision"] as? String, revision)
        do { _ = try await request("settings.commandEnabled", ["command": "speakerOutput", "enabled": true, "revision": revision]); XCTFail("Stale revision accepted") }
        catch HControlFailure.conflict {}
        await model.notificationReplies.shutdown()
    }
    func testDisabledCommandsKeepOwnershipOfSavedSpeakerPhrases() async throws {
        try isolatedHome()
        let defaults = UserDefaults.standard
        let keys = [CommandAvailability.preferenceKey, SpeakerOutputSettings.defaultsKey]
        let originals = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, originals) { defaults.set(value, forKey: key) } }
        defaults.removeObject(forKey: CommandAvailability.preferenceKey)
        let model = GateModel(enableSpotifyControl: false)
        var speaker = SpeakerOutputSettings()
        speaker.prefixes = "Route speaker"
        speaker.destinations = [.init(names: "Fixture", output: "Fixture output")]
        XCTAssertTrue(model.saveSpeakerOutputSettings(speaker))
        model.setCommandEnabled(false, command: .speakerOutput)
        XCTAssertNotNil(model.spellingConflict(["Route speaker Fixture"], for: .zoomInPhrase, phrase: "Zoom in"), "A hidden speaker command keeps its phrases for re-enabling")
        let wake = try XCTUnwrap(HomeCommand.containing(.wakePhrase))
        let phrase = try XCTUnwrap(model.phraseConfiguration.phrases(for: .wakePhrase).first)
        model.setCommandEnabled(false, command: wake)
        XCTAssertTrue(model.speakerOutputConflictingPhrases.contains { $0.kind(for: phrase) != nil }, "Speaker editing cannot take a disabled command's phrase")
        XCTAssertTrue(model.patterns(for: .wakePhrase).isEmpty)
        XCTAssertFalse(model.phrasePatterns.contains { $0.text == "Route speaker Fixture" })
        model.setCommandEnabled(true, command: .speakerOutput)
        XCTAssertTrue(model.phrasePatterns.contains { $0.text == "Route speaker Fixture" })
        await model.notificationReplies.shutdown()
    }
    func testEveryCommandEditorAndDisabledListRenderWithoutShowingWindows() async throws {
        try isolatedHome()
        _ = NSApplication.shared
        let priorAppearance = NSApp.appearance
        NSApp.appearance = NSAppearance(named: .darkAqua)
        defer { NSApp.appearance = priorAppearance }
        let original = UserDefaults.standard.object(forKey: CommandAvailability.preferenceKey)
        defer { UserDefaults.standard.set(original, forKey: CommandAvailability.preferenceKey) }
        UserDefaults.standard.removeObject(forKey: CommandAvailability.preferenceKey)
        // Render the actual default labels, independent of the literal-mode
        // command fixtures above. Leave the test domain as we found it.
        let timingKeys = [CommandTimingSettings.enabledPreferenceKey, CommandTimingSettings.preferenceKey]
        let oldTiming = timingKeys.map { UserDefaults.standard.object(forKey: $0) }
        defer {
            for (key, value) in zip(timingKeys, oldTiming) { UserDefaults.standard.set(value, forKey: key) }
        }
        for key in timingKeys { UserDefaults.standard.removeObject(forKey: key) }
        let model = GateModel(enableSpotifyControl: false)
        XCTAssertTrue(model.commandTimingEnabled)
        XCTAssertEqual(model.commandTiming.effectiveMode(for: PhraseSlot.backPhrase.rawValue), .both)
        XCTAssertEqual(model.commandTiming.effectiveMode(for: PhraseSlot.zoomInPhrase.rawValue), .both)
        func capture<V: View>(_ root: V, name: String, width: CGFloat = 600, height: CGFloat = 660) throws {
            let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            let view = NSHostingView(rootView: root.environment(\.colorScheme, .dark).background(Color(nsColor: .windowBackgroundColor)))
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = view; view.layoutSubtreeIfNeeded()
            XCTAssertFalse(window.isVisible)
            if let directory = ProcessInfo.processInfo.environment["HCHAT_COMMAND_SETTINGS_CAPTURE_DIR"] {
                let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                let destination = URL(fileURLWithPath: directory)
                try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
                try png.write(to: destination.appendingPathComponent(name + ".png"))
            }
            XCTAssertFalse(window.isVisible, "No Settings preview may cover a working display")
        }
        try capture(Form { DisabledCommandsSection(model: model) }.formStyle(.grouped), name: "disabled-empty", height: 180)
        try capture(MainView(model: model, zoom: InterfaceZoom(), updater: AppUpdater()), name: "home-settings-commands", width: 480, height: 1500)
        model.playVideoPhrase = "Play video"
        try capture(Form { PhraseFields(model: model, configuration: model.phraseConfiguration, slots: [.playVideoPhrase]) }.formStyle(.grouped), name: "matching-first-phrase", width: 480, height: 160)
        try capture(Form { PhraseFields(model: model, configuration: model.phraseConfiguration) }.formStyle(.grouped), name: "voice-command-order", width: 540, height: 620)
        var speakerPreview = SpeakerOutputSettings()
        speakerPreview.prefixes = "Switch audio"
        try capture(SpeakerOutputEditor(initial: speakerPreview, otherPatterns: [],
            preview: { _ in XCTFail("A cue preview is render-only") },
            save: { _ in XCTFail("A cue preview cannot save"); return false }), name: "speaker-output-cue")
        for command in HomeCommand.all {
            if command == .speakerOutput {
                try capture(SpeakerOutputEditor(initial: model.speakerOutputSettings, otherPatterns: [],
                    initialEnabled: true, saveEnabled: { _ in XCTFail("Rendering cannot save Enabled") },
                    preview: { _ in XCTFail("Rendering cannot play a sound") },
                    save: { _ in XCTFail("Rendering cannot save speakers"); return false }), name: "editor-" + command.id)
            } else {
                try capture(CommandPhrasesView(model: model, slots: command.slots), name: "editor-" + command.id)
            }
        }
        for command in HomeCommand.all { model.setCommandEnabled(false, command: command) }
        XCTAssertEqual(model.disabledCommands.count, HomeCommand.all.count)
        try capture(Form { DisabledCommandsSection(model: model) }.formStyle(.grouped), name: "disabled-all", height: 900)
        let zoom = try XCTUnwrap(HomeCommand.containing(.zoomInPhrase))
        try capture(CommandPhrasesView(model: model, slots: zoom.slots), name: "editor-disabled-zoom", width: 520, height: 600)
        await model.notificationReplies.shutdown()
    }
}
