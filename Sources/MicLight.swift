// Ethan's “Mic Light”. Hue owns room discovery, colour choice, motion exclusions,
// manual takeover and restoration. Only one recent level crosses the local pipe.
// Neither call state nor an app relaunch grants permission to replace a live effect.
import Darwin
import AppKit
import Combine
import Foundation
import Security
import LocalAuthentication

struct MicLightRoom: Codable, Equatable, Identifiable {
    let id: UUID
    let name: String
    let protected: Bool
    let available: Bool
    var selectable: Bool { !protected && available }
}

struct MicLightAction: Equatable {
    let words: String
    let target: Target
    // Ethan's “Start light action music” can lose the s in Lights or add one to Action.
    // Keep these spellings on the complete command. Never teach the shorter
    // whole-app Resume command or Open app to accept “light action”. — GPT-6.3 Astra
    var stockSpellings: [String] {
        guard target == .source(.music, true), words == "Start \(LightsActionApp.name) music" else { return [] }
        return ["Light Action", "Light Actions", "Lights Actions"].map {
            words.replacingOccurrences(of: LightsActionApp.name, with: $0)
        }
    }
    var effectiveSpellings: [String] = []
    // “Mod Mic Spotify on” controls the light following music, never
    // Spotify playback, the physical mic or a Voice mute. — GPT-6.3 Astra
    enum Source: String, CaseIterable {
        case music, mic, replies
        var names: [String] {
            switch self {
            // The first spelling is the example shown in Home → Light commands.
            case .music: ["music", "Spotify"]
            case .mic: ["microphone", "mic"]
            // “Codex voice” and “AI voice” both mean the light for spoken replies.
            case .replies: ["Codex voice", "AI voice", "Codex", "Voice", "speaker"]
            }
        }
        func value(in report: LumaBeatReport) -> Bool {
            switch self {
            case .music: report.music
            case .mic: report.mic
            case .replies: report.replies
            }
        }
    }
    enum Target: Hashable {
        case off, all, room(UUID), source(Source, Bool), pause, resume
        var needsCompanion: Bool {
            switch self {
            case .source, .pause, .resume: true
            default: false
            }
        }
    }
    // “Stop Lights Action” pauses the whole app. An explicit source always
    // changes just that switch, even when its name arrives in a later partial.
    private static let verbs = ["Start", "Stop", "Mute", "Turn on", "Turn off"]
    private static let names = LightsActionApp.spokenNames.map {
        $0 == LightsActionApp.micLight ? $0.lowercased() : $0
    }
    static let session = names.flatMap { name in
        [Self(words: "Start " + name, target: .resume), Self(words: "Stop " + name, target: .pause)]
    }
    static let namedSources: [Self] = names.flatMap { name in
        Source.allCases.flatMap { source in
            source.names.flatMap { noun in
                verbs.map { verb in
                    Self(words: "\(verb) \(name) \(noun)", target: .source(source, verb == "Start" || verb == "Turn on"))
                }
            }
        }
    }
    // “Start Codex light” and “Stop Codex mic light” both address
    // spoken replies. The word mic here never changes the mic source. — GPT-6.3 Astra
    static let codexAliases: [Self] = ["Codex light", "Codex mic light"].flatMap { name in
        [Self(words: "Start " + name, target: .source(.replies, true)),
         Self(words: "Stop " + name, target: .source(.replies, false))]
    }
    static let switches = session + namedSources + codexAliases + sourceSwitches
    private static let sourceSwitches: [Self] = Source.allCases.flatMap { source in
        (LightsActionApp.spokenNames + ["Mod Mic"]).flatMap { prefix in
            source.names.flatMap { name in
                // Ethan's “Set Lights Action microphone on” is a single switch,
                // including after Pause. Never expand it to Resume. — GPT-6.3 Astra
                [true, false].flatMap { on -> [Self] in
                    let action = Self(words: "\(prefix) \(name) \(on ? "on" : "off")", target: .source(source, on))
                    guard prefix != "Mod Mic" else { return [action] }
                    return [action, Self(words: "Set " + action.words, target: action.target)]
                }
            }
        }
    }
    static let key = "micLight"
    // All aliases and discovered room names share their semantic command.
    var builtInID: String {
        let suffix: String
        switch target {
        case .resume: suffix = "resume"
        case .pause: suffix = "pause"
        case .off: suffix = words.lowercased().hasPrefix("stop ") ? "pause" : "off"
        case .all, .room: suffix = "room"
        case .source(let source, let on): suffix = source.rawValue + (on ? ".on" : ".off")
        }
        return Self.key + "." + suffix
    }
    // Keep partials such as “Start Lights Action Codex” open for “voice”.
    // Derive this from the command names, so a room called Codex is still complete.
    private static let sourcePrefixes: Set<String> = {
        let phrases = Set(namedSources.map(\.words))
        return Set(phrases.compactMap { phrase -> String? in
            guard let space = phrase.lastIndex(of: " ") else { return nil }
            let shorter = String(phrase[..<space])
            return phrases.contains(shorter) ? shorter : nil
        })
    }()
    private static let switchesByName = Set(sourceSwitches.map { PhraseList.key($0.words) })
    private static let roomPrefixes = Set(sourceSwitches.compactMap { action -> String? in
        guard action.words.hasPrefix("Set "), let end = action.words.lastIndex(of: " ") else { return nil }
        return PhraseList.key(String(action.words[..<end]))
    })
    var pattern: PhrasePattern {
        let similar = !effectiveSpellings.isEmpty
        let forms = similar ? PhraseDictionaries([PhraseList.key(words): effectiveSpellings]) : .init()
        var pattern = PhrasePattern(text: words, similar: similar, dictionaries: forms, targetOwner: Self.key)
        pattern.acceptsSpecificTarget = target == .pause || target == .resume || target == .off ||
            Self.sourcePrefixes.contains(words) || Self.roomPrefixes.contains(PhraseList.key(words))
        return pattern
    }

    static func commands(_ rooms: [MicLightRoom], reserved: Set<String>, shared: Bool = false) -> [Self] {
        // Substitute only the app name. A room name can itself contain “Mic Light”.
        let eligible = rooms.filter { !$0.protected && !PhraseMatcher.words($0.name).isEmpty }
        let choices = names.flatMap { name -> [Self] in
            var forms = [Self(words: "Set \(name) all rooms", target: .all)]
            if !shared { forms.append(Self(words: "Stop " + name, target: .off)) }
            forms.append(Self(words: "Turn off " + name, target: .off))
            return forms + eligible.map { Self(words: "Set \(name) " + $0.name, target: .room($0.id)) }
        }
        let counts = Dictionary(grouping: choices, by: { PhraseList.key($0.words) })
        return choices.filter {
            let key = PhraseList.key($0.words)
            return counts[key]?.count == 1 && !reserved.contains(key) && !(shared && switchesByName.contains(key))
        }
    }
}

struct MicLightSession: Codable, Equatable {
    let pid: Int32
    let start: Int64
    let runner: String
    let continuous: Bool
    var roomID: String?
    var target: MicLightAction.Target? {
        guard let roomID, !roomID.isEmpty else { return .all }
        return UUID(uuidString: roomID).map(MicLightAction.Target.room)
    }
}

// All entry points are fixed. Room names never become executable arguments or paths.
struct MicLightHelper {
    enum Failure: Error { case missing, unavailable, changed, unconfirmed, occupied }
    struct List: Decodable { let version: Int; let rooms: [MicLightRoom] }
    let script: URL
    let node: URL
    let home: URL
    var directory: URL { home.appendingPathComponent("Library/Application Support/HueMicTrial") }

    var usesBundledController: Bool { script.lastPathComponent == "controller.mjs" }
    private var keychain: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.ethansk.HelloChat.MicLight",
         kSecAttrAccount as String: "Local Hue bridge"]
    }
    static func installed(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Self? {
        let file = FileManager.default
        let existing = home.appendingPathComponent(".codex/skills/philips-hue-lights/scripts/mic-lights.mjs")
            .resolvingSymlinksInPath()
        let script: URL
        if file.isReadableFile(atPath: existing.path),
           file.isReadableFile(atPath: existing.deletingLastPathComponent().appendingPathComponent("mic-engine/effect.mjs").path) {
            script = existing
        } else {
            guard let bundled = Bundle.main.url(forResource: "controller", withExtension: "mjs", subdirectory: "MicLight")
            else { return nil }
            script = bundled.resolvingSymlinksInPath()
        }
        let paths = [URL(fileURLWithPath: "/opt/homebrew/bin/node"), URL(fileURLWithPath: "/usr/local/bin/node"),
                     home.appendingPathComponent("bin/node")]
        guard let node = paths.first(where: { file.isExecutableFile(atPath: $0.path) }) else { return nil }
        return Self(script: script, node: node, home: home)
    }
    // Keep the local bridge key out of preferences, arguments, environment, diagnostics and history.
    // The external controller owns its own configuration, which H Chat never reads or replaces.
    private func credentials() throws -> Data {
        var query = keychain
        query[kSecReturnData as String] = true
        let context = LAContext()
        context.interactionNotAllowed = true
        query[kSecUseAuthenticationContext as String] = context
        var data: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &data) == errSecSuccess,
              let bytes = data as? Data, bytes.count < 1024 else { throw Failure.missing }
        return bytes + Data([10])
    }
    func pair(address: String) async throws {
        guard usesBundledController, try session() == nil, address.utf8.count <= 70 else { throw Failure.changed }
        let key = try await request("--hchat-pair", extra: ["MIC_LIGHT_BRIDGE":address])
        guard try session() == nil, key.count < 1024,
              let link = try JSONSerialization.jsonObject(with: key) as? [String:String],
              link["bridge_ip"] == address, link["certificate"]?.count == 95, (link["app_key"]?.count ?? 0) >= 10
        else { throw Failure.unconfirmed }
        var item = keychain
        item[kSecValueData as String] = key
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let result = SecItemAdd(item as CFDictionary, nil)
        if result == errSecDuplicateItem {
            guard SecItemUpdate(keychain as CFDictionary, [kSecValueData as String:key] as CFDictionary) == errSecSuccess
            else { throw Failure.unconfirmed }
        } else if result != errSecSuccess { throw Failure.unconfirmed }
    }

    func session() throws -> MicLightSession? {
        let url = directory.appendingPathComponent("active.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let meta = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard meta.isRegularFile == true, meta.isSymbolicLink != true, (meta.fileSize ?? .max) < 4096,
              let item = try? JSONDecoder().decode(MicLightSession.self, from: Data(contentsOf: url)),
              item.continuous, item.pid > 1, item.start > 0,
              item.target != nil, kill(item.pid, 0) == 0 else { throw Failure.changed }
        if item.runner == LumaBeatBridge.identifier { throw Failure.occupied }
        guard item.runner == script.path else { throw Failure.changed }
        return item
    }

    private func process(_ mode: String, extra: [String: String] = [:]) -> Process {
        let task = Process()
        task.executableURL = node
        task.arguments = [script.path, mode]
        task.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin"].merging(extra) { _, b in b }
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        return task
    }

    // The paired controller owns credentials. Only the requested light change
    // and the bounded in-memory undo snapshot follow them over the local pipe.
    func adjustLights(_ payload: Data, permission: SpokenDispatchPermission?) async throws -> Data {
        try await request("--hchat-lights", payload: payload, permission: permission)
    }

    private func request(_ mode: String, extra: [String: String] = [:], payload: Data? = nil,
                         permission: SpokenDispatchPermission? = nil) async throws -> Data {
        try await Task.detached(priority: .utility) {
            let child = process(mode, extra: extra)
            let output = Pipe()
            child.standardOutput = output
            let secret = usesBundledController && mode != "--hchat-pair" ? try credentials() : nil
            let input = Pipe()
            if secret != nil || payload != nil { child.standardInput = input }
            try child.run()
            let timeout = DispatchWorkItem { if child.isRunning { child.terminate() } }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 32, execute: timeout)
            defer { timeout.cancel() }
            if secret != nil || payload != nil {
                defer { try? input.fileHandleForWriting.close() }
                if let secret { try input.fileHandleForWriting.write(contentsOf: secret) }
                if let payload {
                    // Sending the one-shot command to the local controller is
                    // the dispatch boundary. A late or cancelled step sends no payload.
                    try permission?.claimDispatch()
                    try input.fileHandleForWriting.write(contentsOf: payload)
                }
            }
            let data = try output.fileHandleForReading.readToEnd() ?? Data()
            child.waitUntilExit()
            guard child.terminationStatus == 0, data.count < 65536 else { throw Failure.unavailable }
            return data
        }.value
    }
    func discover() async throws -> [MicLightRoom] {
        let list = try JSONDecoder().decode(List.self, from: await request("--hchat-rooms"))
        guard list.version == 1, list.rooms.count <= 128, Set(list.rooms.map(\.id)).count == list.rooms.count,
              list.rooms.allSatisfy({ !$0.name.isEmpty && $0.name.utf8.count <= 128 }) else { throw Failure.unavailable }
        return list.rooms.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    func restore(_ expected: MicLightSession) async throws {
        guard try session() == expected else { throw Failure.changed }
        let data = try await request("--hchat-stop", extra: ["MIC_LIGHT_START": String(expected.start)])
        guard String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == "MIC_LIGHT_RESTORED",
              try session() == nil else { throw Failure.unconfirmed }
    }

    @MainActor func begin(_ target: MicLightAction.Target, meter: AudioMeter) async throws -> (Process, MicLightSession) {
        guard target != .off, try session() == nil, meter.display.rmsDBFS != nil else { throw Failure.unavailable }
        var extra = [String:String]()
        if case let .room(id) = target { extra["MIC_LIGHT_ROOM"] = id.uuidString.lowercased() }
        let child = process("--hchat-meter", extra: extra)
        let input = Pipe()
        child.standardInput = input
        let writer = input.fileHandleForWriting
        let fd = writer.fileDescriptor
        // Drop a level if the helper is busy. Never queue, block capture or take SIGPIPE.
        guard fcntl(fd, F_SETNOSIGPIPE, 1) == 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw Failure.unavailable }
        let secret = usesBundledController ? try await Task.detached { try credentials() }.value : nil
        guard try session() == nil, meter.display.rmsDBFS != nil else { throw Failure.changed }
        try child.run()
        if let secret { try writer.write(contentsOf: secret) }
        meter.micLightLevel = { db in
            let scalar = Int(max(-160, min(0, db.isFinite ? db : -160)))
            let line = String(scalar) + "\n"
            line.withCString { pointer in _ = Darwin.write(writer.fileDescriptor, pointer, strlen(pointer)) }
        }
        var keep = false
        defer { if !keep { meter.micLightLevel = nil; try? writer.close() } }
        for _ in 0..<160 {
            try await Task.sleep(for: .milliseconds(100))
            guard child.isRunning else { throw Failure.unavailable }
            if let value = try? session(), value.pid == child.processIdentifier, value.target == target,
               FileManager.default.fileExists(atPath: directory.appendingPathComponent("ready-\(value.start)").path) {
                keep = true
                return (child, value)
            }
        }
        throw Failure.unconfirmed
    }
}

@MainActor final class MicLight: ObservableObject {
    @Published private(set) var rooms = [MicLightRoom]()
    @Published private(set) var active: MicLightSession?
    @Published private(set) var busy = false
    @Published private(set) var status = "Off"
    @Published private(set) var selected: MicLightAction.Target = .all
    @Published private(set) var installed = false
    private var helper: MicLightHelper?
    private static let occupied = "The Lights Action app is controlling the lights."
    var canPair: Bool { !shared && !enabled && helper?.usesBundledController == true }
    func pair(address: String) async {
        guard canPair, !busy, let helper else { return }
        busy = true
        do {
            try await helper.pair(address: address.trimmingCharacters(in: .whitespacesAndNewlines))
            rooms = []
            busy = false
            await refresh()
        } catch {
            status = "Couldn’t connect. Check the address and press the bridge button again."
            busy = false
        }
    }
    private var child: Process?
    private var observation: DispatchSourceProcess?
    private weak var meter: AudioMeter?
    private var preferences: UserDefaults?
    var onCommandsChanged: (() -> Void)?
    private weak var bridge: LumaBeatBridge?
    private var subscriptions = Set<AnyCancellable>()
    @Published private(set) var shared = false
    @Published private var sharedOwner: UUID?
    private var sharedProcess: pid_t?
    enum Owner: Equatable { case local(MicLightSession), companion(UUID), switches(UUID) }
    private var switchOwner: UUID?
    func owner(for target: MicLightAction.Target) -> Owner? {
        if target.needsCompanion { return switchOwner.map(Owner.switches) }
        return owner
    }
    var owner: Owner? { active.map(Owner.local) ?? sharedOwner.map(Owner.companion) }
    var enabled: Bool { owner != nil }

    // A running Mic Light app owns both switches. Retain an existing local
    // session until its owner stops it. Never start a second writer on error.
    func bind(_ client: LumaBeatBridge) {
        bridge = client
        client.didChange = { [weak self] in self?.syncController() }
        syncController()
    }

    func watchCompanion(_ client: LumaBeatBridge) {
        bind(client)
        for event in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            NSWorkspace.shared.notificationCenter.publisher(for: event)
                .filter { ($0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == LumaBeatBridge.identifier }
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    Task { @MainActor in
                        guard let self, let bridge = self.bridge else { return }
                        bridge.disconnected()
                        await self.checkCompanion()
                    }
                }.store(in: &subscriptions)
        }
        Task { await checkCompanion() }
    }

    func checkCompanion() async {
        guard let bridge, !bridge.busy, bridge.pending.isEmpty, !busy else { return }
        syncController()
        guard bridge.instance != nil else { return }
        if shared && rooms.isEmpty && bridge.report == nil {
            if await bridge.send("rooms").state == .confirmed { return }
        }
        await bridge.send("status")
    }

    private func syncController() {
        guard active == nil, let bridge else { return }
        let previous = enabled
        let priorSwitchOwner = switchOwner
        let oldRooms = rooms
        if let pid = bridge.instance {
            if sharedProcess != pid {
                sharedProcess = pid
                switchOwner = UUID()
                sharedOwner = nil
                rooms = []
            }
            if !shared { shared = true }
            if !installed { installed = true }
            if let current = bridge.report, current.available {
                if let values = current.rooms, rooms != values { rooms = values }
                let target = UUID(uuidString: current.room).map(MicLightAction.Target.room) ?? .all
                if selected != target { selected = target }
                if current.mic && current.active {
                    if sharedOwner == nil { sharedOwner = UUID() }
                } else if sharedOwner != nil { sharedOwner = nil }
            } else if sharedOwner != nil { sharedOwner = nil }
            let message = bridge.explanation("mic")
            if status != message { status = message }
        } else if shared {
            shared = false
            sharedProcess = nil
            switchOwner = nil
            sharedOwner = nil
            installed = helper != nil
            rooms = []
            selected = preferences?.string(forKey: Self.roomKey).flatMap(UUID.init(uuidString:)).map(MicLightAction.Target.room) ?? .all
            status = installed ? "Off" : "Set up Philips Hue"
        }
        if previous != enabled || oldRooms != rooms || priorSwitchOwner != switchOwner { onCommandsChanged?() }
    }

    private func sharedChange(_ fields: [String:Any], before deadline: Double, requireMic: Bool = false) async -> Bool {
        guard !busy, let bridge, let sharedProcess, bridge.instance == sharedProcess else { return false }
        busy = true
        defer { busy = false }
        let result = await bridge.update(fields, before: min(deadline, Date().timeIntervalSince1970 + 10), requireMic: requireMic)
        if let message = result.message { status = message }
        return result.state == .confirmed
    }
    var actions: [MicLightAction] {
        (enabled ? MicLightAction.commands(rooms, reserved: [], shared: shared) : []) + (shared ? MicLightAction.switches : [])
    }
    static let enabledKey = "micLightEnabled"
    static let roomKey = "micLightRoom"

    // Only the real app calls this. Control/test/worker processes never open a device or contact Hue.
#if DEBUG
    func preview(_ values: [MicLightRoom]) {
        precondition(helper == nil && child == nil && observation == nil)
        rooms = values
        installed = true
        active = .init(pid: -1, start: 1, runner: "", continuous: true)
        status = "On · All eligible rooms"
        onCommandsChanged?()
    }
#endif
    func connect(meter: AudioMeter, defaults: UserDefaults = .standard) {
        self.meter = meter
        preferences = defaults
        if let previous = defaults.string(forKey: Self.roomKey).flatMap(UUID.init(uuidString:)) { selected = .room(previous) }
        helper = .installed()
        installed = helper != nil
        guard let helper else { status = "Set up Philips Hue"; return }
        // An existing continuous session is the user's explicit choice. Adopt it
        // without a second writer, new capture, or changing a single light.
        do {
            if let session = try helper.session() {
                observe(session)
                Task { await refresh() }
                return
            }
        } catch MicLightHelper.Failure.occupied {
            status = Self.occupied
            if defaults.bool(forKey: Self.enabledKey) { defaults.set(false, forKey: Self.enabledKey) }
            return
        } catch {
            status = "Check which app is controlling your lights."
            return
        }
        if defaults.bool(forKey: Self.enabledKey) {
            status = "Stopped. Turn on to resume."
            defaults.set(false, forKey: Self.enabledKey)
        }
    }

    func turnOn() async {
        guard !busy, !enabled else { return }
        if shared { _ = await sharedChange(["mic":true], before: .infinity); return }
        if !installed || rooms.isEmpty {
            await refresh()
            guard installed, !rooms.isEmpty, !enabled else { return }
        }
        await apply(selected)
    }

    var summary: [String:Any] {
        var result: [String:Any] = ["installed":installed, "active":enabled, "busy":busy || (shared && bridge?.pending.isEmpty == false),
                                    "status":status, "controller":shared ? "micLightApp" : "hChat"]
        if case .room(let id) = selected { result["room"] = id.uuidString.lowercased() }
        else { result["room"] = "all" }
        return result
    }
    @discardableResult func refresh() async -> Bool {
        guard !busy else { return false }
        if shared, let bridge {
            busy = true
            defer { busy = false }
            return await bridge.send("rooms").state == .confirmed
        }
        helper = .installed()
        installed = helper != nil
        guard let helper else { status = "Set up Philips Hue"; return false }
        busy = true
        defer { busy = false }
        do {
            let updated = try await helper.discover()
            if rooms != updated { rooms = updated; onCommandsChanged?() }
            do {
                if let current = try helper.session(), current != active { observe(current) }
                status = enabled ? "On · " + label(selected) : "Off"
            } catch MicLightHelper.Failure.occupied {
                if active != nil { clear() }
                status = Self.occupied
            }
            return true
        } catch MicLightHelper.Failure.missing {
            status = "Connect your Hue Bridge"
        } catch {
            status = "Can’t read Hue rooms. Check the bridge and connection."
        }
        return false
    }

    func label(_ value: MicLightAction.Target) -> String {
        switch value {
        case .off: return "Off"
        case .pause: return "Pause Lights Action"
        case .resume: return "Resume Lights Action"
        case .source(let source, _): return source.names[0]
        case .all: return "All eligible rooms"
        case .room(let id): return rooms.first(where: { $0.id == id })?.name ?? "Room unavailable"
        }
    }

    func canUse(_ target: MicLightAction.Target) -> Bool {
        switch target {
        case .off: return enabled
        case .source, .pause, .resume: return shared && sharedProcess == bridge?.instance
        case .all: return rooms.contains(where: \.selectable)
        case .room(let id): return rooms.contains { $0.id == id && $0.selectable }
        }
    }
    func choose(_ target: MicLightAction.Target) async {
        if target.needsCompanion { return }
        guard !busy, canUse(target) else { return }
        if shared {
            _ = await sharedChange(["room":roomValue(target)], before: .infinity)
        } else if enabled { _ = await apply(target) } else { save(target) }
    }
    private func roomValue(_ target: MicLightAction.Target) -> String {
        if case .room(let id) = target { return id.uuidString.lowercased() }
        return "all"
    }
    private func save(_ target: MicLightAction.Target) {
        selected = target
        if case .room(let id) = target { preferences?.set(id.uuidString, forKey: Self.roomKey) }
        else { preferences?.removeObject(forKey: Self.roomKey) }
    }
    private func clear() {
        observation?.cancel()
        observation = nil
        child = nil
        meter?.micLightLevel = nil
        active = nil
        preferences?.set(false, forKey: Self.enabledKey)
        onCommandsChanged?()
        if bridge?.instance != nil {
            syncController()
            Task { await checkCompanion() }
        }
    }
    private func observe(_ session: MicLightSession) {
        observation?.cancel()
        active = session
        save(session.target ?? .all)
        status = "On · " + label(selected)
        preferences?.set(true, forKey: Self.enabledKey)
        let watcher = DispatchSource.makeProcessSource(identifier: session.pid, eventMask: .exit, queue: .main)
        watcher.setEventHandler { [weak self] in
            Task { @MainActor in
                guard let self, self.active == session else { return }
                self.clear()
                self.status = "Stopped. Turn on to resume."
            }
        }
        observation = watcher
        watcher.resume()
        onCommandsChanged?()
    }
    enum Delivery: Equatable {
        case confirmed, superseded, notSent(String), unconfirmed
    }

    private var spokenTail: Task<Void, Never>?
    private var spokenTicket = 0

    // Ethan: “Stop Lights Action music. Open Lights Action.” Only lighting
    // writes line up here. A separate app or playback command stays independent.
    @discardableResult
    func enqueueSpeech(_ target: MicLightAction.Target, owner: Owner,
                       before deadline: Double = Date().timeIntervalSince1970 + 10,
                       current: @escaping @MainActor () -> Bool,
                       finish: @escaping @MainActor (Delivery) -> Void) -> Task<Void, Never> {
        let previous = spokenTail, revision = bridge?.manualRevision
        spokenTicket &+= 1
        let ticket = spokenTicket
        let task = Task { @MainActor [weak self] in
            await previous?.value
            guard let self else { return }
            defer { if ticket == self.spokenTicket { self.spokenTail = nil } }
            guard !Task.isCancelled, self.owner(for: target) == owner, current(),
                  self.bridge?.manualRevision == revision else { finish(.superseded); return }
            guard Date().timeIntervalSince1970 < deadline else {
                finish(.notSent("The command expired before Lights Action was ready.")); return
            }
            if target.needsCompanion {
                finish(await self.applySwitch(target, before: deadline, current: current))
            } else {
                let changed = await self.apply(target, before: deadline, requireMic: true)
                finish(changed ? .confirmed : .unconfirmed)
            }
        }
        spokenTail = task
        return task
    }

    private func applySwitch(_ target: MicLightAction.Target, before deadline: Double,
                             current: @MainActor () -> Bool) async -> Delivery {
        guard shared, !busy, let bridge, let sharedProcess, sharedProcess == bridge.instance,
              bridge.pending.isEmpty else { return .notSent("Lights Action isn’t ready.") }
        let limit = min(deadline, Date().timeIntervalSince1970 + 10)
        let revision = bridge.manualRevision
        let read = await bridge.statusForSpeech(before: limit)
        guard !Task.isCancelled, current(), sharedProcess == self.sharedProcess,
              bridge.instance == sharedProcess, revision == bridge.manualRevision,
              bridge.pending.isEmpty else { return .superseded }
        guard read.state == .confirmed, let report = bridge.report else {
            return .notSent(read.message ?? "Couldn’t read the Lights Action settings.")
        }
        guard report.available, report.updating != true, !busy else {
            return .notSent(report.updating == true || busy ? "Lights Action is still updating." : report.status)
        }
        if case .source(let source, let wanted) = target {
            // Repeating Off while paused must not rewrite the saved resume list.
            guard source.value(in: report) != wanted else { return .confirmed }
            let changed = await sharedChange([source.rawValue:wanted], before: limit)
            return changed ? .confirmed : .unconfirmed
        }
        busy = true
        defer { busy = false }
        let changed = await bridge.setLightingPaused(target == .pause, from: report, before: limit)
        return changed ? .confirmed : .unconfirmed
    }

    @discardableResult func apply(_ target: MicLightAction.Target, before deadline: Double = .infinity, requireMic: Bool = false) async -> Bool {
        if target.needsCompanion {
            return await applySwitch(target, before: deadline, current: { true }) == .confirmed
        }
        if shared {
            var fields = [String:Any]()
            if target == .off { fields["mic"] = false }
            else {
                fields["room"] = roomValue(target)
                if !requireMic { fields["mic"] = true }
            }
            return await sharedChange(fields, before: deadline, requireMic: requireMic)
        }
        guard !busy, let helper, let meter, active != nil || bridge?.instance == nil else { return false }
        busy = true
        defer { busy = false }
        let original = active
        do {
            if target != .off {
                if active?.target == target, try helper.session() == active { return true }
                guard meter.display.rmsDBFS != nil else { status = "Start listening to use Lights Action."; return false }
                let current = try await helper.discover()
                // A manual stop during discovery must never turn into a new start.
                guard active == original, try helper.session() == original else { throw MicLightHelper.Failure.changed }
                if rooms != current { rooms = current; onCommandsChanged?() }
                guard canUse(target) else { status = "No available light in this room."; return false }
            }
            guard !Task.isCancelled, Date().timeIntervalSince1970 < deadline else {
                status = "The request expired before changing the lights."
                return false
            }
            if let previous = original {
                // Opening the companion isn't permission to hand a running local
                // effect to it. In particular, refuse a room move before restore.
                if target != .off && bridge?.instance != nil {
                    status = "Turn off Hey Mac’s mic effect before moving to the Lights Action app."
                    return false
                }
                status = "Restoring the lights…"
                try await helper.restore(previous)
                clear()
            }
            if target == .off { status = "Off · lights restored"; return true }
            guard bridge?.instance == nil else { status = "Use the Lights Action app to change rooms."; return false }
            status = "Starting Lights Action…"
            let (child, session) = try await helper.begin(target, meter: meter)
            self.child = child
            observe(session)
            return true
        } catch {
            if (try? helper.session()) == nil, active != nil { clear() }
            if case MicLightHelper.Failure.occupied = error {
                status = Self.occupied
                return false
            }
            status = "Couldn’t confirm the change. Check Philips Hue."
            return false
        }
    }
}
