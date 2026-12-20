// Inert checks for the typed reply panel. They compile only once the app owner adds canTypeReply,
// typingReply, canSubmitTypedReply and typingError to Presentation as defaulted vars. No window is
// shown or ordered in and nothing takes focus: every HUD uses showsWindows false. No app, model,
// microphone, speech or media. Offscreen PNGs only when HCHAT_NOTIFICATION_HUD_CAPTURE_DIR is set.
// Not run by the author; root compiles and runs them. — Claude Opus 5.5
import AppKit
import XCTest
import SwiftUI
@testable import HelloChat

@MainActor final class NotificationReplyTypedUITests: XCTestCase {
    private typealias Presentation = NotificationReplyCoordinator.Presentation
    private let reference = "Codex asks: should the migration keep the old column until the backfill finishes?"
    private let longReference = String(repeating: "The exact original notification stays complete and scrollable. ", count: 40)
    private let longReply = String(repeating: "Keep the old column, backfill in batches, then drop it next release. ", count: 30)

    private func makeHUD(_ name: String) throws -> (NotificationReplyHUD, UserDefaults, String) {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("No native displays for inert layout") }
        let suite = "HChatTypedReply." + name + "." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        return (NotificationReplyHUD(defaults: defaults, showsWindows: false), defaults, suite)
    }
    private func value(_ event: UUID, phase: NotificationReplyCore.Phase = .composing, spoken: String? = nil, reply: String = "",
                       canType: Bool = false, typing: Bool = false, canSubmit: Bool = false, error: String? = nil,
                       media: NotificationReplyCoordinator.MediaHold = .none) -> Presentation {
        var v = Presentation(event: event, phase: phase, reason: "", spokenText: spoken ?? reference, replyText: reply, replyAccepted: true, media: media)
        v.canTypeReply = canType; v.typingReply = typing; v.canSubmitTypedReply = canSubmit; v.typingError = error
        return v
    }
    private func editors(_ panel: NotificationReplyHUD.Panel) -> [NotificationReplyTextView] {
        panel.contentView?.layoutSubtreeIfNeeded()
        func walk(_ view: NSView) -> [NotificationReplyTextView] {
            (view as? NotificationReplyTextView).map { [$0] } ?? view.subviews.flatMap(walk)
        }
        return panel.contentView.map(walk) ?? []
    }
    private func settle() async { for _ in 0..<5 { await Task.yield() } }
    private func assertFits(_ hud: NotificationReplyHUD, _ name: String, file: StaticString = #filePath, line: UInt = #line) throws {
        for panel in hud.panels.values {
            XCTAssertLessThanOrEqual(panel.host.fittingSize.height, panel.frame.height + 1, name + " must not crop", file: file, line: line)
            XCTAssertLessThanOrEqual(panel.frame.height, 256.5, name + " stays compact", file: file, line: line)
            XCTAssertFalse(panel.isVisible, file: file, line: line)
        }
        if let directory = ProcessInfo.processInfo.environment["HCHAT_NOTIFICATION_HUD_CAPTURE_DIR"],
           let view = hud.panels.values.first?.contentView {
            view.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let root = URL(fileURLWithPath: directory)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: root.appendingPathComponent("typed-" + name + ".png"))
        }
    }

    // Existing callers and previews never see a typed control: every new field defaults off.
    func testDefaultsKeepTypingOff() {
        let plain = Presentation(event: UUID(), phase: .composing, reason: "", spokenText: reference)
        XCTAssertFalse(NotificationReplyHUD.editing(plain))
        XCTAssertFalse(NotificationReplyHUD.offersTyping(plain))
        XCTAssertNil(NotificationReplyHUD.typingError(plain))
        XCTAssertEqual(NotificationReplyHUDContent(presentation: plain).title, "Listening to your reply")
        // Sending and endings never show an editor or a target, whatever the fields say.
        for phase in [NotificationReplyCore.Phase.releasing, .queued, .delivered, .cancelled, .unavailable] {
            let v = value(UUID(), phase: phase, canType: true, typing: true, canSubmit: true, error: "x")
            XCTAssertFalse(NotificationReplyHUD.editing(v)); XCTAssertFalse(NotificationReplyHUD.offersTyping(v))
            XCTAssertNil(NotificationReplyHUD.typingError(v))
        }
    }

    func testTitlesDetailAndHintWhileTyping() {
        let event = UUID()
        let typing = NotificationReplyHUDContent(presentation: value(event, typing: true))
        XCTAssertEqual(typing.title, "Type reply")
        XCTAssertEqual(typing.detail, "", "Pauses keep listening doesn't apply to typing")
        XCTAssertEqual(NotificationReplyHUDContent(presentation: value(event, typing: true, media: .paused)).detail, "Browser video paused.")
        XCTAssertEqual(NotificationReplyHUDContent(presentation: value(event, phase: .waiting, typing: true)).detail, "",
                       "No Start within countdown while typing")
        let offered = NotificationReplyHUDContent(presentation: value(event, phase: .waiting, canType: true))
        XCTAssertEqual(offered.title, "Say Reply", "Offering typing doesn't change the voice title")
    }

    // Begin-typing focus gate: nothing can become key before an explicit click AND the app's admission.
    func testBeginTypingTakesNoFocusUntilAdmitted() async throws {
        let (hud, defaults, suite) = try makeHUD("begin"); defer { hud.clear(); defaults.removePersistentDomain(forName: suite) }
        var begins: [UUID] = []
        hud.onBeginTyping = { begins.append($0) }
        let event = UUID()
        hud.show(value(event, canType: true))
        let id = try XCTUnwrap(hud.panels.keys.sorted().first)
        XCTAssertTrue(hud.panels.values.allSatisfy { !$0.allowsKey && !$0.canBecomeKey }, "Offering typing takes no focus")
        hud.beginTyping(on: id); hud.beginTyping(on: id)
        XCTAssertEqual(begins, [event], "A double click before the app answers asks once")
        XCTAssertTrue(hud.panels.values.allSatisfy { !$0.allowsKey }, "A click alone takes no focus")
        hud.show(value(event, canType: true, typing: true, canSubmit: false))
        let panel = try XCTUnwrap(hud.panels[id])
        XCTAssertTrue(panel.allowsKey && panel.canBecomeKey); XCTAssertFalse(panel.canBecomeMain)
        XCTAssertEqual(hud.focusDisplay, id)
        let editor = try XCTUnwrap(editors(panel).first)
        await settle()
        XCTAssertTrue(panel.firstResponder === editor, "The clicked display's editor gets the caret once admitted")
        XCTAssertFalse(panel.isVisible, "Inert: nothing is ordered in")
        for (other, otherPanel) in hud.panels where other != id { XCTAssertFalse(otherPanel.allowsKey) }
        // A click the app turns down can't take focus later without a new click.
        let other = UUID()
        hud.show(value(other, canType: true))
        hud.beginTyping(on: id)
        hud.show(value(other, canType: false, error: "Typing isn't available."))
        hud.show(value(other, typing: true))
        XCTAssertNil(hud.focusDisplay)
        XCTAssertTrue(hud.panels.values.allSatisfy { !$0.allowsKey }, "Admission without a click takes no focus")
        // Without an offer, a click does nothing.
        hud.show(value(UUID()))
        hud.beginTyping(on: id)
        XCTAssertEqual(begins.count, 2)
    }

    // Exact draft callback once; the app's draft wins and setting it never echoes back as an edit.
    func testDraftReportsEachExactEditOnce() throws {
        let (hud, defaults, suite) = try makeHUD("draft"); defer { hud.clear(); defaults.removePersistentDomain(forName: suite) }
        var changes: [String] = []
        let event = UUID()
        hud.onTypedTextChanged = { XCTAssertEqual($0, event); changes.append($1) }
        hud.show(value(event, reply: "Keep", typing: true))
        hud.typedTextChanged("Keep it"); hud.typedTextChanged("Keep it")
        XCTAssertEqual(changes, ["Keep it"], "Each edit reports once")
        hud.typedTextChanged("Keep")
        XCTAssertEqual(changes.count, 2, "An edit back to the draft is still a change from the last report")
        hud.show(value(event, reply: "Keep", typing: true))
        hud.typedTextChanged("Keep")
        XCTAssertEqual(changes.count, 2, "No change from the app's draft, no report")
        // Words that are voice commands stay literal text.
        hud.typedTextChanged("Reply. End reply means nothing here. Cancel reply")
        XCTAssertEqual(changes.last, "Reply. End reply means nothing here. Cancel reply")
        // A real AppKit edit reports exactly once, with the exact string.
        hud.show(value(event, reply: "Ship", typing: true))
        let count = changes.count
        for panel in hud.panels.values { _ = editors(panel) }
        let panel = try XCTUnwrap(hud.panels.values.first)
        let editor = try XCTUnwrap(editors(panel).first)
        XCTAssertEqual(editor.string, "Ship")
        editor.setSelectedRange(NSRange(location: 4, length: 0))
        editor.insertText(" it", replacementRange: NSRange(location: 4, length: 0))
        XCTAssertEqual(changes.count, count + 1); XCTAssertEqual(changes.last, "Ship it")
        // The app publishes its draft: every display shows it and none reports it back.
        hud.show(value(event, reply: "Ship it now", typing: true))
        for panel in hud.panels.values { for editor in editors(panel) { XCTAssertEqual(editor.string, "Ship it now") } }
        XCTAssertEqual(changes.count, count + 1, "A programmatic draft update isn't an edit")
        // Not typing: edits aren't reported.
        hud.show(value(event, phase: .releasing, reply: "Ship it now", typing: true))
        hud.typedTextChanged("late")
        XCTAssertEqual(changes.count, count + 1)
    }

    // Send disabled/allowed only from the app's own field, never from a phase or a non-empty draft.
    func testReplyFollowsAuthoritativeField() throws {
        let (hud, defaults, suite) = try makeHUD("submit"); defer { hud.clear(); defaults.removePersistentDomain(forName: suite) }
        var submits: [UUID] = []
        hud.onSubmitTyped = { submits.append($0) }
        let event = UUID()
        hud.show(value(event, reply: "A full typed answer", typing: true, canSubmit: false))
        hud.submitTyped()
        XCTAssertTrue(submits.isEmpty, "A draft and a composing phase don't enable Reply")
        hud.show(value(event, reply: "A full typed answer", typing: true, canSubmit: true))
        hud.submitTyped(); hud.submitTyped()
        XCTAssertEqual(submits, [event], "A double click before the app answers asks once")
        hud.show(value(event, reply: "A full typed answer", typing: true, canSubmit: true, error: "Couldn't send. Try again."))
        hud.submitTyped()
        XCTAssertEqual(submits.count, 2, "After the app answers, a new click is a new request")
        hud.show(value(event, phase: .releasing, reply: "A full typed answer", typing: true, canSubmit: true))
        hud.submitTyped()
        XCTAssertEqual(submits.count, 2, "Nothing asks to send while sending")
    }

    func testReturnSubmitsTypedReplyAndShiftReturnKeepsNewlines() throws {
        let editor = NotificationReplyTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 80))
        editor.string = "Keep the column"
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        var submits = 0
        editor.onSubmit = { submits += 1 }
        func key(_ code: UInt16 = 36, flags: NSEvent.ModifierFlags = [], repeatKey: Bool = false) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: 0, windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                isARepeat: repeatKey, keyCode: code))
        }
        editor.keyDown(with: try key())
        XCTAssertEqual(submits, 1)
        XCTAssertEqual(editor.string, "Keep the column", "Submit must not insert a newline")
        editor.keyDown(with: try key(repeatKey: true))
        XCTAssertEqual(submits, 1, "Holding Return must not submit again")
        editor.keyDown(with: try key(76, flags: .numericPad))
        XCTAssertEqual(submits, 2, "Keypad Enter submits too")
        editor.keyDown(with: try key(flags: .shift))
        XCTAssertEqual(submits, 2)
        XCTAssertEqual(editor.string, "Keep the column\n", "Shift-Return preserves multiline replies")
        editor.setMarkedText("draft", selectedRange: NSRange(location: 5, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(editor.hasMarkedText())
        editor.keyDown(with: try key())
        XCTAssertEqual(submits, 2, "Return confirming input-method text must not send")
    }

    // Cancel and the x both route to onDismiss for the whole attempt.
    func testCancelRoutesToDismiss() throws {
        let (hud, defaults, suite) = try makeHUD("cancel"); defer { hud.clear(); defaults.removePersistentDomain(forName: suite) }
        var dismissed: [UUID] = [], submits = 0
        hud.onDismiss = { dismissed.append($0) }; hud.onSubmitTyped = { _ in submits += 1 }
        let event = UUID()
        hud.show(value(event, reply: "Never mind", typing: true, canSubmit: true))
        hud.dismissCurrent()   // the Cancel button's and the x's action
        XCTAssertEqual(dismissed, [event]); XCTAssertEqual(submits, 0)
        XCTAssertTrue(hud.panels.isEmpty); XCTAssertNil(hud.focusDisplay)
        hud.show(value(event, reply: "Never mind", typing: true, canSubmit: true))
        XCTAssertTrue(hud.panels.isEmpty, "A cancelled event can't reappear")
    }

    // Only the clicked display may take focus; updates never move it; a click elsewhere does.
    func testFocusStaysOnClickedDisplayAcrossUpdates() async throws {
        XCTAssertTrue(NotificationReplyHUD.allowsKey(editing: true, display: 2, focus: 2))
        XCTAssertFalse(NotificationReplyHUD.allowsKey(editing: true, display: 1, focus: 2))
        XCTAssertFalse(NotificationReplyHUD.allowsKey(editing: false, display: 2, focus: 2))
        XCTAssertFalse(NotificationReplyHUD.allowsKey(editing: true, display: 2, focus: nil))
        let (hud, defaults, suite) = try makeHUD("displays"); defer { hud.clear(); defaults.removePersistentDomain(forName: suite) }
        let event = UUID()
        hud.show(value(event, canType: true))
        let ids = hud.panels.keys.sorted(), clicked = try XCTUnwrap(ids.last)
        hud.beginTyping(on: clicked)
        for words in ["S", "Sh", "Shi", "Ship"] { hud.show(value(event, reply: words, typing: true)) }
        await settle()
        XCTAssertEqual(hud.focusDisplay, clicked)
        for (id, panel) in hud.panels {
            XCTAssertEqual(panel.allowsKey, id == clicked, "Updates keep focus on the clicked display")
            for editor in editors(panel) { XCTAssertEqual(editor.string, "Ship", "Every display shows the one draft") }
        }
        // Typing ends when sending starts.
        hud.show(value(event, phase: .releasing, reply: "Ship", typing: true))
        hud.claimFocus(clicked)
        XCTAssertNil(hud.focusDisplay, "A click can't take focus once typing has ended")
        XCTAssertTrue(hud.panels.values.allSatisfy { !$0.allowsKey }, "Typing ended: focus goes back")
        XCTAssertTrue(hud.panels.values.allSatisfy { editors($0).isEmpty }, "Sending shows the draft read-only")
        guard ids.count > 1 else { return }   // Multi-display part needs a second native display.
        let second = UUID()
        hud.show(value(second, canType: true)); hud.beginTyping(on: ids[0])
        hud.show(value(second, typing: true))
        hud.claimFocus(ids[1])
        XCTAssertEqual(hud.focusDisplay, ids[1])
        for (id, panel) in hud.panels { XCTAssertEqual(panel.allowsKey, id == ids[1]) }
    }

    // A typed draft Ethan cleared stays cleared in an ending; other endings keep the words that didn't go.
    func testClearedTypedDraftStaysCleared() throws {
        let (hud, defaults, suite) = try makeHUD("cleared"); defer { hud.clear(); defaults.removePersistentDomain(forName: suite) }
        let event = UUID()
        hud.show(value(event, reply: "Typed then deleted", typing: true))
        hud.show(value(event, reply: "", typing: true))
        hud.show(Presentation(event: event, phase: .cancelled, reason: "owner-lost", spokenText: "", replyAccepted: true))
        XCTAssertEqual(hud.presentation?.replyText, "")
        XCTAssertEqual(hud.presentation?.spokenText, reference, "The exact reference stays")
    }

    // Queued is pending, while a genuine final cause stays stable. — GPT-6.1 Sol
    func testQueuedCanReachWarningAndFirstTerminalCauseStays() throws {
        let (hud, defaults, suite) = try makeHUD("queued-warning"); defer { hud.clear(); defaults.removePersistentDomain(forName: suite) }
        let event = UUID()
        hud.show(value(event, phase: .queued, reply: "Exact answer"))
        hud.show(Presentation(event: event, phase: .unavailable, reason: "relay-send-unconfirmed", spokenText: reference, deliveryCommitted: true, replyAccepted: true))
        XCTAssertEqual(hud.presentation?.phase, .unavailable)
        XCTAssertEqual(hud.presentation?.reason, "relay-send-unconfirmed")
        XCTAssertEqual(hud.presentation?.replyText, "Exact answer")
        hud.show(Presentation(event: event, phase: .cancelled, reason: "client-cancelled", spokenText: reference))
        XCTAssertEqual(hud.presentation?.reason, "relay-send-unconfirmed")
        hud.show(value(event, phase: .delivered))
        XCTAssertEqual(hud.presentation?.phase, .delivered)
    }
    // A rejected click may leave Type reply offered; it cannot authorize later focus. — GPT-6.1 Sol
    func testRejectedClickIsConsumedWhileOfferRemains() throws {
        let (hud, defaults, suite) = try makeHUD("rejected-offer"); defer { hud.clear(); defaults.removePersistentDomain(forName: suite) }
        let event = UUID()
        hud.show(value(event, phase: .waiting, canType: true))
        let id = try XCTUnwrap(hud.panels.keys.first)
        hud.beginTyping(on: id)
        hud.show(value(event, phase: .waiting, canType: true, error: "Typing isn't available right now."))
        hud.show(value(event, typing: true))
        XCTAssertNil(hud.focusDisplay)
        XCTAssertTrue(hud.panels.values.allSatisfy { !$0.allowsKey })
    }

    // Compatibility rendering only. The coordinator no longer offers typing while undocked. — GPT-6.3 Astra
    func testTypedOnlyOpportunityUsesNoVoicePromise() throws {
        let event = UUID()
        var v = value(event, phase: .waiting, canType: true)
        v.canSayReply = false
        let content = NotificationReplyHUDContent(presentation: v)
        XCTAssertEqual(content.title, "Type reply")
        XCTAssertEqual(content.detail, "Click Type reply within 7 seconds.")
        XCTAssertTrue(NotificationReplyHUD.offersTyping(v))
        let (hud, defaults, suite) = try makeHUD("typed-only"); defer { hud.clear(); defaults.removePersistentDomain(forName: suite) }
        var began = 0
        hud.onBeginTyping = { XCTAssertEqual($0, event); began += 1 }
        hud.show(v)
        XCTAssertTrue(hud.panels.values.allSatisfy { !$0.allowsKey && !$0.isVisible })
        hud.beginTyping(on: try XCTUnwrap(hud.panels.keys.first))
        XCTAssertEqual(began, 1)
        try assertFits(hud, "typed-only-offer")
        v = value(event, typing: true); v.canSayReply = false
        hud.show(v)
        XCTAssertEqual(NotificationReplyHUDContent(presentation: v).title, "Type reply")
        XCTAssertEqual(NotificationReplyHUDContent(presentation: v).detail, "")
        try assertFits(hud, "typed-only-edit")
    }
    func testTypedAvailabilityKeepsSharedSafetyGates() {
        typealias R = NotificationReplyCoordinator.Readiness
        XCTAssertEqual(R.ready.replyAvailability, "Ready for spoken or typed replies.")
        XCTAssertEqual(R.undocked.replyAvailability, "Waiting for dock")
        for blocked in [R.disabled, .listeningOff, .listenerUnavailable, .voiceActive, .voiceUnknown, .desktopUnavailable, .codexUnavailable] {
            XCTAssertEqual(blocked.replyAvailability, blocked.message)
        }
    }

    // Compact laptop layout: short/long original × short/long typed reply, with and without an error and video line.
    private var layoutCases: [(String, Presentation)] {
        [
            ("offer-short", value(UUID(), phase: .waiting, canType: true)),
            ("offer-long-live", value(UUID(), spoken: longReference, reply: longReply, canType: true)),
            ("offer-error", value(UUID(), phase: .waiting, canType: true, error: "Typing isn't available right now.")),
            ("short-empty", value(UUID(), typing: true)),
            ("short-short", value(UUID(), reply: "Keep it.", typing: true, canSubmit: true)),
            ("long-short", value(UUID(), spoken: longReference, reply: "Keep it.", typing: true, canSubmit: true)),
            ("short-long", value(UUID(), reply: longReply, typing: true, canSubmit: true)),
            ("long-long", value(UUID(), spoken: longReference, reply: longReply, typing: true, canSubmit: true)),
            ("long-long-error-video", value(UUID(), spoken: longReference, reply: longReply, typing: true,
                error: "Couldn't send. Check the original chat.", media: .unconfirmed)),
            ("waiting-typing", value(UUID(), phase: .waiting, typing: true)),
            ("announcing-typing", value(UUID(), phase: .announcing, spoken: longReference, typing: true)),
        ]
    }
    func testTypingLayoutFitsCompactly() throws {
        let (hud, defaults, suite) = try makeHUD("layout"); defer { hud.clear(); defaults.removePersistentDomain(forName: suite) }
        for (name, v) in layoutCases {
            hud.show(v)
            try assertFits(hud, name)
            if NotificationReplyHUD.editing(v) {
                for panel in hud.panels.values {
                    let editor = try XCTUnwrap(editors(panel).first, name)
                    XCTAssertEqual(editor.string, v.replyText, name)
                    XCTAssertGreaterThanOrEqual(editor.enclosingScrollView?.frame.height ?? 0, 36, name + " editor keeps two lines")
                }
            }
            hud.clear()
        }
    }

    // The hosted runner's short display (about 672pt visible) capped typing at 35% and left the editor 26pt
    // with a video line and an error. The same refresh gets that short area and a laptop's here, with nothing
    // shown: the editor keeps its full two lines and the panel stays compact on that display. — Claude Opus 5.5
    func testTypingLayoutKeepsTwoLinesOnShortAndLaptopDisplays() throws {
        for (display, area) in [("short", NSRect(x: 0, y: 65, width: 1024, height: 672)), ("laptop", NSRect(x: 0, y: 0, width: 1470, height: 919))] {
            let (hud, defaults, suite) = try makeHUD("layout-" + display); defer { hud.clear(); defaults.removePersistentDomain(forName: suite) }
            hud.displays = { [.init(id: 1, area: area, key: "fixture-" + display, name: "Fixture " + display)] }
            for (name, v) in layoutCases {
                hud.show(v)
                try assertFits(hud, display + "-" + name)
                let panel = try XCTUnwrap(hud.panels[1], name)
                XCTAssertEqual(hud.panels.count, 1, name)
                XCTAssertTrue(area.contains(panel.frame), display + "-" + name + " stays on its display")
                if NotificationReplyHUD.editing(v) {
                    let editor = try XCTUnwrap(editors(panel).first, name)
                    XCTAssertEqual(editor.string, v.replyText, name)
                    XCTAssertGreaterThanOrEqual(editor.enclosingScrollView?.frame.height ?? 0, 46, display + "-" + name + " editor keeps two lines")
                }
                hud.clear()
            }
        }
    }
}
