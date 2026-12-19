import AppKit
import Combine
import IOKit.ps

// Keep the user's listening-toggle choice separate from live capture. Input
// errors and quitting must not save those temporary stops as Off.
// Docking remains opt-in; existing users keep their saved automatic setting.
struct ListeningPreferences {
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    var automatic: Bool {
        get { defaults.bool(forKey: "automaticListening") }
        nonmutating set { defaults.set(newValue, forKey: "automaticListening") }
    }
    var manualOff: Bool {
        get { defaults.bool(forKey: "listeningManualOff") }
        nonmutating set { defaults.set(newValue, forKey: "listeningManualOff") }
    }
    var rule: ListeningRule {
        get {
            if let data = defaults.data(forKey: "listeningRule") {
                guard let value = try? JSONDecoder().decode(ListeningRule.self, from: data),
                      (0...600).contains(value.delay) else { return .init(condition: .script) }
                return value
            }
            // Never change an existing dock rule, including a disabled one. — GPT-6.3 Astra
            return defaults.object(forKey: "automaticListening") == nil ? .init() : .init(condition: .docked, delay: 120)
        }
        nonmutating set {
            if let data = try? JSONEncoder().encode(newValue) { defaults.set(data, forKey: "listeningRule") }
        }
    }
    var manualEnabled: Bool {
        get { defaults.bool(forKey: "listeningEnabled") }
        nonmutating set { defaults.set(newValue, forKey: "listeningEnabled") }
    }
}

// “More than one monitor” counts active macOS screens, not a particular dock,
// serial number, display name or sleeping laptop panel. — GPT-6.3 Astra
struct ListeningRule: Codable, Equatable {
    enum Condition: String, CaseIterable, Codable {
        case displays, docked, script
        var label: String {
            switch self {
            case .displays: "Two or more displays"
            case .docked: "Power and an external display"
            case .script: "Custom script"
            }
        }
    }
    var condition: Condition = .displays
    var delay = 0
    var path = ""
    var validScript: Bool {
        guard path.hasPrefix("/"), !path.utf8.contains(0),
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              attributes[.type] as? FileAttributeType == .typeRegular else { return false }
        return FileManager.default.isExecutableFile(atPath: path)
    }
    func matches(displays: Int, docked: Bool) -> Bool? {
        switch condition {
        case .displays: displays >= 2
        case .docked: docked
        case .script: nil
        }
    }
}

// A trusted executable selected locally. A quiet, bounded check, never a shell
// expression. Ignore stdout/stderr, including output from an invalid script.
final class ListeningScriptCheck: @unchecked Sendable {
    enum Result: Equatable { case matching, unmatched, failed, timeout }
    private let queue = DispatchQueue(label: "listening.condition", qos: .utility)
    private var current: Process?
    func cancel() { queue.async { self.stop() } }
    private func stop() {
        guard let process = current else { return }
        current = nil
        if process.isRunning { process.terminate() }
        queue.asyncAfter(deadline: .now() + 0.25) {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }
    func check(_ rule: ListeningRule, displays: Int, external: Int, power: Bool,
               timeout: TimeInterval = 3, completion: @escaping @Sendable (Result) -> Void) {
        queue.async {
            self.stop()
            guard rule.condition == .script, rule.validScript else { completion(.failed); return }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: rule.path)
            process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory(),
                                   "DISPLAY_COUNT": String(displays), "EXTERNAL_DISPLAY_COUNT": String(external),
                                   "ON_POWER": power ? "1" : "0"]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { [weak owner = self] finished in
                guard let owner else { return }
                owner.queue.async {
                    guard owner.current === finished else { return }
                    owner.current = nil
                    guard finished.terminationReason == .exit else { completion(.failed); return }
                    switch finished.terminationStatus {
                    case 0: completion(.matching)
                    case 1: completion(.unmatched)
                    default: completion(.failed)
                    }
                }
            }
            do { try process.run() } catch { completion(.failed); return }
            self.current = process
            self.queue.asyncAfter(deadline: .now() + timeout) {
                guard self.current === process else { return }
                self.stop()
                completion(.timeout)
            }
        }
    }
}

struct ListeningPolicy {
    private(set) var paused = false
    private var previousEligible = false
    mutating func pause() { paused = true }
    mutating func resume() { paused = false }
    mutating func shouldListen(automatic: Bool, onPower: Bool, externalDisplay: Bool, manualEnabled: Bool = false) -> Bool {
        shouldListen(automatic: automatic, eligible: onPower && externalDisplay, manualEnabled: manualEnabled)
    }
    mutating func shouldListen(automatic: Bool, eligible: Bool, manualEnabled: Bool, manualOff: Bool = false) -> Bool {
        if eligible != previousEligible { paused = false }
        previousEligible = eligible
        // Ethan's docking "suggestion" can start listening automatically, but
        // must never lock out an explicit, remembered manual On choice.
        return manualEnabled || (automatic && eligible && !paused && !manualOff)
    }
}

// Ethan's "a minute or two after plugging in": defer automatic model/capture
// until a newly connected dock has stayed eligible for two minutes. An app
// opening with the dock already connected should start listening immediately.
struct DockListeningDelay {
    static let seconds: TimeInterval = 120
    private(set) var deadline: TimeInterval?
    private var immediateStartup: Bool
    init(alreadyDockedAtStartup: Bool = false) { immediateStartup = alreadyDockedAtStartup }
    mutating func invalidateStartup() { immediateStartup = false }
    mutating func cancel() { deadline = nil; immediateStartup = false }
    // An aborted update resumes an already-active session, rather than
    // pretending that the same dock has just been connected again.
    mutating func resumeActiveSession() { deadline = 0; immediateStartup = false }
    mutating func remaining(shouldListen: Bool, now: TimeInterval, delay: TimeInterval = Self.seconds) -> TimeInterval? {
        guard shouldListen else { cancel(); return nil }
        if deadline == nil {
            deadline = now + (immediateStartup ? 0 : delay)
            immediateStartup = false
        }
        return max(0, deadline! - now)
    }
}

@MainActor final class DockMonitor: ObservableObject {
    @Published private(set) var onPower = false
    @Published private(set) var activeDisplays = 0
    @Published private(set) var externalDisplays = 0
    @Published private(set) var powerText = "Checking power…"
    var onChange: (() -> Void)?
    var onWake: (() -> Void)?
    private var powerSource: CFRunLoopSource?
    private var displayObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    var eligible: Bool { onPower && externalDisplays > 0 }
#if DEBUG
    // REGRESSION-ISOLATION R10: a fixed, non-observing reading for one command regression model.
    // It registers no power source, screen or wake observer and never reads IOPS or NSScreen;
    // refresh() republishes the same reading. Absent from Release. — Claude Opus 5.5
    private var fixedReading: (onPower: Bool, externalDisplays: Int)?
    init(fixedOnPower: Bool, externalDisplays: Int) {
        fixedReading = (fixedOnPower, externalDisplays)
        onPower = fixedOnPower; self.externalDisplays = externalDisplays; activeDisplays = externalDisplays + 1; powerText = "Fixture power"
    }
#endif

    init() {
        refresh()
        let context = Unmanaged.passUnretained(self).toOpaque()
        powerSource = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let monitor = Unmanaged<DockMonitor>.fromOpaque(context).takeUnretainedValue()
            Task { @MainActor in monitor.refresh() }
        }, context)?.takeRetainedValue()
        if let powerSource { CFRunLoopAddSource(CFRunLoopGetMain(), powerSource, .commonModes) }
        displayObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                // A changed reading already ran the condition via onChange.
                let previous = (self.onPower, self.externalDisplays, self.activeDisplays)
                self.refresh()
                if previous == (self.onPower, self.externalDisplays, self.activeDisplays) { self.onWake?() }
            }
        }
    }
    deinit {
        if let powerSource { CFRunLoopSourceInvalidate(powerSource) }
        if let displayObserver { NotificationCenter.default.removeObserver(displayObserver) }
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
    }
    func refresh() {
#if DEBUG
        if let fixedReading { onPower = fixedReading.onPower; externalDisplays = fixedReading.externalDisplays; return }
#endif
        let oldPower = onPower, oldDisplays = externalDisplays, oldActive = activeDisplays
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() {
            onPower = (IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?) == kIOPSACPowerValue
            let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] ?? []
            let battery = sources.compactMap { IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any] }.first
            let percent: String
            if let capacity = battery?[kIOPSCurrentCapacityKey] as? Int, let maximum = battery?[kIOPSMaxCapacityKey] as? Int, maximum > 0 {
                percent = " · \(Int((Double(capacity) / Double(maximum) * 100).rounded()))%"
            } else { percent = "" }
            let charging = battery?[kIOPSIsChargingKey] as? Bool == true
            powerText = (onPower ? "On power" : "On battery") + percent + (charging ? " · Charging" : (onPower ? " · Not charging" : ""))
        } else { onPower = false; powerText = "Power source unavailable" }
        activeDisplays = NSScreen.screens.count
        externalDisplays = NSScreen.screens.filter { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
            return CGDisplayIsBuiltin(CGDirectDisplayID(number.uint32Value)) == 0
        }.count
        if oldPower != onPower || oldDisplays != externalDisplays || oldActive != activeDisplays { onChange?() }
    }
}
