// Real macOS controls in a private offscreen panel. No Voice or microphone access. — GPT-6.3 Astra
import AppKit
import SwiftUI
import XCTest
@testable import HelloChat

@MainActor final class StartupSettingsIntegrationTests: XCTestCase {
    private func requireProfile() throws {
        let env = ProcessInfo.processInfo.environment
        guard let home = env["HCHAT_CONTROL_FIXTURE_HOME"], env["CFFIXED_USER_HOME"] == home,
              FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path == URL(fileURLWithPath: home).resolvingSymlinksInPath().path,
              FileManager.default.fileExists(atPath: home + "/control-fixture-owner") else { throw XCTSkip("Requires isolated profile") }
    }
    private func fixture() throws -> GateModel {
        try requireProfile()
        _ = NSApplication.shared
        return GateModel(enableSpotifyControl: false, speechModels: SpeechModelLibrary(preview: [.nemotron560: .init(availability: .bundled)]))
    }

    // Synthetic events target only this offscreen fixture. Intercept the
    // native window drag request before AppKit could track the user's pointer.
    private final class DragPanel: NSPanel {
        var drags = 0
        override func performDrag(with event: NSEvent) {
            guard event.window === self else { return }
            drags += 1
            setFrameOrigin(.init(x: frame.minX - 40, y: frame.minY - 20))
        }
    }
    private final class Controls: ObservableObject {
        @Published var voice = false
        @Published var listening = false
        @Published var nested = false
    }
    private struct VoiceEditor: View {
        let model: GateModel
        @ObservedObject var controls: Controls
        var body: some View {
            AppOptionsDialog(title: "Voice startup", symbol: "waveform") {
                VoiceStartupSettings(model: model)
            }.settingsSheet(isPresented: $controls.nested) {
                AppOptionsDialog(title: "Nested settings", symbol: "textformat") {
                    Text("Second editor")
                }
            }
        }
    }
    private struct Palette: View {
        let model: GateModel
        @ObservedObject var controls: Controls
        var body: some View {
            VStack {
                Text("Commands")
                VoiceStartupSettingsRow(model: model)
                ListeningSettingsButton(model: model)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .settingsSheet(isPresented: $controls.voice) {
                VoiceEditor(model: model, controls: controls)
            }
            .settingsSheet(isPresented: $controls.listening) { ListeningSettings(model: model) }
            .modifier(SettingsPalette())
            .modifier(HChatHeaderBar(title: "Hey Computer"))
        }
    }

    func testExistingCommandDefaultsAndRuleSettings() async throws {
        try requireProfile()
        let defaults = UserDefaults.standard
        let keys = [VoiceStartupActions.key, "listeningRule", "automaticListening", "listeningManualOff"]
        let previous = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, previous) { defaults.set(value, forKey: key) } }
        for key in keys { defaults.removeObject(forKey: key) }
        let model = try fixture()
        let control = HAgentControl(model, zoom: InterfaceZoom(), updater: AppUpdater())
        func request(_ operation: String, _ args: [String: Any] = [:]) throws -> HControlRequest {
            try HControlRequest(JSONSerialization.data(withJSONObject: ["version": 1, "id": UUID().uuidString,
                "expiresAt": Date().timeIntervalSince1970 + 20, "operation": operation, "arguments": args]))
        }
        func snapshot() async throws -> [String: Any] {
            let read = try await control.handle(request("settings.read"))
            return try XCTUnwrap(read.result as? [String: Any])
        }
        let original = try XCTUnwrap(model.customCommands)
        let command = CustomScriptPhrases.Command(name: "Fixture setup", phrases: ["Fixture startup example"],
                        executable: "/usr/bin/true", arguments: nil, workingDirectory: nil)
        try model.saveCustomCommand(command, at: nil, replacing: original)
        defer { if let all = model.customCommands, all.last == command {
            try? model.removeCustomCommand(at: all.count - 1, replacing: all)
        } }
        let before = try await snapshot()
        let values = try XCTUnwrap(before["settings"] as? [String: Any])
        let choices = try XCTUnwrap(values["voiceStartupChoices"] as? [[String: String]])
        let id = try XCTUnwrap(choices.last?["id"])
        XCTAssertEqual(try command.soundIdentity.key(), id)
        let revision = try XCTUnwrap(before["revision"] as? String)
        do {
            _ = try await control.handle(request("settings.voiceStartupActions",
                  ["applyDefaults": false, "commandID": "unknown", "revision": revision]))
            XCTFail("Never install an arbitrary action")
        } catch HControlFailure.invalid { }
        _ = try await control.handle(request("settings.voiceStartupActions",
              ["applyDefaults": false, "commandID": id, "revision": revision]))
        XCTAssertEqual(VoiceStartupActions.read(), .init(applyDefaults: false, commandID: id))
        let changed = try await snapshot()
        let next = try XCTUnwrap(changed["revision"] as? String)
        XCTAssertNotEqual(revision, next)
        _ = try await control.handle(request("settings.listeningRule",
              ["condition": "docked", "delaySeconds": 13, "revision": next]))
        XCTAssertEqual(ListeningPreferences().rule, ListeningRule(condition: .docked, delay: 13))
        XCTAssertFalse(model.automaticListening)
        XCTAssertFalse(model.runningCustomScript)
    }

    func testPaletteContainmentAcrossSizesAndNestedEditors() async throws {
        let model = try fixture(), controls = Controls()
        let window = DragPanel(contentRect: NSRect(x: -20000, y: -20000, width: 474, height: 630),
                         styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let root = NSHostingView(rootView: Palette(model: model, controls: controls))
        root.sizingOptions = []
        window.contentView = root
        window.orderBack(nil)
        func scrolls(_ view: NSView) -> [NSScrollView] {
            [view as? NSScrollView].compactMap { $0 } + view.subviews.flatMap(scrolls)
        }
        func settle() async throws {
            for _ in 0..<7 { root.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(16)) }
        }
        func capture(_ name: String) throws {
            guard let folder = ProcessInfo.processInfo.environment["HCHAT_COMMAND_SETTINGS_CAPTURE_DIR"] else { return }
            let bitmap = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: root.bounds))
            root.cacheDisplay(in: root.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to:
                URL(fileURLWithPath: folder).appendingPathComponent("palette-" + name + ".png"))
        }
        try await settle()
        for group in ["listening", "voice"] {
            controls.voice = group == "voice"; controls.listening = group == "listening"
            try await settle()
            for size in [CGSize(width: 560, height: 730), CGSize(width: 380, height: 380)] {
                window.setContentSize(size)
                try await settle()
                let box = try XCTUnwrap(scrolls(root).first)
                let frame = box.convert(box.bounds, to: root)
                XCTAssertTrue(root.bounds.contains(frame), "Editor must stay in the palette: \(frame)")
                XCTAssertLessThanOrEqual(frame.width, size.width - 32)
                XCTAssertNil(window.attachedSheet)
                XCTAssertTrue(window.isMovable)
                let original = window.frame.origin
                let before = window.drags
                let location = NSPoint(x: 115, y: size.height - 21)
                let hit = try XCTUnwrap(root.hitTest(root.superview!.convert(location, from: nil)))
                XCTAssertTrue(hit is HChatWindowDragArea.Area, "Header hit \(type(of: hit)), size \(size)")
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown,
                    location: location, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
                if let drag = hit as? HChatWindowDragArea.Area { drag.mouseDown(with: event) }
                try await settle()
                XCTAssertEqual(window.drags, before + 1, "The header must request a drag in the original window")
                XCTAssertEqual(window.frame.minX, original.x - 40, accuracy: 1)
                XCTAssertEqual(box.convert(box.bounds, to: root).minX, frame.minX, accuracy: 1)
                try capture(group + "-\(Int(size.width))")
                if size.width == 380 {
                    let extent = try XCTUnwrap(box.documentView).bounds.height - box.contentView.bounds.height
                    XCTAssertGreaterThan(extent, 0)
                    box.contentView.scroll(to: CGPoint(x: 0, y: extent))
                    XCTAssertGreaterThan(box.contentView.bounds.minY, 0)
                }
            }
            if controls.voice {
                controls.nested = true
                try await settle()
                XCTAssertEqual(scrolls(root).count, 2)
                try capture("nested")
                controls.nested = false
                try await settle()
                XCTAssertEqual(scrolls(root).count, 1)
            }
            controls.voice = false; controls.listening = false
            try await settle()
            XCTAssertTrue(scrolls(root).isEmpty)
        }
    }
}
