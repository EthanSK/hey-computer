// Ethan's Show chat: one read-only title search, then one exact chat navigation.
// The shared Show Voice deep link is intent; native selected-pane readback is
// separately required before reporting a confirmed result. — GPT-6.1 Sol
import AppKit
import ApplicationServices
import Foundation

enum ShowChatCommand {
    struct Snapshot {
        let entries: [ChatTitleCatalogue.Entry]
        let pid: Int32
        let launched: Date
        let input: [UInt32]
    }
    struct Target {
        let id: UUID
        let title: String
        let pinnedOnly: Bool
        let pid: Int32
        let launched: Date
        let input: [UInt32]
    }
    struct Preparation {
        let target: Target?
        let range: Range<Int>
        let message: String?
    }
    struct Outcome {
        let dispatched: Bool
        let confirmed: Bool
        let message: String
    }
    static func snapshot(pinnedOnly: Bool, expectedInput: [UInt32]? = nil, expires: TimeInterval? = nil) -> Snapshot? {
        guard let app = VoiceBridge.currentApplication(), let launched = app.launchDate,
              DesktopSessionState.current == .interactive else { return nil }
        let pid = app.processIdentifier, input = expectedInput ?? CodexChatSpeed.physicalInputCounters()
        guard CodexChatSpeed.physicalInputCounters() == input else { return nil }
        let deadline = min(expires ?? .infinity, ProcessInfo.processInfo.systemUptime + 3)
        guard let entries = ChatTitleCatalogue.read(database: VoiceTimeline.databaseURL(), pinnedTitles: nil, deadline: deadline) else { return nil }
        let pins: Set<String>?
        if pinnedOnly {
            guard let titles = try? CodexChatSpeed.pinnedChatTitles(pid: pid, launched: launched, input: input, deadline: deadline,
                catalogueTitles: Set(entries.map(\.title))) else { return nil }
            pins = titles
        } else { pins = nil }
        guard let current = VoiceBridge.currentApplication(), current.processIdentifier == pid,
              current.launchDate == launched, CodexChatSpeed.physicalInputCounters() == input else { return nil }
        let marked: [ChatTitleCatalogue.Entry] = entries.map { entry in
            .init(id: entry.id, title: entry.title,
                  pin: pins.map { $0.contains(entry.title) ? .pinned : .unpinned } ?? .unknown)
        }
        return Snapshot(entries: marked, pid: pid, launched: launched, input: input)
    }
    static func prepare(_ request: ShowChatPhrase.Request, pinnedOnly: Bool, snapshot: Snapshot?,
                        deadline: TimeInterval = ProcessInfo.processInfo.systemUptime + 2,
                        accessibilityTrusted: Bool = AXIsProcessTrusted()) -> Preparation {
        guard let snapshot else {
            return .init(target: nil, range: request.range,
                         message: pinnedOnly && !accessibilityTrusted ? "Allow Hey Mac in System Settings → Privacy & Security → Accessibility, then try Show chat again." :
                            pinnedOnly ? "Couldn’t read pinned chats. Open the Codex sidebar, then try again." : "Couldn’t read Codex chats. Open Codex, then try again.")
        }
        func resolve(_ query: String) -> ChatTitleSearch.Result<UUID> {
            ChatTitleSearch.resolve(query, among: snapshot.entries, pinnedOnly: pinnedOnly,
                valid: { !Task.isCancelled && ProcessInfo.processInfo.systemUptime < deadline })
        }
        var result = resolve(request.query), range = request.range
        // Exact full titles retain numeric suffixes. Only an explicit “times”
        // after a confidently named chat enters the existing repeat scheduler.
        let words = PhraseMatcher.words(request.query)
        if case .match(_, .exact) = result {} else if words.last == "times", words.count > 2 {
            for end in 1..<words.count {
                guard case .value(_, let used) = CommandRepetition.count(in: words, after: end), end + used == words.count else { continue }
                let shorter = resolve(words.prefix(end).joined(separator: " "))
                if case .match(_, let confidence) = shorter, confidence != .fuzzy {
                    result = shorter; range = request.range.lowerBound..<(request.range.upperBound - used)
                }
                break
            }
        }
        switch result {
        case .match(let entry, _):
            return .init(target: .init(id: entry.id, title: entry.title, pinnedOnly: pinnedOnly,
                pid: snapshot.pid, launched: snapshot.launched, input: snapshot.input), range: range, message: nil)
        case .ambiguous:
            return .init(target: nil, range: range, message: "More than one chat matches. Say more of its title.")
        case .none:
            return .init(target: nil, range: range, message: pinnedOnly ? "No pinned chat matches that name. Say more of its title or change the search scope in Show chat’s gear." : "No Codex chat matches that name. Say more of its title.")
        case .unavailable:
            return .init(target: nil, range: range, message: "Chat search wasn’t completed. Try again.")
        }
    }
    static func revalidate(_ target: Target, expires: TimeInterval? = nil) -> Bool {
        guard !Task.isCancelled, DesktopSessionState.current == .interactive,
              expires.map({ ProcessInfo.processInfo.systemUptime <= $0 }) != false,
              let current = VoiceBridge.currentApplication(), current.processIdentifier == target.pid,
              current.launchDate == target.launched, CodexChatSpeed.physicalInputCounters() == target.input,
              (try? CodexChatSpeed.uniqueTitle(thread: target.id, database: VoiceTimeline.databaseURL())) == target.title else { return false }
        if target.pinnedOnly {
            let deadline = min(expires ?? .infinity, ProcessInfo.processInfo.systemUptime + 2)
            guard let entries = ChatTitleCatalogue.read(database: VoiceTimeline.databaseURL(), pinnedTitles: nil, deadline: deadline) else { return false }
            guard let pins = try? CodexChatSpeed.pinnedChatTitles(pid: target.pid, launched: target.launched,
                input: target.input, deadline: deadline, catalogueTitles: Set(entries.map(\.title))), pins.contains(target.title) else { return false }
        }
        return true
    }
    @MainActor static func perform(_ target: Target,
        validate: (Target) async -> Bool = { target in await Task.detached { revalidate(target) }.value },
        open: (Int32?, URL) async -> Bool = VoiceBridge.openChat,
        // Navigation is reported as sent; AX selection readback is not part of
        // the live shortcut/navigation policy. Injected fixtures may test it. — GPT-6.1 Sol
        confirm: (Target) async -> Bool = { _ in false }, valid: () -> Bool = { true }) async -> Outcome {
        guard valid(), !Task.isCancelled, await validate(target), valid(), !Task.isCancelled,
              let link = URL(string: "codex://threads/" + target.id.uuidString.lowercased()) else {
            return .init(dispatched: false, confirmed: false, message: "Chat selection changed. Try Show chat again.")
        }
        // Do not retry, select a runner-up or start Voice after uncertain delivery.
        guard await open(target.pid, link) else {
            return .init(dispatched: true, confirmed: false, message: "Codex didn’t confirm opening the chat.")
        }
        let shown = valid() && !Task.isCancelled ? await confirm(target) : false
        return .init(dispatched: true, confirmed: shown,
                     message: shown ? "Showing “\(target.title)”." : "Requested “\(target.title)”. Codex’s selected chat is unconfirmed.")
    }
}
