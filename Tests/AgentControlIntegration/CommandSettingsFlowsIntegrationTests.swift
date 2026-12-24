// Home's Custom Commands, using the real model, file store and views on a disposable profile.
// Nothing records, recognizes, plays a cue, runs a script or touches Voice; scripts here are
// task-owned fixtures that are only inspected. — Claude Opus 5.5
import AppKit
import Foundation
import SwiftUI
import XCTest
@testable import HelloChat

@MainActor final class CustomCommandsIntegrationTests: XCTestCase {
    // Render the actual shared picker and command sheet against private preferences. Rendering
    // cannot preview audio, save a command or write an inherited legacy choice. — GPT-6.1 Sol
    func testCustomCommandSoundEditorRendersDraftWithoutSavingOrPreviewing() async throws {
        let home = try isolatedHome()
        let suite = "HChatCustomSoundEditor-" + UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let script = try fixture("sound render fixture.sh", in: home.appendingPathComponent("Fixture Sound Scripts"), "#!/bin/bash\nexit 0\n")
        let command = CustomScriptPhrases.Command(name: "Sound fixture", phrases: ["Fixture sound"], executable: script, arguments: nil, workingDirectory: nil)
        let legacyKey = FeedbackSounds.preferenceKey(command.soundIdentity.control)
        preferences.set("CustomScript", forKey: legacyKey)
        let before = try XCTUnwrap(preferences.persistentDomain(forName: suite)) as NSDictionary
        let commandsBefore = try? Data(contentsOf: CustomScriptPhrases.file)
        var previews = 0, saves = 0
        try await capture(CustomCommandEditor(command: command, soundDefaults: preferences,
            previewSound: { _ in previews += 1 }, previewCustom: { _ in previews += 1; return Task {} },
            save: { _ in saves += 1 }), name: "custom-editor-sound-legacy", height: 950)
        for value in ["default", "off", "Wake", "CustomScript", "NotificationReplyAccepted", "SpeakerOutput", "system:Glass.aiff", "import:missing"] {
            try await capture(CommandSoundPicker(control: command.soundIdentity.control, title: "Sound", defaultCue: nil,
                draft: .constant(value), hasGeneratedDefault: true, previewDefault: { previews += 1 },
                defaults: preferences, preview: { _ in previews += 1 }).padding(), name: "custom-sound-" + value.replacingOccurrences(of: ":", with: "-"), width: 480, height: 100)
        }
        XCTAssertEqual(previews, 0, "Rendering cannot invoke Preview")
        XCTAssertEqual(saves, 0, "Rendering cannot invoke Done")
        XCTAssertEqual(try XCTUnwrap(preferences.persistentDomain(forName: suite)) as NSDictionary, before)
        XCTAssertEqual(try? Data(contentsOf: CustomScriptPhrases.file), commandsBefore)
        XCTAssertNil(preferences.object(forKey: FeedbackSounds.preferenceKey(try command.soundIdentity.preferenceControl())), "Opening the editor cannot migrate the old per-name preference")
    }

    func testSentenceSettingsAndTranscriptLegendRenderWithoutActions() async throws {
        _ = try isolatedHome()
        let key = PhraseSlot.backPhrase.rawValue
        let entry = CommandRejectionWords().entry(for: key)
        var history = SentenceTrialHistory()
        history.observe(key, match: .init(side: .before, word: "you can", sentenceMode: .trial),
                        document: UUID(), range: 2..<4, audio: nil)
        try await capture(TranscriptLegend(trials: history.recent), name: "sentence-legend", width: 360, height: 300)
        try await capture(CommandRejectionWordsEditor(entry: .constant(entry)).padding().frame(width: 440, height: 290),
                          name: "sentence-back", width: 440, height: 280)
    }

    func testUnsupportedModelCannotBeSelectedOrMistakenForADownload() async throws {
        _ = try isolatedHome()
        let previous = UserDefaults.standard.object(forKey: "speechModel")
        defer { UserDefaults.standard.set(previous, forKey: "speechModel") }
        UserDefaults.standard.set(SpeechModel.nemotron560.rawValue, forKey: "speechModel")
        let library = SpeechModelLibrary(preview: [.nemotron560: .init(availability: .bundled),
            .appleLocal: .init(availability: .unsupported("Needs macOS 26 or later."))])
        let model = GateModel(enableSpotifyControl: false, speechModels: library)
        XCTAssertEqual(model.requestSpeechModel(.appleLocal), .unchanged)
        XCTAssertEqual(model.speechModel, .nemotron560)
        XCTAssertEqual(model.runningSpeechModel, .nemotron560)
        let control = HAgentControl(model, zoom: InterfaceZoom(), updater: AppUpdater())
        let read = try HControlRequest(JSONSerialization.data(withJSONObject: ["version": 1, "id": UUID().uuidString,
            "expiresAt": Date().timeIntervalSince1970 + 20, "operation": "settings.read", "arguments": [:]]))
        let snapshot = try await control.handle(read)
        let revision = try XCTUnwrap((snapshot.result as? [String: Any])?["revision"] as? String)
        let request = try HControlRequest(JSONSerialization.data(withJSONObject: ["version": 1, "id": UUID().uuidString,
            "expiresAt": Date().timeIntervalSince1970 + 20, "operation": "settings.speechModel", "arguments": ["value": "appleLocal", "revision": revision]]))
        do { _ = try await control.handle(request); XCTFail("Unsupported model must be refused") }
        catch HControlFailure.unavailable(let message) { XCTAssertEqual(message, "Needs macOS 26 or later.") }
        XCTAssertFalse(model.enabled)
        await model.notificationReplies.shutdown()
    }
    private func isolatedHome() throws -> URL {
        guard let expected = ProcessInfo.processInfo.environment["HCHAT_CONTROL_FIXTURE_HOME"],
              expected == ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path == URL(fileURLWithPath: expected).resolvingSymlinksInPath().path,
              FileManager.default.fileExists(atPath: expected + "/control-fixture-owner")
        else { throw XCTSkip("Run scripts/test-control-integration.sh with its isolated home.") }
        return URL(fileURLWithPath: expected)
    }

    // Paints the real view offscreen; the window is never ordered in. Captures only when a
    // task-owned destination is supplied.
    private func capture<V: View>(_ root: V, name: String, width: CGFloat = 560, height: CGFloat = 700,
                                  inspect: ((NSView) throws -> Void)? = nil) async throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: width, height: height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.appearance = NSAppearance(named: .darkAqua)
        let view = NSHostingView(rootView: root.environment(\.colorScheme, .dark).background(Color(nsColor: .windowBackgroundColor)))
        window.contentView = view
        // onAppear checks update state after the first layout.
        for _ in 0..<12 { view.layoutSubtreeIfNeeded(); try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertFalse(window.isVisible)
        if let directory = ProcessInfo.processInfo.environment["HCHAT_COMMAND_SETTINGS_CAPTURE_DIR"] {
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            let destination = URL(fileURLWithPath: directory)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            try png.write(to: destination.appendingPathComponent(name + ".png"))
        }
        try inspect?(view)
        XCTAssertFalse(window.isVisible, "A settings render must not cover a working display")
    }

    private func fixture(_ name: String, in folder: URL, _ text: String, mode: Int = 0o755) throws -> String {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
        return url.path
    }

    func testOneCommandMovesBetweenEveryHeadingAndBack() async throws {
        let home = try isolatedHome()
        let file = CustomScriptPhrases.file
        let previous = try? Data(contentsOf: file)
        defer { if let previous { try? previous.write(to: file) } else { try? FileManager.default.removeItem(at: file) } }
        try? FileManager.default.removeItem(at: file)
        let model = GateModel(enableSpotifyControl: false)
        model.loadCustomScriptPhrases()
        let path = try fixture("Moveable script", in: home, "#!/bin/sh\nexit 0\n")
        let original = CustomScriptPhrases.Command(name: "Fixture", phrases: ["Run blue fixture"], executable: path,
                                                  arguments: ["--flag", "two words"], workingDirectory: home.path)
        // Each Mac group and integration, including Philips Hue, must be
        // available exactly once when moving a custom command.
        let ids = CommandSection.choices.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        for group in MacCommandGroup.allCases { XCTAssertTrue(ids.contains(group.section.id)) }
        for integration in HomeIntegration.allCases { XCTAssertTrue(ids.contains(integration.section.id)) }
        XCTAssertTrue(CommandSection.choices.contains(.lighting))
        XCTAssertTrue(CommandSection.choices.contains(.notifications))
        XCTAssertEqual(CommandSection.choices.last, .custom)
        XCTAssertEqual(CommandSection.resolve("retired"), .custom)
        for heading in CommandSection.choices {
            var draft = CustomCommandDraft(original)
            draft.group = heading.assignment
            let command = draft.command
            let expected = try XCTUnwrap(model.customCommands)
            let index: Int? = expected.isEmpty ? nil : 0
            try model.saveCustomCommand(command, at: index, replacing: expected)
            let loaded = try CustomScriptPhrases.load()
            XCTAssertEqual(loaded.entries, [command])
            XCTAssertEqual(loaded.command(for: "RUN blue fixture!"), command)
            XCTAssertEqual(command.soundIdentity, original.soundIdentity)
            let context = CustomCommandContext(commands: model.customCommands, saved: nil, open: { _, _ in XCTFail() })
            XCTAssertEqual(CommandSection.choices.filter { !context.indices(in: $0).isEmpty }, [heading])
            XCTAssertEqual(context.indices(in: heading), [0])
            XCTAssertThrowsError(try model.saveCustomCommand(command, at: nil, replacing: [command]))
            XCTAssertThrowsError(try model.removeCustomCommand(at: 0, replacing: []))
            var cancelled = CustomCommandDraft(command)
            cancelled.group = "video"
            cancelled.phrases = ["Never save this"]
            XCTAssertEqual(try CustomScriptPhrases.load().entries, [command])
        }
        XCTAssertEqual(model.customCommands, [original])
        try model.removeCustomCommand(at: 0, replacing: [original])
        XCTAssertEqual(try CustomScriptPhrases.load().entries, [])
    }

    func testActionFormsSaveOnlyLiteralValues() async throws {
        _ = try isolatedHome()
        for action in CustomAction.allCases {
            var draft = CustomCommandDraft(nil)
            draft.action = action
            draft.phrases = ["Run blue fixture"]
            draft.group = HomeIntegration.video.id
            XCTAssertNotNil(draft.actionProblem)
            draft.application = "/System/Applications/Calculator.app"
            draft.shortcut = "Project $HOME & stuff"
            draft.link = "example://project/42"
            draft.webhook = "https://example.invalid/notify"
            draft.payload = "{\"event\":\"blue\"}"
            draft.tool = .init(name: "open_project", input: draft.payload)
            draft.executable = "/bin/echo"
            draft.arguments = ["two words", "$(ignored)"]
            XCTAssertNil(draft.actionProblem)
            let command = draft.command
            let data = try JSONEncoder().encode([command])
            let loaded = try XCTUnwrap(try CustomScriptPhrases(data: data).command(for: "Run blue fixture"))
            let restored = CustomCommandDraft(loaded)
            XCTAssertEqual(restored.action, action)
            XCTAssertEqual(restored.command, command)
            XCTAssertNil(restored.actionProblem)
            switch action {
            case .shortcut: XCTAssertEqual(command.arguments, ["run", draft.shortcut])
            case .application: XCTAssertEqual(command.arguments, ["-a", draft.application])
            case .link: XCTAssertEqual(command.arguments, ["--", draft.link])
            case .script: XCTAssertEqual(command.arguments, draft.arguments)
            case .webhook:
                XCTAssertEqual(restored.payload, draft.payload)
                XCTAssertTrue(command.arguments?.contains("--globoff") == true)
                XCTAssertEqual(command.arguments?.last, draft.webhook)
            case .mcp: XCTAssertEqual(command.mcp, draft.tool)
            }
            try await capture(CustomCommandEditor(command: loaded, save: { _ in XCTFail("No save on display") }),
                              name: "action-" + String(describing: action))
        }
        let legacy = CustomScriptPhrases.Command(name: "Original", phrases: ["Run original"],
            executable: "/usr/bin/open", arguments: ["-a", "Safari"], workingDirectory: nil)
        XCTAssertEqual(CustomCommandDraft(legacy).action, .script)
        XCTAssertEqual(CustomCommandDraft(legacy).command, legacy)
        try await capture(CustomCommandEditor(command: nil, section: HomeIntegration.video.section,
            save: { _ in XCTFail("Opening the editor must not save") }), name: "action-new-bridge")
        var invalid = CustomCommandDraft(nil)
        invalid.action = .link
        for url in ["foo", "file:///etc", "javascript:alert(1)", "https://me:secret@example.com", "http://"] {
            invalid.link = url
            XCTAssertNotNil(invalid.actionProblem)
        }
        invalid.action = .webhook
        invalid.webhook = "http://example.invalid"
        XCTAssertNotNil(invalid.actionProblem)
        invalid.webhook = "https://example.invalid"
        invalid.payload = "[]"
        XCTAssertNotNil(invalid.actionProblem)
        invalid.action = .shortcut
        invalid.shortcut = "--help"
        XCTAssertNotNil(invalid.actionProblem)
        XCTAssertNotNil(CustomToolCall(name: "a b", input: "{}").problem)
        XCTAssertNotNil(CustomToolCall(name: "test", input: "null").problem)
    }

    func testCustomCommandsFreshExistingInvalidAndRecoveryUseOneFile() async throws {
        let home = try isolatedHome()
        let file = CustomScriptPhrases.file
        let previous = try? Data(contentsOf: file)
        defer { if let previous { try? previous.write(to: file) } else { try? FileManager.default.removeItem(at: file) } }
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let scripts = home.appendingPathComponent("Fixture Scripts")
        let script = try fixture("lamp fixture.sh", in: scripts, "#!/bin/bash\nexit 0\n")
        let noFirstLine = try fixture("no first line.sh", in: scripts, "exit 0\n")
        let notExecutable = try fixture("not executable.sh", in: scripts, "#!/bin/bash\nexit 0\n", mode: 0o644)

        // Fresh profile: no file is an empty list, not an error, and nothing is written.
        let model = GateModel(enableSpotifyControl: false)
        model.loadCustomScriptPhrases()
        XCTAssertEqual(model.customCommands, [])
        XCTAssertEqual(model.customScriptStatus, "")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        try await capture(Form { CustomCommandsSection(model: model).modifier(CustomCommandEditing(model: model)) }.formStyle(.grouped), name: "custom-home-fresh", width: 480, height: 200)
        try await capture(CustomCommandEditor(command: nil, searchPath: "/usr/bin:/bin:/usr/sbin:/sbin",
            save: { _ in XCTFail("Rendering cannot save") }), name: "custom-editor-fresh")

        // A phrase with a variant, a Bash script in a folder with spaces and literal arguments.
        var draft = CustomCommandDraft(nil)
        draft.phrases = ["Lamp fixture", "Lamp fixtures", ""]
        draft.executable = script
        draft.arguments = ["--quick", "two words", ""]
        draft.workingDirectory = scripts.path
        let lamp = draft.command
        XCTAssertEqual(lamp.name, "Lamp fixture")
        XCTAssertEqual(lamp.arguments, ["--quick", "two words"])
        try model.saveCustomCommand(lamp, at: nil, replacing: [])
        XCTAssertEqual(model.customCommands, [lamp])
        XCTAssertEqual(try JSONDecoder().decode([CustomScriptPhrases.Command].self, from: Data(contentsOf: file)), [lamp])
        let loaded = try CustomScriptPhrases.load()
        for spoken in ["Lamp fixture", "lamp fixtures.", "LAMP-FIXTURE"] { XCTAssertEqual(loaded.command(for: spoken), lamp, spoken) }
        XCTAssertNil(loaded.command(for: "turn the lamp fixture on"), "A phrase inside longer speech never matches")

        // Open-and-save of an existing command keeps the file byte-for-byte.
        let bytes = try Data(contentsOf: file)
        try model.saveCustomCommand(CustomCommandDraft(lamp).command, at: 0, replacing: [lamp])
        XCTAssertEqual(try Data(contentsOf: file), bytes)

        // Rejected drafts leave the file untouched.
        func rejects(_ command: CustomScriptPhrases.Command, at index: Int? = nil, replacing: [CustomScriptPhrases.Command]? = nil,
                     _ message: String, line: UInt = #line) {
            XCTAssertThrowsError(try model.saveCustomCommand(command, at: index, replacing: replacing ?? model.customCommands ?? []), line: line) {
                XCTAssertTrue($0.localizedDescription.contains(message), $0.localizedDescription, line: line)
            }
            XCTAssertEqual(try? Data(contentsOf: file), bytes, line: line)
        }
        func command(_ phrase: String, _ executable: String = script) -> CustomScriptPhrases.Command {
            .init(name: phrase, phrases: [phrase], executable: executable, arguments: nil, workingDirectory: nil)
        }
        rejects(command("Zoom in"), "Another command already uses")
        rejects(command("Desk fixture", notExecutable), "chmod +x")
        rejects(command("Desk fixture", noFirstLine), "#!/bin/bash")
        rejects(command("Desk fixture", "relative.sh"), "starting with /")
        rejects(command("Lamp fixtures"), "same phrase")
        rejects(command("Desk fixture"), replacing: [], "changed while you were editing")
        try await capture(CustomCommandEditor(command: command("Desk fixture", noFirstLine), otherOwners: [PhraseList.key("Lamp fixture"): "Lamp fixture"],
            searchPath: "/usr/bin:/bin:/usr/sbin:/sbin", save: { _ in XCTFail("Rendering cannot save") }), name: "custom-editor-script-problem")

        // A second command, then removal of the first. The script file itself stays.
        let desk = command("Desk fixture")
        try model.saveCustomCommand(desk, at: nil, replacing: [lamp])
        XCTAssertEqual(model.customCommands, [lamp, desk])
        try await capture(Form { CustomCommandsSection(model: model).modifier(CustomCommandEditing(model: model)) }.formStyle(.grouped), name: "custom-home-existing", width: 480, height: 260)
        var saved: [CustomScriptPhrases.Command] = []
        try await capture(CustomCommandEditor(command: lamp, otherOwners: [PhraseList.key("Desk fixture"): "Desk fixture"],
            searchPath: "/usr/bin:/bin:/usr/sbin:/sbin", save: { saved.append($0) }, delete: { XCTFail("Rendering cannot remove") }),
            name: "custom-editor-existing", height: 900)
        // A never-ordered-in hosting window does not expose SwiftUI's interactive
        // AX tree on macOS. Keep render/persistence proof separate from the signed
        // app's later manual Cancel/Done check. — GPT-6.1 Sol
        XCTAssertTrue(saved.isEmpty, "Rendering cannot save a command")
        try model.removeCustomCommand(at: 0, replacing: [lamp, desk])
        XCTAssertEqual(model.customCommands, [desk])
        XCTAssertTrue(FileManager.default.fileExists(atPath: script))
        XCTAssertThrowsError(try model.removeCustomCommand(at: 0, replacing: [lamp, desk]), "A stale remove is refused")

        // An invalid existing file is reported, never rewritten, and recovers on reload.
        let invalid = Data("[{\"name\": \"Hand edited\", \"phrases\": [\"Broken\"]".utf8)
        try invalid.write(to: file)
        model.loadCustomScriptPhrases()
        XCTAssertNil(model.customCommands)
        XCTAssertTrue(model.customScriptStatus.hasPrefix("Couldn't load custom commands."), model.customScriptStatus)
        XCTAssertThrowsError(try model.saveCustomCommand(desk, at: nil, replacing: []))
        XCTAssertThrowsError(try model.removeCustomCommand(at: 0, replacing: [desk]))
        XCTAssertEqual(try Data(contentsOf: file), invalid, "Recovery never overwrites the user's file")
        try await capture(Form { CustomCommandsSection(model: model).modifier(CustomCommandEditing(model: model)) }.formStyle(.grouped), name: "custom-home-invalid-file", width: 480, height: 260)
        try JSONEncoder().encode([desk]).write(to: file)
        model.loadCustomScriptPhrases()
        XCTAssertEqual(model.customCommands, [desk])
        XCTAssertEqual(model.customScriptStatus, "")
        try await capture(SettingsView(model: model, zoom: InterfaceZoom(), updater: AppUpdater()), name: "settings-without-custom-phrases", width: 560, height: 1400)
        await model.notificationReplies.shutdown()
    }
}
