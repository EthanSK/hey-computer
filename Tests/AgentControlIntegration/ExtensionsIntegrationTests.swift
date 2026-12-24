import AppKit
import SwiftUI
import XCTest
@testable import HelloChat

@MainActor final class ExtensionsIntegrationTests: XCTestCase {
    private func room(_ name: String, protected: Bool = false, available: Bool = true) -> MicLightRoom {
        .init(id: UUID(), name: name, protected: protected, available: available)
    }
    private func fixture() throws -> GateModel {
        let env = ProcessInfo.processInfo.environment
        guard let home = env["HCHAT_CONTROL_FIXTURE_HOME"], env["CFFIXED_USER_HOME"] == home,
              FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path == URL(fileURLWithPath: home).resolvingSymlinksInPath().path,
              FileManager.default.fileExists(atPath: home + "/control-fixture-owner") else { throw XCTSkip("Requires isolated profile") }
        _ = NSApplication.shared
        return GateModel(enableSpotifyControl: false, speechModels: SpeechModelLibrary(preview: [.nemotron560: .init(availability: .bundled)]))
    }

    // A tracking control may wait inside mouseDown for the corresponding up.
    // Deliver it to this test process only if AppKit enters that nested loop.
    // Ordinary SwiftUI buttons still get the event synchronously after down.
    private func clickInFixture(_ window: NSWindow, at point: NSPoint) throws {
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        let down = try event(.leftMouseDown)
        let up = try event(.leftMouseUp)
        let postRelease: @MainActor @Sendable () -> Void = { NSApp.postEvent(up, atStart: true) }
        let release = Timer(timeInterval: 0.03, repeats: false) { _ in
            MainActor.assumeIsolated { postRelease() }
        }
        RunLoop.main.add(release, forMode: .eventTracking)
        window.sendEvent(down)
        if release.isValid {
            release.invalidate()
            window.sendEvent(up)
        }
    }

    // Bound a stalled fixture even when AppKit has blocked the main thread.
    // A failure here must fail the suite and show which call was still active.
    private func limitFixture(_ name: String = #function) -> DispatchWorkItem {
        let timeout = DispatchWorkItem { fatalError("Offscreen fixture timed out in \(name)") }
        DispatchQueue.global().asyncAfter(deadline: .now() + 120, execute: timeout)
        return timeout
    }

    func testTrackingControlReceivesReleaseInsideMouseDown() throws {
        _ = try fixture()
        final class Tracker: NSView {
            var tracked = false
            override func mouseDown(with event: NSEvent) {
                let up = window?.nextEvent(matching: .leftMouseUp,
                    until: Date(timeIntervalSinceNow: 1), inMode: .eventTracking, dequeue: true)
                tracked = up?.windowNumber == event.windowNumber && up?.locationInWindow == event.locationInWindow
            }
        }
        let panel = NSPanel(contentRect: NSRect(x: -20000, y: -20000, width: 80, height: 80),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        let target = Tracker(frame: panel.contentLayoutRect)
        panel.contentView = target
        panel.orderBack(nil)
        try clickInFixture(panel, at: NSPoint(x: 40, y: 40))
        XCTAssertTrue(target.tracked)
    }

    // Press the same + used by every real row, with an off switch beside it.
    // Capture the editor request here instead of opening a sheet on the desktop.
    func testEveryHeadingAddsToItselfWithoutChangingItsSwitch() async throws {
        let limit = limitFixture()
        defer { limit.cancel() }
        _ = try fixture()
        var requests = [CommandSection]()
        let context = CustomCommandContext(commands: [], saved: nil) { section, index in
            XCTAssertNil(index)
            requests.append(section)
        }
        let panel = NSPanel(contentRect: NSRect(x: -20000, y: -20000, width: 440, height: 165),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        func row(_ section: CommandSection) -> some View {
            ExtensionGroup(section: section) {
                ExtensionLabel(symbol: "app", title: section.title)
            } controls: {
                Toggle("Built in", isOn: Binding(get: { false }, set: { _ in XCTFail("Unexpected toggle") }))
                    .toggleStyle(.switch).labelsHidden()
            } content: {
                Text("Contents")
            }.environment(\.customCommandContext, context).padding(12)
        }
        let host = NSHostingView(rootView: row(.custom))
        panel.contentView = host
        panel.orderBack(nil)
        func findSwitch(_ view: NSView) -> NSSwitch? {
            if let control = view as? NSSwitch { return control }
            for child in view.subviews {
                if let control = findSwitch(child) { return control }
            }
            return nil
        }
        for section in CommandSection.choices {
            host.rootView = row(section)
            for _ in 0..<3 { host.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(20)) }
            let control = try XCTUnwrap(findSwitch(host))
            let frame = control.convert(control.bounds, to: nil)
            let point = NSPoint(x: frame.minX - 20, y: frame.midY)
            let count = requests.count
            try clickInFixture(panel, at: point)
            try await Task.sleep(for: .milliseconds(25))
            XCTAssertEqual(control.state, .off)
            XCTAssertEqual(requests.count, count + 1)
            XCTAssertEqual(requests.last, section)
        }
        XCTAssertEqual(requests, CommandSection.choices)
    }

    // Ethan: “keep the same scroll position”. Checking only the scroll bar missed
    // a whole panel disappearing *above* the clicked header. — GPT-6.3 Astra
    func testKeepPlaceWhenOpeningAnotherExtension() async throws {
        let limit = limitFixture()
        defer { limit.cancel() }
        let defaults = UserDefaults.standard
        let keys = ["extensionsExpanded", CommandAvailability.preferenceKey, HomeIntegration.video.savedGroup, "commandLightPulse"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, saved) { defaults.set(value, forKey: key) } }
        for key in keys { defaults.removeObject(forKey: key) }
        let model = try fixture()
        let window = NSPanel(contentRect: NSRect(x: -20000, y: -20000, width: 474, height: 600),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        var additions: [CommandSection] = []
        let custom = CustomCommandContext(commands: [], saved: nil) { section, index in
            XCTAssertNil(index)
            additions.append(section)
        }
        func content(large: Bool) -> some View {
            Form {
                Section { Color.clear.frame(height: 650) }
                HomeExtensions(model: model).environment(\.customCommandContext, custom)
            }.hchatForm().font(.system(size: large ? 23.4 : 13)).controlSize(large ? .large : .regular)
        }
        let view = NSHostingView(rootView: content(large: false))
        window.contentView = view
        window.orderBack(nil)
        func descendants<T>(_ v: NSView, _: T.Type) -> [T] {
            [v as? T].compactMap { $0 } + v.subviews.flatMap { descendants($0, T.self) }
        }
        func settle() async throws {
            for _ in 0..<8 {
                view.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(16))
            }
        }
        try await settle()
        let box = try XCTUnwrap(descendants(view, NSScrollView.self).first)
        let doc = try XCTUnwrap(box.documentView)
        func switches() -> [NSRect] {
            descendants(doc, NSSwitch.self).map { $0.convert($0.bounds, to: view) }.sorted { $0.midY < $1.midY }
        }
        func reveal(_ index: Int, at y: CGFloat) async throws -> NSRect {
            let before = switches()
            _ = try XCTUnwrap(before.indices.contains(index) ? index : nil, "Missing requested switch")
            box.contentView.scroll(to: CGPoint(x: 0, y: box.contentView.bounds.minY + before[index].midY - y))
            box.reflectScrolledClipView(box.contentView)
            try await settle()
            return try XCTUnwrap(switches().dropFirst(index).first)
        }
        // Deliver events only inside the fixture. The disclosure and switch
        // must be independent targets, even on the smallest Home window. — GPT-6.3 Astra
        func click(x: CGFloat, y: CGFloat) async throws {
            let point = view.convert(NSPoint(x: x, y: y), to: nil)
            guard window.contentLayoutRect.contains(point) else { return XCTFail("Target outside window") }
            // NSSwitch can track mouseDown synchronously until its matching up.
            // A test delivering up on the next line cannot satisfy that wait.
            // Exercise the actual native control at these same coordinates.
            if let control = descendants(doc, NSSwitch.self).first(where: {
                $0.convert($0.bounds, to: view).contains(NSPoint(x: x, y: y))
            }) {
                control.performClick(nil)
                try await settle()
                return
            }
            try clickInFixture(window, at: point)
            try await settle()
        }
        func capture(_ name: String) throws {
            guard let dir = ProcessInfo.processInfo.environment["HCHAT_COMMAND_SETTINGS_CAPTURE_DIR"] else { return }
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                .write(to: URL(fileURLWithPath: dir).appendingPathComponent("groups-\(name).png"))
        }
        try await settle()
        let before = model.commandAvailability
        let groups = HomeIntegration.allCases
        func count(_ group: HomeIntegration) -> Int { group.commands.count > 1 ? group.commands.count : 0 }
        func index(_ group: HomeIntegration) -> Int { groups.prefix { $0 != group }.reduce(0) { $0 + 1 + count($1) } }
        let expanded = 4 + groups.reduce(0) { $0 + 1 + count($1) }
        let bridge = index(.video)
        let voice = index(.codex)
        guard switches().count == expanded else { return XCTFail("Expected all \(expanded) toggles, got \(switches())") }
        let original = doc.frame.height
        let header = try await reveal(bridge, at: 135)
        try capture("bridge")
        let offset = box.contentView.bounds.minY
        try await click(x: 45, y: header.midY)
        let folded = expanded - count(.video)
        guard switches().count == folded else { return XCTFail("Bridge did not fold \(switches().count)") }
        XCTAssertLessThan(doc.frame.height, original)
        XCTAssertEqual(box.contentView.bounds.minY, offset, accuracy: 1)
        XCTAssertEqual(switches()[bridge].midY, header.midY, accuracy: 1)
        try capture("folded")
        let collapsed = switches()[bridge]
        try await click(x: collapsed.minX - 20, y: collapsed.midY)
        XCTAssertEqual(additions, [HomeIntegration.video.section])
        XCTAssertEqual(switches().count, folded)
        XCTAssertEqual(model.commandAvailability, before)
        let first = try await reveal(voice, at: 80)
        try await click(x: 65, y: first.midY)
        XCTAssertEqual(switches().count, folded - count(.codex))
        try await click(x: 65, y: first.midY)
        XCTAssertEqual(switches().count, folded)
        let active = try await reveal(bridge, at: 230)
        try await click(x: 45, y: active.midY)
        XCTAssertEqual(switches().count, expanded)
        XCTAssertEqual(doc.frame.height, original, accuracy: 1)
        XCTAssertEqual(switches()[bridge].midY, active.midY, accuracy: 1)
        XCTAssertEqual(before, model.commandAvailability)
        let child = try await reveal(bridge + 1, at: 135)
        try await click(x: view.bounds.width - 50, y: child.midY)
        XCTAssertEqual(model.commandEditor?.command, HomeIntegration.video.commands.first)
        model.closeCommandSettings(from: .home)
        try await settle()
        // Use native switches in this disposable profile. A partial group must
        // restore the same subset, and stay editable while off. — GPT-6.3 Astra
        func toggle(_ index: Int) async throws {
            let frame = try await reveal(index, at: 90)
            try await click(x: frame.midX, y: frame.midY)
            XCTAssertEqual(CommandAvailability.load(), model.commandAvailability)
            XCTAssertEqual(switches().count, expanded)
            let states = descendants(doc, NSSwitch.self).sorted {
                $0.convert($0.bounds, to: view).midY < $1.convert($1.bounds, to: view).midY
            }.map { $0.state == .on }
            let expected = HomeIntegration.video.commands.map(model.commandAvailability.isEnabled)
            XCTAssertEqual(Array(states.dropFirst(bridge).prefix(1 + expected.count)), [expected.contains(true)] + expected)
        }
        try await toggle(bridge + 1)
        var subset = before
        subset.setEnabled(false, for: try XCTUnwrap(HomeIntegration.video.commands.first))
        XCTAssertEqual(model.commandAvailability, subset)
        try await toggle(bridge)
        XCTAssertTrue(HomeIntegration.video.commands.allSatisfy { !model.commandAvailability.isEnabled($0) })
        try capture("off")
        try await toggle(bridge)
        XCTAssertEqual(model.commandAvailability, subset)
        try capture("partial")
        try await toggle(bridge + 1)
        XCTAssertEqual(model.commandAvailability, before)
        _ = try await reveal(index(.agentFlow), at: 92)
        try capture("dictation")
        _ = try await reveal(expanded - 4, at: 99)
        try capture("lighting")
        let flash = switches()[expanded - 4]
        let restingHeight = doc.frame.height
        try await click(x: flash.midX, y: flash.midY)
        XCTAssertTrue(model.commandLightPulse)
        XCTAssertTrue(defaults.bool(forKey: "commandLightPulse"))
        XCTAssertFalse(model.micLight.enabled)
        XCTAssertGreaterThan(doc.frame.height, restingHeight, "Show the connection guidance as soon as the switch changes")
        try capture("flash")
        let current = switches()[expanded - 4]
        try await click(x: current.midX, y: current.midY)
        XCTAssertFalse(model.commandLightPulse)
        XCTAssertEqual(doc.frame.height, restingHeight, accuracy: 1)
        _ = try await reveal(expanded - 1, at: 55)
        try capture("replies")
        if ProcessInfo.processInfo.environment["HCHAT_COMMAND_SETTINGS_CAPTURE_DIR"] != nil {
            window.setContentSize(NSSize(width: 380, height: 640))
            view.rootView = content(large: true)
            try await settle()
            _ = try await reveal(bridge, at: 86)
            try capture("compact")
            _ = try await reveal(expanded - 4, at: 105)
            try capture("compact-lighting")
            let app = Lights()
            app.state["paused"] = false
            let client = LumaBeatBridge(exchange: app.reply)
            model.fixtureLightSwitches(client)
            await client.send("status")
            view.rootView = content(large: true)
            try await settle()
            XCTAssertEqual(switches().count, expanded + 1)
            _ = try await reveal(expanded - 1, at: 299)
            try capture("light-commands")
        }
        XCTAssertFalse(model.enabled)
        await model.notificationReplies.shutdown()
    }

    func testEveryCommandHasOneHomeAndMixedCommandsStayIndependent() throws {
        let all = HomeIntegration.allCases.flatMap(\.commands) + MacCommandGroup.allCases.flatMap(\.commands)
        XCTAssertEqual(all.map(\.id).sorted(), HomeCommand.all.map(\.id).sorted())
        XCTAssertEqual(all.first?.slots.first, .wakePhrase)
        XCTAssertEqual(HomeIntegration.audio.commands, [.speakerOutput])
        XCTAssertEqual(HomeIntegration.hue.commands.flatMap(\.slots), [.lightBrightnessPhrase, .lightColourPhrase])
        XCTAssertEqual(HomeIntegration.agentFlow.commands.flatMap(\.slots),
                       [.agentFlowPhrase, .stopAgentFlowPhrase, .sendAgentFlowPhrase])
        XCTAssertEqual(HomeIntegration.spotify.commands.flatMap(\.slots), [.spotifyVolumePhrase])
        XCTAssertEqual(Set(HomeIntegration.video.commands.flatMap(\.slots)), Set(PhraseSlot.videoSlots + [.setZoomPhrase]))
        XCTAssertEqual(Set(MacCommandGroup.music.commands.flatMap(\.slots)), [.pauseMusicPhrase, .playMusicPhrase, .nextTrackPhrase])
        XCTAssertTrue(Set(MacCommandGroup.desktop.commands.flatMap(\.slots)).isSuperset(of: [.zoomInPhrase, .zoomOutPhrase]))
        XCTAssertEqual(Set(all.map { CommandPulse.home($0).id }).count, all.count)
        XCTAssertEqual(CommandPulse.spoken(MicLightAction.key, cue: nil), .micLight)
    }

    func testNamesFromHueHandleDuplicatesProtectedRoomsAndSavedPhrases() async throws {
        let a = room("Front room"), b = room("Study"), c = room("Front-Room")
        let list = MicLightAction.commands([a,b,c,room("Hall", protected: true)], reserved: [])
        let rooms = list.filter { if case .room = $0.target { true } else { false } }
        XCTAssertEqual(Set(rooms.map(\.target)), [.room(b.id)])
        XCTAssertEqual(Set(rooms.map { $0.words.lowercased() }), ["set mic light study", "set light cue study", "set lights action study"])
        let reserved = MicLightAction.commands([b], reserved: [PhraseList.key("set mic light study")])
        XCTAssertEqual(reserved.filter { $0.target == .room(b.id) }.map(\.words), ["Set Lights Action Study", "Set Light Cue Study"])
        XCTAssertFalse(MicLightAction.commands([b], reserved: Set(rooms.map { PhraseList.key($0.words) })).contains { $0.target == .room(b.id) })
        XCTAssertTrue(list.contains { $0.target == .all })
        XCTAssertTrue(list.contains { $0.target == .off })
        let missing = try fixture()
        XCTAssertNil(MicLightHelper.installed())
        XCTAssertTrue(missing.micLight.actions.isEmpty)
        XCTAssertNil(missing.meter.micLightLevel)
        XCTAssertFalse(missing.phrasePatterns.contains { $0.ownerKey == MicLightAction.key })
        await missing.notificationReplies.shutdown()
    }
    func testAgentFlowRestoresOnlyEnabledCommandsAndLeavesOtherChoicesAlone() async throws {
        let model = try fixture()
        let prefs = UserDefaults.standard
        let saved = prefs.object(forKey: CommandAvailability.preferenceKey)
        defer { prefs.set(saved, forKey: CommandAvailability.preferenceKey) }
        let start = try XCTUnwrap(HomeCommand.containing(.agentFlowPhrase))
        let stop = try XCTUnwrap(HomeCommand.containing(.stopAgentFlowPhrase))
        model.setCommandEnabled(true, command: start)
        model.setCommandEnabled(false, command: stop)
        let initial = model.commandAvailability
        model.setIntegration(.agentFlow, enabled: false)
        XCTAssertFalse(model.commandAvailability.isEnabled(start))
        XCTAssertFalse(model.commandAvailability.isEnabled(stop))
        model.setIntegration(.agentFlow, enabled: true)
        XCTAssertEqual(initial, model.commandAvailability)
        XCTAssertEqual(CommandAvailability.load(), initial)
        let ids = HomeIntegration.allCases.flatMap { $0.commands.map(\.id) }
        XCTAssertEqual(ids.count, Set(ids).count)
        XCTAssertTrue(HomeIntegration.allCases.allSatisfy { !$0.commands.isEmpty })
        await model.notificationReplies.shutdown()
    }

    func testSingleLocalChildOnlyReceivesLevelAndRefusesStaleStop() async throws {
        let model = try fixture()
        let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(UUID().uuidString)
        let script = base.appendingPathComponent("test.sh")
        let helper = MicLightHelper(script: script, node: URL(fileURLWithPath: "/bin/sh"), home: base)
        try FileManager.default.createDirectory(at: helper.directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        // Inert controller under a disposable home. No bridge, microphone or keychain.
        let id = UUID()
        let code = #"""
        set -eu
        cd "$HOME/Library/Application Support/HueMicTrial"
        case "$1" in
          --hchat-rooms) echo '{"version":1,"rooms":[{"id":"\#(id)","name":"A room","available":true,"protected":false}]}' ;;
          --hchat-meter)
            trap 'rm -f active.json ready-445' EXIT
            read -r db
            printf '%s' "$db" > db
            printf '{"pid":%s,"start":445,"runner":"%s","continuous":true,"roomID":"%s"}' "$$" "$0" "$MIC_LIGHT_ROOM" > active.json
            touch ready-445
            i=0
            while [ ! -f stop ]; do i=$((i+1)); [ "$i" -lt 120 ] || exit 2; sleep 0.05; done ;;
          --hchat-stop)
            [ "$MIC_LIGHT_START" = 445 ]
            touch stop
            i=0
            while [ -f active.json ]; do i=$((i+1)); [ "$i" -lt 100 ] || exit 2; sleep 0.05; done
            echo MIC_LIGHT_RESTORED ;;
          *) exit 3 ;;
        esac
        """#
        try code.write(to: script, atomically: true, encoding: .utf8)
        let rooms = try await helper.discover()
        XCTAssertEqual(rooms.first?.id, id)
        // A standalone Spotify session may coexist with read-only Hue discovery.
        let marker = helper.directory.appendingPathComponent("active.json")
        let external = MicLightSession(pid: getpid(), start: 443, runner: LumaBeatBridge.identifier, continuous: true)
        let lease = try JSONEncoder().encode(external)
        try lease.write(to: marker)
        let listed = try await helper.discover()
        XCTAssertEqual(listed, rooms)
        do { _ = try helper.session(); XCTFail("Must never adopt another light controller") }
        catch MicLightHelper.Failure.occupied { }
        do { try await helper.restore(external); XCTFail("Must never stop the music lights") }
        catch MicLightHelper.Failure.occupied { }
        XCTAssertEqual(try Data(contentsOf: marker), lease)
        try FileManager.default.removeItem(at: marker)
        let meter = model.meter
        func tick() {
            let now = ProcessInfo.processInfo.systemUptime
            meter.show(.init(rmsAmplitude: 0.1, peakAmplitude: 0.4, capturedAt: now), now: now)
        }
        tick()
        let feed = Task { @MainActor in
            for _ in 0..<65 {
                try await Task.sleep(for: .milliseconds(20))
                tick()
            }
        }
        defer { feed.cancel(); meter.micLightLevel = nil }
        let (child, session) = try await helper.begin(.room(id), meter: meter)
        XCTAssertTrue(child.isRunning)
        XCTAssertEqual(session.target, .room(id))
        XCTAssertEqual(try String(contentsOf: helper.directory.appendingPathComponent("db"), encoding: .utf8), "-20")
        do {
            _ = try await helper.begin(.all, meter: meter)
            XCTFail("Must never start a second run")
        } catch MicLightHelper.Failure.unavailable { }
        do {
            try await helper.restore(.init(pid: session.pid, start: 444, runner: script.path, continuous: true))
            XCTFail("Wrong owner must not stop a run")
        } catch MicLightHelper.Failure.changed { }
        XCTAssertTrue(child.isRunning)
        try await helper.restore(session)
        XCTAssertNil(try helper.session())
        await model.notificationReplies.shutdown()
    }

    // The presence hint may overlap a switch readback. Serialize the mock's
    // shared dictionaries with the test that drives them. — GPT-6.3 Astra
    @MainActor private final class Lights {
        var state: [String:Any] = ["ok":true, "version":1, "room":"all", "status":"Waiting for audio", "mic":false,
            "music":false, "replies":false, "active":false, "callActive":false, "musicActive":false, "source":"idle",
            "speaking":false, "leadMs":120, "available":true]
        var requests = [[String:Any]]()
        var writes: [[String:Any]] { requests.filter { $0["op"] as? String == "set" } }
        var error: LumaBeatBridge.Failure?
        var override = false
        func reply(_ bytes: Data, _ deadline: Double) async throws -> Data {
            let request = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String:Any])
            requests.append(request)
            await Task.yield()
            if let op = request["op"] as? String, ["commandPulse", "commandPulseCheck"].contains(op) {
                if let error { throw error }
                return try JSONSerialization.data(withJSONObject: ["ok": true, "accepted": true, "commandPulseProtocol": 1])
            }
            if ["pause", "resume"].contains(request["op"] as? String ?? "") {
                if let error { throw error }
                let pause = request["op"] as? String == "pause"
                let keys = ["mic", "music", "replies"]
                if pause { state["resumeSources"] = state.filter { keys.contains($0.key) } }
                let prior = try XCTUnwrap(state["resumeSources"] as? [String:Bool])
                for key in keys { state[key] = pause ? false : prior[key] }
                state["active"] = !pause
                state["paused"] = pause
            } else if request["op"] as? String == "set" {
                if let error { throw error }
                for (key, value) in request where key != "op" { state[key] = value }
                state["active"] = ["mic","music","replies"].contains { state[$0] as? Bool == true }
            } else if override { state["mic"] = false }
            var response = state
            if request["op"] as? String != "rooms" { response.removeValue(forKey: "rooms") }
            return try JSONSerialization.data(withJSONObject: response)
        }
    }

    func testCommandFlashUsesTheSameColourAndNeverChangesAnySource() async throws {
        let model = try fixture()
        let app = Lights()
        let bridge = LumaBeatBridge(exchange: app.reply)
        model.fixtureLightSwitches(bridge)
        let control = HAgentControl(model, zoom: InterfaceZoom(), updater: AppUpdater())
        let pulse = CommandPulse.home(try XCTUnwrap(HomeCommand.containing(.pauseVideoPhrase)))
        let prefs = UserDefaults.standard
        let key = "commandLightPulse"
        let saved = prefs.object(forKey: key), colour = prefs.object(forKey: pulse.key)
        defer {
            prefs.set(saved, forKey: key)
            prefs.set(colour, forKey: pulse.key)
        }
        func perform(_ operation: String, _ args: [String: Any] = [:]) async throws -> HControlOutcome {
            try await control.handle(HControlRequest(JSONSerialization.data(withJSONObject: ["version": 1,
                "id": UUID().uuidString, "expiresAt": Date().timeIntervalSince1970 + 10,
                "operation": operation, "arguments": args])))
        }
        model.commandLightPulse = false
        let before = try await perform("settings.read")
        let revision = try XCTUnwrap((before.result as? [String:Any])?["revision"] as? String)
        let savedResult = try await perform("settings." + key, ["value": true, "revision": revision])
        XCTAssertEqual(savedResult.state, .confirmed)
        XCTAssertTrue(model.commandLightPulse)
        XCTAssertTrue(prefs.bool(forKey: key))
        do {
            _ = try await perform("settings." + key, ["value": false, "revision": revision])
            XCTFail("Accepted an obsolete revision")
        } catch HControlFailure.conflict {}
        func completed(_ pulse: CommandPulse, id: UUID, at: Date = Date()) {
            model.flashCommand(pulse, id: id)
            model.finishCommandLight(id, phase: .confirmed, at: at)
        }
        await bridge.send("status")
        completed(pulse, id: UUID())
        XCTAssertNil(bridge.lastPulse, "No pulse support on older companions")
        app.state["commandPulseProtocol"] = 1
        app.state["commandPulseAvailable"] = true
        await bridge.send("status")
        let report = try XCTUnwrap(bridge.report)
        let dry = try await perform("micLight.commandPulseCheck")
        XCTAssertEqual(dry.state, .confirmed)
        XCTAssertEqual(app.requests.last?["op"] as? String, "commandPulseCheck")
        app.requests.removeAll()
        completed(pulse, id: UUID(), at: Date().addingTimeInterval(-5))
        XCTAssertNil(bridge.lastPulse, "No late flash")
        // Waiting, failure, skipped, superseded, unknown and missing receipts
        // must not signal success. Late callbacks cannot revive a failed root.
        for phase in [SpokenCommandJournal.Phase.failedBeforeDispatch, .unknown, .superseded, .fallback] {
            let id = UUID()
            model.flashCommand(pulse, id: id)
            model.finishCommandLight(id, phase: .attempted)
            model.finishCommandLight(id, phase: phase)
            model.finishCommandLight(id, phase: .confirmed)
        }
        let disabled = UUID()
        model.flashCommand(pulse, id: disabled)
        model.commandLightPulse = false
        model.commandLightPulse = true
        model.finishCommandLight(disabled, phase: .submitted)
        XCTAssertNil(bridge.lastPulse)
        XCTAssertTrue(app.requests.isEmpty)
        var flashes = [Color]()
        let subscription = model.artwork.flashes.sink { flashes.append($0) }
        defer { subscription.cancel() }
        for hue in CommandPulse.Hue.allCases {
            prefs.set(hue.rawValue, forKey: pulse.key)
            let id = UUID()
            model.flashCommand(pulse, id: id)
            XCTAssertEqual(flashes.last, hue.color)
            prefs.removeObject(forKey: pulse.key)
            model.finishCommandLight(id, phase: .attempted)
            model.finishCommandLight(id, phase: .submitted)
            model.finishCommandLight(id, phase: .confirmed)
            await bridge.lastPulse?.value
            let call = try XCTUnwrap(app.requests.last)
            XCTAssertEqual(Set(call.keys), ["op", "rgb", "sentAt", "id"])
            XCTAssertEqual(call["op"] as? String, "commandPulse")
            XCTAssertEqual(call["id"] as? String, id.uuidString)
            XCTAssertEqual(call["rgb"] as? String, String(format: "%06X", hue.rgb))
            XCTAssertGreaterThan(try XCTUnwrap(call["sentAt"] as? Int64), 1_000_000_000_000)
            XCTAssertEqual(bridge.report, report)
        }
        XCTAssertEqual(app.requests.count, CommandPulse.Hue.allCases.count)
        app.error = .timeout
        completed(.notification(.reply), id: UUID())
        await bridge.lastPulse?.value
        XCTAssertEqual(app.requests.count, CommandPulse.Hue.allCases.count + 1)
        XCTAssertEqual(bridge.report, report)
        model.commandLightPulse = false
        completed(pulse, id: UUID())
        await bridge.lastPulse?.value
        XCTAssertEqual(flashes.count, CommandPulse.Hue.allCases.count + 2)
        XCTAssertEqual(app.requests.count, CommandPulse.Hue.allCases.count + 1)
        XCTAssertTrue(app.writes.isEmpty)
        app.error = nil
        app.state["paused"] = true
        await bridge.send("status")
        XCTAssertEqual(bridge.commandFlashDetail, "Lights Action is paused.")
        model.commandLightPulse = true
        app.requests.removeAll()
        completed(pulse, id: UUID())
        await bridge.lastPulse?.value
        XCTAssertEqual(app.requests.compactMap { $0["op"] as? String }, ["status"])
        app.state["paused"] = false
        completed(pulse, id: UUID())
        await bridge.lastPulse?.value
        XCTAssertEqual(app.requests.compactMap { $0["op"] as? String }, ["status", "status", "commandPulse"])
        await model.notificationReplies.shutdown()
    }

    func testPausedFlashCannotReserveTheResumeCommand() async throws {
        let app = Lights(), light = MicLight()
        app.state["commandPulseProtocol"] = 1
        app.state["commandPulseAvailable"] = false
        app.state["paused"] = true
        app.state["resumeSources"] = ["mic":false, "replies":true, "music":false]
        var suspend = false
        var release: CheckedContinuation<Void, Never>?
        let bridge = LumaBeatBridge { data, deadline in
            if suspend {
                suspend = false
                await withCheckedContinuation { release = $0 }
            }
            return try await app.reply(data, deadline)
        }
        light.bind(bridge)
        await bridge.send("status")
        suspend = true
        bridge.pulse(.azure, id: UUID(), started: Date())
        for _ in 0..<100 where release == nil { await Task.yield() }
        XCTAssertNotNil(release)
        let resumed = await light.apply(.resume, requireMic: true)
        release?.resume()
        await bridge.lastPulse?.value
        XCTAssertTrue(resumed)
        XCTAssertEqual(app.requests.compactMap { $0["op"] as? String }.filter { !["status", "voice"].contains($0) }, ["resume"])
    }

    func testWholeMicLightPauseAndResumeKeepTheCompanionsExactMix() async throws {
        let app = Lights(), light = MicLight()
        app.state["paused"] = false
        let bridge = LumaBeatBridge(exchange: app.reply)
        light.bind(bridge)
        func run(_ words: String, _ expected: Bool = true) async throws {
            let phrases = light.actions.filter { $0.words.lowercased() == words }
            XCTAssertEqual(phrases.count, 1)
            let target = try XCTUnwrap(phrases.first?.target)
            XCTAssertNotNil(light.owner(for: target))
            XCTAssertTrue(light.canUse(target))
            let result = await light.apply(target, requireMic: true)
            XCTAssertEqual(result, expected)
        }
        try await run("start mic light", false)
        XCTAssertEqual(app.requests.count, 1)
        for bits in 1...7 {
            let mix = ["mic": bits & 1 != 0, "music": bits & 2 != 0, "replies": bits & 4 != 0]
            for (k,v) in mix { app.state[k] = v }
            app.state["active"] = true
            app.requests = []
            try await run("stop mic light")
            try await run("stop mic light")
            XCTAssertEqual(bridge.report?.paused, true)
            XCTAssertEqual(app.state["resumeSources"] as? [String:Bool], mix)
            try await run("start mic light")
            try await run("start mic light")
            let mutations = app.requests.compactMap { $0["op"] as? String }.filter { !["status", "voice"].contains($0) }
            XCTAssertEqual(mutations, ["pause", "resume"])
            for (k,v) in mix { XCTAssertEqual(app.state[k] as? Bool, v) }
        }
        app.state["paused"] = nil
        app.requests = []
        try await run("stop mic light", false)
        XCTAssertEqual(app.requests.count, 1)
        app.state["paused"] = false
        app.state["updating"] = true
        try await run("stop mic light", false)
        XCTAssertEqual(app.requests.count, 2)
    }

    func testSpokenLightsWaitForTheHomeReadThenVerifyAllThreeSwitchesInOrder() async throws {
        let app = Lights(), light = MicLight()
        var blocked: CheckedContinuation<Void, Never>?
        var first = true
        let bridge = LumaBeatBridge { data, deadline in
            if first {
                first = false
                await withCheckedContinuation { blocked = $0 }
            }
            return try await app.reply(data, deadline)
        }
        light.bind(bridge)
        app.state["music"] = true
        app.state["active"] = true
        let refreshing = Task { @MainActor in await light.checkCompanion() }
        let until = Date().addingTimeInterval(3)
        while blocked == nil && Date() < until { await Task.yield() }
        guard blocked != nil else { return XCTFail("Expected a pending Home check") }
        let requests: [(MicLightAction.Source, Bool)] = [
            (.music,false), (.mic,true), (.replies,true), (.music,true), (.mic,false), (.replies,false), (.replies,false)
        ]
        var results = [MicLight.Delivery]()
        for (source,value) in requests {
            let target = MicLightAction.Target.source(source,value)
            let owner = try XCTUnwrap(light.owner(for: target))
            light.enqueueSpeech(target, owner: owner, current: { true }) { results.append($0) }
        }
        await Task.yield()
        XCTAssertTrue(results.isEmpty)
        blocked?.resume()
        await refreshing.value
        let end = Date().addingTimeInterval(3)
        while results.count < requests.count && Date() < end { await Task.yield() }
        XCTAssertEqual(results, Array(repeating: .confirmed, count: requests.count))
        XCTAssertEqual(app.writes.count, 6)
        for (request, write) in zip(requests, app.writes) {
            XCTAssertEqual(Set(write.keys), ["op",request.0.rawValue])
            XCTAssertEqual(write[request.0.rawValue] as? Bool,request.1)
        }
        XCTAssertEqual(bridge.report?.music,true)
        XCTAssertEqual(bridge.report?.mic,false)
        XCTAssertEqual(bridge.report?.replies,false)
        XCTAssertFalse(app.requests.contains { ["pause","resume"].contains($0["op"] as? String ?? "") })
    }

    func testNoLightWriteAcrossCancellationManualEditsOrStaleReadback() async throws {
        let app = Lights(), light = MicLight()
        let bridge = LumaBeatBridge(exchange: app.reply)
        light.bind(bridge)
        let target = MicLightAction.Target.source(.mic,true)
        let owner = try XCTUnwrap(light.owner(for: target))
        var outcomes = [MicLight.Delivery]()
        let first = light.enqueueSpeech(target, owner: owner, current: { true }) { outcomes.append($0) }
        let newer = try XCTUnwrap(bridge.change("music", to: true))
        await first.value
        await newer.value
        XCTAssertEqual(outcomes, [.superseded])
        XCTAssertEqual(app.writes.count, 1)
        XCTAssertEqual(app.writes.first?["music"] as? Bool, true)
        app.override = true
        await light.enqueueSpeech(target, owner: owner, current: { true }) { outcomes.append($0) }.value
        XCTAssertEqual(outcomes.last, .unconfirmed)
        XCTAssertEqual(app.writes.count, 2)
        await light.enqueueSpeech(target, owner: owner, before: 1, current: { true }) { outcomes.append($0) }.value
        guard case .notSent = outcomes.last else { return XCTFail("Missing expiry") }
        app.state["available"] = false
        await light.enqueueSpeech(target, owner: owner, current: { true }) { outcomes.append($0) }.value
        guard case .notSent = outcomes.last else { return XCTFail("Missing ownership refusal") }
        XCTAssertEqual(app.writes.count, 2)
    }

    func testVerbFirstLightCommandsOnlyWriteOneSource() async throws {
        let app = Lights(), light = MicLight()
        let bridge = LumaBeatBridge(exchange: app.reply)
        light.bind(bridge)
        let nouns = ["mic":"mic", "microphone":"mic", "Codex":"replies", "Codex voice":"replies",
                     "AI voice":"replies", "voice":"replies", "speaker":"replies", "music":"music", "Spotify":"music"]
        for name in ["Lights Action", "Light Cue", "Mic Light"] {
            for (noun, key) in nouns {
                for verb in ["Start", "Stop", "Mute", "Turn on", "Turn off"] {
                    let words = "\(verb) \(name) \(noun)"
                    let action = try XCTUnwrap(light.actions.first { PhraseList.key($0.words) == PhraseList.key(words) })
                    let desired = verb == "Start" || verb == "Turn on"
                    for other in ["mic","replies","music"] { app.state[other] = other == key ? !desired : true }
                    app.state["active"] = true
                    app.requests = []
                    for _ in 0..<2 {
                        let changed = await light.apply(action.target, requireMic: true)
                        XCTAssertTrue(changed, words)
                    }
                    XCTAssertEqual(app.writes.count, 1, words)
                    XCTAssertEqual(Set(try XCTUnwrap(app.writes.first).keys), ["op", key], words)
                    XCTAssertEqual(app.state[key] as? Bool, desired, words)
                    for other in ["mic","replies","music"] where other != key {
                        XCTAssertEqual(app.state[other] as? Bool, true, words)
                    }
                    XCTAssertFalse(app.requests.contains { ["pause", "resume"].contains($0["op"] as? String ?? "") }, words)
                }
            }
        }
    }

    func testLightsActionPreservesLightCueAndMicLightIntents() throws {
        let forms = MicLightAction.switches
        XCTAssertEqual(Set(forms.map { PhraseList.key($0.words) }).count, forms.count)
        for old in forms where old.words.lowercased().contains("mic light") && !old.words.contains("Codex mic light") {
            for name in ["Lights Action", "Light Cue"] {
                let updated = old.words.replacingOccurrences(of: "mic light", with: name, options: .caseInsensitive)
                XCTAssertEqual(forms.first { $0.words == updated }?.target, old.target, updated)
            }
        }
        XCTAssertEqual(forms.first { $0.words == "Stop Light Cue" }?.target, .pause)
        XCTAssertEqual(forms.first { $0.words == "Start Light Cue Codex" }?.target, .source(.replies, true))
        XCTAssertTrue(try XCTUnwrap(forms.first { $0.words == "Start Light Cue Codex" }).pattern.acceptsSpecificTarget)
        let rooms = ["Codex", "Mic Light studio"].map {
            MicLightRoom(id: UUID(), name: $0, protected: false, available: true)
        }
        let choices = MicLightAction.commands(rooms, reserved: [], shared: true)
        for room in rooms {
            for name in ["Lights Action", "Light Cue", "mic light"] {
                let form = try XCTUnwrap(choices.first { $0.words == "Set \(name) \(room.name)" })
                XCTAssertEqual(form.target, .room(room.id))
                XCTAssertEqual(form.pattern.acceptsSpecificTarget, room.name == "Codex")
            }
        }
    }

    func testCodexLightOnlyChangesTheReplySource() async throws {
        let app = Lights(), light = MicLight()
        for key in ["active", "replies", "mic", "music"] { app.state[key] = true }
        let bridge = LumaBeatBridge(exchange: app.reply)
        light.bind(bridge)
        for words in ["Stop Codex light", "Stop Codex mic light", "Mic Light Voice off", "Mic Light speaker off"] {
            let command = try XCTUnwrap(light.actions.first { $0.words == words })
            XCTAssertEqual(command.target, .source(.replies, false))
            let result = await light.apply(command.target)
            XCTAssertTrue(result)
        }
        XCTAssertEqual(app.writes.count, 1)
        XCTAssertEqual(Set(try XCTUnwrap(app.writes.first).keys), ["op", "replies"])
        XCTAssertEqual(bridge.report?.replies, false)
        for words in ["Start Codex mic light", "Start Codex light", "Mod Mic Voice on"] {
            let command = try XCTUnwrap(light.actions.first { $0.words == words })
            XCTAssertEqual(command.target, .source(.replies, true))
            let result = await light.apply(command.target)
            XCTAssertTrue(result)
        }
        XCTAssertEqual(app.writes.count, 2)
        XCTAssertEqual(Set(try XCTUnwrap(app.writes.last).keys), ["op", "replies"])
        XCTAssertEqual(bridge.report?.replies, true)
        XCTAssertEqual(bridge.report?.music, true)
        XCTAssertEqual(bridge.report?.mic, true)
    }

    func testSpokenLightSwitchesOwnOneSourceIncludingWhenMicIsOff() async throws {
        let app = Lights(), light = MicLight()
        let bridge = LumaBeatBridge(exchange: app.reply)
        light.bind(bridge)
        XCTAssertEqual(Set(light.actions.map(\.words)).count, MicLightAction.switches.count)
        XCTAssertTrue(light.actions.contains { $0.words == "Stop Lights Action AI voice" && $0.target == .source(.replies, false) })
        let paused = ["mic":true, "music":true, "replies":false]
        app.state["paused"] = true
        app.state["resumeSources"] = paused
        let off = await light.apply(.source(.music, false))
        XCTAssertTrue(off)
        XCTAssertTrue(app.writes.isEmpty)
        XCTAssertEqual(app.state["resumeSources"] as? [String:Bool], paused)
        app.state["paused"] = false
        for (phrase, field) in [("Mod Mic Spotify", "music"), ("Mic Light mic", "mic"), ("Mod Mic speaker", "replies")] {
            for _ in 0..<2 {
                let item = try XCTUnwrap(light.actions.first { $0.words == phrase + " on" })
                XCTAssertNotNil(light.owner(for: item.target))
                let changed = await light.apply(item.target)
                XCTAssertTrue(changed)
                XCTAssertEqual(app.writes.last?[field] as? Bool, true)
                XCTAssertEqual(app.writes.last?.count, 2)
            }
        }
        XCTAssertEqual(app.writes.count, 3)
        let stop = await light.apply(.source(.mic, false))
        XCTAssertTrue(stop)
        XCTAssertEqual(bridge.report?.mic, false)
        XCTAssertEqual(bridge.report?.music, true)
        XCTAssertEqual(bridge.report?.replies, true)
        app.state["available"] = false
        let refused = await light.apply(.source(.music, false))
        XCTAssertFalse(refused)
        XCTAssertEqual(app.writes.count, 4)
        XCTAssertEqual(app.state["music"] as? Bool, true)
    }

    func testInterruptedLightsKeepTheirReasonWithoutTurningAnythingOn() async throws {
        let app = Lights(), light = MicLight()
        let bridge = LumaBeatBridge(exchange: app.reply)
        light.bind(bridge)
        // A real interruption leaves every switch off. Only previously active
        // effects paused. A deliberate Stop can retain that same list.
        let reason = "Paused. Lost the Hue connection."
        app.state["status"] = reason
        app.state["source"] = "off"
        app.state["paused"] = true
        app.state["resumeSources"] = ["mic": true, "replies": true, "music": false]
        await bridge.send("status")
        XCTAssertFalse(light.enabled)
        XCTAssertEqual(light.status, reason)
        XCTAssertEqual(bridge.explanation("replies"), reason)
        XCTAssertEqual(bridge.explanation("music"), "Off")
        app.state["resumeSources"] = ["mic": false, "replies": false, "music": true]
        await bridge.send("status")
        XCTAssertEqual(bridge.explanation("music"), reason)
        XCTAssertEqual(light.status, "Off")
        app.state["paused"] = false
        app.state["status"] = "Off"
        await bridge.send("status")
        XCTAssertEqual(bridge.explanation("music"), "Off")
        app.state.removeValue(forKey: "paused")
        app.state.removeValue(forKey: "resumeSources")
        await bridge.send("status")
        XCTAssertEqual(light.status, "Off")
        XCTAssertEqual(bridge.explanation("music"), "Off")
        XCTAssertTrue(app.writes.isEmpty)
        XCTAssertNil(light.active)
    }

    func testSharedLightSwitchesInEitherOrderShowProgressThenFollowTheApp() async throws {
        for order in [["music","mic"], ["mic","music"]] {
            let app = Lights(), light = MicLight()
            let bridge = LumaBeatBridge(exchange: app.reply)
            light.bind(bridge)
            await bridge.send("status")
            let first = try XCTUnwrap(bridge.change(order[0], to:true))
            let second = try XCTUnwrap(bridge.change(order[1], to:true))
            XCTAssertTrue(bridge.loading("mic") && bridge.loading("music"))
            XCTAssertEqual(bridge.explanation("music"),"Turning on…")
            XCTAssertNil(bridge.change("music", to:true))
            await first.value
            await second.value
            XCTAssertTrue(light.enabled && light.shared)
            XCTAssertNil(light.active)
            XCTAssertEqual(bridge.report?.music,true)
            XCTAssertTrue(bridge.pending.isEmpty && bridge.errors.isEmpty)
            XCTAssertEqual(app.writes.map { $0.keys.filter { $0 != "op" }.first! }, order)
            XCTAssertEqual(app.requests.compactMap { $0["op"] as? String }, ["status","set","status","set","status"])
            XCTAssertTrue(app.writes.allSatisfy { $0.count == 2 })
            app.state["musicStatus"] = "waiting"
            app.state["voiceSource"] = "mic"
            await bridge.send("status")
            XCTAssertEqual(bridge.explanation("music"),"Waiting for audio")
            XCTAssertEqual(bridge.explanation("mic"),"Following your mic")
            app.state["musicStatus"] = "held"
            app.state["held"] = true
            await bridge.send("status")
            XCTAssertTrue(bridge.explanation("music").contains("paused"))
            let stopped = await light.apply(.off, requireMic:true)
            XCTAssertTrue(stopped)
            XCTAssertEqual(bridge.report?.music,true)
            XCTAssertFalse(light.enabled)
            XCTAssertEqual(app.writes.last?["mic"] as? Bool,false)
            XCTAssertEqual(app.writes.last?.count,2)
        }
    }

    func testSharedLightRoomAndExternalStopNeverReactivateOrTakeOver() async throws {
        let app = Lights(), light = MicLight()
        let bridge = LumaBeatBridge(exchange: app.reply)
        let good = room("Study"), denied = room("Hall", protected:true)
        app.state["rooms"] = try HControlField.json([good,denied])
        app.state["mic"] = true
        app.state["active"] = true
        light.bind(bridge)
        await light.checkCompanion()
        XCTAssertTrue(light.actions.contains { $0.target == .room(good.id) })
        XCTAssertFalse(light.actions.contains { $0.target == .room(denied.id) })
        let rejected = await light.apply(.room(denied.id), requireMic:true)
        XCTAssertFalse(rejected)
        XCTAssertTrue(app.writes.isEmpty)
        let changed = await light.apply(.room(good.id), requireMic:true)
        XCTAssertTrue(changed)
        XCTAssertEqual(light.selected,.room(good.id))
        XCTAssertEqual(app.writes.count,1)
        XCTAssertEqual(app.writes.first?.count,2)
        XCTAssertNil(app.writes.first?["mic"])
        app.override = true
        let stale = await light.apply(.all, requireMic:true)
        XCTAssertFalse(stale)
        XCTAssertEqual(app.writes.count,1)
        // Stopping the mic removes its room commands. The running companion
        // still owns the explicit source switches, including “Mod Mic mic on”.
        XCTAssertNil(light.owner(for: .room(good.id)))
        XCTAssertNil(light.owner(for: .all))
        XCTAssertEqual(light.actions, MicLightAction.switches)
        XCTAssertNotNil(light.owner(for: .source(.mic, true)))
        await bridge.change("mic",to:true)?.value
        XCTAssertNotNil(bridge.errors["mic"])
        XCTAssertFalse(light.enabled)
        XCTAssertNil(light.active)
        XCTAssertEqual(app.writes.count,2)
    }

    func testLightNegativeLagAndLateCompletionNeverReplay() async throws {
        let app = Lights(), light = MicLight()
        app.state["leadMs"] = -80
        var checks = 0
        let bridge = LumaBeatBridge { bytes, deadline in
            let request = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String:Any])
            if request["op"] as? String == "set" {
                _ = try await app.reply(bytes, deadline)
                throw LumaBeatBridge.Failure.timeout
            }
            if !app.writes.isEmpty {
                checks += 1
                app.state["updating"] = checks == 1
            }
            return try await app.reply(bytes, deadline)
        }
        light.bind(bridge)
        let ok = await light.apply(.source(.mic, true))
        XCTAssertTrue(ok)
        XCTAssertEqual(checks, 2)
        XCTAssertEqual(app.writes.count, 1)
        XCTAssertEqual(Set(try XCTUnwrap(app.writes.first).keys), ["op", "mic"])
        XCTAssertTrue(light.enabled)
        for lag in [-201, -200, -1, 0, 400, 401] {
            app.state["leadMs"] = lag
            let read = await bridge.send("status")
            XCTAssertEqual(read.state, (-200...400).contains(lag) ? .confirmed : .unknown)
        }
        XCTAssertEqual(app.writes.count, 1)
    }

    func testLightTimeoutAndForeignWriterDoNotStartLocalMeterOrReplay() async throws {
        let app = Lights(), light = MicLight()
        let bridge = LumaBeatBridge(exchange: app.reply)
        light.bind(bridge)
        app.error = .timeout
        await bridge.change("music",to:true)?.value
        XCTAssertTrue(bridge.explanation("music").contains("too long"))
        XCTAssertEqual(app.writes.count,1)
        XCTAssertFalse(bridge.loading("music"))
        XCTAssertFalse(light.enabled)
        app.state["available"] = false
        app.state["status"] = "Another controller has the lights"
        await bridge.recheck()
        XCTAssertFalse(bridge.canEnable)
        XCTAssertEqual(bridge.explanation("music"),"Another controller has the lights")
        XCTAssertTrue(light.shared)
        XCTAssertNil(light.active)
        XCTAssertEqual(app.writes.count,1)
        app.state["musicStatus"] = "bogus"
        let bad = await bridge.send("status")
        XCTAssertEqual(bad.state,.unknown)
    }

    func testLumaBeatAbsentAndRefusedCommandsNeverActivateLights() async throws {
        XCTAssertEqual(LumaBeatBridge.location.path, "/Applications/Lights Action.app")
        XCTAssertEqual(LumaBeatBridge.supportedBundles.map(\.path), ["/Applications/Lights Action.app", "/Applications/Lights, Action.app", "/Applications/Light Cue.app", "/Applications/Mic Light.app"])
        XCTAssertEqual(LumaBeatBridge.identifier, "com.ethansk.LumaBeat")
        var calls = 0
        let client = LumaBeatBridge { _,_ in calls += 1; throw LumaBeatBridge.Failure.unavailable }
        let expired = await client.send("set", arguments: ["music":true], before: 0)
        XCTAssertEqual(expired.state,.invalid)
        let malformed = await client.send("set", arguments: ["room":"all the lights"])
        XCTAssertEqual(malformed.state,.invalid)
        let empty = await client.send("set")
        XCTAssertEqual(empty.state,.invalid)
        XCTAssertEqual(calls,0)
        let missing = await client.send("status")
        XCTAssertEqual(missing.state,.unavailable)
        XCTAssertFalse(client.canEnable)
        client.observe(call:"call")
        await Task.yield()
        XCTAssertEqual(calls,1)
    }

    func testLumaBeatMusicSwitchAndCallTransitionsAreIndependent() async throws {
        var issued = [[String:Any]]()
        var response: [String:Any] = ["ok":true,"version":1,"room":"all","status":"Waiting for music","mic":false,
            "music":true,"replies":true,"active":false,"callActive":false,"musicActive":false,"source":"idle",
            "speaking":false,"leadMs":120,"available":true]
        let client = LumaBeatBridge { bytes,_ in
            issued.append(try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String:Any]))
            return try JSONSerialization.data(withJSONObject: response)
        }
        client.observe(call:"never exported")
        let music = await client.send("set", arguments: ["music":true])
        XCTAssertEqual(music.state,.confirmed)
        XCTAssertEqual(issued.first?["music"] as? Bool,true)
        XCTAssertNil(issued.first?["mic"])
        XCTAssertNil(issued.first?["replies"])
        for _ in 0..<8 { await Task.yield() }
        client.observe(call:"never exported")
        client.observe(call:nil)
        for _ in 0..<8 { await Task.yield() }
        XCTAssertEqual(issued.compactMap { $0["active"] as? Bool },[true,false])
        XCTAssertTrue(issued.dropFirst().allSatisfy { Set($0.keys) == ["op","active"] })
        XCTAssertNil(client.report?.musicApps) // Earlier v1 companions still work.
        response.merge(["musicApps": ["com.spotify.client", "com.apple.Music"],
                        "musicApp": "com.apple.Music", "musicAppName": "Music",
                        "musicLamps": 8, "voiceLamps": 4, "voiceSource": "mic",
                        "mic": true, "source": "music", "musicActive": true, "active": true]) { _, new in new }
        let simultaneous = await client.send("status")
        XCTAssertEqual(simultaneous.state, .confirmed)
        let fields = try XCTUnwrap(simultaneous.result as? [String: Any])
        XCTAssertEqual(fields["musicApps"] as? [String], ["com.spotify.client", "com.apple.Music"])
        XCTAssertEqual(fields["musicApp"] as? String, "com.apple.Music")
        XCTAssertEqual(fields["musicAppName"] as? String, "Music")
        XCTAssertEqual(fields["voiceLamps"] as? Int, 4)
        XCTAssertEqual(fields["musicLamps"] as? Int, 8)
        XCTAssertEqual(fields["voiceSource"] as? String, "mic")
        XCTAssertEqual(fields["source"] as? String, "music")
        for (key, bad) in [("musicLamps", -1 as Any), ("voiceSource", "other"), ("musicApps", [23])] {
            let old = response.updateValue(bad, forKey: key)
            let malformed = await client.send("status")
            XCTAssertEqual(malformed.state, .unknown)
            response[key] = old
        }
        response["available"] = false
        let busy = await client.send("status")
        XCTAssertEqual(busy.state,.confirmed)
        XCTAssertFalse(client.canEnable)
        response["speaking"] = true
        let unproved = await client.send("status")
        XCTAssertEqual(unproved.state,.unknown)
        response["speaking"] = false
        let disagreement = await client.send("set", arguments:["music":false])
        XCTAssertEqual(disagreement.state,.unknown)
        XCTAssertNil(client.report)
        let missingRooms = await client.send("rooms")
        XCTAssertEqual(missingRooms.state,.unknown)
        response["rooms"] = [["id":UUID().uuidString,"name":"My room","available":true,"protected":false]]
        let rooms = await client.send("rooms")
        XCTAssertEqual(rooms.state,.confirmed)
        client.disconnected()
        XCTAssertFalse(client.canEnable)
    }

    func testSharedLightsRenderProgressAndWaitingOnSmallHome() async throws {
        let model = try fixture()
        let light = model.micLight, app = Lights()
        var resume: CheckedContinuation<Void,Never>?
        let bridge = LumaBeatBridge { data, deadline in
            if let obj = try JSONSerialization.jsonObject(with: data) as? [String:Any], obj["op"] as? String == "set" {
                await withCheckedContinuation { resume = $0 }
            }
            return try await app.reply(data,deadline)
        }
        light.bind(bridge)
        app.state["mic"] = true
        app.state["active"] = true
        app.state["voiceSource"] = "mic"
        app.state["musicStatus"] = "waiting"
        await bridge.send("status")
        let pending = try XCTUnwrap(bridge.change("music",to:true))
        defer { resume?.resume() }
        for stage in ["loading","waiting"] {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 365, height: 250), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            let view = NSHostingView(rootView: Form {
                Section("Extensions", symbol: "puzzlepiece.extension") {
                    MicLightRow(light: light, model: model, bridge: bridge)
                    MusicLightingRow(bridge: bridge, light: light)
                }
            }.hchatForm().environment(\.colorScheme, stage == "loading" ? .light : .dark))
            window.contentView = view
            for _ in 0..<5 { view.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(16)) }
            XCTAssertFalse(window.isVisible)
            XCTAssertEqual(bridge.explanation("music"),stage == "loading" ? "Turning on…" : "Waiting for audio")
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            if let dir = ProcessInfo.processInfo.environment["HCHAT_COMMAND_SETTINGS_CAPTURE_DIR"] {
                let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("both-lights-"+stage+".png"))
            }
            if stage == "loading" {
                let continuation = try XCTUnwrap(resume)
                resume = nil
                continuation.resume()
                await pending.value
            }
        }
        XCTAssertEqual(app.writes.count,1)
        await model.notificationReplies.shutdown()
    }

    func testLightAndDarkRoomSettingsFitSmallHome() async throws {
        let model = try fixture()
        let active = model.micLight
        active.preview([room("Living room"), room("Bathroom"), room("Hallway", protected: true)])
        XCTAssertTrue(active.canUse(.all))
        XCTAssertFalse(active.canUse(.room(active.rooms[2].id)))
        XCTAssertNil(model.meter.micLightLevel)
        for dark in [false,true] {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 620), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            let view = NSHostingView(rootView: Form {
                Section("Extensions", symbol: "puzzlepiece.extension") {
                    MicLightRow(light: active, model: model, expanded: true)
                }
            }.hchatForm().environment(\.colorScheme, dark ? .dark : .light))
            window.contentView = view
            for _ in 0..<5 { view.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(16)) }
            XCTAssertFalse(window.isVisible)
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertGreaterThan(data.count, 5000)
            if let dir = ProcessInfo.processInfo.environment["HCHAT_COMMAND_SETTINGS_CAPTURE_DIR"] {
                try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("mic-light-\(dark ? "dark" : "light").png"))
            }
        }
        await model.notificationReplies.shutdown()
    }
}
