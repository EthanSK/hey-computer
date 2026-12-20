// Real native views, fixture amplitudes and bounded UI-cost measurements only.
// No capture, recognition, visible window or external app control. — GPT-6.1 Sol
import AppKit
import Darwin
import SwiftUI
import XCTest
@testable import HelloChat

@MainActor final class MicrophoneMeterIntegrationTests: XCTestCase {
    func testExistingDiagnosticsReturnsPassiveMeterTimingWithoutPublishing() async throws {
        guard let home = ProcessInfo.processInfo.environment["HCHAT_CONTROL_FIXTURE_HOME"],
              home == ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path == URL(fileURLWithPath: home).resolvingSymlinksInPath().path,
              FileManager.default.fileExists(atPath: home + "/control-fixture-owner")
        else { throw XCTSkip("Run the isolated control integration fixture.") }
        let model = GateModel(enableSpotifyControl: false)
        let control = HAgentControl(model, zoom: InterfaceZoom(), updater: AppUpdater())
        let now = ProcessInfo.processInfo.systemUptime
        model.meter.show(.init(rmsAmplitude: 0.1, peakAmplitude: 0.2, capturedAt: now - 0.01,
                               windowStartedAt: now - 0.1), now: now)
        let publication = try XCTUnwrap(model.meter.publication)
        model.meter.timing.drawn(publication, at: now + 0.02, foreground: false)
        let display = model.meter.display
        let expected = try JSONSerialization.data(withJSONObject: model.meter.timing.fields, options: .sortedKeys)
        for _ in 0..<2 {
            let request = try HControlRequest(JSONSerialization.data(withJSONObject: ["version": 1, "id": UUID().uuidString,
                "expiresAt": Date().timeIntervalSince1970 + 20, "operation": "diagnostics", "arguments": [:]]))
            let outcome = try await control.handle(request)
            XCTAssertEqual(outcome.state, .confirmed)
            let fields = try XCTUnwrap(outcome.result as? [String: Any])
            let timing = try XCTUnwrap(fields["microphoneMeterTiming"] as? [String: Any])
            XCTAssertEqual(try JSONSerialization.data(withJSONObject: timing, options: .sortedKeys), expected)
            XCTAssertEqual(model.meter.publication?.sequence, publication.sequence)
            XCTAssertEqual(model.meter.display, display)
        }
        // These existing reads own the passive meter fields. Global operation
        // inventory is checked by testLoadedCommandsInventoryAndPrivacy, so an
        // unrelated new command must not invalidate a meter-read witness. — GPT-6.1 Sol
        XCTAssertEqual(control.operations["status"]?.kind, "read")
        XCTAssertEqual(control.operations["diagnostics"]?.kind, "read")
        XCTAssertEqual(control.operations["commands.list"]?.kind, "read")
        XCTAssertNil(control.operations["settings.inputNoiseReductionEnabled"])
        await model.notificationReplies.shutdown()
    }
    private func settle(_ view: NSView) async {
        for _ in 0..<8 { view.layoutSubtreeIfNeeded(); await Task.yield() }
    }
    private func window<V: View>(_ content: V, width: CGFloat = 400, height: CGFloat = 140,
                                 scheme: ColorScheme = .dark) -> (NSWindow, NSHostingView<some View>) {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: .init(x: -20000, y: -20000, width: width, height: height),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        let view = NSHostingView(rootView: content.padding(16).frame(width: width, height: height, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, scheme))
        window.contentView = view
        return (window, view)
    }
    private func capture(_ view: NSView, name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["HCHAT_COMMAND_SETTINGS_CAPTURE_DIR"] else { return }
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }
    func testStartingMeterShowsOnlyNewLevelsAndDoesNotDriveLights() async throws {
        let meter = AudioMeter()
        var effects = 0
        meter.micLightLevel = { _ in effects += 1 }
        let now = ProcessInfo.processInfo.systemUptime
        let input = InputAudioLevel(rmsAmplitude: 0.125, peakAmplitude: 0.2, capturedAt: now)
        let starting = NativeMeter(meter: meter, active: false, starting: true)
        XCTAssertNotEqual(starting, NativeMeter(meter: meter, active: false))
        for live in [false, true] {
            if live { meter.show(input, now: now, duringStartup: true) }
            XCTAssertEqual(meter.display.duringStartup, live)
            XCTAssertEqual(effects, 0)
            let (owned, view) = window(starting, width: 330, scheme: live ? .dark : .light)
            await settle(view)
            try capture(view, name: live ? "loading-with-input" : "loading")
            owned.close()
        }
        meter.show(input, now: now)
        XCTAssertEqual(effects, 1)
        XCTAssertFalse(meter.display.duringStartup)
        meter.reset()
        XCTAssertNil(meter.display.rmsDBFS)
    }

    func testManualOverridesAndReturnToDockCondition() async throws {
        guard Diagnostics.hasControlFixtureEnvironment else { throw XCTSkip("Requires isolated preferences") }
        let defaults = UserDefaults.standard
        let keys = ["automaticListening", "listeningEnabled", "listeningManualOff", "listeningRule"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, saved) { defaults.set(value, forKey: key) } }
        let prefs = ListeningPreferences(defaults: defaults)
        prefs.automatic = true
        prefs.rule = .init(condition: .docked, delay: 120)
        for on in [false, true] {
            prefs.manualEnabled = on
            prefs.manualOff = !on
            let model = GateModel(enableSpotifyControl: false)
            XCTAssertTrue(model.listeningRuleOverridden)
            XCTAssertEqual(model.listeningToggleOn, on)
            for width: CGFloat in [320, 510] {
                let (owned, view) = window(ListeningOverrideNotice(model: model), width: width, scheme: on ? .dark : .light)
                await settle(view)
                try capture(view, name: "manual-\(on)-\(Int(width))")
                owned.close()
            }
            model.followListeningRule()
            XCTAssertFalse(model.listeningRuleOverridden)
            XCTAssertFalse(prefs.manualEnabled || prefs.manualOff)
            XCTAssertTrue(prefs.automatic)
            XCTAssertEqual(prefs.rule.delay, 120)
            XCTAssertEqual(prefs.rule.condition, .docked)
        }
    }

    func testActualNativeMeterStatesAndFrequencyCurveRenderWithoutAudio() async throws {
        let meter = AudioMeter()
        for (name, rms, peak, active, scheme) in [
            ("quiet", 0.015, 0.04, true, ColorScheme.dark),
            ("voice", 0.125, 0.25, true, .light),
            ("hot", 0.94, 1.0, true, .dark),
            ("clip", 0.7, 1.0, true, .light),
            ("silence", 0.0, 0.0, true, .dark),
            ("off", 0.0, 0.0, false, .light)] {
            meter.reset()
            let now = ProcessInfo.processInfo.systemUptime
            meter.show(.init(rmsAmplitude: rms, peakAmplitude: peak, capturedAt: now), now: now)
            let (owned, view) = window(NativeMeter(meter: meter, active: active), width: 360, scheme: scheme)
            await settle(view)
            try capture(view, name: "meter-" + name)
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let blues = (0..<bitmap.pixelsHigh).map { y in
                (0..<bitmap.pixelsWide).compactMap { x -> NSColor? in
                    guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                          c.blueComponent - c.redComponent > 0.45 else { return nil }
                    return c
                }
            }.max { $0.count < $1.count } ?? []
            if rms > 0 {
                let first = try XCTUnwrap(blues.first), last = try XCTUnwrap(blues.last)
                XCTAssertGreaterThan(blues.count, bitmap.pixelsWide / 4)
                XCTAssertGreaterThan(last.greenComponent - first.greenComponent, 0.08)
            } else {
                XCTAssertTrue(blues.isEmpty)
            }
            XCTAssertFalse(owned.isVisible)
            if rms > 0 { XCTAssertEqual(meter.display.rmsDBFS!, 20 * log10(rms), accuracy: 0.00001) }
            owned.close()
        }
        let (owned, view) = window(VoiceClarityResponseView(), width: 360, height: 180)
        await settle(view); try capture(view, name: "clarity-response")
        XCTAssertFalse(owned.isVisible); owned.close()
    }

    // Source-derived old meter: the same ProgressView and old easing, isolated
    // from GateModel just as the old production leaf was. Not a second runtime.
    private final class OldMeter: ObservableObject {
        @Published var level = 0.0
        func show(_ value: Double) { level += (value - level) * (value > level ? 0.65 : 0.45) }
    }
    private struct OldMeterView: View {
        @ObservedObject var meter: OldMeter
        var body: some View {
            ProgressView(value: meter.level).accessibilityLabel("Microphone level")
                .accessibilityValue("\(Int(meter.level * 100)) percent")
        }
    }
    private struct CostHost: View {
        let modern: Bool
        let transcript: Bool
        @ObservedObject var meter: AudioMeter
        @ObservedObject var old: OldMeter
        var body: some View {
            VStack {
                if modern { NativeMeter(meter: meter, active: true) } else { OldMeterView(meter: old) }
                if transcript {
                    TranscriptPane(segments: [String(repeating: "Ordinary fixture words remain selectable. ", count: 25) + "Show voice"],
                        phrase: "Hello Chat", endPhrase: "Bye Chat", similar: true, enabled: true,
                        viewportHeight: 300, scale: 1)
                }
            }
        }
    }
    func testBoundedNativeMeterCadenceWithAndWithoutTranscript() async throws {
        var results: [[String: Any]] = []
        for transcript in [false, true] {
            for interval in [0.1, MicrophoneMeterScale.publicationInterval] {
                let meter = AudioMeter(), old = OldMeter()
                let (owned, view) = window(CostHost(modern: true, transcript: transcript, meter: meter, old: old),
                    height: transcript ? 340 : 140)
                await settle(view)
                let cpuStart = clock(), wallStart = ProcessInfo.processInfo.systemUptime
                let updates = Int((3 / interval).rounded())
                for step in 0..<updates {
                    let amplitude = 0.025 + Double(step % 8) * 0.07
                    let now = ProcessInfo.processInfo.systemUptime
                    meter.show(.init(rmsAmplitude: amplitude, peakAmplitude: amplitude * 1.2, capturedAt: now), now: now)
                    view.layoutSubtreeIfNeeded()
                    try await Task.sleep(for: .seconds(interval))
                }
                let cpu = Double(clock() - cpuStart) / Double(CLOCKS_PER_SEC)
                let wall = ProcessInfo.processInfo.systemUptime - wallStart
                results.append(["interval": interval, "transcriptOpen": transcript, "updates": updates,
                    "wallSeconds": wall, "processCPUSeconds": cpu, "oneCorePercent": 100 * cpu / wall])
                XCTAssertFalse(owned.isVisible); owned.close()
            }
        }
        print("METER_CADENCE_COST " + String(decoding: try JSONSerialization.data(withJSONObject: results), as: UTF8.self))
    }
    func testBoundedTenHertzMeterCostAloneAndWithActualTranscript() async throws {
        var results: [[String: Any]] = []
        for transcript in [false, true] {
            for modern in [false, true] {
                let meter = AudioMeter(), old = OldMeter()
                let (owned, view) = window(CostHost(modern: modern, transcript: transcript, meter: meter, old: old),
                    height: transcript ? 340 : 140)
                await settle(view)
                let cpuStart = clock(), wallStart = ProcessInfo.processInfo.systemUptime
                for step in 0..<30 {
                    let amplitude = 0.025 + Double(step % 8) * 0.07
                    let now = ProcessInfo.processInfo.systemUptime
                    if modern { meter.show(.init(rmsAmplitude: amplitude, peakAmplitude: amplitude * 1.2, capturedAt: now), now: now) }
                    else { old.show(min(1, amplitude * 8)) }
                    view.layoutSubtreeIfNeeded()
                    try await Task.sleep(for: .milliseconds(100))
                }
                let cpu = Double(clock() - cpuStart) / Double(CLOCKS_PER_SEC)
                let wall = ProcessInfo.processInfo.systemUptime - wallStart
                results.append(["meter": modern ? "native-dBFS" : "old-ProgressView", "transcriptOpen": transcript,
                    "updates": 30, "wallSeconds": wall, "processCPUSeconds": cpu, "oneCorePercent": 100 * cpu / wall])
                XCTAssertFalse(owned.isVisible); owned.close()
            }
        }
        if let directory = ProcessInfo.processInfo.environment["HCHAT_COMMAND_SETTINGS_CAPTURE_DIR"] {
            try JSONSerialization.data(withJSONObject: results, options: [.prettyPrinted, .sortedKeys])
                .write(to: URL(fileURLWithPath: directory).deletingLastPathComponent().appendingPathComponent("meter-cost.json"))
        }
        print("METER_COST " + String(decoding: try JSONSerialization.data(withJSONObject: results), as: UTF8.self))
    }
    func testActualTranscriptUpdatesKeepSelectionAndRestyleChangedSettings() async throws {
        let content = "Show voice " + String(repeating: "ordinary fixture words ", count: 90)
        func pane(_ text: String, enabled: Bool = true, phrase: String = "Show voice") -> TranscriptPane {
            TranscriptPane(segments: text.isEmpty ? [] : [text], phrase: phrase, endPhrase: "", similar: false,
                enabled: enabled, viewportHeight: 300, scale: 1, controlPhrases: [])
        }
        let view = NSHostingView(rootView: pane(content))
        let owned = NSWindow(contentRect: .init(x: -20000, y: -20000, width: 400, height: 240),
            styleMask: [.borderless], backing: .buffered, defer: false)
        owned.isReleasedWhenClosed = false; owned.contentView = view
        defer { owned.close() }
        await settle(view)
        func textView(_ node: NSView) -> NSTextView? {
            if let text = node as? NSTextView { return text }
            return node.subviews.lazy.compactMap(textView).first
        }
        let text = try XCTUnwrap(textView(view))
        XCTAssertEqual(text.string, content)
        text.setSelectedRange(.init(location: 12, length: 8))
        let oldStorage = try XCTUnwrap(text.textStorage)
        let oldSelection = text.selectedRange()
        for _ in 0..<15 { view.rootView = pane(content); await settle(view) }
        XCTAssertTrue(text.textStorage === oldStorage)
        XCTAssertEqual(text.selectedRange(), oldSelection)
        XCTAssertEqual(text.string, content)
        view.rootView = pane(content, phrase: "different phrase"); await settle(view)
        XCTAssertEqual(text.string, content)
        XCTAssertEqual(text.selectedRange(), oldSelection)
        XCTAssertEqual(text.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, .labelColor)
        view.rootView = pane("", enabled: true); await settle(view)
        XCTAssertEqual(text.string, "Nothing heard yet")
        view.rootView = pane("", enabled: false); await settle(view)
        XCTAssertEqual(text.string, "Start listening to see what's heard")
        XCTAssertFalse(owned.isVisible)
    }
}
