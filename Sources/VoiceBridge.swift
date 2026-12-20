// Native Codex discovery, shortcut setup and delivery for H Chat's Voice actions.
import AppKit
import ApplicationServices
import CoreAudio
import CoreGraphics
import Carbon.HIToolbox
import Darwin
import Foundation

struct VoiceBridge {
    // Previously restricted to /Applications/ChatGPT.app. Identify Codex by its
    // bundle and reported executable so normal Codex.app installs also work.
    static func isCodexApplication(bundleIdentifier: String?, bundlePath: String?, reportedExecutable: String?, actualExecutable: String?) -> Bool {
        guard bundleIdentifier == "com.openai.codex", let bundlePath,
              let reportedExecutable, let actualExecutable else { return false }
        let reported = URL(fileURLWithPath: reportedExecutable).resolvingSymlinksInPath().path
        let actual = URL(fileURLWithPath: actualExecutable).resolvingSymlinksInPath().path
        let contents = URL(fileURLWithPath: bundlePath).resolvingSymlinksInPath().appendingPathComponent("Contents").path + "/"
        return reported == actual && actual.hasPrefix(contents)
    }
    private static func codexProcess(_ pid: pid_t) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else { return false }
        return isCodexApplication(bundleIdentifier: app.bundleIdentifier, bundlePath: app.bundleURL?.path,
                                  reportedExecutable: app.executableURL?.path, actualExecutable: executable(pid))
    }
    static let muteCommand = "realtimeVoice.toggleMicrophoneMute"
    static let outputMuteCommand = "realtimeVoice.toggleOutputMute"
    // Ethan's "Voice chat hotkey" is the OS-global action. The separate
    // composer.startVoiceMode is labelled "Toggle voice chat"; leave its reset
    // and any custom binding alone rather than assigning our start key to it.
    static let startCommand = "realtimeVoice"
    static let endCommand = "realtimeVoice.endCall"
    static let privateMuteKey = "Command+Control+Option+Shift+F16"
    static let bindingsURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/keybindings.json")
    private static let activationURL = AppPaths.support.appendingPathComponent("voice-shortcut-activation.json")

    static func currentApplication() -> NSRunningApplication? {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex")
            .filter { !$0.isTerminated && codexProcess($0.processIdentifier) }
        return apps.count == 1 ? apps[0] : nil
    }

    @discardableResult static func prepareShortcuts() throws -> [String] {
        let setup = VoiceShortcutConfiguration()
        let added = try setup.ensureDefaults()
        if !added.isEmpty, let app = currentApplication(), let launchedAt = app.launchDate {
            let keys = try setup.read().filter { added.contains($0["command"] as? String ?? "") }
            let bindings = Dictionary(uniqueKeysWithValues: keys.compactMap { entry -> (String, String)? in
                guard let command = entry["command"] as? String, let key = entry["key"] as? String else { return nil }
                return (command, key)
            })
            var receipt = (try? JSONDecoder().decode(VoiceShortcutActivation.self, from: Data(contentsOf: activationURL)))
                ?? VoiceShortcutActivation(pid: app.processIdentifier, launchedAt: launchedAt, bindings: [:])
            if receipt.pid != app.processIdentifier || receipt.launchedAt != launchedAt {
                receipt = VoiceShortcutActivation(pid: app.processIdentifier, launchedAt: launchedAt, bindings: [:])
            }
            receipt.bindings.merge(bindings) { _, new in new }
            try FileManager.default.createDirectory(at: activationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(receipt).write(to: activationURL, options: .atomic)
        }
        return added
    }

    static func shortcutSetupMessage(command: String? = nil) -> String? {
        guard let app = currentApplication(), let launchedAt = app.launchDate,
              let receipt = try? JSONDecoder().decode(VoiceShortcutActivation.self, from: Data(contentsOf: activationURL)),
              let bindings = try? VoiceShortcutConfiguration().read(),
              receipt.requiresRestart(pid: app.processIdentifier, launchedAt: launchedAt,
                                      current: bindings.filter { command == nil || $0["command"] as? String == command }) else { return nil }
        return "Voice shortcuts saved. Restart Codex to apply them."
    }

    // Reused by native chat navigation; one verified bundle lookup for both paths. — GPT-6.1 Sol
    static func applicationURL() throws -> URL {
        guard let url = currentApplication()?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.codex"),
              Bundle(url: url)?.bundleIdentifier == "com.openai.codex" else {
            throw BridgeError.message("Install Codex, then try again.")
        }
        return url
    }

    // Shared native deep-link navigation, previously ShowVoiceCommand.openThread. — GPT-6.1 Sol
    // Preserve the original function-value signature used by existing Voice callers. — GPT-6.1 Sol
    @MainActor static func openChat(_ pid: Int32?, _ link: URL) async -> Bool {
        await openChat(pid, link, activate: true)
    }
    @MainActor static func openChat(_ pid: Int32?, _ link: URL, activate: Bool) async -> Bool {
        await openChat(pid, link, activate: activate, beforeOpen: { true }, didOpen: {})
    }
    // The existing navigation, with action-time speech permission and a first-
    // effect receipt for bounded confirmation after the app accepts the link.
    // Original callers keep their function-value signatures above. — GPT-6.1 Sol
    @MainActor static func openChat(_ pid: Int32?, _ link: URL, activate: Bool,
                                   beforeOpen: () -> Bool, didOpen: () -> Void) async -> Bool {
        await openChat(pid, link, activate: activate, beforeOpen: beforeOpen, didOpen: didOpen,
                       stillValid: { true }, beforeFocus: nil, accessibilityValid: nil)
    }
    // R6: the same route with post-send guards. Kept as a separate overload with no defaults, so
    // the five-argument function value above (CodexChatSpeed passes `VoiceBridge.openChat` as
    // `open:`) keeps its exact type. `stillValid` is checked once macOS returns and guards every
    // later focus write, so a cancelled request, changed process or newer human input can't bring
    // Codex forward through AppKit or AX after the link was sent. — Claude Opus 5.5
    @MainActor static func openChat(_ pid: Int32?, _ link: URL, activate: Bool,
                                   beforeOpen: () -> Bool, didOpen: () -> Void,
                                   stillValid: @escaping () -> Bool,
                                   beforeFocus: (() async -> Bool)?,
                                   accessibilityValid: (@Sendable () -> Bool)?) async -> Bool {
        guard DesktopSessionState.current == .interactive, !Task.isCancelled,
              let url = try? applicationURL() else { return false }
        if let pid, currentApplication()?.processIdentifier != pid { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = activate
        configuration.createsNewApplicationInstance = false
        do {
            guard beforeOpen() else { return false }
            let opened = try await NSWorkspace.shared.open([link], withApplicationAt: url, configuration: configuration)
            guard opened.bundleIdentifier == "com.openai.codex", !opened.isTerminated,
                  opened.bundleURL == url, pid == nil || opened.processIdentifier == pid,
                  !Task.isCancelled, DesktopSessionState.current == .interactive else { return false }
            didOpen()
            // The owned relay wake URL is a background route, not a request to bring Codex forward. — GPT-6.1 Sol
            if !activate { return true }
            guard stillValid() else { return false }
            // R6: the caller's guarded session read after Workspace returns
            // and before any focus write; stillValid again after that await. — Claude Opus 5.5
            if let beforeFocus { guard await beforeFocus(), stillValid() else { return false } }
            let foreground = await AppActivation.request(pid: opened.processIdentifier,
                bundleID: "com.openai.codex", url: url, requireFrontmost: true, stillValid: stillValid,
                accessibilityValid: accessibilityValid, allowAccessibility: false)
            Diagnostics.shared.record("voice.chat.navigation", numbers: ["target_pid": Double(opened.processIdentifier)],
                                      info: ["frontmost": String(foreground)])
            return foreground
        } catch { return false }
    }

    @MainActor static func launchCodex() async throws {
        // Set defaults before launch so this new Codex process can register them.
        try prepareShortcuts()
        // Closing Codex's last window can leave its process running. Send the
        // normal reopen request in that case too; never create a second instance.
        let url = try applicationURL()
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = false
        configuration.activates = true
        let app: NSRunningApplication = try await withCheckedThrowingContinuation { continuation in
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { app, error in
                if let error { continuation.resume(throwing: error) }
                else if let app { continuation.resume(returning: app) }
                else { continuation.resume(throwing: BridgeError.message("Codex didn't open. Try again.")) }
            }
        }
        // A previous process can exit while Launch Services is handling its
        // reopen request. Let the readiness coordinator observe that exit and
        // make one fresh launch rather than failing on the stale process.
        if app.isTerminated || currentApplication() == nil { return }
        guard codexProcess(app.processIdentifier) else {
            throw BridgeError.message("Couldn't identify the active Codex window.")
        }
    }

    static func snapshot(readMicrophone: Bool = true, maximumDepth: Int = 96, requireEnd: Bool = false, readOutput: Bool = false,
                         readCallAudioState: Bool = false,
                         observeCallElements: (([AXUIElement]) -> Void)? = nil,
                         observeAudioElements: (([AXUIElement]) -> Void)? = nil) -> VoiceSnapshot {
        let candidates = NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex")
        let applications = candidates
            .filter { !$0.isTerminated && codexProcess($0.processIdentifier) }
        let app = applications.count == 1 ? applications[0] : nil
        let pids = inputPIDs()
        let voice = app?.bundleURL.map { bundle in pids.contains { executable($0)?.hasPrefix(bundle.path + "/Contents/") == true } } ?? false
        let recorder = pids.contains { executable($0)?.hasPrefix("/Applications/AgentFlow.app/Contents/") == true }
        var controls = (readMicrophone || readOutput || readCallAudioState) ? voiceControls(app?.processIdentifier, requireEnd: requireEnd, maximumDepth: maximumDepth, requireOutput: readOutput || readCallAudioState,
            requireUniqueEnd: readCallAudioState) : Controls()
        observeCallElements?(controls.watchElements + [controls.end, controls.microphoneButton, controls.outputButton].compactMap { $0 })
        observeAudioElements?([controls.microphoneButton, controls.outputButton].compactMap { $0 })
        if readCallAudioState, !controls.complete || controls.ambiguousEnd || controls.ambiguousAudio || controls.end == nil || controls.microphone == nil || controls.outputMuted == nil {
            controls.microphone = nil; controls.outputMuted = nil
        }
        if app == nil { controls.failure = "application_lookup:\(candidates.count)/\(applications.count)" }
        return VoiceSnapshot(pid: app?.processIdentifier, inputRunning: voice, recorderRunning: recorder,
                             microphone: controls.microphone, outputMuted: controls.outputMuted, accessibilityAllowed: AXIsProcessTrusted(), endControlAvailable: controls.end != nil,
                             controlsComplete: controls.complete, scanNodes: controls.nodes, scanTimeouts: controls.timeouts, scanDepth: controls.depth, scanFailure: controls.failure,
                             applicationReady: app?.isFinishedLaunching == true
                                && (controls.windowReady || controls.microphone != nil || controls.end != nil || controls.outputMuted != nil),
                             applicationLaunching: app.map { !$0.isFinishedLaunching } ?? false,
                             applicationHasWindow: controls.hasWindow,
                             applicationHasWebContent: controls.webContentReady,
                             applicationAbsent: candidates.isEmpty,
                             applicationWindowStateKnown: controls.windowStateKnown)
    }

    // Passive, one-shot reads only. No AXPress, focus/activation writes or pointer automation.
    static func microphoneState(_ pid: pid_t?) -> MicrophoneState? {
        voiceControls(pid).microphone
    }

    // Waking an existing muted call uses the same native microphone shortcut
    // as the explicit mute phrases. AXPress did not work in the live desktop.
    static func pressUnmute(pid: pid_t, record: ((String, [String: Double], [String: String]) -> Void)? = nil) throws {
        guard codexProcess(pid) else { throw BridgeError.message("Codex closed while opening chat.") }
        let controls = voiceControls(pid)
        if controls.microphone == .listening { return }
        guard controls.microphone == .muted else {
            throw BridgeError.message("Couldn't unmute chat. Use the microphone in Codex.")
        }
        try post(command: muteCommand, pid: pid, record: record)
    }

    // Exact native end actions from the installed Codex Voice presentations.
    // An explicit End action is idempotent; a start/toggle shortcut is not.
    static func isEndVoiceLabel(_ label: String) -> Bool {
        ["end voice", "end voice chat", "stop voice chat"].contains(label.lowercased().trimmingCharacters(in: .whitespacesAndNewlines))
    }
    private static func postEnd(pid: pid_t, record: ((String, [String: Double], [String: String]) -> Void)?, control: String) throws {
        // The required dedicated End binding is configured by post. Never use
        // the start/stop toggle as a substitute for an unassigned End command.
        try post(command: endCommand, pid: pid, record: record)
        record?("voice.end.shortcut_sent", [:], ["control": control, "command": endCommand])
    }
    // Send the user's explicit stop only after finding a current native Voice
    // control in the live window tree. Detached Electron AX objects can still
    // report enabled/visible/End after a call closes, so never cache them.
    // AXPress can acknowledge without invoking Electron's button handler.
    // Send the dedicated End shortcut only after revalidating an active control.
    enum EndEvidence { case active, inactive, replaced, unavailable }

    // The first native read must identify Voice. After activation, a replaced AX node may
    // fall back only to an unchanged unique native call identity, never process audio. — GPT-6.1 Sol
    //
    // Findings 7 (GPT-6.2 Astra, root-qualified 8 December 2026): a spoken End passes `request`
    // (its scheduler permission plus its occurrence's call binding) and `identity` (a fresh read of
    // the current call's identity, nil when it can't be identified). Then:
    //   • no call at the first read → the occurrence is bound to “no call”, so a later count of the
    //     same phrase can never end a call that appeared afterwards;
    //   • an active call → it must be the call this occurrence's first step saw (the first step binds
    //     it), checked BEFORE activating Codex;
    //   • the permission is checked before activation and claimed (check + clear expiry under one
    //     lock) immediately before the End shortcut. Cancellation or expiry during the native reads
    //     or the 0.2 s activation therefore sends nothing.
    // request == nil (button, menu, App Shortcut, Agent Control, cleanup) keeps the exact previous
    // behaviour. The within-invocation sameCall check is unchanged. — Claude Opus 5.5
    // Finding 7 residual (8 December 2026; original finding GPT-6.2 Astra, this retry edge found by
    // GPT-6.1 Sol): the guard for a spoken End's one automatic confirmation retry. It runs after the
    // End control has been found, immediately before the AXPress (pressEnd's `beforePress`), and
    // admits the press only when:
    //   • the occurrence still owns its permission. The first End claimed it, so expiry no longer
    //     applies, but cancellation (a newer command, Stop, reset) still refuses;
    //   • the occurrence is bound to one positively identified call, and the call present now has
    //     exactly that identity. An unbound, “no call” or unidentified occurrence, an unreadable
    //     identity (nil), or a replacement call all refuse.
    // `identity` must be the same source the original End was bound with (live:
    // VoiceCallMembership.identity). Throws SpokenCallReplaced or CancellationError; changes
    // nothing. — Claude Opus 5.5
    static func admitEndRetry(_ request: SpokenEndRequest, identity: () -> String?) throws {
        guard let permission = request.permission else { throw CancellationError() }
        try permission.check()
        guard case .call = request.binding.state, request.binding.admit(identity()) else { throw SpokenCallReplaced() }
    }

    static func revalidateEnd(initial: EndEvidence, activate: () throws -> Void, read: () -> EndEvidence,
                              sameCall: (() -> Bool)?, request: SpokenEndRequest? = nil, identity: (() -> String?)? = nil,
                              send: (EndEvidence) throws -> Void) throws -> Bool {
        if initial == .inactive { request?.binding.observeAbsent(); return false }
        guard initial == .active else { throw BridgeError.message("Couldn't find Voice controls in Codex.") }
        if let request {
            // The spoken occurrence may act only on its own call; refuse a replacement before
            // touching Codex. A nil permission means the scheduler already retired this step.
            guard request.binding.admit(identity?()) else { throw SpokenCallReplaced() }
            guard let permission = request.permission else { throw CancellationError() }
            try permission.check()
        }
        try activate()
        let current = read()
        if current == .inactive { return false }
        if let sameCall, !sameCall() { throw BridgeError.message("Voice changed while ending the call. Try again.") }
        guard current == .active || (current == .replaced && sameCall != nil) else {
            throw BridgeError.message("Couldn't find Voice controls in Codex.")
        }
        // The real first effect: claim the spoken permission at the send itself. — Claude Opus 5.5
        if let request {
            guard let permission = request.permission else { throw CancellationError() }
            try permission.claimDispatch()
        }
        try send(current)
        return true
    }

    // `request`/`identity` are a spoken End's occurrence ownership; see revalidateEnd. — Claude Opus 5.5
    static func requestActiveEnd(verifyCall: (() -> Bool)? = nil, request: SpokenEndRequest? = nil, identity: (() -> String?)? = nil,
                                 record: ((String, [String: Double], [String: String]) -> Void)? = nil) throws -> pid_t? {
        guard AXIsProcessTrusted() else { throw BridgeError.message("Allow Accessibility for Hey Mac, then try again.") }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex")
            .filter { !$0.isTerminated && codexProcess($0.processIdentifier) }
        // No Codex process is “no call”: bind a spoken occurrence to that, too. — Claude Opus 5.5
        guard !apps.isEmpty else { request?.binding.observeAbsent(); return nil }
        guard apps.count == 1 else { throw BridgeError.message("Couldn't identify the active Codex window.") }
        let app = apps[0], pid = app.processIdentifier
        func currentVoice() -> EndEvidence {
            let controls = voiceControls(pid, requireEnd: true)
            record?("voice.end.controls_checked", ["nodes": Double(controls.nodes), "timeouts": Double(controls.timeouts)],
                    ["complete": String(controls.complete), "failure": controls.failure])
            if let found = controls.end, usableEnd(found, pid: pid) { return .active }
            // Some live Voice presentations expose only their microphone.
            // That fresh native control identifies the current call too; End
            // never depends on which call HelloChat originally started.
            if let microphone = controls.microphoneButton, usableMicrophone(microphone, pid: pid) { return .active }
            if !controls.complete { return controls.failure == "attribute:AXRole:-25204" ? .replaced : .unavailable }
            return .inactive
        }
        let sent = try revalidateEnd(initial: currentVoice(), activate: {
            guard currentApplication()?.processIdentifier == pid else { throw BridgeError.message("Codex closed while ending Voice.") }
            if Thread.isMainThread { app.activate(options: []) }
            else { _ = DispatchQueue.main.sync { app.activate(options: []) } }
            Thread.sleep(forTimeInterval: 0.2) // Preserve the existing native End activation timing.
        }, read: currentVoice, sameCall: verifyCall, request: request, identity: identity, send: { evidence in
            try postEnd(pid: pid, record: record, control: evidence == .replaced ? "same_call_after_AX_replacement" : "fresh_tree")
        })
        guard sent else { return nil }
        return pid
    }
    private static func usableEnd(_ element: AXUIElement, pid: pid_t) -> Bool {
        AXUIElementSetMessagingTimeout(element, 0.04)
        var owner: pid_t = 0
        guard AXUIElementGetPid(element, &owner) == .success, owner == pid,
              attribute(kAXRoleAttribute, element) as? String == kAXButtonRole,
              attribute(kAXEnabledAttribute, element) as? Bool != false,
              attribute("AXHidden", element) as? Bool != true else { return false }
        return [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute]
            .contains { (attribute($0, element) as? String).map(isEndVoiceLabel) == true }
    }
    private static func usableMicrophone(_ element: AXUIElement, pid: pid_t) -> Bool {
        AXUIElementSetMessagingTimeout(element, 0.04)
        var owner: pid_t = 0
        guard AXUIElementGetPid(element, &owner) == .success, owner == pid,
              isVoiceControlRole(attribute(kAXRoleAttribute, element) as? String),
              attribute(kAXEnabledAttribute, element) as? Bool != false,
              attribute("AXHidden", element) as? Bool != true else { return false }
        return [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute]
            .contains { (attribute($0, element) as? String).flatMap(MicrophoneState.accessibilityLabel) != nil }
    }
    static func endCall(pid: pid_t, record: ((String, [String: Double], [String: String]) -> Void)? = nil) throws {
        let controls = voiceControls(pid, requireEnd: true)
        guard let button = controls.end else { throw BridgeError.message("Couldn't find End Voice in Codex.") }
        AXUIElementSetMessagingTimeout(button, 0.04)
        let enabled = attribute(kAXEnabledAttribute, button) as? Bool
        let hidden = attribute("AXHidden", button) as? Bool
        let info = ["label": controls.endLabel ?? "unknown", "enabled": enabled.map { String($0) } ?? "unknown", "hidden": hidden.map { String($0) } ?? "unknown"]
        record?("voice.end.toggle.requested", ["pid": Double(pid)], info)
        guard usableEnd(button, pid: pid) else { throw BridgeError.message("Couldn't confirm Codex Voice. Check Voice in Codex.") }
        try postEnd(pid: pid, record: record, control: "fresh")
    }
    // A retry must never send the start/stop toggle a second time. A stale
    // End button may fail or do nothing, but cannot open a new Voice call.
    static func pressEnd(pid: pid_t, requireUniqueEnd: Bool = false, beforePress: () throws -> Void = {}) throws {
        let controls = voiceControls(pid, requireEnd: true, requireUniqueEnd: requireUniqueEnd)
        guard (!requireUniqueEnd || controls.complete && !controls.ambiguousEnd),
              let button = controls.end, usableEnd(button, pid: pid) else {
            throw BridgeError.message("Couldn't find End Voice in Codex.")
        }
        try beforePress()
        guard AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else {
            throw BridgeError.message("Couldn't confirm Codex Voice. Check Voice in Codex.")
        }
    }
    struct Controls {
        var watchElements: [AXUIElement] = []
        var microphone: MicrophoneState?
        var outputMuted: Bool?
        var microphoneButton: AXUIElement?
        var outputButton: AXUIElement?
        var end: AXUIElement?
        var endLabel: String?
        var ambiguousEnd = false
        var ambiguousAudio = false
        // OI-187 per-channel evidence for the passive Chat read: a second control, or contrary
        // labels on one control. The aggregate flag above keeps its old meaning. — Claude Opus 5.5
        var ambiguousMicrophone = false
        var ambiguousOutput = false
        var complete = false
        var nodes = 0
        var timeouts = 0
        var depth = 0
        var failure = ""
        var windowReady = false
        var webContentReady = false
        var hasWindow = false
        var windowStateKnown = false
    }
    private struct Identity: Hashable {
        let element: AXUIElement
        static func == (lhs: Self, rhs: Self) -> Bool { CFEqual(lhs.element, rhs.element) }
        func hash(into hasher: inout Hasher) { hasher.combine(CFHash(element)) }
    }
    static func outputMuteState(label: String) -> Bool? {
        switch label.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) {
        // The floating panel calls its speaker checkbox "voice chat". Its
        // separate microphone checkbox still says "microphone"; never merge
        // these channels or interpret a speaker action as microphone state.
        case "mute speakers", "mute voice chat": return false
        case "unmute speakers", "unmute voice chat": return true
        default: return nil
        }
    }
    static func isVoiceControlRole(_ role: String?) -> Bool {
        // Codex's floating audio controls are AXCheckBox (AXToggleButton subrole);
        // integrated controls remain AXButton. Reuse the exact label checks.
        role == kAXButtonRole || role == kAXCheckBoxRole
    }
    // The production AX boundary is injectable so detached-element recovery can
    // run against the actual collector without querying or controlling Codex. — GPT-6.1 Sol
    struct ControlReadEnvironment {
        var allowed: (pid_t) -> Bool = { AXIsProcessTrusted() && codexProcess($0) }
        var lifetime: (pid_t) -> Date? = { NSRunningApplication(processIdentifier: $0)?.launchDate }
        var now: () -> Date = Date.init
        var application: (pid_t) -> AXUIElement = AXUIElementCreateApplication
        var timeout: (AXUIElement, Float) -> Void = { _ = AXUIElementSetMessagingTimeout($0, $1) }
        var attribute: (String, AXUIElement) -> (AXError, CFTypeRef?) = { name, element in
            var value: CFTypeRef?
            let error = AXUIElementCopyAttributeValue(element, name as CFString, &value)
            return (error, value)
        }
        var enableUI: (AXUIElement) -> Void = { root in
            if VoiceBridge.attribute("AXEnhancedUserInterface", root) as? Bool != true {
                _ = AXUIElementSetAttributeValue(root, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            }
        }
        var buttons: (AXUIElement, Int) -> (AXError, [AXUIElement]?) = { element, limit in
            let predicate: [String: Any] = ["AXSearchKey": "AXButtonSearchKey", "AXResultsLimit": limit,
                "AXDirection": "AXDirectionNext", "AXVisibleOnly": false]
            var value: CFTypeRef?
            let status = AXUIElementCopyParameterizedAttributeValue(element,
                "AXUIElementsForSearchPredicate" as CFString, predicate as CFDictionary, &value)
            return (status, value as? [AXUIElement])
        }
        var recovered: (Bool) -> Void = { complete in
            Diagnostics.shared.record("voice.controls.stale_element_recheck", info: ["complete": String(complete)])
        }
    }
    static func voiceControls(_ pid: pid_t?, requireEnd: Bool = false, maximumDepth: Int = 96, maximumNodes: Int = 12000, requireOutput: Bool = false,
                              requireUniqueEnd: Bool = false, environment e: ControlReadEnvironment = .init(),
                              deadline originalDeadline: Date? = nil, recoverStale: Bool = true,
                              strictScope: Bool = false) -> Controls {
        guard let pid, e.allowed(pid) else { return Controls() }
        let lifetime = e.lifetime(pid)
        let deadline = originalDeadline ?? e.now().addingTimeInterval(2)
        let root = e.application(pid)
        e.timeout(root, 0.25)
        // A fresh Codex process can expose only its native window shell until
        // an accessibility client requests its web controls. Ask before the
        // readiness scan; keep checking real controls instead of assuming ready.
        // Electron can apply this request while returning an unsupported error,
        // so the fresh tree below, not the setter result, decides readiness.
        e.enableUI(root)
        var result = Controls()
        var readFailed = false
        var staleElement = false
        var otherFailure = false
        func fail(_ reason: String, error: AXError? = nil) {
            readFailed = true
            if error == .invalidUIElement { staleElement = true } else { otherFailure = true }
            if result.failure.isEmpty { result.failure = reason }
        }
        func read(_ name: String, _ element: AXUIElement, required: Bool = true) -> CFTypeRef? {
            let (error, value) = e.attribute(name, element)
            if error == .cannotComplete { result.timeouts += 1 }
            if required, error != .success && error != .attributeUnsupported && error != .noValue {
                fail("attribute:\(name):\(error.rawValue)", error: error)
            }
            return error == .success ? value : nil
        }
        // Start at each window so a large conversation cannot crowd out floating Voice
        // controls. Electron's nested web content can be deeper than native controls.
        // A real Codex window reaches depth 46 and exceeds 3,000 nodes even idle.
        // Keep the two-second deadline while allowing that complete negative scan.
        let windowList = read(kAXWindowsAttribute, root) as? [AXUIElement]
        result.windowStateKnown = windowList != nil
        // Unsupported, missing or malformed windows cannot establish a complete
        // negative scan or authorize a native reopen. Preserve an existing AX
        // failure so its bounded stale-element recovery still applies.
        // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
        if windowList == nil && !readFailed { fail("windows_unavailable") }
        let windows = windowList ?? []
        result.hasWindow = !windows.isEmpty
        var queue: [(AXUIElement, Int)] = (windows.isEmpty ? [root] : windows).map { ($0, 0) }
        var seen = Set<Identity>()
        var controlScopes: [Identity: CodexCallControlScope] = [:]
        func controlScope(_ element: AXUIElement) -> CodexCallControlScope {
            let key = Identity(element: element)
            if let known = controlScopes[key] { return known }
            var current: AXUIElement? = element
            var visited = Set<Identity>()
            var ancestors: [(role: String, label: String)] = []
            while let node = current, visited.count < maximumDepth, e.now() < deadline {
                guard visited.insert(Identity(element: node)).inserted,
                      let role = read(kAXRoleAttribute, node) as? String else { break }
                e.timeout(node, 0.04)
                let label: String
                if strictScope && role == kAXGroupRole {
                    // A failed group label is unknown ownership, not an empty Voice group.
                    // Keep optional absence distinct from failed/malformed reads on this path.
                    // Found by GPT-6.2 Astra. Fixed by GPT-6.1 Sol.
                    var labels: [String] = []
                    for name in [kAXTitleAttribute, kAXDescriptionAttribute] {
                        let (error, value) = e.attribute(name, node)
                        if error == .success, let string = value as? String { labels.append(string) }
                        else if error != .attributeUnsupported && error != .noValue {
                            fail("group_identity", error: error); return .unknown
                        }
                    }
                    label = labels.first(where: { !$0.isEmpty }) ?? ""
                } else {
                    label = role == kAXGroupRole ? ((read(kAXTitleAttribute, node, required: false) as? String).flatMap { $0.isEmpty ? nil : $0 }
                        ?? read(kAXDescriptionAttribute, node, required: false) as? String ?? "") : ""
                }
                ancestors.append((role, label))
                let scope = CodexCallControlScope.classify(ancestors)
                if scope != .unknown { controlScopes[key] = scope; return scope }
                guard let parent = read(kAXParentAttribute, node) else { break }
                guard CFGetTypeID(parent) == AXUIElementGetTypeID() else { fail("parent_type"); break }
                current = (parent as! AXUIElement)
            }
            controlScopes[key] = .unknown
            return .unknown
        }
        func inspectButton(_ element: AXUIElement) {
            for name in [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute] {
                if let label = read(name, element) as? String {
                    if MicrophoneState.accessibilityLabel(label) != nil || outputMuteState(label: label) != nil || isEndVoiceLabel(label) {
                        switch controlScope(element) {
                        case .dot: return
                        case .unknown:
                            fail("control_scope"); return
                        case .voice: break
                        }
                    }
                    // A web area can exist while Electron is still showing its
                    // launch shell. A real conversation action is better evidence.
                    if ["new chat", "new thread", "send message", "send now"].contains(label.lowercased()) {
                        result.windowReady = true
                    }
                    if let state = MicrophoneState.accessibilityLabel(label) {
                        if let prior = result.microphoneButton, !CFEqual(prior, element) { result.ambiguousAudio = true; result.ambiguousMicrophone = true }
                        else if result.microphoneButton != nil, result.microphone != state { result.ambiguousMicrophone = true }
                        result.microphone = state; result.microphoneButton = element
                    }
                    if let muted = outputMuteState(label: label) {
                        if let prior = result.outputButton, !CFEqual(prior, element) { result.ambiguousAudio = true; result.ambiguousOutput = true }
                        else if result.outputButton != nil, result.outputMuted != muted { result.ambiguousOutput = true }
                        result.outputMuted = muted; result.outputButton = element
                    }
                    if isEndVoiceLabel(label) {
                        if let prior = result.end, !CFEqual(prior, element) { result.ambiguousEnd = true }
                        result.end = element; result.endLabel = label.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
            }
        }
        var i = 0
        while i < queue.count && seen.count < maximumNodes && e.now() < deadline {
            let (element, depth) = queue[i]; i += 1
            guard seen.insert(Identity(element: element)).inserted else { continue }
            result.nodes = seen.count
            result.depth = max(result.depth, depth)
            // AX timeouts belong to each object, not its application ancestor.
            // A hung child must not bypass the traversal's overall deadline.
            e.timeout(element, 0.04)
            let role = read(kAXRoleAttribute, element) as? String
            if role == kAXGroupRole {
                let label = (read(kAXTitleAttribute, element, required: false) as? String).flatMap { $0.isEmpty ? nil : $0 }
                    ?? read(kAXDescriptionAttribute, element, required: false) as? String ?? ""
                if CodexCallControlScope.isDotContainer(role: role, label: label) { continue }
            }
            if isVoiceControlRole(role) {
                inspectButton(element)
                // Stop after the requested control is found. An End button alone
                // proves a call exists but cannot tell an audio command its mic state.
                if !requireUniqueEnd && (requireOutput ? result.outputMuted != nil : (requireEnd ? result.end != nil : result.microphone != nil)) { result.complete = true; return result }
            }
            if role == "AXWebArea" {
                // Chromium may announce newly inserted call controls on this
                // web area rather than its outer window (temporary calls too).
                result.watchElements.append(element)
                // A launched process alone is too early. The native window must
                // expose its web content before the launch path sends Start.
                result.webContentReady = !windows.isEmpty
                // Chromium's native button search skips chat text, including
                // long/offscreen conversations that exhaust a node-by-node scan.
                let limit = 1000
                e.timeout(element, 0.25)
                let (status, found) = e.buttons(element, limit)
                if status == .success, let buttons = found, buttons.count < limit {
                    for button in buttons {
                        guard e.now() < deadline else { result.failure = "deadline"; return result }
                        inspectButton(button)
                        if !requireUniqueEnd && (requireOutput ? result.outputMuted != nil : (requireEnd ? result.end != nil : result.microphone != nil)) { result.complete = true; return result }
                    }
                    continue
                }
                // A failed/truncated native search can fall back to traversal,
                // but can never prove that a Voice call is absent.
                fail("button_search:\(status.rawValue)", error: status)
            }
            if [kAXStaticTextRole, kAXImageRole].contains(role ?? "") || isVoiceControlRole(role) { continue }
            let children = read("AXChildrenInNavigationOrder", element, required: false) as? [AXUIElement]
                ?? read(kAXChildrenAttribute, element) as? [AXUIElement] ?? []
            if depth < maximumDepth {
                queue.append(contentsOf: children.map { ($0, depth + 1) })
            } else if !children.isEmpty { fail("depth_limit") }
        }
        result.complete = i == queue.count && !readFailed && e.now() < deadline
        if !result.complete && result.failure.isEmpty { result.failure = seen.count >= maximumNodes ? "node_limit" : "deadline" }
        // Electron can detach a button during a read. Rebuild that negative tree
        // once, within the SAME two-second/node budget and process lifetime. A
        // positive control, timeout, other failure or second stale read stays
        // authoritative; never reinterpret an incomplete read as idle.
        // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
        if recoverStale, staleElement, !otherFailure, !result.complete, result.nodes < maximumNodes,
           result.end == nil, result.microphone == nil, result.outputMuted == nil,
           let lifetime, e.now() < deadline, e.allowed(pid), e.lifetime(pid) == lifetime {
            var fresh = voiceControls(pid, requireEnd: requireEnd, maximumDepth: maximumDepth,
                maximumNodes: maximumNodes - result.nodes,
                requireOutput: requireOutput, requireUniqueEnd: requireUniqueEnd, environment: e,
                deadline: deadline, recoverStale: false, strictScope: strictScope)
            fresh.nodes += result.nodes; fresh.timeouts += result.timeouts
            fresh.depth = max(fresh.depth, result.depth)
            if !e.allowed(pid) || e.lifetime(pid) != lifetime {
                fresh = Controls(); fresh.failure = "process_changed"
            }
            e.recovered(fresh.complete)
            return fresh
        }
        return result
    }

    // OI-187: one passive read of BOTH Codex Voice audio channels for Mute Chat / Unmute Chat.
    // The same collector as every Voice read, with its AXEnhancedUserInterface write disabled
    // (including the one stale-element rescan, which reuses this environment) and a deadline
    // capped by the caller's remaining action budget. It needs a complete scan with one exact
    // Voice-scoped End control. Each channel is then projected on its own: a missing, duplicate,
    // contradictory, disabled, hidden or wrong-role control leaves only that channel unknown.
    // Main Voice labels sound “speakers”, floating Voice labels it “voice chat”; both label the
    // microphone. An “Unmute …” label means that channel is muted now. Nothing is pressed,
    // focused, activated or cached: identities are compared with CFEqual on fresh reads only.
    // Owning tests: Tests/CodexDiscoveryTests.swift (passive Chat audio read). — Claude Opus 5.5
    struct ControlIdentity: Hashable {
        let element: AXUIElement
        static func == (lhs: Self, rhs: Self) -> Bool { CFEqual(lhs.element, rhs.element) }
        func hash(into hasher: inout Hasher) { hasher.combine(CFHash(element)) }
    }
    struct CallAudioState: Equatable {
        var microphoneMuted: Bool?
        var speakersMuted: Bool?
        var microphoneControl: ControlIdentity?
        var speakerControl: ControlIdentity?
        var surfaceControl: ControlIdentity?
        var endControl: ControlIdentity?
        var endAvailable = false
        var failure = ""
    }
    static func callAudioState(_ pid: pid_t?, budget: TimeInterval, environment: ControlReadEnvironment = .init()) -> CallAudioState {
        var e = environment
        let clock = e.now, attribute = e.attribute, timeout = e.timeout, buttons = e.buttons
        let deadline = clock().addingTimeInterval(max(0, min(budget, 2)))
        e.enableUI = { _ in } // Passive, including every stale-element rescan.
        // Cap every IPC, including native search hits and final metadata, by the SAME budget.
        e.timeout = { node, requested in
            let left = deadline.timeIntervalSince(clock())
            if left > 0 { timeout(node, min(requested, Float(left))) }
        }
        e.attribute = { name, node in
            let left = deadline.timeIntervalSince(clock())
            guard left > 0 else { return (.cannotComplete, nil) }
            timeout(node, Float(min(0.04, left)))
            let result = attribute(name, node)
            return clock() < deadline ? result : (.cannotComplete, nil)
        }
        e.buttons = { node, limit in
            let left = deadline.timeIntervalSince(clock())
            guard left > 0 else { return (.cannotComplete, nil) }
            timeout(node, Float(min(0.12, left)))
            let result = buttons(node, limit)
            return clock() < deadline ? result : (.cannotComplete, nil)
        }
        let controls = voiceControls(pid, requireOutput: true, requireUniqueEnd: true, environment: e, deadline: deadline, strictScope: true)
        var state = CallAudioState(failure: controls.failure)
        guard pid != nil, clock() < deadline, controls.complete, !controls.ambiguousEnd, let end = controls.end else {
            if state.failure.isEmpty { state.failure = controls.ambiguousEnd ? "ambiguous_end" : "end_unavailable" }
            return state
        }
        func metadata(_ element: AXUIElement) -> String? {
            let role = e.attribute(kAXRoleAttribute, element)
            guard role.0 == .success, let name = role.1 as? String, isVoiceControlRole(name) else { return nil }
            let enabled = e.attribute(kAXEnabledAttribute, element)
            guard enabled.0 == .success, let enabledNumber = enabled.1 as? NSNumber,
                  enabledNumber.doubleValue == 1 else { return nil }
            let hidden = e.attribute("AXHidden", element)
            switch hidden.0 {
            case .success:
                guard let hiddenNumber = hidden.1 as? NSNumber, hiddenNumber.doubleValue == 0 else { return nil }
            case .attributeUnsupported, .noValue: break // Optional only; an IPC failure is never permission.
            default: return nil
            }
            return clock() < deadline ? name : nil
        }
        func surface(_ element: AXUIElement) -> ControlIdentity? {
            var node = element, visited = Set<ControlIdentity>()
            for _ in 0..<96 {
                guard clock() < deadline, visited.insert(ControlIdentity(element: node)).inserted else { return nil }
                let role = e.attribute(kAXRoleAttribute, node)
                guard role.0 == .success, let name = role.1 as? String else { return nil }
                if [kAXWindowRole, "AXDialog"].contains(name) { return ControlIdentity(element: node) }
                if name == kAXApplicationRole { return nil } // No unscoped application-wide combination.
                if name == kAXGroupRole {
                    for attribute in [kAXTitleAttribute, kAXDescriptionAttribute] {
                        let (error, value) = e.attribute(attribute, node)
                        if error == .success {
                            guard let label = value as? String, label != "Call controls" else { return nil }
                        } else if error != .attributeUnsupported && error != .noValue { return nil }
                    }
                }
                let parent = e.attribute(kAXParentAttribute, node)
                guard parent.0 == .success, let value = parent.1, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
                node = value as! AXUIElement
            }
            return nil
        }
        guard metadata(end) == kAXButtonRole, let owner = surface(end),
              controls.microphoneButton.map({ !CFEqual($0, end) }) ?? true,
              controls.outputButton.map({ !CFEqual($0, end) }) ?? true else { state.failure = "end_owner_unreadable"; return state }
        state.endAvailable = true; state.endControl = ControlIdentity(element: end); state.surfaceControl = owner
        func usable(_ element: AXUIElement?, muted: Bool) -> ControlIdentity? {
            guard let element, !CFEqual(element, end), let role = metadata(element), surface(element) == owner else { return nil }
            let value = e.attribute(kAXValueAttribute, element)
            if value.0 == .success {
                // Codex33981's ordinary buttons expose an empty AXValue; their exact
                // action label supplies the state. Checkboxes still require a real,
                // consistent numeric value. No unknown state authorizes a toggle. — GPT-6.1 Sol
                if role != kAXButtonRole || (value.1 as? String) != "" {
                    guard let number = value.1 as? NSNumber, number.doubleValue == 0 || number.doubleValue == 1,
                          (number.intValue == 1) == muted else { return nil }
                }
            } else if role == kAXCheckBoxRole || ![.attributeUnsupported, .noValue].contains(value.0) { return nil }
            return clock() < deadline ? ControlIdentity(element: element) : nil
        }
        let sameControl = controls.microphoneButton.flatMap { microphone in controls.outputButton.map { CFEqual(microphone, $0) } } == true
        if !sameControl, !controls.ambiguousMicrophone, let microphone = controls.microphone,
           let control = usable(controls.microphoneButton, muted: microphone == .muted) {
            state.microphoneMuted = microphone == .muted; state.microphoneControl = control
        }
        if !sameControl, !controls.ambiguousOutput, let muted = controls.outputMuted,
           let control = usable(controls.outputButton, muted: muted) {
            state.speakersMuted = muted; state.speakerControl = control
        }
        guard clock() < deadline else { return CallAudioState(failure: "deadline") }
        return state
    }

    static func attribute(_ name: String, _ element: AXUIElement) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success ? result : nil
    }

    static func post(command: String, pid: pid_t, deliveryKey: String? = nil, beforePost: (() throws -> Void)? = nil,
                     record: ((String, [String: Double], [String: String]) -> Void)? = nil) throws {
        guard AXIsProcessTrusted() else { throw BridgeError.message("Allow Accessibility for Hey Mac, then try again.") }
        guard codexProcess(pid) else { throw BridgeError.message("ChatGPT changed or closed. Check Voice again.") }
        if command == startCommand {
            let session = DesktopSessionState.current
            guard session == .interactive else {
                record?("voice.session.blocked", [:], ["state": session.rawValue])
                throw BridgeError.desktopUnavailable(session)
            }
        }
        try prepareShortcuts()
        if let message = shortcutSetupMessage(command: command) { throw BridgeError.message(message) }
        // Re-read on every send: settings may have changed since app startup.
        let bindings = try VoiceShortcutConfiguration().read()
        guard let key = deliveryKey ?? bindings.first(where: {
            $0["command"] as? String == command && ($0["key"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        })?["key"] as? String,
              !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw BridgeError.message("Set a Voice shortcut in Codex settings, then try again.")
        }
        let combination = try VoiceKeyCombination(key)
        let virtualKey = combination.resolvedKeyCode(), flags = combination.flags
        record?("voice.key.prepared", ["keycode": Double(virtualKey), "flags": Double(flags.rawValue)],
                ["command": command, "accelerator": key])
        guard let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: false) else {
            throw BridgeError.message("Could not send Voice shortcut.")
        }
        try beforePost?()
        let originalFlags = CGEventSource.flagsState(.hidSystemState)
        down.flags = flags; up.flags = flags
        // Match Agent Flow's established process-targeted transport, including fresh
        // event timestamps rather than delivering an indistinguishable key pair.
        // Voice chat hotkey is registered globally, so it needs the system event
        // path. Dedicated End and microphone actions remain process-targeted.
        if command == startCommand {
            // The isolated receiver reproduced lingering synthetic modifiers
            // when key-up repeated the chord. Restore the pre-send state, so a
            // real modifier the user already held is not released by H Chat.
            up.flags = originalFlags
            down.timestamp = eventTimestamp(); down.post(tap: .cghidEventTap)
            up.timestamp = eventTimestamp(); up.post(tap: .cghidEventTap)
        } else {
            // Preserve process-targeted delivery and modifiers. Both CGEvent routes
            // use nanoseconds; raw CPU ticks dated these events in the past.
            // Found and fixed by GPT-6.1 Sol.
            down.timestamp = eventTimestamp(); down.postToPid(pid)
            up.timestamp = eventTimestamp(); up.postToPid(pid)
        }
    }

    static func eventTimestamp() -> CGEventTimestamp {
        // CGEvent wants nanoseconds, while mach_absolute_time returns CPU ticks.
        // On Apple Silicon the ratio is commonly 125/3, not one-to-one.
        var scale = mach_timebase_info_data_t()
        mach_timebase_info(&scale)
        let ticks = mach_absolute_time()
        return ticks / UInt64(scale.denom) * UInt64(scale.numer)
            + ticks % UInt64(scale.denom) * UInt64(scale.numer) / UInt64(scale.denom)
    }

    // Fixed key codes are the fallback for character lookup and the canonical
    // codes for function/navigation keys. Resolve character layout at delivery.
    static func virtualKey(for key: String) -> CGKeyCode? {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let letters = ["A": kVK_ANSI_A, "B": kVK_ANSI_B, "C": kVK_ANSI_C, "D": kVK_ANSI_D,
                       "E": kVK_ANSI_E, "F": kVK_ANSI_F, "G": kVK_ANSI_G, "H": kVK_ANSI_H,
                       "I": kVK_ANSI_I, "J": kVK_ANSI_J, "K": kVK_ANSI_K, "L": kVK_ANSI_L,
                       "M": kVK_ANSI_M, "N": kVK_ANSI_N, "O": kVK_ANSI_O, "P": kVK_ANSI_P,
                       "Q": kVK_ANSI_Q, "R": kVK_ANSI_R, "S": kVK_ANSI_S, "T": kVK_ANSI_T,
                       "U": kVK_ANSI_U, "V": kVK_ANSI_V, "W": kVK_ANSI_W, "X": kVK_ANSI_X,
                       "Y": kVK_ANSI_Y, "Z": kVK_ANSI_Z]
        let functions = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                         kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        if let value = letters[key.uppercased()] { return CGKeyCode(value) }
        let standard = ["0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3,
                        "4": kVK_ANSI_4, "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7,
                        "8": kVK_ANSI_8, "9": kVK_ANSI_9,
                        "`": kVK_ANSI_Grave, "GRAVE": kVK_ANSI_Grave, "BACKTICK": kVK_ANSI_Grave,
                        "-": kVK_ANSI_Minus, "MINUS": kVK_ANSI_Minus,
                        "=": kVK_ANSI_Equal, "EQUAL": kVK_ANSI_Equal,
                        "[": kVK_ANSI_LeftBracket, "]": kVK_ANSI_RightBracket,
                        "\\": kVK_ANSI_Backslash, "BACKSLASH": kVK_ANSI_Backslash,
                        ";": kVK_ANSI_Semicolon, "SEMICOLON": kVK_ANSI_Semicolon,
                        "'": kVK_ANSI_Quote, "QUOTE": kVK_ANSI_Quote,
                        ",": kVK_ANSI_Comma, "COMMA": kVK_ANSI_Comma,
                        ".": kVK_ANSI_Period, "PERIOD": kVK_ANSI_Period,
                        "/": kVK_ANSI_Slash, "SLASH": kVK_ANSI_Slash,
                        "SPACE": kVK_Space, "SPACEBAR": kVK_Space, "TAB": kVK_Tab,
                        "RETURN": kVK_Return, "ENTER": kVK_Return,
                        "ESC": kVK_Escape, "ESCAPE": kVK_Escape,
                        "BACKSPACE": kVK_Delete, "DELETE": kVK_ForwardDelete,
                        "LEFT": kVK_LeftArrow, "ARROWLEFT": kVK_LeftArrow,
                        "RIGHT": kVK_RightArrow, "ARROWRIGHT": kVK_RightArrow,
                        "UP": kVK_UpArrow, "ARROWUP": kVK_UpArrow,
                        "DOWN": kVK_DownArrow, "ARROWDOWN": kVK_DownArrow,
                        "HOME": kVK_Home, "END": kVK_End,
                        "PAGEUP": kVK_PageUp, "PAGEDOWN": kVK_PageDown]
        if let value = standard[key] { return CGKeyCode(value) }
        if key.uppercased().hasPrefix("F"), let number = Int(key.dropFirst()), (1...functions.count).contains(number) {
            return CGKeyCode(functions[number - 1])
        }
        return nil
    }

    static func inputPIDs() -> Set<pid_t> {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &objects) == noErr else { return [] }
        var result = Set<pid_t>()
        for object in objects {
            guard uintProperty(kAudioProcessPropertyIsRunningInput, object) == 1,
                  let pid = uintProperty(kAudioProcessPropertyPID, object) else { continue }
            result.insert(pid_t(pid))
        }
        return result
    }
    static func uintProperty(_ selector: AudioObjectPropertySelector, _ object: AudioObjectID) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0; var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }
    static func executable(_ pid: pid_t) -> String? {
        var bytes = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &bytes, UInt32(bytes.count)) > 0 else { return nil }
        return String(cString: bytes)
    }
}

// Previously parsed inline in post. Preserve the complete user-saved chord,
// accepting Electron's common aliases/case and standard punctuation without
// replacing a custom shortcut or changing the system keyboard layout.
struct VoiceKeyCombination {
    let keyCode: CGKeyCode
    let flags: CGEventFlags
    private let baseCharacter: String?

    static func modifierFlag(_ value: String) -> CGEventFlags? {
        switch value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "command", "cmd", "cmdorctrl", "commandorcontrol", "super", "meta": return .maskCommand
        case "control", "ctrl": return .maskControl
        case "alt", "option": return .maskAlternate
        case "shift": return .maskShift
        case "fn": return .maskSecondaryFn
        default: return nil
        }
    }

    init(_ accelerator: String) throws {
        var parts = accelerator.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: "+").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        if parts.count >= 2, parts.suffix(2).allSatisfy({ $0.isEmpty }) {
            parts.removeLast(2); parts.append("Plus")
        }
        guard let name = parts.last, !name.isEmpty else { throw Self.unsupported }
        var modifiers: CGEventFlags = []
        for part in parts.dropLast() {
            guard let flag = Self.modifierFlag(part) else { throw Self.unsupported }
            modifiers.insert(flag)
        }
        let shifted = ["~": "`", "TILDE": "`", "!": "1", "@": "2", "#": "3", "$": "4", "%": "5",
                       "^": "6", "&": "7", "*": "8", "(": "9", ")": "0", "_": "-", "+": "=", "PLUS": "=",
                       "{": "[", "}": "]", "|": "\\", ":": ";", "\"": "'", "<": ",", ">": ".", "?": "/"]
        let normalized = name.uppercased()
        let base = shifted[normalized] ?? normalized
        if shifted[normalized] != nil { modifiers.insert(.maskShift) }
        guard let code = VoiceBridge.virtualKey(for: base) else { throw Self.unsupported }
        let namedCharacters = ["GRAVE": "`", "BACKTICK": "`", "MINUS": "-", "EQUAL": "=", "BACKSLASH": "\\",
                               "SEMICOLON": ";", "QUOTE": "'", "COMMA": ",", "PERIOD": ".", "SLASH": "/"]
        baseCharacter = base.count == 1 ? base.lowercased() : namedCharacters[base]
        keyCode = code; flags = modifiers
    }

    func resolvedKeyCode(characters: [CGKeyCode: String]? = nil) -> CGKeyCode {
        guard let baseCharacter else { return keyCode }
        let mapping: [CGKeyCode: String]
        if let characters { mapping = characters }
        else if Thread.isMainThread { mapping = Self.layoutCharacters() }
        else { mapping = DispatchQueue.main.sync { Self.layoutCharacters() } }
        // Match Chromium's LayoutAwareGlobalHotkeys lookup: find the base key
        // with no modifiers, then deliver the complete saved modifiers. Control
        // characters and Dvorak-QWERTY Command's alternate table must not change
        // this lookup. Native global registration uses the same fixed fallback.
        return mapping.keys.sorted().first { mapping[$0]?.lowercased() == baseCharacter } ?? keyCode
    }

    private static func layoutCharacters() -> [CGKeyCode: String] {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return [:] }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return [:] }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        var mapping: [CGKeyCode: String] = [:]
        for code in CGKeyCode(0)..<128 {
            var dead: UInt32 = 0
            var length = 0
            var characters = [UniChar](repeating: 0, count: 4)
            let result = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdLast()),
                                        UInt32(kUCKeyTranslateNoDeadKeysBit), &dead, characters.count, &length, &characters)
            if result == noErr, dead == 0, length > 0 {
                mapping[code] = String(utf16CodeUnits: characters, count: length)
            }
        }
        return mapping
    }

    private static var unsupported: BridgeError {
        .message("Voice shortcut uses an unsupported key or key sequence.")
    }
}

enum BridgeError: LocalizedError {
    case message(String)
    case unidentifiedVoiceCall
    case endUnconfirmed
    case outputUnconfirmed
    case desktopUnavailable(DesktopSessionState)
    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        case .unidentifiedVoiceCall: return "Couldn’t identify the current Voice call."
        case .endUnconfirmed: return "Couldn't confirm Voice ended. Check Codex."
        case .outputUnconfirmed: return "Sent the speaker shortcut. Couldn't confirm the change in Codex."
        case .desktopUnavailable(let session): return session.message
        }
    }
}

// Ethan's "assign it if missing" setup is permanent, unlike ShortcutLease's
// temporary mute reservation. Keep custom shortcuts and extra fields, filling
// only unset keys. Reuse its compare-before-atomic-write pattern to preserve edits.
struct VoiceShortcutConfiguration {
    // Input and Voice audio have separate commands; preserve any existing key
    // (including the M5's F20 microphone binding) instead of assigning over it.
    static let defaults: [(command: String, key: String)] = [
        (VoiceBridge.startCommand, "Command+Control+Shift+V"),
        (VoiceBridge.endCommand, "Ctrl+Alt+Shift+V"),
        (VoiceBridge.muteCommand, "Command+Control+Shift+M"),
        (VoiceBridge.outputMuteCommand, "Command+Control+Shift+O")
    ]
    var bindingsURL: URL = VoiceBridge.bindingsURL

    func read() throws -> [[String: Any]] {
        guard FileManager.default.fileExists(atPath: bindingsURL.path) else { return [] }
        return try parse(Data(contentsOf: bindingsURL))
    }

    private func parse(_ data: Data) throws -> [[String: Any]] {
        guard let bindings = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        for entry in bindings {
            guard let command = entry["command"] as? String, !command.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
            if let key = entry["key"], !(key is String), !(key is NSNull) { throw CocoaError(.fileReadCorruptFile) }
        }
        return bindings
    }

    // Modifier aliases and ordering must not hide another command's binding.
    static func normalizedKey(_ key: String) -> String {
        let parts = key.split(separator: "+").map { value -> String in
            let part = String(value)
            return VoiceKeyCombination.modifierFlag(part).map { String($0.rawValue) }
                ?? part.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        return Set(parts).sorted().joined(separator: "+")
    }

    @discardableResult func ensureDefaults() throws -> [String] {
        let fm = FileManager.default
        let original = fm.fileExists(atPath: bindingsURL.path) ? try Data(contentsOf: bindingsURL) : nil
        var bindings = try original.map(parse) ?? []
        var added: [String] = []
        for setting in Self.defaults {
            let indices = bindings.indices.filter { bindings[$0]["command"] as? String == setting.command }
            // Ethan explicitly wants absent/blank/null keys filled; a nonempty
            // custom binding stays untouched, including additional bindings.
            guard !indices.contains(where: { index in
                guard let key = bindings[index]["key"] as? String else { return false }
                return !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }) else { continue }
            guard !bindings.contains(where: { entry in
                guard let key = entry["key"] as? String else { return false }
                return Self.normalizedKey(key) == Self.normalizedKey(setting.key)
            }) else {
                throw BridgeError.message("Hey Mac shortcut is already used. Change that shortcut in ChatGPT first.")
            }
            if let index = indices.first {
                guard indices.count == 1 else { throw BridgeError.message("Set a Voice shortcut in Codex settings, then try again.") }
                bindings[index]["key"] = setting.key
            } else {
                bindings.append(["command": setting.command, "key": setting.key])
            }
            added.append(setting.command)
        }
        guard !added.isEmpty else { return [] }
        try fm.createDirectory(at: bindingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let current = fm.fileExists(atPath: bindingsURL.path) ? try Data(contentsOf: bindingsURL) : nil
        guard current == original else { throw BridgeError.message("ChatGPT shortcuts changed. Try again.") }
        try JSONSerialization.data(withJSONObject: bindings, options: [.prettyPrinted, .sortedKeys])
            .write(to: bindingsURL, options: .atomic)
        return added
    }
}

// A disk write is not a live registration. Remember only our writes made while
// Codex was running; a different launch can load them. A removed/edited binding
// no longer belongs to this receipt. Never call this proof of Voice acceptance.
struct VoiceShortcutActivation: Codable {
    var pid: Int32
    var launchedAt: Date
    var bindings: [String: String]

    func requiresRestart(pid: Int32, launchedAt: Date, current: [[String: Any]]) -> Bool {
        guard self.pid == pid, self.launchedAt == launchedAt else { return false }
        return current.contains { entry in
            guard let command = entry["command"] as? String, let key = entry["key"] as? String else { return false }
            return bindings[command] == key
        }
    }
}

// While armed, use F16 so Agent Flow's F20 preflight refuses to act. Restore only our own changes;
// never overwrite user edits. The recovery file survives a crash, and is restored next launch.
final class ShortcutLease {
    let recoveryURL: URL
    let bindingsURL: URL
    private(set) var deliveryKey: String?
    init(bindingsURL: URL = VoiceBridge.bindingsURL,
         recoveryURL: URL = AppPaths.support.appendingPathComponent("shortcut-recovery.json")) {
        self.bindingsURL = bindingsURL; self.recoveryURL = recoveryURL
    }
    func acquire() throws {
        try restore()
        let original = try Data(contentsOf: bindingsURL)
        var bindings = try JSONSerialization.jsonObject(with: original) as? [[String: Any]] ?? []
        let mute = bindings.filter { $0["command"] as? String == VoiceBridge.muteCommand }
        bindings.removeAll { $0["command"] as? String == VoiceBridge.muteCommand }
        guard !bindings.contains(where: { $0["key"] as? String == VoiceBridge.privateMuteKey }) else { throw BridgeError.message("Hey Mac shortcut is already used. Change that shortcut in ChatGPT first.") }
        let installed: [String: Any] = ["command": VoiceBridge.muteCommand, "key": VoiceBridge.privateMuteKey]
        bindings.append(installed)
        try FileManager.default.createDirectory(at: recoveryURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let recovery: [String: Any] = ["previous": mute, "installed": installed]
        try JSONSerialization.data(withJSONObject: recovery).write(to: recoveryURL, options: .atomic)
        guard try Data(contentsOf: bindingsURL) == original else { throw BridgeError.message("ChatGPT shortcuts changed. Try again.") }
        try JSONSerialization.data(withJSONObject: bindings, options: [.prettyPrinted, .sortedKeys]).write(to: bindingsURL, options: .atomic)
        // The desktop process already registered the previous shortcut. Editing the
        // file reserves ownership against Agent Flow but does not acknowledge a native
        // hotkey reload. Keep sending that registered shortcut and verify every result.
        deliveryKey = mute.count == 1 ? mute[0]["key"] as? String : nil
    }
    func restore() throws {
        guard FileManager.default.fileExists(atPath: recoveryURL.path) else { return }
        let recovery = try JSONSerialization.jsonObject(with: Data(contentsOf: recoveryURL)) as? [String: Any] ?? [:]
        let before = try Data(contentsOf: bindingsURL)
        var current = try JSONSerialization.jsonObject(with: before) as? [[String: Any]] ?? []
        let mine = current.filter { $0["command"] as? String == VoiceBridge.muteCommand }
        if mine.count == 1, let installed = recovery["installed"] as? [String: Any], NSDictionary(dictionary: mine[0]).isEqual(to: installed) {
            current.removeAll { $0["command"] as? String == VoiceBridge.muteCommand }
            current.append(contentsOf: recovery["previous"] as? [[String: Any]] ?? [])
            guard try Data(contentsOf: bindingsURL) == before else { throw BridgeError.message("ChatGPT shortcuts changed. Try again.") }
            try JSONSerialization.data(withJSONObject: current, options: [.prettyPrinted, .sortedKeys]).write(to: bindingsURL, options: .atomic)
        }
        try FileManager.default.removeItem(at: recoveryURL)
        deliveryKey = nil
    }
}
