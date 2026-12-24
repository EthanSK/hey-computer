import AppKit
import Darwin
import Security

// Ethan's "app name, then left half, right half or full". A placement
// belongs to the running Agentic Mouse, including its drag restoration.
// Hey Mac never writes the window frame or sends a foreground shortcut.
enum WindowPlacement: String, CaseIterable, Sendable {
    case left, right, top, bottom, full
    var slot: PhraseSlot {
        switch self {
        case .left: return .leftHalfPhrase
        case .right: return .rightHalfPhrase
        case .top: return .topHalfPhrase
        case .bottom: return .bottomHalfPhrase
        case .full: return .fullWindowPhrase
        }
    }

    static func valid(_ words: ArraySlice<String>, for placement: Self) -> Bool {
        guard !words.isEmpty, !["left", "right", "top", "bottom", "window"].contains(words.joined()) else { return false }
        if placement == .full || words.contains("half") { return true }
        // Only the complete “window <direction>” form can omit “half”.
        // The caller has already checked the active phrase and its dictionary.
        guard words.count == 2, words.first == "window" else { return false }
        if words.last == placement.rawValue { return true }
        return placement.slot.stockSpellings(for: "Window " + placement.rawValue)
            .contains { PhraseMatcher.words($0).elementsEqual(words) }
    }
}

struct NamedWindowSnap {
    let app: AppCandidate
    let name: String
    let placement: WindowPlacement
    let pattern: PhrasePattern

    // The existing custom width command still owns every width spelling.
    // Ethan added "Codex right half" as a shortcut to that older command.
    // Only that alias of our own half-width helper overlaps this new action.
    static func replacesWidthAlias(_ text: String, command: CustomScriptPhrases.Command) -> Bool {
        AppResolver.key(text) == "codexrighthalf" &&
        command.mcp == nil &&
        command.executable == "/Applications/HelloChat.app/Contents/MacOS/HelloChat" &&
        command.arguments?.prefix(3).elementsEqual(["--codex-window-size", "width", "0.5"]) == true
    }

    // Only look up running apps when the transcript contains a complete size.
    // An excluded, ambiguous or guessed name must not select a window.
    static func matches(words: [String], suffixes: [(WindowPlacement, PhrasePattern)],
                        spellings: AppNameSpellings, running: () -> [AppCandidate],
                        custom: CustomScriptPhrases?) -> [Self] {
        guard words.count >= 2 else { return [] }
        var apps: [AppCandidate]?
        var found: [Range<Int>: Self] = [:]
        var conflicts = Set<Range<Int>>()
        for (placement, suffix) in suffixes {
            for (start, end) in suffix.matches(in: words, forReservation: true) where start > 0 {
                guard WindowPlacement.valid(words[start..<end], for: placement) else { continue }
                if apps == nil { apps = running() }
                for lower in max(0, start - AppCommandDetector.maximumNameWords)..<start {
                    let name = words[lower..<start].joined(separator: " ")
                    let resolution = AppResolver.resolve(name, among: apps ?? [], allowFuzzy: false, spellings: spellings)
                    if case .none = resolution { continue }
                    guard case .match(let app, _) = resolution, app.pid != nil else { break }
                    let range = lower..<end, text = words[range].joined(separator: " ")
                    if let saved = custom?.command(for: text), !replacesWidthAlias(text, command: saved) { break }
                    if let other = found[range], other.placement != placement { conflicts.insert(range) }
                    found[range] = Self(app: app, name: name, placement: placement,
                        pattern: PhrasePattern(text: text, similar: false, slot: placement.slot))
                    break
                }
            }
        }
        // "Full screen" also has a complete shorter prefix. Admit only the
        // longest phrase for this occurrence and let the shared clock settle it.
        return found.keys.sorted { $0.lowerBound < $1.lowerBound }.compactMap { range in
            guard !conflicts.contains(range),
                  !found.keys.contains(where: { $0 != range && $0.lowerBound == range.lowerBound && $0.upperBound > range.upperBound })
            else { return nil }
            return found[range]
        }
    }
}

extension DesktopCommands {
    func snap(_ app: AppCandidate, to placement: WindowPlacement, expires: Double = .infinity,
              using send: (AppCandidate, WindowPlacement, Double) async -> AgenticMouseSnap.Result = AgenticMouseSnap.perform) async -> AgenticMouseSnap.Result {
        guard !Task.isCancelled, Date().timeIntervalSince1970 < expires, app.pid != nil,
              snapCandidates.filter({ $0.id == app.id }) == [app] else { return .noWindow }
        return await send(app, placement, expires)
    }
}

enum AgenticMouseSnap {
    struct Request: Encodable, Sendable {
        let id: UUID
        let pid: Int32
        let bundle: String
        let launched: Int64
        let side: String
        let sent: Double
    }
    enum Result: String, Sendable {
        case ready, ok, constrained, blocked, noWindow, failed, invalid, unavailable, uncertain
        var message: String {
            switch self {
            case .ready: "Agentic Mouse is ready."
            case .ok: "Window positioned."
            case .constrained: "The app limits how far its window can resize."
            case .blocked: "Check Accessibility access for Agentic Mouse and unlock your Mac."
            case .noWindow: "Open a regular window in that app first."
            case .failed: "Check that the window is visible, resizable and out of full screen."
            case .unavailable: "Open Agentic Mouse 1.3.65 or later to size windows."
            case .invalid: "Update Agentic Mouse to use this window size."
            case .uncertain: "Couldn’t confirm the window size."
            }
        }
    }

    static func perform(_ app: AppCandidate, _ placement: WindowPlacement, _ expires: Double) async -> Result {
        guard let pid = app.pid, let live = NSRunningApplication(processIdentifier: pid),
              !live.isTerminated, !live.isHidden, live.activationPolicy == .regular,
              live.bundleIdentifier == app.id, live.bundleURL == app.url, let launch = live.launchDate else { return .noWindow }
        let request = Request(id: UUID(), pid: pid, bundle: app.id,
            launched: Int64((launch.timeIntervalSince1970 * 1000).rounded()), side: placement.rawValue,
            sent: Date().timeIntervalSince1970)
        return await Task.detached(priority: .userInitiated) { exchange(request, expires: expires) }.value
    }

    static func check() async -> Result {
        let now = Date().timeIntervalSince1970
        let probe = Request(id: UUID(), pid: 0, bundle: "", launched: 0, side: "check", sent: now)
        return await Task.detached { exchange(probe, expires: now + 2.5) }.value
    }

    static func reply(_ data: Data, id: UUID) -> Result {
        let parts = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isWhitespace)
        guard parts.count == 2, parts[0] == id.uuidString else { return .uncertain }
        return Result(rawValue: String(parts[1])) ?? .uncertain
    }

    private static func exchange(_ request: Request, expires: Double) -> Result {
        do {
            let fd = try WarmSpeechSocket.make()
            defer { close(fd) }
            var limit = timeval(tv_sec: 4, tv_usec: 0)
            guard setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size)) == 0,
                  setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size)) == 0 else { return .unavailable }
            let path = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/AgenticMouse/voice-snap-v1.sock").path
            try WarmSpeechSocket.connect(fd, path: path)
            let policy = "anchor apple generic and identifier \"com.ethan.agentic-mouse\" and certificate leaf[subject.OU] = \"T34G959ZG8\""
            var requirement: SecRequirement?
            guard SecRequirementCreateWithString(policy as CFString, [], &requirement) == errSecSuccess,
                  let requirement else { return .unavailable }
            _ = try WarmSpeechPeer.verified(fd, requirement: requirement)
            var payload = try JSONEncoder().encode(request)
            payload.append(10)
            let now = Date().timeIntervalSince1970
            guard now <= expires, now - request.sent < 2.5, payload.count < 1024,
                  payload.withUnsafeBytes({ send(fd, $0.baseAddress, $0.count, 0) }) == payload.count else { return .failed }
            var answer = Data()
            var part = [UInt8](repeating: 0, count: 128)
            while answer.count < 128 {
                let count = recv(fd, &part, part.count, 0)
                guard count > 0 else { return .uncertain }
                answer.append(contentsOf: part.prefix(count))
                if answer.last == 10 { return reply(answer, id: request.id) }
            }
            return .uncertain
        } catch { return .unavailable }
    }
}
