import AppKit
import SwiftUI

enum WindowDisplay {
    static let preferenceKey = "preferredDisplayUUID"

    static func identifier(_ screen: NSScreen) -> String {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else { return "" }
        return CFUUIDCreateString(nil, uuid) as String
    }

    // Ethan's "top-right monitor" is a saved local display choice, never a
    // personal monitor ID baked into the app. Keep it when unplugged so it
    // works again after reconnecting; use an available screen in the meantime.
    static var preferredScreen: NSScreen? {
        let saved = UserDefaults.standard.string(forKey: preferenceKey) ?? ""
        return NSScreen.screens.first(where: { !saved.isEmpty && identifier($0) == saved })
            ?? NSScreen.main ?? NSScreen.screens.first
    }
}

struct WindowDisplaySettings: View {
    @AppStorage(WindowDisplay.preferenceKey) private var preferred = ""
    @State private var screens = NSScreen.screens

    var body: some View {
        Picker("Open Hey Mac windows on", selection: $preferred) {
            Text("Default display").tag("")
            ForEach(screens, id: \.self) { screen in
                Text(screen.localizedName).tag(WindowDisplay.identifier(screen))
            }
            if !preferred.isEmpty, !screens.contains(where: { WindowDisplay.identifier($0) == preferred }) {
                Text("Saved display (disconnected)").tag(preferred)
            }
        }
        .accessibilityIdentifier("preferredDisplay")
        .help("Display where Home and Settings open.")
        Text("Home and Settings open on this display. If it’s disconnected, Hey Mac uses an available display.")
            .foregroundStyle(.secondary)
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
                screens = NSScreen.screens
            }
    }
}

// Ethan wants H Chat visible when a phrase is detected. Keep keyboard focus
// with the current app so Zoom and other foreground commands retain their target. — GPT-6.1 Sol
@MainActor final class PhraseWindowPresentation {
    private weak var window: NSWindow?

    func attach(_ window: NSWindow) { self.window = window }

    @discardableResult func show() -> Bool {
        guard let window else { return false }
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.orderFrontRegardless()
        return true
    }

    // A detected app command first raises Home. If its target was already active, macOS can
    // accept activation without changing window order, leaving Home over the requested app.
    // Yield only our window to that verified foreground app; keep its placement and focus.
    // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
    // Extracted from yield's existing bundle/PID/URL guard. runningApps already uses
    // pid:N for an unbundled app; history must preserve that exact-PID identity too.
    // A named app, absent expected PID or different URL cannot use the fallback.
    // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
    static func matchesFrontmost(_ app: AppCandidate, pid: pid_t, bundleID: String?, bundleURL: URL?) -> Bool {
        let namedMatch = bundleID == app.id
        let processOnlyMatch = bundleID == nil && app.pid == pid && app.id == "pid:\(pid)"
        return pid > 0 && (namedMatch || processOnlyMatch)
            && (app.pid == nil || app.pid == pid)
            && (app.url == nil || app.url?.resolvingSymlinksInPath() == bundleURL?.resolvingSymlinksInPath())
    }
    // Ethan's ordinary Back/Forward acts at the pointer, which can be over any
    // window of the app. Keep Home below all of them, not only the top window.
    // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
    static func targetWindowNumbers(in windows: [[String: Any]], pid: pid_t) -> [Int] {
        guard pid > 0 else { return [] }
        return windows.compactMap { row in
            guard (row[kCGWindowOwnerPID as String] as? Int32) == pid,
                  (row[kCGWindowLayer as String] as? Int) == 0,
                  (row[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let number = row[kCGWindowNumber as String] as? Int, number > 0 else { return nil }
            return number
        }
    }
    static func backmostTargetWindow(in windows: [[String: Any]], pid: pid_t) -> Int? {
        targetWindowNumbers(in: windows, pid: pid).last
    }
    static func isBelowAllTargets(ownNumber: Int, pid: pid_t, windows: [[String: Any]]) -> Bool {
        let targets = Set(targetWindowNumbers(in: windows, pid: pid))
        guard !targets.isEmpty, !targets.contains(ownNumber) else { return false }
        // An absent Home is off-screen and cannot cover the receiving window.
        guard let own = windows.firstIndex(where: { ($0[kCGWindowNumber as String] as? Int) == ownNumber }) else { return true }
        return windows.enumerated().allSatisfy { index, row in
            !targets.contains(row[kCGWindowNumber as String] as? Int ?? 0) || index < own
        }
    }
    @discardableResult func yield(to app: AppCandidate) -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication,
              Self.matchesFrontmost(app, pid: front.processIdentifier,
                  bundleID: front.bundleIdentifier, bundleURL: front.bundleURL) else { return false }
        guard let window, window.isVisible else { return true }
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        guard let number = Self.backmostTargetWindow(in: windows, pid: front.processIdentifier),
              number != window.windowNumber else { return false }
        window.order(.below, relativeTo: number)
        let ordered = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return NSWorkspace.shared.frontmostApplication?.processIdentifier == front.processIdentifier &&
            Self.isBelowAllTargets(ownNumber: window.windowNumber, pid: front.processIdentifier, windows: ordered)
    }
}
