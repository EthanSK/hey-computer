// Paint the real H Chat views in the disposable native profile. No window is
// ordered in, no live speech source is enabled and no command is dispatched.
import AppKit
import SwiftUI
import XCTest
@testable import HelloChat

@MainActor final class BrandIdentityIntegrationTests: XCTestCase {
    // Borderless content renders omit the traffic lights. Exercise the real
    // AppKit controls and their hit areas in unopened Home and Settings windows.
    func testHeaderSharesNativeButtonCentreAfterResize() async throws {
        _ = NSApplication.shared
        for dark in [false, true] {
            for settings in [false, true] {
                let window = NSWindow(contentRect: .init(x: -20000, y: -20000, width: 565, height: 480),
                                      styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                                      backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                defer { window.close() }
                window.titleVisibility = .hidden
                window.titlebarAppearsTransparent = true
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                // Use a full version label even when the XCTest host has a shorter version.
                let title = settings ? AppVersion.settingsTitle : "Hey Computer · 1.11.109 (build 1390)"
                let root = Color.clear.modifier(HChatHeaderBar(title: title, settings: settings ? nil : {}))
                    .ignoresSafeArea(.container, edges: .top)
                let host = NSHostingView(rootView: root)
                window.contentView = host
                let frame = try XCTUnwrap(host.superview)
                func waveform(in view: NSView) -> NSView? {
                    if view is WaveformButton.Target { return view }
                    for child in view.subviews {
                        if let button = waveform(in: child) { return button }
                    }
                    return nil
                }
                for width: CGFloat in [565, 380, 720] {
                    window.setFrame(NSRect(x: -20000, y: -20000, width: width, height: 480), display: false)
                    for _ in 0..<5 {
                        frame.layoutSubtreeIfNeeded()
                        try await Task.sleep(nanoseconds: 15_000_000)
                    }
                    XCTAssertFalse(window.isVisible)
                    XCTAssertEqual(window.frame.width, width, accuracy: 0.5)
                    let wave = try XCTUnwrap(waveform(in: host))
                    let waveFrame = wave.convert(wave.bounds, to: nil)
                    func hit(_ rect: NSRect) -> NSView? {
                        frame.hitTest(frame.convert(NSPoint(x: rect.midX, y: rect.midY), from: nil))
                    }
                    XCTAssertTrue(hit(waveFrame) === wave)
                    XCTAssertGreaterThanOrEqual(waveFrame.width, 30)
                    let heading = NSRect(x: 110, y: waveFrame.midY - 1, width: 2, height: 2)
                    XCTAssertTrue(hit(heading) is HChatWindowDragArea.Area)
                    if !settings {
                        let gear = NSRect(x: width - 29, y: waveFrame.midY - 1, width: 2, height: 2)
                        let target = try XCTUnwrap(hit(gear))
                        XCTAssertTrue(target === host || target.isDescendant(of: host))
                        XCTAssertFalse(target is HChatWindowDragArea.Area)
                    }
                    XCTAssertTrue(window.titlebarAppearsTransparent)
                    for kind: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
                        let button = try XCTUnwrap(window.standardWindowButton(kind))
                        let rect = button.convert(button.bounds, to: nil)
                        XCTAssertEqual(rect.midY, waveFrame.midY, accuracy: 0.5)
                        XCTAssertTrue(hit(rect) === button)
                        XCTAssertLessThan(rect.maxX, 78)
                    }
                    if let folder = ProcessInfo.processInfo.environment["HEY_COMPUTER_HEADER_RENDERS"] {
                        let rect = NSRect(x: 0, y: frame.isFlipped ? 0 : frame.bounds.height - 44,
                                          width: width, height: 44)
                        let bitmap = try XCTUnwrap(frame.bitmapImageRepForCachingDisplay(in: rect))
                        frame.cacheDisplay(in: rect, to: bitmap)
                        let file = "\(settings ? "settings" : "home")-\(dark ? "dark" : "light")-\(Int(width)).png"
                        try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                            .write(to: URL(fileURLWithPath: folder).appendingPathComponent(file))
                    }
                }
            }
        }
    }

    func testAccentAndRibbonTextContrast() throws {
        func luminance(_ color: Color) throws -> Double {
            let value = try XCTUnwrap(NSColor(color).usingColorSpace(.sRGB))
            func channel(_ component: CGFloat) -> Double {
                component <= 0.04045 ? component / 12.92 : pow((component + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(value.redComponent) + 0.7152 * channel(value.greenComponent)
                 + 0.0722 * channel(value.blueComponent)
        }
        func check(_ ink: Color, _ background: Color, minimum: Double = 4.5) throws {
            let a = try luminance(ink), b = try luminance(background)
            XCTAssertGreaterThanOrEqual((max(a, b) + 0.05) / (min(a, b) + 0.05), minimum)
        }
        for scheme in [ColorScheme.light, .dark] {
            for contrast in [ColorSchemeContrast.standard, .increased] {
                try check(HChatInk.accent(scheme, contrast), TranscriptionHeading<EmptyView>.fill(scheme, contrast),
                          minimum: contrast == .increased ? 7 : 4.5)
            }
        }
        try check(.white, HChatInk.deep)
        try check(.white, HChatInk.cobalt)
        try check(HChatInk.accent(.light, .standard), HChatInk.paper)
        try check(HChatInk.accent(.dark, .standard), HChatInk.night)
        try check(HChatInk.accent(.light, .increased), HChatInk.paper, minimum: 7)
        try check(HChatInk.accent(.dark, .increased), HChatInk.night, minimum: 7)
    }

    func testWindowsSheetsAndReplyInBothAppearances() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let root = env["HCHAT_CONTROL_FIXTURE_HOME"], root == env["CFFIXED_USER_HOME"],
              FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path == URL(fileURLWithPath: root).resolvingSymlinksInPath().path,
              FileManager.default.fileExists(atPath: root + "/control-fixture-owner")
        else { throw XCTSkip("Use the isolated control profile.") }
        _ = NSApplication.shared
        let model = GateModel(enableSpotifyControl: false, speechModels: SpeechModelLibrary(preview: [.nemotron560: .init(availability: .bundled)]))
        defer { XCTAssertFalse(model.enabled) }
        // Screens shared outside this Mac must never show the user's actual microphone.
        let example = MicrophoneInput(id: 1, uid: "sample", name: "Studio Mic")
        let suite = "HeyComputer.Tour." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let sampleInputs = MicrophoneInputs(defaults: defaults, hardware: .init(devices: { [example] }, systemDefault: { example.id }))
        let original = NSApp.appearance
        let savedTheme = UserDefaults.standard.object(forKey: "darkTheme")
        defer {
            UserDefaults.standard.set(savedTheme, forKey: "darkTheme")
            NSApp.appearance = original
        }
        for dark in [false, true] {
            model.darkTheme = dark
            model.applyTheme()
            let name = dark ? "dark" : "light"
            func render<V: View>(_ root: V, _ id: String, _ width: CGFloat, _ height: CGFloat, scroll: Bool = false) async throws {
                let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: width, height: height),
                                      styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                defer { window.close() }
                let view = NSHostingView(rootView: root)
                window.contentView = view
                func settle() async throws {
                    for _ in 0..<7 {
                        view.layoutSubtreeIfNeeded()
                        try await Task.sleep(nanoseconds: 12_000_000)
                    }
                }
                func paint(_ suffix: String) throws {
                    XCTAssertFalse(window.isVisible)
                    let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                    view.cacheDisplay(in: view.bounds, to: bitmap)
                    XCTAssertGreaterThanOrEqual(bitmap.pixelsWide, Int(width) - 1)
                    func sample(_ x: Int, _ y: Int) throws -> NSColor {
                        try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide * x / Int(width),
                            y: bitmap.pixelsHigh * y / Int(height))?.usingColorSpace(.sRGB))
                    }
                    if id.hasPrefix("title-") {
                        let corner = try sample(12, 12), title = try sample(71, 12)
                        XCTAssertEqual(corner.greenComponent, title.greenComponent, accuracy: 0.02)
                        XCTAssertTrue(dark ? corner.greenComponent < 0.15 : corner.greenComponent > 0.96)
                    }
                    if ["home", "settings", "legend", "reply", "command", "compact"].contains(id) {
                        // The reply text starts at x=12 and can occupy the old sample under a different font or scale.
                        let edge = try sample(id == "reply" ? 9 : 16, Int(height) / 4)
                        XCTAssertTrue(dark ? edge.greenComponent < 0.26 : edge.greenComponent > 0.85, id + " " + name)
                    }
                    if id == "margin" {
                        // Sample well inside the new swept ends on both 1x and
                        // 2x displays. Each half should lighten continuously,
                        // with no step where the middle colour sits. — GPT-6.3 Astra
                        func greenBand(at y: Int) throws -> CGFloat {
                            var total: CGFloat = 0
                            for row in (y - 1)...(y + 1) {
                                for x in 1...3 { total += try sample(x, row).greenComponent }
                            }
                            return total / 9
                        }
                        let heel = try greenBand(at: 58)
                        let middle = try greenBand(at: 175)
                        let tip = try greenBand(at: 292)
                        XCTAssertGreaterThan(middle - heel, 0.05, name)
                        XCTAssertGreaterThan(tip - middle, 0.13, name)
                        for y in 58...292 {
                            let color = try sample(2, y)
                            XCTAssertGreaterThan(color.blueComponent - color.redComponent, 0.32)
                            let (lo, hi, start) = y < 175 ? (heel, middle, 58) : (middle, tip, 175)
                            let expected = lo + (hi - lo) * CGFloat(y - start) / 117
                            XCTAssertEqual(color.greenComponent, expected, accuracy: 0.04, "Unexpected step at \(y) in \(name)")
                        }
                        XCTAssertGreaterThan(try sample(7, 33).greenComponent, 0.94)
                        XCTAssertGreaterThan(try sample(7, 308).greenComponent, 0.94)
                        XCTAssertGreaterThan(try sample(17, 50).greenComponent, 0.94)
                    }
                    if id == "backdrop" {
                        let centre = try sample(150, 144), edge = try sample(4, 388)
                        let shift = centre.greenComponent - edge.greenComponent
                        XCTAssertGreaterThan(shift, 0.025)
                        // Compare the authored gradient in sRGB. AppKit's bitmap may instead use
                        // the host display profile. Allow one rounding step at each sampled end.
                        XCTAssertLessThan(shift, 0.10 + 2.0 / 255, "Unexpected \(name) background shift: \(shift)")
                    }
                    if id == "wave" {
                        // The web renderer uses exactly the same strokes. Confirm a
                        // clear margin, changing heights and the top-to-foot gradient.
                        func ink(_ x: Int, _ y: Int) throws -> NSColor {
                            try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide * x / 460,
                                y: bitmap.pixelsHigh * y / 100)?.usingColorSpace(.sRGB))
                        }
                        // The central bar rests at 60% to leave room for its
                        // own frequency band. Probe both ends inside the ink.
                        let top = try ink(230, 22), foot = try ink(230, 70)
                        XCTAssertGreaterThan(foot.blueComponent, foot.redComponent + 0.35)
                        XCTAssertGreaterThan(try ink(230, 81).greenComponent, 0.9)
                        XCTAssertGreaterThan(top.blueComponent, top.redComponent + 0.35)
                        XCTAssertGreaterThan(top.greenComponent, foot.greenComponent + 0.08)
                        XCTAssertGreaterThan(try ink(10, 18).greenComponent, 0.9)
                        XCTAssertLessThan(try ink(230, 50).greenComponent, 0.6)
                    }
                    let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    XCTAssertGreaterThan(png.count, 1500)
                    if let folder = env["HCHAT_COMMAND_SETTINGS_CAPTURE_DIR"] {
                        try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("identity-\(name)-\(id)\(suffix).png"))
                    }
                }
                try await settle()
                try paint("")
                guard scroll else { return }
                func scrollViews(_ node: NSView) -> [NSScrollView] {
                    (node as? NSScrollView).map { [$0] } ?? node.subviews.flatMap { scrollViews($0) }
                }
                if let container = scrollViews(view).max(by: { $0.bounds.height < $1.bounds.height }),
                   let document = container.documentView, document.bounds.height > container.contentView.bounds.height {
                    let distance = document.bounds.height - container.contentView.bounds.height
                    // Include the recording interval between Sounds and Spotify.
                    let stops = id == "settings" ? [0.46, 0.72, 1.0] : [0.46, 1.0]
                    for portion in stops {
                        container.contentView.scroll(to: CGPoint(x: 0, y: distance * portion))
                        container.reflectScrolledClipView(container.contentView)
                        try await settle()
                        try paint(portion == 1 ? "-end" : portion == 0.72 ? "-recording" : "-middle")
                    }
                }
            }
            try await render(VoiceMargin(trailing: false).background(.white), "margin", 48, 540)
            try await render(HChatBackdrop(), "backdrop", 300, 400)
            try await render(VoiceWave().background(.white), "wave", 460, 100)
            let header = HChatWindowHeader(title: AppVersion.windowTitle, settings: { XCTFail("Display only") })
            try await render(header, "title-small", 380, 42)
            try await render(header, "title-wide", 720, 42)
            try await render(HChatWindowHeader(title: AppVersion.settingsTitle), "title-settings", 560, 42)
            try await render(VStack(spacing: 10) {
                ForEach([1.0, 1.3, 1.8], id: \.self) { zoom in
                    CommandSettingsButton(title: "Play video") { XCTFail("Display only") }
                        .font(.system(size: 13 * zoom))
                        .controlSize(zoom >= 1.3 ? .large : .regular)
                }
            }.frame(width: 76, height: 140).background(dark ? HChatInk.night : HChatInk.paper),
                             "cogs", 76, 140)
            try await render(MainView(model: model, zoom: InterfaceZoom(), updater: AppUpdater()), "home", 474, 650, scroll: true)
            try await render(MainView(model: model, zoom: InterfaceZoom(), updater: AppUpdater()), "compact", 380, 480)
            let zoom = InterfaceZoom()
            let saved = UserDefaults.standard.object(forKey: "interfaceZoom")
            defer { UserDefaults.standard.set(saved, forKey: "interfaceZoom") }
            while zoom.canIncrease { zoom.increase() }
            try await render(MainView(model: model, zoom: zoom, updater: AppUpdater()),
                             "zoom", 565, 759, scroll: true)
            UserDefaults.standard.set(saved, forKey: "interfaceZoom")
            let savedExpansion = UserDefaults.standard.object(forKey: "extensionsExpanded")
            UserDefaults.standard.set(true, forKey: "extensionsExpanded")
            try await render(MainView(model: model, zoom: InterfaceZoom(), updater: AppUpdater()),
                             "extensions", 380, 620, scroll: true)
            UserDefaults.standard.set(savedExpansion, forKey: "extensionsExpanded")
            try await render(SettingsView(model: model, zoom: InterfaceZoom(), updater: AppUpdater()), "settings", 560, 680, scroll: true)
            try await render(CommandPhrasesView(model: model, slots: [.playVideoPhrase]), "command", 530, 580)
            let heading = TranscriptionHeading(playing: true) {
                HStack {
                    Button { XCTFail("Unexpected action") } label: {
                        HStack(spacing: 4) { Text("Legend"); Image(systemName: "chevron.down").font(.caption) }
                    }
                    Button { XCTFail("Unexpected action") } label: { Image(systemName: "arrow.clockwise") }
                }.buttonStyle(.borderless)
            }
            try await render(heading.frame(width: 320), "header", 320, 105)
            try await render(CommandPalette(title: "Play video", hue: .turquoise,
                                            usingDefault: false, select: { _ in XCTFail("Display only") })
                .background(dark ? HChatInk.night : Color.white), "palette", 248, 230)
            let transcription = Form {
                Section {
                    TranscriptionPanel {
                        heading
                    } transcript: {
                        TranscriptPane(segments: ["Show Voice and then play video"], phrase: "Hello Chat",
                            endPhrase: "Bye Chat", similar: true, enabled: true, viewportHeight: 240, scale: 1)
                    }
                    LastCommandRow(message: "Play video", detail: nil, openHistory: { XCTFail("Display only") })
                }
            }.hchatForm()
            try await render(transcription, "speech", 474, 260)
            try await render(VStack(spacing: 0) {
                HChatWindowHeader(title: "Hey Computer", settings: { XCTFail("Display only") })
                transcription
            }, "overview", 474, 380)
            try await render(Form { MacCommands(model: model) }.hchatForm(),
                "commands", 496, 620, scroll: true)
            try await render(Form { CustomCommandsSection(model: model).modifier(CustomCommandEditing(model: model)) }.hchatForm(),
                "custom", 492, 180)
            try await render(Form {
                Section("Listening", symbol: "mic") {
                    MicrophoneSettings(inputs: sampleInputs, editingDisabled: false,
                        setupURL: MicrophoneSettings.recommendedSetupURL,
                        readBattery: false) { XCTFail("Display only") }
                    NativeMeter(meter: model.meter, active: false, renderingAllowed: false)
                }
            }.hchatForm(), "inputs", 480, 210)
            try await render(Form {
                Section("Voice chats", symbol: "phone.fill") {
                    VoiceChatReuseSettingsRows(enabled: .constant(false), pinnedOnly: .constant(true))
                    NewVoiceChoices(choices: .constant(.init()), catalog: {
                        [.init(id: "gpt-6.3", displayName: "GPT-6.3", supportedEfforts: ["medium", "high"],
                               speedTiers: ["fast"], hidden: false)]
                    })
                    VoiceSpeedExplanation()
                }
            }.hchatForm(), "defaults", 492, 355)
            try await render(TranscriptLegend(trials: []), "legend", 360, 260)
            var message = NotificationReplyCoordinator.Presentation(event: UUID(), phase: .announcing,
                reason: "", spokenText: "The export is ready for review.", replyText: "", replyAccepted: false)
            message.canOpenChat = true
            message.canSayStopSpeaking = true
            try await render(NotificationReplyHUDContent(presentation: message, referenceHeight: 42,
                dismiss: { XCTFail("Display only") }, openChat: { XCTFail("Display only") })
                .padding(12).frame(width: 390).hchatPanel(pending: !NotificationReplyHUD.isOutcome(message.phase)), "reply", 390, 200)
        }
        await model.notificationReplies.shutdown()
    }
}
