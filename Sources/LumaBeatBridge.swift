// LumaBeat owns music capture, light effects and Hue access. H Chat is an optional
// control surface. A Voice hint cannot confirm speech or authorize an effect.
import AppKit
import Security
import SwiftUI

struct LumaBeatReport: Codable, Equatable {
    let ok: Bool
    let version: Int
    let available, music, replies, mic, active, speaking, callActive, musicActive: Bool
    let source, status, room: String
    // Lights Action allows slow audio outputs to have a negative light lag.
    static let lagRange = -200...400
    let leadMs: Int
    var rooms: [MicLightRoom]?
    // Mic Light can run two effects at once. Its primary source can be music
    // while a separate group of lamps follows the microphone or a Voice reply.
    var musicApps: [String]?
    var musicApp, musicAppName, voiceSource: String?
    var musicLamps, voiceLamps: Int?
    var held, updating: Bool?
    var musicStatus: String?
    var commandPulseProtocol: Int?
    var commandPulseAvailable: Bool?
    var commandPulseReason: String?
    // Mic Light turns the live switches off on interruption. Its remembered
    // settings explain the pause but must never turn the lights back on here.
    struct Sources: Codable, Equatable {
        let mic, music, replies: Bool
    }
    var paused: Bool?
    var resumeSources: Sources?
    func interrupted(_ key: String) -> Bool {
        guard paused == true, !active, !mic, !music, !replies, let prior = resumeSources else { return false }
        switch key {
        case "mic": return prior.mic
        case "music": return prior.music
        case "replies": return prior.replies
        default: return false
        }
    }

    private var validDetails: Bool {
        let apps = musicApps ?? []
        let labels = apps + [musicApp, musicAppName].compactMap { $0 }
        return apps.count <= 128 &&
            (musicStatus.map { ["off","starting","waiting","playing","held","unavailable"].contains($0) } ?? true) &&
            labels.allSatisfy { !$0.isEmpty && $0.utf8.count <= 512 && $0.rangeOfCharacter(from: .controlCharacters) == nil } &&
            [musicLamps, voiceLamps].compactMap { $0 }.allSatisfy { $0 >= 0 } &&
            (voiceSource.map { ["idle", "mic", "replies"].contains($0) } ?? true)
    }

    static func read(_ data: Data, request: [String: Any]) throws -> Self {
        guard data.count < 65536, let report = try? JSONDecoder().decode(Self.self, from: data),
              report.ok, report.version == 1, report.validDetails, lagRange.contains(report.leadMs),
              report.status.utf8.count <= 384,
              ["off","mic","music","replies","idle"].contains(report.source),
              !report.speaking || report.callActive,
              report.room == "all" || UUID(uuidString: report.room) != nil else { throw LumaBeatBridge.Failure.unconfirmed }
        if request["op"] as? String == "rooms" {
            guard let rooms = report.rooms, rooms.count <= 128, Set(rooms.map(\.id)).count == rooms.count,
                  rooms.allSatisfy({ !$0.name.isEmpty && $0.name.utf8.count <= 128 }) else { throw LumaBeatBridge.Failure.unconfirmed }
        }
        for (field,value) in [("mic",report.mic),("music",report.music),("replies",report.replies)] {
            if let wanted = request[field] as? Bool, value != wanted { throw LumaBeatBridge.Failure.unconfirmed }
        }
        if let room = request["room"] as? String, room.lowercased() != report.room.lowercased() { throw LumaBeatBridge.Failure.unconfirmed }
        if let lead = request["leadMs"] as? Int, lead != report.leadMs { throw LumaBeatBridge.Failure.unconfirmed }
        if request["op"] as? String == "stop", report.active { throw LumaBeatBridge.Failure.unconfirmed }
        return report
    }
}

@MainActor final class LumaBeatBridge: ObservableObject {
    enum Failure: Error { case unavailable, expired, unconfirmed, timeout, refused(String) }
    typealias Exchange = (Data,Double) async throws -> Data
    nonisolated static let identifier = LightsActionApp.identifier
    nonisolated static let supportedBundles = LightsActionApp.bundleNames.map {
        URL(fileURLWithPath: "/Applications/\($0).app", isDirectory: true)
    }
    nonisolated static let location = supportedBundles[0]
    private let testExchange: Exchange?
    private var generation = 0
    var didChange: (() -> Void)?
    // Presence selects a controller, never grants trust. Each CLI operation still
    // requires a unique live owner, the expected path and a valid signature.
    var instance: pid_t? {
        if testExchange != nil { return -1 }
        return NSRunningApplication.runningApplications(withBundleIdentifier: Self.identifier)
            .first(where: { !$0.isTerminated })?.processIdentifier
    }
    @Published private(set) var pending = [String:Bool]()
    @Published private(set) var errors = [String:String]()
    private var currentChange: Task<Void, Never>?
    private(set) var manualRevision = 0
    private var readingStatus = false
    private var waiting = [CheckedContinuation<Void, Never>]()
    // Retain the process behind the last report only as a target. run()
    // still checks identity, path, signature and deadline on every request.
    private var reportOwner: pid_t?
    private func launch(_ data: Data, before deadline: Double, owner: pid_t,
                        priority: TaskPriority) -> Task<Data, Error> {
        if let testExchange { return Task(priority: priority) { try await testExchange(data, deadline) } }
        return Task.detached(priority: priority) { try Self.run(data, before: deadline, pid: owner) }
    }
    private func exchange(_ data: Data, _ deadline: Double, owner: pid_t? = nil) async throws -> Data {
        guard let pid = owner ?? instance else { throw Failure.unavailable }
        return try await launch(data, before: deadline, owner: pid, priority: .utility).value
    }
    @Published private(set) var report: LumaBeatReport?
    @Published private(set) var busy = false
    @Published private(set) var detail = "Open the Lights Action app to use music lighting."
    private var call: String?
    private var observed = -Double.infinity
    private var lastHint: Bool?
    private var sendingHint = false
    var canEnable: Bool { report?.available == true }
    init(exchange: Exchange? = nil) {
        self.testExchange = exchange
    }

    // A command flash has its own small acknowledgement. It must never
    // replace a lighting report, reserve the source switches, or delay a
    // command. Only Mic Light decides which lights are safe to use. — GPT-6.3 Astra
    private struct PulseReceipt: Decodable {
        let ok, accepted: Bool
        let commandPulseProtocol: Int
    }
    var commandFlashDetail: String? {
        guard let report else {
            if instance == nil { return "Open Lights Action to flash your lights." }
            return busy ? "Checking the connection to Lights Action…" : "Check the connection in Lights Action."
        }
        guard report.commandPulseProtocol == 1 else { return "Update Lights Action to use Command flash." }
        guard report.commandPulseAvailable == true, report.paused != true else {
            if report.paused == true { return "Lights Action is paused." }
            if let reason = report.commandPulseReason, !reason.isEmpty, reason.utf8.count <= 256,
               reason.rangeOfCharacter(from: .controlCharacters) == nil { return reason }
            return "Lights Action can’t flash your lights right now."
        }
        return nil
    }

    private(set) var lastPulse: Task<Void, Never>?
    func pulse(_ hue: CommandPulse.Hue, id: UUID, started: Date) {
        guard report?.commandPulseProtocol == 1,
              started.timeIntervalSinceNow > -1.5 else { return }
        let epoch = generation
        let end = started.timeIntervalSince1970 + 1.5
        let ready = report?.paused != true && report?.commandPulseAvailable == true
        // Start the signed request immediately. A separate main-actor task
        // only handles the receipt, never holding up the spoken action.
        let pending = ready ? startPulse(hue, id: id, started: started, check: false, before: end) : nil
        lastPulse = Task(priority: .userInitiated) { [weak self] in
            guard let self, self.generation == epoch, !Task.isCancelled else { return }
            var work = pending
            if !ready {
                // A paused/unavailable snapshot can be stale. Check once
                // without reserving the channel needed by Resume.
                let request = ["op":"status"]
                guard let owner = self.reportOwner,
                      let data = try? JSONSerialization.data(withJSONObject: request),
                      let bytes = try? await self.exchange(data, end, owner: owner),
                      self.generation == epoch, let fresh = try? LumaBeatReport.read(bytes, request: request),
                      fresh.commandPulseProtocol == 1, fresh.paused != true,
                      fresh.commandPulseAvailable == true else { return }
                work = self.startPulse(hue, id: id, started: started, check: false, before: end)
            }
            let accepted = await self.acknowledged(work, epoch: epoch)
            if !accepted { Diagnostics.shared.record("micLight.commandPulse.unconfirmed") }
        }
    }
    func checkCommandPulse(before deadline: Double) async -> HControlOutcome {
        guard report?.commandPulseProtocol == 1 else {
            return .init(.unavailable, message: commandFlashDetail)
        }
        let work = startPulse(.azure, id: UUID(), started: Date(), check: true, before: deadline)
        let valid = await acknowledged(work, epoch: generation)
        return valid ? .init(.confirmed, ["validated": true, "sentToLights": false])
                     : .init(.unknown, message: "Lights Action couldn’t confirm the connection.")
    }
    private func startPulse(_ hue: CommandPulse.Hue, id: UUID, started: Date,
                            check: Bool, before deadline: Double) -> Task<Data, Error>? {
        let time = started.timeIntervalSince1970
        let end = min(deadline, time + 1.5)
        let now = Date().timeIntervalSince1970
        guard let owner = reportOwner, time <= now + 0.25, now < end, !Task.isCancelled else { return nil }
        let request: [String: Any] = ["op": check ? "commandPulseCheck" : "commandPulse",
            "rgb": String(format: "%06X", hue.rgb), "sentAt": Int64(time * 1000), "id": id.uuidString]
        guard let data = try? JSONSerialization.data(withJSONObject: request) else { return nil }
        return launch(data, before: end, owner: owner, priority: .userInitiated)
    }
    private func acknowledged(_ task: Task<Data, Error>?, epoch: Int) async -> Bool {
        guard let task, let bytes = try? await task.value, epoch == generation, bytes.count < 4096,
              let reply = try? JSONDecoder().decode(PulseReceipt.self, from: bytes) else { return false }
        return reply.ok && reply.accepted && reply.commandPulseProtocol == 1
    }

    nonisolated private static func run(_ data: Data, before deadline: Double, pid: pid_t) throws -> Data {
        let owners = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
            .filter { !$0.isTerminated }
        guard !Task.isCancelled, owners.count == 1, let owner = owners.first,
              owner.processIdentifier == pid, let path = owner.executableURL,
              let location = supportedBundles.first(where: {
                  $0.appendingPathComponent("Contents/MacOS/MicLight").path == path.path
              }), path.resolvingSymlinksInPath().path == path.path else { throw Failure.unavailable }
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let rule = "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"T34G959ZG8\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
        guard SecStaticCodeCreateWithPath(location as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), requirement) == errSecSuccess,
              !owner.isTerminated else { throw Failure.unavailable }
        let process = Process()
        process.executableURL = path
        process.arguments = ["--control", String(decoding: data, as: UTF8.self)]
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        let remaining = min(12, deadline - Date().timeIntervalSince1970)
        guard remaining > 0, !Task.isCancelled else { throw Failure.expired }
        let started = ProcessInfo.processInfo.systemUptime
        try process.run()
        let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now()+remaining, execute: timeout)
        defer { timeout.cancel() }
        let bytes = try output.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        if ProcessInfo.processInfo.systemUptime - started >= remaining { throw Failure.timeout }
        guard !owner.isTerminated else { throw Failure.unconfirmed }
        if process.terminationStatus != 0 { throw refusal(bytes) }
        return bytes
    }

    // Coalesce only presence transitions. LumaBeat verifies the call and isolates
    // Codex output itself. No continuous CLI polling, audio or conversation IDs.
    func observe(call: String?) {
        self.call = call?.isEmpty == false ? call : nil
        observed = ProcessInfo.processInfo.systemUptime
        submitHint()
    }
    private func submitHint() {
        guard report?.replies == true, !sendingHint else { return }
        let hint = call != nil && ProcessInfo.processInfo.systemUptime - observed < 3
        guard lastHint != hint else { return }
        sendingHint = true
        lastHint = hint
        Task {
            if let bytes = try? JSONSerialization.data(withJSONObject: ["op":"voice","active":hint]) {
                _ = try? await exchange(bytes, Date().timeIntervalSince1970+2)
            }
            sendingHint = false
            if (call != nil) != hint { submitHint() }
        }
    }
    nonisolated private static func refusal(_ bytes: Data) -> Failure {
        guard bytes.count < 65536, let response = try? JSONSerialization.jsonObject(with: bytes) as? [String:Any],
              response["ok"] as? Bool == false else { return .unconfirmed }
        switch response["error"] as? String {
        case "Stop before changing room", "Stop before changing rooms": return .refused("Stop the lights in Lights Action before changing rooms.")
        case "Room unavailable", "No available lamps": return .refused("There are no available lights in that room.")
        case "Busy": return .refused("Lights Action is busy. Wait for it to finish.")
        case "Lights changed": return .refused("Someone changed the lights. Check Lights Action.")
        case "Restoration unconfirmed": return .refused("Lights Action couldn’t confirm the lights were restored.")
        case "Another effect is running": return .refused("Another effect is running.")
        case "Lights unavailable" where response["status"] as? String == "Another controller has the lights":
            return .refused("Another controller has the lights.")
        case "Hue unavailable", "Lights unavailable", "Could not connect to Hue": return .refused("Can’t control the lights. Check Lights Action.")
        default: return .unconfirmed
        }
    }

    func loading(_ key: String) -> Bool {
        pending[key] != nil || report?.updating == true ||
            (key == "music" && report?.musicStatus == "starting") || (busy && report == nil)
    }

    func explanation(_ key: String) -> String {
        if let on = pending[key] { return on ? "Turning on…" : "Turning off…" }
        if let error = errors[key] { return error }
        guard let report else { return busy ? "Checking Lights Action…" : detail }
        guard report.available, report.updating != true, !report.interrupted(key) else { return report.status }
        if key == "music" {
            if !report.music { return "Off" }
            if report.musicStatus == "starting" { return "Starting music lights…" }
            if report.musicStatus == "unavailable" || report.musicLamps == 0 { return report.status }
            if report.held == true || report.musicStatus == "held" { return "Music paused · keeping the last colours" }
            if report.musicStatus == "waiting" { return "Waiting for audio" }
            if report.musicActive, let name = report.musicAppName { return "Playing in " + name }
        } else if key == "replies" {
            if !report.replies { return "Off" }
            if report.voiceLamps == 0 { return "No free lights for replies" }
            return report.speaking ? "Following a Voice reply" : "Waiting for a Voice reply"
        } else if key == "mic" {
            if !report.mic { return "Off" }
            if report.voiceLamps == 0 { return "No free lights for the mic" }
            if report.voiceSource == "mic" { return "Following your mic" }
            if report.voiceSource == "replies" { return "Following a Voice reply" }
            if report.voiceSource == "idle", report.musicActive { return "Waiting for your voice" }
        }
        return report.status
    }

    // A click owns only its field. In particular neither of Ethan’s two switches
    // sends a snapshot of the other one, even if both were clicked together.
    @discardableResult func change(_ key: String, to value: Bool) -> Task<Void,Never>? {
        guard ["mic","music","replies"].contains(key), pending[key] == nil, let host = instance else { return nil }
        manualRevision &+= 1
        let previous = currentChange, epoch = generation
        let deadline = Date().timeIntervalSince1970 + 10
        errors[key] = nil
        pending[key] = value
        let task = Task { @MainActor in
            await previous?.value
            defer {
                pending[key] = nil
                if pending.isEmpty { currentChange = nil }
            }
            guard epoch == generation, host == instance else { return }
            let result = await update([key:value], before: deadline)
            if epoch == generation && result.state != .confirmed { errors[key] = result.message ?? detail }
        }
        currentChange = task
        return task
    }

    // Home periodically asks for status. Yield to that *read*, then take a
    // fresh snapshot under the original deadline. Never repeat a write or
    // cross a companion restart or a newer manual choice. — GPT-6.3 Astra
    func statusForSpeech(before deadline: Double) async -> HControlOutcome {
        let epoch = generation, host = instance, revision = manualRevision
        while busy && readingStatus && pending.isEmpty && !Task.isCancelled &&
                Date().timeIntervalSince1970 < deadline {
            await withCheckedContinuation { waiting.append($0) }
        }
        guard !Task.isCancelled, epoch == generation, host != nil, instance == host,
              revision == manualRevision, pending.isEmpty else {
            return .init(.conflict, message: "Lights Action changed before the command could run.")
        }
        return await send("status", before: deadline)
    }

    // A CLI timeout can leave the controller finishing a slow Hue start. Spend
    // the remaining budget checking the same owner, never repeating the write.
    private func writeAndVerify(_ operation: String, _ fields: [String:Any], before deadline: Double,
                                accepts: (LumaBeatReport) -> Bool) async -> HControlOutcome {
        let epoch = generation, revision = manualRevision
        guard let host = instance else { return .init(.unavailable, message: detail) }
        var timedOut = false
        let budget = max(0, deadline - Date().timeIntervalSince1970)
        let write = await send(operation, arguments: fields, before: deadline - min(1.5, budget * 0.2),
                               onTimeout: { timedOut = true })
        let unknown = HControlOutcome(.unknown, message: "The settings changed. Check Lights Action.")
        func current() -> Bool {
            !Task.isCancelled && generation == epoch && instance == host && manualRevision == revision
        }
        while current() {
            let read = await send("status", before: deadline)
            guard current() else { return unknown }
            guard write.state == .confirmed || timedOut else { return write }
            guard read.state == .confirmed, let report, report.available else {
                return timedOut ? write : .init(.unknown, message: read.message ?? detail)
            }
            if report.updating != true {
                return accepts(report) ? read : (timedOut ? write : unknown)
            }
            guard Date().timeIntervalSince1970 + 0.15 < deadline else { break }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        return timedOut ? write : unknown
    }

    // Read back even an uncertain write. Never replay a write, or turn another
    // source back on after the user changed it in Mic Light.
    func update(_ fields: [String:Any], before deadline: Double, requireMic: Bool = false) async -> HControlOutcome {
        let epoch = generation, host = instance
        while busy { await withCheckedContinuation { waiting.append($0) } }
        guard let host, instance == host, epoch == generation, !Task.isCancelled else { return .init(.unavailable, message: detail) }
        if requireMic {
            let check = await send("status", before: deadline)
            guard check.state == .confirmed, report?.mic == true, report?.active == true, report?.available == true,
                  epoch == generation, instance == host else { return .init(.conflict, message: "Lights Action changed.") }
        }
        if let room = fields["room"] as? String, room != "all" {
            let check = await send("rooms", before: deadline)
            guard check.state == .confirmed, report?.rooms?.contains(where: { $0.selectable && $0.id == UUID(uuidString: room) }) == true,
                  !requireMic || (report?.mic == true && report?.active == true),
                  epoch == generation, instance == host else { return .init(.unavailable, message: "Room unavailable.") }
        }
        guard !Task.isCancelled else { return .init(.invalid, message: "Cancelled.") }
        return await writeAndVerify("set", fields, before: deadline) { report in
            (try? LumaBeatReport.read(JSONEncoder().encode(report), request: fields)) != nil
        }
    }

    // “Start Mic Light” is Resume, never an instruction to turn every
    // source on. The signed companion keeps the only saved combination.
    func setLightingPaused(_ pause: Bool, from initial: LumaBeatReport, before deadline: Double) async -> Bool {
        guard !busy, pending.isEmpty, instance != nil, !Task.isCancelled,
              initial.available, initial.updating != true, let wasPaused = initial.paused else { return false }
        let expected: LumaBeatReport.Sources
        if pause {
            if !initial.active { return !initial.mic && !initial.music && !initial.replies }
            guard !wasPaused else { return false }
            expected = .init(mic: initial.mic, music: initial.music, replies: initial.replies)
        } else {
            if initial.active { return !wasPaused && (initial.mic || initial.music || initial.replies) }
            guard let prior = initial.resumeSources, prior.mic || prior.music || prior.replies else {
                detail = "Choose a source in Lights Action first."
                return false
            }
            expected = prior
        }
        let result = await writeAndVerify(pause ? "pause" : "resume", [:], before: deadline) { report in
            guard report.paused == pause else { return false }
            if pause {
                return !report.active && !report.mic && !report.music && !report.replies && report.resumeSources == expected
            }
            return report.active && report.mic == expected.mic && report.music == expected.music && report.replies == expected.replies
        }
        return result.state == .confirmed
    }

    func recheck() async {
        errors = [:]
        await send("status")
    }
    func disconnected() {
        generation &+= 1
        reportOwner = nil
        errors = [:]
        report = nil
        lastHint = nil
        detail = "Open the Lights Action app to use music lighting."
        didChange?()
    }
    @discardableResult func send(_ operation: String, arguments: [String:Any] = [:],
                                    before: Double = Date().timeIntervalSince1970+5,
                                    onTimeout: () -> Void = {}) async -> HControlOutcome {
        guard !busy else { return .init(.conflict, message: "The Lights Action app is still responding.") }
        guard before > Date().timeIntervalSince1970 else { return .init(.invalid, message: "The request expired.") }
        if operation == "set" {
            guard !arguments.isEmpty, Set(arguments.keys).isSubset(of: ["music","mic","replies","room","leadMs"]) else {
                return .init(.invalid, message: "Choose a setting for the Lights Action app.")
            }
            if let room = arguments["room"] as? String, room != "all", UUID(uuidString: room) == nil {
                return .init(.invalid, message: "Use a room ID from the Lights Action app or all.")
            }
        }
        readingStatus = operation == "status" || operation == "rooms"
        busy = true
        let epoch = generation
        defer {
            readingStatus = false
            busy = false
            let readers = waiting
            waiting.removeAll()
            readers.forEach { $0.resume() }
            didChange?()
        }
        do {
            var request = arguments
            request["op"] = operation
            let bytes = try JSONSerialization.data(withJSONObject: request)
            guard let owner = instance else { throw Failure.unavailable }
            let reply = try await exchange(bytes, before, owner: owner)
            guard epoch == generation else { return .init(.unavailable, message: detail) }
            if case .refused(let reason) = Self.refusal(reply) { throw Failure.refused(reason) }
            let result = try LumaBeatReport.read(reply,request: request)
            if !result.replies { lastHint = nil }
            reportOwner = owner
            if report != result { report = result }
            if detail != result.status { detail = result.status }
            submitHint()
            var values = try JSONSerialization.jsonObject(with: JSONEncoder().encode(result)) as? [String:Any] ?? [:]
            if operation != "rooms" { values.removeValue(forKey: "rooms") }
            return .init(.confirmed, values)
        } catch Failure.unavailable {
            if instance == nil { disconnected() }
            else {
                report = nil
                detail = "Can’t connect to Lights Action. Check the app in Applications."
            }
            return .init(.unavailable, ["available":false], message: detail)
        } catch Failure.refused(let reason) {
            detail = reason
            return .init(.unknown, message: reason)
        } catch Failure.timeout {
            onTimeout()
            report = nil
            detail = "Lights Action took too long to respond. Check its settings."
            return .init(.unknown, message: detail)
        } catch Failure.expired {
            return .init(.invalid, message: "The request expired before it was sent.")
        } catch {
            report = nil
            lastHint = nil
            detail = "Couldn’t confirm the Lights Action app’s settings. Check the app."
            return .init(.unknown, message: detail)
        }
    }
}
