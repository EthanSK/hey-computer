import Foundation

/// Ethan's “new Voice chats” are the threads H Chat creates. Reopening a chat
/// must leave its choices alone. One value backs Settings, agent edits and startup.
struct NewVoiceDefaults: Codable, Equatable {
    static let key = "newVoiceDefaults"
    static let legacyKey = "ultrafastForNewVoiceChats"
    var model = "latest"
    var speed = "ultrafast"
    var reasoning = "high"

    static func read(_ defaults: UserDefaults = .standard) -> Self {
        if let data = defaults.data(forKey: key), let saved = try? JSONDecoder().decode(Self.self, from: data) { return saved }
        var fresh = Self()
        if defaults.object(forKey: legacyKey) as? Bool == false { fresh.speed = "preserve" }
        return fresh
    }
    func save(_ defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.key)
    }
    var fields: [String: String] { ["model": model, "reasoning": reasoning, "speed": speed] }

    struct Model: Decodable, Equatable, Identifiable {
        let id: String
        let displayName: String
        let supportedEfforts: [String]
        let speedTiers: [String]
        let hidden: Bool
        var eligible: Bool { !hidden && !supportedEfforts.isEmpty && !id.isEmpty }
        var generation: String? {
            guard let range = id.range(of: #"^gpt-[0-9]+(?:\.[0-9]+)*(?=-|$)"#, options: .regularExpression) else { return nil }
            return String(id[range])
        }
        func tier(for choice: String) -> String? {
            guard choice != "preserve" else { return nil }
            let supported = Set(speedTiers.map { $0.lowercased() })
            if choice == "ultrafast", supported.contains("ultrafast") { return "ultrafast" }
            if ["fast", "ultrafast"].contains(choice), supported.contains("fast") { return "fast" }
            return "standard"
        }
    }
    // Codex's model catalogue is also available on machines without Model Bar.
    private struct Cache: Decodable {
        struct Item: Decodable {
            struct Effort: Decodable { let effort: String }
            let slug: String
            let display_name: String
            let visibility: String
            let supported_reasoning_levels: [Effort]
            let additional_speed_tiers: [String]?
        }
        let models: [Item]
    }
    static func catalog(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [Model] {
        let path = home.appendingPathComponent("Library/Application Support/Codex Model Bar/models.json")
        if let data = try? Data(contentsOf: path),
           let models = try? JSONDecoder().decode([Model].self, from: data), models.contains(where: \.eligible) {
            return models.filter(\.eligible)
        }
        let codex = ProcessInfo.processInfo.environment["CODEX_HOME"].flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil }
        let cache = (codex ?? home.appendingPathComponent(".codex")).appendingPathComponent("models_cache.json")
        guard let data = try? Data(contentsOf: cache), let cached = try? JSONDecoder().decode(Cache.self, from: data) else { return [] }
        return cached.models.map { item in
            Model(id: item.slug, displayName: item.display_name, supportedEfforts: item.supported_reasoning_levels.map(\.effort),
                  speedTiers: item.additional_speed_tiers ?? [], hidden: item.visibility != "list")
        }.filter(\.eligible)
    }
    func selected(in catalog: [Model]) -> Model? {
        let models = catalog.filter(\.eligible)
        if model != "latest" {
            let exact = models.filter { $0.id == model }
            return exact.count == 1 ? exact.first : nil
        }
        // Compare version components numerically (6.10 follows 6.9). Resolve ties
        // by supported speed and then catalogue order. Never substitute a hidden model.
        let available = models.filter { $0.generation != nil && $0.supportedEfforts.contains(reasoning) }
        return available.max { lhs, rhs in
            let order = (lhs.generation ?? "").compare(rhs.generation ?? "", options: .numeric)
            if order != .orderedSame { return order == .orderedAscending }
            let tiers = ["standard", "fast", "ultrafast"]
            return (tiers.firstIndex(of: lhs.tier(for: speed) ?? "") ?? 0) < (tiers.firstIndex(of: rhs.tier(for: speed) ?? "") ?? 0)
        }
    }
    func resolved(in catalog: [Model]) -> Self? {
        guard ["preserve","standard","fast","ultrafast"].contains(speed),
              let target = selected(in: catalog), target.supportedEfforts.contains(reasoning) else { return nil }
        return .init(model: target.id, speed: target.tier(for: speed) ?? "preserve", reasoning: reasoning)
    }
}

/// A single handoff owned by the verified new call, never a global pending preference.
/// A missing acknowledgement after a write is deliberately terminal.
struct VoiceDefaultsHandoff {
    let call: VoicePeerCall
    let input: [UInt32]
    let deadline: Date
    let preferences: NewVoiceDefaults
    let target: NewVoiceDefaults
    var remaining: [String: String]?
    private(set) var claimed = false
    private(set) var unconfirmed = false

    // The app has a launch deadline. Speed has its own opportunity at the first
    // tool turn, which can arrive later. Never reopen native setup or a script.
    func grantDeadline(at now: Date, openingTurn: Date?) -> Date {
        guard !claimed, !unconfirmed, remaining == ["speed": target.speed],
              target.speed != "preserve", let openingTurn, openingTurn <= now,
              openingTurn >= deadline.addingTimeInterval(-30) else { return deadline }
        return max(deadline, openingTurn.addingTimeInterval(30))
    }

    mutating func take(for identity: VoicePeerCall, input nowInput: [UInt32], at now: Date,
                       preferences current: NewVoiceDefaults, openingTurn: Date? = nil) -> [String: String]? {
        guard !claimed, !unconfirmed, identity == call, now < grantDeadline(at: now, openingTurn: openingTurn),
              input == nowInput, preferences == current,
              let remaining, !remaining.isEmpty else { return nil }
        claimed = true
        return remaining
    }
}

extension VoiceDefaultsHandoff {
    mutating func delegateUnattempted() {
        var fields = target.fields
        if target.speed == "preserve" { fields["speed"] = nil }
        remaining = fields
    }

    mutating func finish(_ result: CodexChatSpeed.Result) {
        guard result.thread == call.thread else { remaining = [:]; return }
        if result.status == "modelBarUnavailable" { delegateUnattempted(); return }
        guard result.status == "confirmed", result.model == target.model else {
            // Never repeat a setup whose outcome could be ambiguous.
            unconfirmed = true
            return
        }
        // An independently confirmed model and effort leave only the per-chat speed
        // to the startup skill. A nil tier is never evidence of Standard or Fast.
        remaining = target.speed != "preserve" && result.speed?.relayValue != target.speed ? ["speed": target.speed] : [:]
    }
}

// Ethan’s extra startup command refers to a saved action. No second copy of its
// executable or arguments. Editing its target requires selecting it again. — GPT-6.3 Astra
struct VoiceStartupActions: Equatable, Codable {
    var applyDefaults = true
    var commandID = ""
    static let key = "voiceStartupActions"
    static func read(_ store: UserDefaults = .standard) -> Self {
        guard let data = store.data(forKey: key) else { return .init() }
        return (try? JSONDecoder().decode(Self.self, from: data)) ?? .init(applyDefaults: false)
    }
    func save(_ store: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { store.set(data, forKey: Self.key) }
    }
}

// Take the one follow-up only after the original call is still confirmed. A
// failed/uncertain launch consumes the same grant as a successful one. — GPT-6.3 Astra
struct VoiceStartupCommand {
    let launch: UUID
    let call: VoicePeerCall
    let generation: UInt64
    let input: [UInt32]
    let deadline: Date
    private(set) var commandID: String
    init(launch: UUID, call: VoicePeerCall, generation: UInt64, input: [UInt32], deadline: Date, commandID: String) {
        self.launch = launch; self.call = call; self.generation = generation
        self.input = input; self.deadline = deadline; self.commandID = commandID
    }
    mutating func take(launch currentLaunch: UUID, call state: VoicePeerReceipt, generation current: UInt64,
                       selection: String, input counters: [UInt32], now: Date) -> String? {
        defer { commandID = "" }
        guard launch == currentLaunch, state.status == .active, state.call == call,
              now < deadline, generation == current, counters == input, !commandID.isEmpty,
              selection == commandID else { return nil }
        return commandID
    }
}
