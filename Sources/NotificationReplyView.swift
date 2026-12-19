// One shared Settings section and native, nonactivating feedback for the app-owned reply session. — GPT-6.1 Sol
import AppKit
import SwiftUI

extension NotificationReplyCoordinator.Readiness {
    var message: String {
        switch self {
        case .ready: return "Ready"
        case .disabled: return "Off"
        case .undocked: return "Waiting for dock"
        case .listeningOff: return "Turn on Listening on Home."
        case .listenerUnavailable: return "Waiting for Hey Computer listening."
        case .voiceActive: return "Available after Codex Voice ends."
        case .voiceUnknown: return "Checking Codex Voice…"
        case .desktopUnavailable: return "Available on your unlocked desktop."
        case .codexUnavailable: return "Couldn't verify Codex."
        }
    }
    var replyAvailability: String { self == .ready ? "Ready for spoken or typed replies." : message }
}

/// The notification controls, in their existing order. Fixed phrases keep their saved
/// alternate spellings; each also owns its cue under the later all-command sound request. — GPT-6.1 Sol
extension NotificationReplyControl {
    var phrase: String {
        switch self {
        case .reply: return NotificationReplyCore.Commands.replyPhrase
        case .end: return NotificationReplyCore.Commands.endReplyPhrase
        case .cancel: return NotificationReplyCore.Commands.cancelReplyPhrase
        case .stop: return NotificationReplyCore.Commands.stopSpeakingPhrase
        case .openChat: return NotificationReplyCore.Commands.openChatPhrase
        }
    }
    // Rows keep the existing names; the caption below shows the configured phrase, as on Home.
    var title: String { phrase }
    var builtIn: [String] {
        switch self {
        case .reply: return NotificationReplyCore.Commands.defaultReplySpellings
        case .end: return NotificationReplyCore.Commands.defaultEndReplySpellings
        case .cancel: return NotificationReplyCore.Commands.defaultCancelReplySpellings
        case .stop: return NotificationReplyCore.Commands.defaultStopSpeakingSpellings
        case .openChat: return NotificationReplyCore.Commands.defaultOpenChatSpellings
        }
    }
    // Existing spelling-button identifiers, kept on the same button inside each gear.
    var identifier: String {
        switch self {
        case .reply: return "notificationReplySpellings"
        case .end: return "notificationEndReplySpellings"
        case .cancel: return "notificationCancelReplySpellings"
        case .stop: return "notificationStopSpeakingSpellings"
        case .openChat: return "notificationOpenChatSpellings"
        }
    }
    var settingsIdentifier: String {
        switch self {
        case .reply: return "notificationReplySettings"
        case .end: return "notificationEndReplySettings"
        case .cancel: return "notificationCancelReplySettings"
        case .stop: return "notificationStopSpeakingSettings"
        case .openChat: return "notificationOpenChatSettings"
        }
    }
    func help(commandSeconds: Double) -> String {
        switch self {
        case .reply: return "Starts your reply. Say it within \(Int(commandSeconds)) seconds after a notification finishes, or when Say Reply appears if speech was skipped. Pauses keep listening."
        case .end: return "Sends your reply to the original chat."
        case .cancel: return "Discards your reply. Nothing is sent."
        case .stop: return "Stops the notification that’s speaking and cancels its reply."
        case .openChat: return "Opens the notification’s original chat and keeps its Reply panel open."
        }
    }
}

struct NotificationReplySettingsSection: View {
    @ObservedObject var settings: NotificationReplySettings
    @Binding var replySpellings: [String]?
    @Binding var endReplySpellings: [String]?
    @Binding var cancelReplySpellings: [String]?
    @Binding var stopSpeakingSpellings: [String]?
    let similar: Bool
    let readiness: () -> NotificationReplyCoordinator.Readiness
    let preview: ((FeedbackSounds.Preview) -> Void)?
    var openChatSpellings: Binding<[String]?> = .constant(nil)
    var rejectionWords: ((NotificationReplyControl) -> Binding<CommandRejectionWords.Entry>)? = nil
    var rejectionLoadValid = true
    var onHome = false
    var manager: GateModel? = nil
    private var availableControls: [NotificationReplyControl] {
        NotificationReplyControl.allCases.filter { manager?.commandAvailability.disabledIDs.contains($0.spellingKey) != true }
    }

    // Both windows present the same reply commands and write through the same bindings. — GPT-6.3 Astra
    static func live(model: GateModel, onHome: Bool = false) -> Self {
        func dictionary(_ control: NotificationReplyControl) -> Binding<[String]?> {
            Binding(get: { model.phraseDictionaries[control.spellingKey] },
                    set: { model.phraseDictionaries[control.spellingKey] = $0 })
        }
        return Self(settings: model.notificationReplies.settings, replySpellings: dictionary(.reply),
                    endReplySpellings: dictionary(.end), cancelReplySpellings: dictionary(.cancel),
                    stopSpeakingSpellings: dictionary(.stop), similar: model.similarPhrases,
                    readiness: { model.notificationReplies.readiness }, preview: model.previewSound,
                    openChatSpellings: dictionary(.openChat),
                    rejectionWords: { control in
                        Binding(get: { model.commandRejectionWords.entry(for: control.spellingKey) },
                                set: { model.setCommandRejectionWords($0, key: control.spellingKey) })
                    }, rejectionLoadValid: model.commandRejectionWords.loadValid, onHome: onHome, manager: model)
    }

    // Owned by the section, which stays in place, rather than by the row it edits.
    @State private var editing: NotificationReplyControl?
    // Ethan asked for settings gears here, like Home: a title with its info button, the phrase
    // underneath and a gear for each control. The spelling count moved into each gear. — Claude Opus 5.5
    var body: some View {
        Group {
            if onHome {
                ExtensionGroup(section: .notifications, manager: manager) {
                    ExtensionLabel(symbol: "bubble.left", title: CommandSection.notifications.title, detail: "Requires Agent Bridge and spoken Codex notifications. Connect power and an external display and turn on listening.")
                } controls: {
                    Toggle("Notification replies", isOn: $settings.enabled).labelsHidden().toggleStyle(.switch)
                        .accessibilityIdentifier("extension.notifications")
                        .help("Allow replies to spoken notifications.")
                } content: {
                    ForEach(availableControls) { row($0) }
                    if manager?.commandAvailability.disabledIDs.contains(NotificationReplyControl.end.spellingKey) == true {
                        Text("Restore End reply to answer by voice.").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text(readiness().replyAvailability).font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else {
                Section("Notification Replies", symbol: "bubble.left.and.bubble.right.fill") {
                    Toggle(isOn: $settings.enabled) {
                        HStack(spacing: 6) {
                            Text("Enabled")
                            CommandInfoButton(title: "Notification Replies", detail: "When on, you can answer a Codex notification by speaking or typing in its Reply panel. Spoken replies use the command microphone and are recognized on this Mac.")
                        }
                    }.accessibilityIdentifier("notificationRepliesEnabled")
                        .help("Answer Codex notifications by speaking or typing in their Reply panel.")
                    ForEach(availableControls) { row($0) }
                    Text(readiness().replyAvailability).foregroundStyle(.secondary).accessibilityIdentifier("notificationReplyReadiness")
                }
            }
        }
        .settingsSheet(item: $editing) { control in
            let spellings = spellingCount(control)
            NotificationReplyControlEditor(control: control, commandSeconds: settings.limits.commandSeconds,
                dictionary: dictionary(control), listed: spellings.listed, unused: spellings.unused, similar: similar,
                validate: { spellingConflict($0, control: control) }, preview: preview,
                rejectionWords: rejectionWords?(control), rejectionLoadValid: rejectionLoadValid)
        }
    }
    private func row(_ control: NotificationReplyControl) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            CommandHeading(title: control.title, detail: control.help(commandSeconds: settings.limits.commandSeconds),
                           pulse: .notification(control), identifier: control.settingsIdentifier, editing: editing != nil) {
                editing = control
            }
            Text(control.phrase)
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(control.rawValue + "NotificationPhrases")
        }
    }
    private func dictionary(_ control: NotificationReplyControl) -> Binding<[String]?> {
        switch control { case .reply: return $replySpellings; case .end: return $endReplySpellings; case .cancel: return $cancelReplySpellings; case .stop: return $stopSpeakingSpellings; case .openChat: return openChatSpellings }
    }
    // The same list the editor opens with, and the entries recognition can't use right now.
    private func spellingCount(_ control: NotificationReplyControl) -> (listed: Int, unused: Int) {
        let listed = dictionary(control).wrappedValue ?? control.builtIn
        let forms = NotificationReplyCore.Commands(replySpellings: replySpellings, endReplySpellings: endReplySpellings,
            cancelReplySpellings: cancelReplySpellings, stopSpeakingSpellings: stopSpeakingSpellings, alternateSpellings: similar, openChatSpellings: openChatSpellings.wrappedValue)
        let used: [[String]] = switch control { case .reply: forms.replyForms; case .end: forms.endReplyForms; case .cancel: forms.cancelReplyForms; case .stop: forms.stopSpeakingForms; case .openChat: forms.openChatForms }
        let main = PhraseMatcher.words(control.phrase).joined(separator: " ")
        let recognized = Set(used.map { $0.joined(separator: " ") }).subtracting([main])
        let unused = similar ? listed.filter { !recognized.contains(PhraseMatcher.words($0).joined(separator: " ")) }.count : 0
        return (listed.count, unused)
    }
    private func spellingConflict(_ entries: [String], control: NotificationReplyControl) -> String? {
        let forms = NotificationReplyCore.Commands(replySpellings: control == .reply ? entries : replySpellings,
            endReplySpellings: control == .end ? entries : endReplySpellings,
            cancelReplySpellings: control == .cancel ? entries : cancelReplySpellings,
            stopSpeakingSpellings: control == .stop ? entries : stopSpeakingSpellings,
            openChatSpellings: control == .openChat ? entries : openChatSpellings.wrappedValue)
        let starts = Set(forms.replyForms), ends = Set(forms.endReplyForms), cancels = Set(forms.cancelReplyForms)
        if forms.hasConflictingFinishes { return NotificationReplyCore.Commands.finishConflict }
        if !starts.isDisjoint(with: ends) || !starts.isDisjoint(with: cancels) || !ends.isDisjoint(with: cancels) {
            return "Reply, End reply and Cancel reply need different spellings."
        }
        let sorted = forms.replyForms.sorted { $0.lexicographicallyPrecedes($1) }
        if zip(sorted, sorted.dropFirst()).contains(where: { $1.starts(with: $0) }) {
            return "One Reply spelling can’t start with another."
        }
        return nil
    }
}

/// One notification control's gear. Its phrase is fixed, so the panel shows it and opens the existing
/// spelling editor, which saves on its own Done. Like Home's phrase panels, Done here only closes. — Claude Opus 5.5
struct NotificationReplyControlEditor: View {
    let control: NotificationReplyControl
    let commandSeconds: Double
    @Binding var dictionary: [String]?
    let listed: Int
    let unused: Int
    let similar: Bool
    let validate: ([String]) -> String?
    let preview: ((FeedbackSounds.Preview) -> Void)?
    var rejectionWords: Binding<CommandRejectionWords.Entry>? = nil
    var rejectionLoadValid = true
    @DismissSettings private var dismiss
    @State private var showingDictionary = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HChatSectionTitle(title: control.title, symbol: "bubble.left.fill")
                Spacer()
                Button("Done", systemImage: "checkmark") { dismiss() }.keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier(control.settingsIdentifier + "Done")
                    .help("Close the settings for this notification command.")
            }
            Text(control.help(commandSeconds: commandSeconds)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            // Same note as Home's phrase panels when Recognition's alternate spellings are off.
            if !similar { Text("Alternate spellings are off in Settings.").font(.caption).foregroundStyle(.secondary) }
            VStack(alignment: .leading, spacing: 8) {
                LabeledContent("Phrase") { Text(control.phrase).textSelection(.enabled) }
                    .accessibilityIdentifier(control.rawValue + "NotificationPhrase")
                SpellingCountButton(count: listed, unused: unused, identifier: control.identifier) { showingDictionary = true }
            }
            .padding(12).hchatWell()
            CommandSoundPicker(control: control.feedbackCommand.rawValue, title: "Sound",
                defaultCue: control.feedbackCommand.cue, preview: preview)
            if let rejectionWords { CommandRejectionWordsEditor(entry: rejectionWords, isValid: rejectionLoadValid) }
            Spacer(minLength: 0)
        }
        .padding(20).settingsDialog(width: 460)
        .settingsSheet(isPresented: $showingDictionary) {
            PhraseDictionaryEditor(slot: nil, phrase: control.phrase, dictionary: $dictionary,
                builtIn: control.builtIn, similar: similar, validate: validate)
        }
    }
}

/// Skydive floats above the usual Reply position. WindowServer supplies visible bounds even for
/// panels omitted from AXWindows, without reading the conversation or activating either app. — GPT-6.3 Astra
enum NotificationReplyPlacement {
    @MainActor static func visibleSkydiveFrames() -> [CGRect] {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.sky.dive")
        let owners = Set(apps.filter { !$0.isHidden && !$0.isTerminated }.map(\.processIdentifier))
        guard !owners.isEmpty, let top = NSScreen.screens.first?.frame.maxY,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]] else { return [] }
        return frames(in: windows, owners: owners, desktopTop: top)
    }

    static func frames(in windows: [[String: Any]], owners: Set<pid_t>, desktopTop: CGFloat) -> [CGRect] {
        windows.compactMap { row in
            guard let pid = row[kCGWindowOwnerPID as String] as? pid_t, owners.contains(pid),
                  row[kCGWindowIsOnscreen as String] as? Bool == true,
                  let layer = row[kCGWindowLayer as String] as? Int, layer >= CGWindowLevelForKey(.overlayWindow),
                  (row[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let data = row[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: data), !bounds.isEmpty else { return nil }
            return CGRect(x: bounds.minX, y: desktopTop - bounds.maxY, width: bounds.width, height: bounds.height)
        }
    }

    /// Move only an overlapping panel. Try right, then left, then below or above on a narrow
    /// display. Ignore Skydive's transparent full-screen drawing layers. — GPT-6.3 Astra
    static func avoidingSkydive(_ preferred: CGRect, in area: CGRect, frames: [CGRect]) -> CGRect {
        let obstacles = frames.filter { $0.intersects(area) && !$0.contains(area) }
        guard obstacles.contains(where: { $0.intersects(preferred) }) else { return preferred }
        let room = area.insetBy(dx: 8, dy: 8)
        func shifted(_ move: (inout CGRect, CGRect) -> Void) -> CGRect? {
            var frame = preferred
            while let obstacle = obstacles.first(where: { $0.intersects(frame) }) {
                move(&frame, obstacle)
                guard room.contains(frame) else { return nil }
            }
            return frame
        }
        let gap: CGFloat = 12
        return shifted { $0.origin.x = $1.maxX + gap }
            ?? shifted { $0.origin.x = $1.minX - gap - preferred.width }
            ?? shifted { $0.origin.y = $1.minY - gap - preferred.height }
            ?? shifted { $0.origin.y = $1.maxY + gap }
            ?? preferred
    }
}

/// Native nonactivating panels accept a first-click drag/cancel, without taking keyboard focus. — GPT-6.1 Sol
@MainActor final class NotificationReplyHUD {
    final class Panel: NSPanel, NSWindowDelegate {
        let host: FirstMouseHost
        var moved: ((NSRect) -> Void)?
        var positioning = false
        var placedFrame: NSRect?
        var dragged = false
        // Ethan asked to click the panel and type a reply when he isn't at his monitors. Only the
        // display he clicked may take keyboard focus, only while the app admits typing, and as a
        // nonactivating panel it never activates H Chat. Main status stays off. — Claude Opus 5.5
        var allowsKey = false
        override var canBecomeKey: Bool { allowsKey }
        override var canBecomeMain: Bool { false }
        /// Redraws the typed reply's outline when this panel gains or loses keyboard focus.
        var keyChanged: (() -> Void)?
        override func becomeKey() { super.becomeKey(); keyChanged?() }
        override func resignKey() { super.resignKey(); keyChanged?() }
        init(content: AnyView) {
            host = FirstMouseHost(rootView: content)
            super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            isFloatingPanel = true; hidesOnDeactivate = false; isReleasedWhenClosed = false
            becomesKeyOnlyIfNeeded = true; level = .statusBar
            collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            ignoresMouseEvents = false; isOpaque = false; backgroundColor = .clear; hasShadow = true
            title = "Notification Reply"; delegate = self
            let material = NSVisualEffectView()
            material.material = .hudWindow; material.blendingMode = .behindWindow; material.state = .active
            material.wantsLayer = true; material.layer?.cornerRadius = 16; material.layer?.masksToBounds = true
            host.autoresizingMask = [.width, .height]; material.addSubview(host); contentView = material
        }
        func windowDidMove(_ notification: Notification) {
            guard !positioning, frame != placedFrame else { return }
            dragged = true
            placedFrame = nil
            moved?(frame)
        }
    }
    final class FirstMouseHost: NSHostingView<AnyView> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
    private(set) var panels: [CGDirectDisplayID: Panel] = [:]
    // Readable so tests can check what the panel actually kept. — Claude Opus 5.5
    private(set) var presentation: NotificationReplyCoordinator.Presentation?
    private var dismissedEvent: UUID?
    // This event's exact reference and last reply words, held only while its panel is up, so an
    // outcome stays readable after the coordinator retires them. Memory only, never saved. — Claude Opus 5.5
    private struct Kept { let event: UUID; var spokenText = ""; var replyText = "" }
    private var kept: Kept?
    private let isPreview: Bool, showsWindows: Bool
    private let defaults: UserDefaults
    private var positions: [String: [Double]]
    var skydiveFrames: @MainActor () -> [CGRect]
    private var obstacles: [CGRect] = []
    private var observers: [NSObjectProtocol] = []
    private var hideTask: Task<Void, Never>?
    var onDismiss: ((UUID) -> Void)?
    // Typed replies. The app admits each request and owns the one draft, its send eligibility and
    // delivery; these only report Ethan's explicit clicks and edits. Off unless set. — Claude Opus 5.5
    var onBeginTyping: ((UUID) -> Void)?
    var onTypedTextChanged: ((UUID, String) -> Void)?
    var onSubmitTyped: ((UUID) -> Void)?
    // Ethan asked to open the chat that sent this notification, including its ending panel.
    // This reports only the displayed event; the coordinator resolves its original chat. — GPT-6.1 Sol
    var onOpenChat: ((UUID) -> Void)?
    /// The display Ethan clicked to type on. Focus never moves to another display by itself.
    private(set) var focusDisplay: CGDirectDisplayID?
    private var focusPending = false
    // Requests sent since the app last published. Cleared on every update, so a double click can't
    // repeat a request the app hasn't answered, and a later click is a new one. No draft is kept here.
    private var beginRequested: UUID?, submitRequested: UUID?, lastTyped: String?
    private final class EditorReference { weak var view: NSTextView?; init(_ view: NSTextView) { self.view = view } }
    private var editors: [CGDirectDisplayID: EditorReference] = [:]
    // The displays each update sizes a panel for: the real screens. Layout tests give the same refresh
    // a short or tall visible area instead; the app never replaces it. — Claude Opus 5.5
    struct Display { let id: CGDirectDisplayID, area: NSRect, key: String, name: String }
    var displays: @MainActor () -> [Display] = {
        NSScreen.screens.compactMap { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map {
                Display(id: $0.uint32Value, area: screen.visibleFrame, key: WindowDisplay.identifier(screen), name: screen.localizedName)
            }
        }
    }
    init(isPreview: Bool = false, defaults: UserDefaults = .standard, showsWindows: Bool = true) {
        self.isPreview = isPreview; self.defaults = defaults; self.showsWindows = showsWindows
        skydiveFrames = { showsWindows ? NotificationReplyPlacement.visibleSkydiveFrames() : [] }
        positions = defaults.dictionary(forKey: "notificationReplyHUDPositions") as? [String: [Double]] ?? [:]
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.presentation != nil else { return }
                self.obstacles = self.skydiveFrames()
                self.refresh()
            }
        })
    }
    deinit { hideTask?.cancel(); observers.forEach { NotificationCenter.default.removeObserver($0) } }
    func show(_ value: NotificationReplyCoordinator.Presentation?) {
        guard var value else { release(); return }
        if value.event == dismissedEvent { return }
        if value.event != presentation?.event {
            dismissedEvent = nil; resetTyping()
            for panel in panels.values { panel.dragged = false }
            // One snapshot shared by all displays and transcript updates for this notification.
            obstacles = skydiveFrames()
        }
        // The first terminal outcome names the actual cause; a later re-cancel cannot replace it.
        // Queued is pending, so it must still reach a warning or confirmed arrival. Only actual
        // arrival replaces a terminal outcome. Found and fixed by GPT-6.1 Sol.
        if let current = presentation, current.event == value.event, Self.isOutcome(current.phase), current.phase != .queued,
           Self.isOutcome(value.phase), value.phase != .delivered { return }
        if kept?.event != value.event { kept = Kept(event: value.event) }
        if value.spokenText.isEmpty { value.spokenText = kept?.spokenText ?? "" } else { kept?.spokenText = value.spokenText }
        // An interrupted, unconfirmed or sent reply keeps the words last shown, so Ethan can see what
        // didn't go. A reply he cancelled doesn't show its discarded words. — Claude Opus 5.5
        // A typed draft Ethan cleared stays cleared, so an ending can't bring back words he deleted. — Claude Opus 5.5
        if !value.replyText.isEmpty || Self.editing(value) { kept?.replyText = value.replyText }
        else if Self.isOutcome(value.phase), !Self.discarded(value.reason) { value.replyText = kept?.replyText ?? "" }
        // Each update is the app's answer to what was asked before it. A click it turned down, or one
        // it no longer offers, can't take focus later. — Claude Opus 5.5
        beginRequested = nil; submitRequested = nil; lastTyped = nil
        // An answered request that did not admit typing consumes the old click, even if another
        // attempt is offered. A later update needs a fresh explicit click. — GPT-6.1 Sol
        if !Self.editing(value) { focusPending = false; focusDisplay = nil }
        hideTask?.cancel(); hideTask = nil; presentation = value
        refresh()
        if let seconds = Self.readSeconds(value) {
            let event = value.event
            hideTask = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
                guard let self, self.presentation?.event == event else { return }
                self.dismissedEvent = event; self.presentation = nil; self.kept = nil; self.refresh()
            }
        }
    }
    func dismissCurrent() {
        guard let event = presentation?.event else { return }
        dismissedEvent = event; presentation = nil; kept = nil; hideTask?.cancel(); hideTask = nil
        refresh(); onDismiss?(event)
    }
    // Dismiss and Shut up belong to their rendered notification, never a replacement.
    // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
    func dismissAction(for value: NotificationReplyCoordinator.Presentation) -> () -> Void {
        let event = value.event
        return { [weak self] in
            guard let self, self.presentation?.event == event else { return }
            self.dismissCurrent()
        }
    }
    /// Hides at once without blocking that event's later updates: preview Hide, close and expiry. — Claude Opus 5.5
    func clear() {
        hideTask?.cancel(); hideTask = nil; presentation = nil; kept = nil
        refresh()
    }
    // The coordinator hides an event as soon as its speaker releases, which used to cut an outcome
    // short. One Ethan must read keeps its own finite timer; anything else hides at once. — Claude Opus 5.5
    private func release() {
        if let current = presentation, Self.lingers(current), hideTask != nil { return }
        clear()
    }
    // Ethan clicked Type reply on this display. Only this display may take focus, once the app admits
    // typing; nothing takes focus before then. — Claude Opus 5.5
    func beginTyping(on display: CGDirectDisplayID) {
        guard let value = presentation, Self.offersTyping(value), beginRequested != value.event else { return }
        beginRequested = value.event; focusDisplay = display; focusPending = true
        onBeginTyping?(value.event)
    }
    /// Reports Ethan's exact edit once. The editor shows only what the app publishes back. An edit is
    /// compared with the last one reported, until the app answers, then with the app's draft.
    func typedTextChanged(_ text: String) {
        guard let value = presentation, Self.editing(value), text != (lastTyped ?? value.replyText) else { return }
        lastTyped = text
        onTypedTextChanged?(value.event, text)
    }
    /// Asks the app to send. Only the app's own field enables it; a click it hasn't answered isn't repeated.
    func submitTyped() {
        commitMarkedText()
        guard let value = presentation, Self.editing(value), value.canSubmitTypedReply, submitRequested != value.event else { return }
        submitRequested = value.event
        onSubmitTyped?(value.event)
    }
    // Bind the rendered event, not whichever notification is current when an old control fires.
    // Navigation never edits, sends, cancels, dismisses or takes keyboard focus here. — GPT-6.1 Sol
    func openChatAction(for value: NotificationReplyCoordinator.Presentation) -> (() -> Void)? {
        guard value.canOpenChat, onOpenChat != nil else { return nil }
        let event = value.event
        return { [weak self] in
            guard let self, let current = self.presentation, current.event == event, current.canOpenChat else { return }
            self.onOpenChat?(event)
        }
    }
    /// Ethan clicked into the editor on this display, so focus moves here and nowhere else.
    func claimFocus(_ display: CGDirectDisplayID) {
        guard let value = presentation, Self.editing(value), let panel = panels[display] else { return }
        focusDisplay = display; focusPending = false
        for (id, other) in panels where id != display { other.allowsKey = false }
        panel.allowsKey = true
        if showsWindows, !panel.isKeyWindow { panel.makeKey() }
        if let editor = editors[display]?.view, editor.window === panel, panel.firstResponder !== editor { panel.makeFirstResponder(editor) }
    }
    private func attach(_ editor: NSTextView, on display: CGDirectDisplayID) {
        if editors[display]?.view !== editor { editors[display] = EditorReference(editor) }
        guard focusPending, display == focusDisplay else { return }
        // The editor joined its window after this update; focus it once it's there.
        Task { [weak self] in self?.focusEditorIfPending() }
    }
    private func focusEditorIfPending() {
        guard focusPending, let value = presentation, Self.editing(value), let id = focusDisplay, let panel = panels[id],
              let editor = editors[id]?.view, editor.window === panel else { return }
        focusPending = false; panel.allowsKey = true
        if showsWindows { panel.makeKey() }
        panel.makeFirstResponder(editor)
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
    }
    // Sending must use the words on screen. Text still being composed with an input method is
    // committed and reported first, so the app's draft includes it. — Claude Opus 5.5
    private func commitMarkedText() {
        for editor in editors.values.compactMap(\.view) where editor.hasMarkedText() {
            editor.unmarkText(); editor.inputContext?.discardMarkedText()
            typedTextChanged(editor.string)
        }
    }
    // A key panel can't hand keyboard focus back to the app Ethan was using. Ordering it out lets the
    // system return focus there without activating H Chat; it shows again in the same place at once.
    private func relinquish(_ panel: Panel) {
        panel.allowsKey = false
        guard panel.isKeyWindow else { return }
        panel.makeFirstResponder(nil)
        if showsWindows { panel.orderOut(nil); panel.orderFrontRegardless() }
    }
    private func resetTyping() {
        focusDisplay = nil; focusPending = false; editors.removeAll()
        beginRequested = nil; submitRequested = nil; lastTyped = nil
    }
    static func isOutcome(_ phase: NotificationReplyCore.Phase) -> Bool {
        [.cancelled, .unavailable, .queued, .delivered].contains(phase)
    }
    // A reply Ethan started, or one that may have been sent.
    static func attempted(_ value: NotificationReplyCoordinator.Presentation) -> Bool {
        value.replyAccepted || value.deliveryCommitted || value.reason == "reply-command-unconfirmed"
    }
    static func lingers(_ value: NotificationReplyCoordinator.Presentation) -> Bool {
        value.phase == .delivered || ([.cancelled, .unavailable].contains(value.phase) && attempted(value))
    }
    /// Three seconds as before; ten for a started reply that was interrupted or may have been sent. — Claude Opus 5.5
    static func readSeconds(_ value: NotificationReplyCoordinator.Presentation) -> Double? {
        switch value.phase {
        case .delivered: return 4
        case .cancelled, .unavailable: return attempted(value) && NotificationReplyHUDContent.warns(value) ? 10 : 3
        default: return nil
        }
    }
    private static func discarded(_ reason: String) -> Bool {
        // A failed confirmation is not an accepted Cancel. Keep its words readable.
        // Found and fixed by GPT-6.1 Sol.
        ["cancel-reply", "user-dismissed"].contains(reason)
    }
    // Typed reply state comes only from the app's fields. The phase check only keeps an editor or a
    // Type reply target out of sending and endings, where the draft is read-only. — Claude Opus 5.5
    private nonisolated static func inputPhase(_ phase: NotificationReplyCore.Phase) -> Bool {
        [.preparing, .announcing, .waiting, .composing].contains(phase)
    }
    nonisolated static func editing(_ value: NotificationReplyCoordinator.Presentation) -> Bool {
        value.typingReply && inputPhase(value.phase)
    }
    nonisolated static func offersTyping(_ value: NotificationReplyCoordinator.Presentation) -> Bool {
        value.canTypeReply && !value.typingReply && inputPhase(value.phase)
    }
    nonisolated static func typingError(_ value: NotificationReplyCoordinator.Presentation) -> String? {
        guard editing(value) || offersTyping(value), let error = value.typingError, !error.isEmpty else { return nil }
        return error
    }
    /// One display at a time: the one Ethan clicked, only while the app admits typing.
    nonisolated static func allowsKey(editing: Bool, display: CGDirectDisplayID, focus: CGDirectDisplayID?) -> Bool {
        editing && display == focus
    }
    private func refresh() {
        guard let presentation else {
            panels.values.forEach { $0.close() }; panels.removeAll(); resetTyping(); return
        }
        let editing = Self.editing(presentation), offersTyping = Self.offersTyping(presentation)
        let openChat = openChatAction(for: presentation)
        // Typed replies share their existing action row; other states reserve one compact row. — GPT-6.1 Sol
        let chatRoom: CGFloat = openChat != nil && !editing ? 30 : 0
        var present: Set<CGDirectDisplayID> = []
        for display in displays() where !isPreview || display.name == "Built-in Retina Display" {
            let id = display.id, key = display.key
            present.insert(id)
            let area = display.area, width = min(480, area.width - 32)
            func textHeight(_ text: String, size: CGFloat, limit: CGFloat, inset: CGFloat = 36) -> CGFloat {
                let bounds = (text as NSString).boundingRect(with: NSSize(width: width - inset, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: NSFont.systemFont(ofSize: size)])
                return min(limit, max(18, ceil(bounds.height)))
            }
            // The fixed 112pt allowed one detail line and none while composing. A longer cause or the
            // composing note now takes its own room, so the reference and words still fit the cap. — Claude Opus 5.5
            let detail = NotificationReplyHUDContent(presentation: presentation).detail
            let detailHeight = detail.isEmpty ? 0 : textHeight(detail, size: 12, limit: 64)
            let errorHeight = Self.typingError(presentation).map { textHeight($0, size: 12, limit: 48, inset: 56) + 6 } ?? 0
            // Typing: header, Reply label, editor, buttons, divider and Notification label. Offering it
            // adds the Type reply target. Either adds an error line when the app sets one. — Claude Opus 5.5
            let detailRoom: CGFloat = detailHeight > 0 ? detailHeight + 6 : 0
            let chrome: CGFloat
            if editing { chrome = 140 + detailRoom + errorHeight }
            else {
                let voice: CGFloat = 112 + (presentation.phase == .composing ? detailRoom : max(0, detailHeight - 18))
                chrome = voice + (offersTyping ? 34 + errorHeight : 0) + chatRoom
            }
            // Typing adds the editor and its buttons below the same reference, so the cap grows a
            // little on a laptop screen instead of squeezing the original notification. — Claude Opus 5.5
            // On a short display 35% couldn't hold that chrome, the editor's two lines and one line of the
            // notification, and the editor shrank to 26pt. Typing may take that much room, never more
            // than the compact cap or the visible screen. Found and fixed by Claude Opus 5.5.
            let typingRoom = editing ? min(chrome + 46 + 18, area.height - 16) : 0
            let cap = editing || offersTyping ? min(256 + chatRoom, max(area.height * 0.35, typingRoom)) : min(208 + chatRoom, area.height * 0.3)
            let textBudget = max(36, cap - chrome)
            // While typing, the editor's two lines come before the notification's share. The notification
            // keeps at least one line and still scrolls through the whole text. — Claude Opus 5.5
            let referenceLimit = min(44, textBudget * 0.45, editing ? max(18, textBudget - 46) : .greatestFiniteMagnitude)
            // The editor grows with the draft from two lines, then scrolls inside its share.
            let editorHeight = min(textBudget - referenceLimit,
                max(46, textHeight(presentation.replyText, size: 14, limit: .greatestFiniteMagnitude, inset: 60) + 12))
            let view = AnyView(NotificationReplyHUDContent(presentation: presentation, isPreview: isPreview,
                referenceHeight: textHeight(presentation.spokenText, size: 13, limit: referenceLimit),
                replyHeight: textHeight(presentation.replyText, size: 14, limit: textBudget - referenceLimit), dismiss: dismissAction(for: presentation),
                editorHeight: editorHeight,
                beginTyping: { [weak self] in self?.beginTyping(on: id) },
                typedTextChanged: { [weak self] in self?.typedTextChanged($0) },
                submitTyped: { [weak self] in self?.submitTyped() },
                claimFocus: { [weak self] in self?.claimFocus(id) },
                attachEditor: { [weak self] in self?.attach($0, on: id) }, openChat: openChat)
                .padding(12).frame(width: width, alignment: .topLeading).hchatPanel(pending: !Self.isOutcome(presentation.phase)))
            let existing = panels[id]
            let panel = existing ?? Panel(content: view)
            panel.host.rootView = view
            let height = min(cap, max(88, panel.host.fittingSize.height))
            let saved = positions[key]
            let x = saved?.count == 2 ? saved![0] : area.midX - width / 2
            let top = saved?.count == 2 ? saved![1] : area.maxY - 20
            let preferred = NSRect(x: min(area.maxX - width - 8, max(area.minX + 8, x)),
                                   y: min(area.maxY - height - 8, max(area.minY + 8, top - height)),
                                   width: width, height: height)
            panel.positioning = true
            let frame = panel.dragged ? preferred : NotificationReplyPlacement.avoidingSkydive(preferred, in: area, frames: obstacles)
            panel.setFrame(frame, display: true)
            panel.placedFrame = panel.frame
            panel.host.frame = panel.contentView?.bounds ?? .zero
            panel.positioning = false
            panel.moved = { [weak self] frame in
                guard let self else { return }
                self.positions[key] = [frame.minX, frame.maxY]
                self.defaults.set(self.positions, forKey: "notificationReplyHUDPositions")
            }
            panels[id] = panel
            if showsWindows { panel.orderFrontRegardless() }
        }
        for id in Array(panels.keys) where !present.contains(id) { panels.removeValue(forKey: id)?.close(); editors[id] = nil }
        // Updates keep every display's draft in step but never move focus. Only the clicked display
        // may be key, and only while typing; when typing ends, focus goes back. — Claude Opus 5.5
        if let focus = focusDisplay, panels[focus] == nil { focusDisplay = nil; focusPending = false }
        for (id, panel) in panels where panel.allowsKey != Self.allowsKey(editing: editing, display: id, focus: focusDisplay) {
            if panel.allowsKey { relinquish(panel) } else { panel.allowsKey = true }
        }
        focusEditorIfPending()
    }
}

// The typed reply editor. It's AppKit, so the panel's own keyboard focus, caret, input methods, undo
// and paste work as in any Mac text field. It shows the app's one draft and reports Ethan's edits;
// it keeps no copy of its own and never sends. — Claude Opus 5.5
final class NotificationReplyTextView: NSTextView {
    var onMouseDown: (() -> Void)?
    var onSubmit: (() -> Void)?
    var focusChanged: (() -> Void)?
    private(set) var isFocused = false
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    // A click asks for focus before the text system places the caret, since this panel can't take
    // focus on its own until Ethan clicks into it.
    override func mouseDown(with event: NSEvent) { onMouseDown?(); super.mouseDown(with: event) }
    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        isFocused = true; focusChanged?(); return true
    }
    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        isFocused = false; focusChanged?(); return true
    }
    // Ethan's typed notification reply sends on Return, with Shift-Return for a new line.
    // Keep input-method confirmation in AppKit and use the same guarded submit as the button.
    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        if (event.keyCode == 36 || event.keyCode == 76), flags.isEmpty, !hasMarkedText() {
            if !event.isARepeat { onSubmit?() }
            return
        }
        super.keyDown(with: event)
    }
    // H Chat isn't the active app while Ethan types here, so its Edit menu may not see these keys.
    // Keep Command-Return as an additional way to use Submit reply.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if flags == .command, event.keyCode == 36 || event.keyCode == 76, !hasMarkedText() {
            if !event.isARepeat { onSubmit?() }
            return true
        }
        if flags == .command {
            switch key {
            case "x": cut(nil); return true
            case "c": copy(nil); return true
            case "v": paste(nil); return true
            case "a": selectAll(nil); return true
            case "z": if undoManager?.canUndo == true { undoManager?.undo() }; return true
            default: break
            }
        }
        if flags == [.command, .shift], key == "z" { if undoManager?.canRedo == true { undoManager?.redo() }; return true }
        return super.performKeyEquivalent(with: event)
    }
}

/// The editor's box: the same fill as the reference blocks, outlined in the accent colour while it has focus.
final class NotificationReplyEditorView: NSView {
    let scroll: NSScrollView
    let textView: NotificationReplyTextView
    var onAttach: ((NSTextView) -> Void)?
    override init(frame frameRect: NSRect) {
        scroll = NSScrollView(); textView = NotificationReplyTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 46))
        super.init(frame: frameRect)
        wantsLayer = true; layer?.cornerRadius = 8; layer?.masksToBounds = true
        textView.isRichText = false; textView.importsGraphics = false; textView.allowsUndo = true
        textView.isEditable = true; textView.isSelectable = true; textView.drawsBackground = false
        textView.font = .systemFont(ofSize: 14); textView.textColor = .labelColor
        textView.typingAttributes = [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.labelColor]
        textView.textContainerInset = NSSize(width: 4, height: 6)
        // Replies often hold commands and code, so quotes and dashes stay as typed.
        textView.isAutomaticQuoteSubstitutionEnabled = false; textView.isAutomaticDashSubstitutionEnabled = false
        textView.isVerticallyResizable = true; textView.isHorizontallyResizable = false; textView.autoresizingMask = [.width]
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.setAccessibilityLabel("Reply"); textView.setAccessibilityIdentifier("notificationReplyEditor")
        textView.focusChanged = { [weak self] in self?.updateOutline() }
        scroll.documentView = textView; scroll.drawsBackground = false; scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        addSubview(scroll); fit()
        updateOutline()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); fit() }
    override func layout() { super.layout(); fit() }
    // The text spans the box's width and at least its height, so a click anywhere in it places the caret.
    private func fit() {
        scroll.frame = bounds
        let size = scroll.contentSize
        textView.minSize = NSSize(width: 0, height: size.height)
        if textView.frame.width != size.width || textView.frame.height < size.height {
            textView.setFrameSize(NSSize(width: size.width, height: max(textView.frame.height, size.height)))
        }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        (window as? NotificationReplyHUD.Panel)?.keyChanged = { [weak self] in self?.updateOutline() }
        if window != nil { onAttach?(textView) }
        updateOutline()
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); updateOutline() }
    func updateOutline() {
        let focused = window?.isKeyWindow == true && textView.isFocused
        layer?.borderWidth = focused ? 2 : 1
        effectiveAppearance.performAsCurrentDrawingAppearance {
            self.layer?.borderColor = (focused ? NSColor.controlAccentColor : NSColor.separatorColor).cgColor
        }
    }
}

private struct NotificationReplyEditor: NSViewRepresentable {
    let text: String
    let changed: (String) -> Void
    let submit: () -> Void
    let claim: () -> Void
    let attach: (NSTextView) -> Void
    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var changed: (String) -> Void = { _ in }
        // Input method text isn't final until it's committed, so only committed edits are reported.
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView, !view.hasMarkedText() else { return }
            changed(view.string)
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NotificationReplyEditorView {
        let view = NotificationReplyEditorView(frame: .zero)
        view.textView.delegate = context.coordinator
        view.textView.string = text
        view.textView.toolTip = "Edit your reply, then use Submit reply to send it to the notification's chat."
        update(view, context: context)
        return view
    }
    func updateNSView(_ view: NotificationReplyEditorView, context: Context) {
        update(view, context: context)
        // The app's draft wins, so every display shows the same words. Setting it doesn't report an
        // edit back. Text mid-composition in an input method is left alone until it's committed.
        let textView = view.textView
        if textView.string != text, !textView.hasMarkedText() {
            let caret = textView.selectedRange().location
            textView.string = text
            textView.undoManager?.removeAllActions()
            let length = (text as NSString).length
            if textView.isFocused { textView.setSelectedRange(NSRange(location: min(caret, length), length: 0)) }
            else { textView.scrollRangeToVisible(NSRange(location: length, length: 0)) }
        }
        if view.window != nil { attach(textView) }
    }
    private func update(_ view: NotificationReplyEditorView, context: Context) {
        context.coordinator.changed = changed
        view.textView.onMouseDown = claim; view.textView.onSubmit = submit; view.onAttach = attach
    }
}

struct NotificationReplyHUDContent: View {
    let presentation: NotificationReplyCoordinator.Presentation
    var isPreview = false
    var referenceHeight: CGFloat = 148
    var replyHeight: CGFloat = 60
    var dismiss: (() -> Void)?
    // Typed reply hooks, set per display by the panel. All off unless set, so existing callers and
    // previews are unchanged. None of them sends anything itself. — Claude Opus 5.5
    var editorHeight: CGFloat = 46
    var beginTyping: (() -> Void)?
    var typedTextChanged: ((String) -> Void)?
    var submitTyped: (() -> Void)?
    var claimFocus: (() -> Void)?
    var attachEditor: ((NSTextView) -> Void)?
    var openChat: (() -> Void)?
    var offersOpenChat: Bool { presentation.canOpenChat && openChat != nil }
    private var editing: Bool { NotificationReplyHUD.editing(presentation) }
    // A concurrent Voice call can offer dismissal without offering Reply or typing.
    // Keep that narrow capability visible instead of promising a nonexistent editor. — GPT-6.1 Sol
    private var dismissalOnly: Bool {
        presentation.phase == .waiting && !presentation.canSayReply && !presentation.canTypeReply && presentation.canSayStopSpeaking
    }
    // Ethan was mid-reply and only saw "Reply cancelled". A pending Reply, End reply or Cancel reply
    // now says it's still being confirmed, and an ending says why, from the reason the session
    // already recorded. A reply that may have gone never says Nothing sent. — Claude Opus 5.5
    var title: String {
        if dismissalOnly { return "Notification" }
        // Continues the Type reply he clicked. — Claude Opus 5.5
        if editing || (!presentation.canSayReply && presentation.phase == .waiting) { return "Type reply" }
        if presentation.confirmingReply { return "Confirming Reply…" }
        if presentation.phase == .composing, let finish = presentation.confirmingFinish { return "Confirming \(finish.phrase)…" }
        if presentation.deliveryCommitted, [.cancelled, .unavailable].contains(presentation.phase) { return "Delivery unconfirmed" }
        return Self.statusTitle(presentation.phase, reason: presentation.reason, replyAccepted: presentation.replyAccepted)
    }
    /// `replyAccepted` nil means the caller doesn't know, as Last command doesn't yet. — Claude Opus 5.5
    static func statusTitle(_ phase: NotificationReplyCore.Phase, reason: String, replyAccepted: Bool? = nil) -> String {
        switch phase {
        case .preparing: return "Preparing reply…"
        case .announcing: return "Notification playing…"
        case .waiting: return "Say Reply"
        case .composing: return "Listening to your reply"
        case .releasing: return "Sending reply…"
        case .queued: return "Reply queued"
        case .delivered: return "Reply sent"
        case .cancelled, .unavailable:
            if unconfirmedDelivery(reason) { return "Delivery unconfirmed" }
            if reason == NotificationReplyOrigin.Failure.duplicateDispatch.rawValue { return "Reply already reserved" }
            if reason == "user-stop-speaking" { return "Stop requested" }
            if reason == "reply-command-unconfirmed" { return "Reply not started" }
            // A Start Voice Phrase heard instead of Reply is Ethan's choice, not an interruption.
            // Found and fixed by Claude Opus 5.5. — Claude Opus 5.5
            if ["no-command", "no-reply-content", "start-voice-command"].contains(reason) { return "No reply" }
            if ["cancel-reply", "user-dismissed"].contains(reason) { return "Reply cancelled" }
            // Anything else stopped it without Ethan asking: interrupted once a reply had started,
            // unavailable before. Unknown keeps the old phase split without saying cancelled.
            if replyOnly.contains(reason) { return "Reply interrupted" }
            if let replyAccepted { return replyAccepted ? "Reply interrupted" : "Reply unavailable" }
            return phase == .cancelled ? "Reply interrupted" : "Reply unavailable"
        }
    }
    // Reasons only a started reply can end with.
    private static let replyOnly: Set<String> = ["end-command-unconfirmed", "cancel-command-unconfirmed", "reply-prefix-revised", "reply-size-limit",
        "reply-limit", "idle-safety-limit", "owner-lost", "relay-start-unconfirmed", "relay-watch-unavailable", "relay-no-longer-owned"]
    static func unconfirmedDelivery(_ reason: String) -> Bool {
        reason == NotificationReplyOrigin.Failure.submissionUnknown.rawValue || reason == "relay-send-unconfirmed"
    }
    /// Endings Ethan chose or expects stay quiet; every other ending is a warning he gets longer to read.
    static func warns(_ value: NotificationReplyCoordinator.Presentation) -> Bool {
        guard [.cancelled, .unavailable].contains(value.phase) else { return false }
        if value.deliveryCommitted { return true }
        return !["user-stop-speaking", "no-command", "no-reply-content", "start-voice-command", "cancel-reply", "user-dismissed"].contains(value.reason)
    }
    var detail: String {
        switch presentation.phase {
        case .preparing: return "Getting the original chat ready."
        case .announcing: return presentation.canSayStopSpeaking ? "Say \(NotificationReplyCore.Commands.stopSpeakingPhrase) to stop speaking." : "Wait for the notification to finish."
        // Saying Reply and pausing don't apply to a typed reply; a paused video still does. — Claude Opus 5.5
        case .waiting:
            if dismissalOnly { return "Say \(NotificationReplyCore.Commands.stopSpeakingPhrase) to dismiss." }
            if presentation.confirmingReply || editing { return "" }
            return presentation.canSayReply ? "Start within \(Int(presentation.commandSeconds)) seconds." : "Click Type reply within \(Int(presentation.commandSeconds)) seconds."
        case .composing:
            if editing { return Self.mediaNote(presentation.media) }
            if presentation.confirmingFinish != nil { return "" }
            return [presentation.manualFinish ? "Pauses keep listening." : "", Self.mediaNote(presentation.media)]
                .filter { !$0.isEmpty }.joined(separator: " ")
        case .releasing: return presentation.deliveryPending || presentation.deliveryCommitted ? "Sending to the original chat." : "Getting ready to send."
        case .queued: return "Waiting for your reply to appear in the original chat."
        case .delivered: return "Saved in the original chat."
        case .cancelled, .unavailable:
            let reason = presentation.reason
            if reason == NotificationReplyOrigin.Failure.duplicateDispatch.rawValue {
                return "This reply was already submitted or reserved. It won't be sent again."
            }
            // Once sending was claimed, H Chat can't say it didn't arrive.
            if presentation.deliveryCommitted || Self.unconfirmedDelivery(reason) { return "Check the original chat. It won't be sent again." }
            if reason == "command-spellings-conflict" { return NotificationReplyCore.Commands.finishConflict + " Edit spellings in Settings." }
            if !presentation.replyAccepted, let readiness = NotificationReplyCoordinator.Readiness(rawValue: reason) {
                switch readiness {
                case .disabled: return "Notification Replies are off."
                case .listenerUnavailable: return "Hey Computer listening isn't ready."
                case .voiceUnknown: return "Couldn't read Codex Voice status."
                default: return readiness.message
                }
            }
            guard let cause = Self.cause(reason) else { return "Nothing sent." }
            return cause + " Nothing sent."
        }
    }
    /// The browser video line, only from a confirmed pause owner. Nothing in this candidate sets one. — Claude Opus 5.5
    static func mediaNote(_ media: NotificationReplyCoordinator.MediaHold) -> String {
        switch media {
        case .none: return ""
        case .paused: return "Browser video paused."
        case .unconfirmed: return "Couldn't confirm the browser video paused."
        }
    }
    /// Plain causes for the reasons sessions already record. An unknown reason shows no cause. — Claude Opus 5.5
    static func cause(_ reason: String) -> String? {
        if let readiness = NotificationReplyCoordinator.Readiness(rawValue: reason) {
            switch readiness {
            case .ready: return nil
            case .disabled: return "Notification Replies were turned off."
            case .undocked: return readiness.message
            case .listeningOff: return "Listening was turned off."
            case .listenerUnavailable: return "Hey Computer listening isn't available."
            case .voiceActive: return "Codex Voice took priority."
            case .voiceUnknown: return "Couldn't read Codex Voice status."
            case .desktopUnavailable: return "Your desktop became unavailable."
            case .codexUnavailable: return "Couldn't verify Codex."
            }
        }
        if let failure = NotificationReplyOrigin.Failure(rawValue: reason) {
            switch failure {
            case .originUnavailable: return "Couldn't verify the original chat."
            case .originStale: return "The original chat changed."
            case .questionClosed: return "The original question is closed."
            case .invalidContent: return "Your reply is empty or too long."
            default: return nil
            }
        }
        switch reason {
        case "recognition-audio-gap": return "Microphone audio was interrupted."
        case "recognition-stalled": return "Speech recognition stopped responding."
        case "recognition-failed": return "Speech recognition failed."
        case "recognition-finalization-failed": return "Speech recognition couldn't finish your words."
        case "listening-stopped": return "Hey Computer stopped listening."
        case "recognition-timing-unavailable": return "Speech recognition didn't return word timing."
        case "finalized-recognition-changed": return "Speech recognition changed words it had confirmed."
        case "reply-prefix-revised": return "Reply detection changed."
        case "reply-size-limit": return "Your reply is too long."
        case "reply-command-unconfirmed": return "Reply wasn't confirmed."
        case "cancel-command-unconfirmed": return "Cancel reply wasn't confirmed."
        case "end-command-unconfirmed": return "End reply wasn't confirmed."
        case "no-reply-content": return "Your reply was empty."
        case "start-voice-command": return "No reply was started."
        case "idle-safety-limit": return "Stopped after a long pause."
        case "reply-limit", "session-limit": return "Your reply reached its time limit."
        case "owner-lost": return "The reply connection expired."
        case "client-cancelled": return "The notification speaker cancelled it."
        case "media-release-before-dispatch": return "The reply connection ended early."
        case "media-release-unconfirmed": return "Notification cleanup wasn't confirmed."
        case "media-release-request-expired": return "The reply request expired."
        case "announcement-not-completed": return "The notification didn't finish playing."
        case "announcement-limit": return "Notification playback timed out."
        case "announcement-not-started": return "Notification playback wasn't confirmed."
        case "announcement-setup-limit": return "The notification took too long to start."
        case "audio-start-stale", "audio-end-stale": return "Notification timing couldn't be verified."
        case "fallback-request-expired": return "The notification request expired."
        case "settings-changed": return "Reply settings changed."
        case "app-closing": return "Hey Computer is closing."
        case "origin-unavailable": return "Couldn't verify the original chat."
        case "origin-watch-unavailable": return "Couldn't watch the original chat."
        case "relay-start-unconfirmed": return "Couldn't start sending."
        case "relay-watch-unavailable": return "Couldn't track sending."
        case "relay-no-longer-owned": return "Reply forwarding stopped."
        default: return nil
        }
    }
    private var symbol: String {
        if dismissalOnly { return "speaker.wave.2" }
        if editing || (!presentation.canSayReply && presentation.phase == .waiting) { return "keyboard" }
        switch presentation.phase {
        case .composing: return "waveform"
        case .delivered: return "checkmark.circle"
        case .cancelled, .unavailable: return Self.warns(presentation) ? "exclamationmark.triangle" : "bubble.left"
        default: return "bubble.left"
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                HStack(spacing: 10) {
                    if !editing && (presentation.confirmingReply || (presentation.phase == .composing && presentation.confirmingFinish != nil))
                        || [.preparing, .announcing, .releasing].contains(presentation.phase) { ProgressView().controlSize(.small) }
                    else { Image(systemName: symbol) }
                    Text((isPreview ? "Preview · " : "") + title).font(.system(size: 15, weight: .semibold, design: .rounded))
                    Spacer(minLength: 0)
                }.overlay(HChatWindowDragArea(reply: true))
                if let dismiss {
                    Button(action: dismiss) { Image(systemName: "xmark").frame(width: 20, height: 20) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(presentation.phase == .preparing || presentation.phase == .announcing || presentation.phase == .waiting || presentation.phase == .composing || (presentation.phase == .releasing && !presentation.deliveryCommitted) ? "Cancel reply" : "Close")
                        .accessibilityIdentifier("dismissNotificationReply")
                        .help((presentation.phase == .preparing || presentation.phase == .announcing || presentation.phase == .waiting || presentation.phase == .composing || (presentation.phase == .releasing && !presentation.deliveryCommitted) ? "Cancel reply. Nothing is sent." : "Close"))
                }
            }
            if !detail.isEmpty { Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            // Ethan types into the same draft the panel shows, labelled like the Notification below it.
            // It takes over the live words' place, so nothing shows the draft twice. — Claude Opus 5.5
            if editing {
                Text("Reply").font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
                NotificationReplyEditor(text: presentation.replyText, changed: { typedTextChanged?($0) },
                    submit: { submitTyped?() }, claim: { claimFocus?() }, attach: { attachEditor?($0) })
                    .frame(height: editorHeight)
                    .hchatWell()
            // The words stay up through sending and any interrupted ending, so Ethan sees what didn't go. — Claude Opus 5.5
            } else if !presentation.replyText.isEmpty {
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(presentation.replyText).font(.system(size: 14))
                                .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                            Color.clear.frame(height: 1).id("reply-end")
                        }
                    }.frame(height: replyHeight).scrollIndicators(.visible)
                        .onAppear { reader.scrollTo("reply-end", anchor: .bottom) }
                        .onChange(of: presentation.replyText) { _, _ in reader.scrollTo("reply-end", anchor: .bottom) }
                }.accessibilityIdentifier("notificationReplyLiveText")
            }
            // A field-shaped target of its own, so typing never starts from a header drag or a scroll
            // of the notification. Nothing takes focus until the app admits it. — Claude Opus 5.5
            if NotificationReplyHUD.offersTyping(presentation) {
                Button { beginTyping?() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "keyboard")
                        Text("Type reply")
                        Spacer(minLength: 0)
                    }.font(.system(size: 13)).foregroundStyle(.secondary)
                        .padding(.horizontal, 8).frame(height: 28).contentShape(Rectangle())
                        .hchatWell()
                }.buttonStyle(.plain).accessibilityIdentifier("notificationReplyTypeReply")
                    .help("Type the reply instead of saying it.")
            }
            if let error = NotificationReplyHUD.typingError(presentation) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle")
                    Text(error).fixedSize(horizontal: false, vertical: true)
                }.font(.system(size: 12)).foregroundStyle(.secondary).accessibilityIdentifier("notificationReplyTypingError")
            }
            if !presentation.spokenText.isEmpty {
                Divider()
                Text("Notification").font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
                ScrollView {
                    Text(presentation.spokenText).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true).padding(.trailing, 6)
                }.frame(height: referenceHeight).scrollIndicators(.visible)
            }
            if !editing && presentation.canSayReply && (presentation.confirmingReply || presentation.phase == .composing) {
                Text(presentation.finishInstructions).font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("notificationReplyControlHint")
            }
            // Cancel ends the whole reply, like the x. Reply only asks; the app decides if it can send. — Claude Opus 5.5
            if editing || offersOpenChat {
                HStack(spacing: 8) {
                    if offersOpenChat {
                        Button("Open chat", systemImage: "bubble.left") { openChat?() }
                            .accessibilityIdentifier("notificationReplyOpenChat")
                            .help("Open this notification’s Codex chat.")
                        if let dismiss {
                            Button(NotificationReplyCore.Commands.stopSpeakingPhrase, systemImage: "speaker.slash", action: dismiss)
                                .accessibilityIdentifier("notificationReplyShutUp")
                                .help(NotificationReplyControl.stop.help(commandSeconds: 0))
                        }
                    }
                    Spacer(minLength: 0)
                    if editing {
                        Button("Cancel", systemImage: "xmark") { dismiss?() }.disabled(dismiss == nil)
                            .accessibilityIdentifier("notificationReplyTypedCancel")
                            .help(dismiss == nil ? "This reply can no longer be cancelled." : "Cancel reply. Nothing is sent.")
                        Button("Submit reply", systemImage: "paperplane") { submitTyped?() }.buttonStyle(.borderedProminent)
                            .disabled(!presentation.canSubmitTypedReply)
                            .accessibilityIdentifier("notificationReplyTypedSubmit")
                            .help(presentation.canSubmitTypedReply ? "Send this reply to the notification’s Codex chat." : (NotificationReplyHUD.typingError(presentation) ?? "Type a reply before sending."))
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain).accessibilityIdentifier("notificationReplyHUD")
    }
}
