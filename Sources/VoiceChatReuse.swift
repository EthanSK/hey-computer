// Ethan's optional "use existing Voice chat": remember only our own new-chat
// launch, independently of Show Voice and the Ultrafast preference. — GPT-6.1 Sol
import Foundation
import SQLite3

struct VoiceChatReuseTarget {
    let thread: UUID
    let press: (@escaping () throws -> Void) async throws -> Void
}
struct VoiceChatReusePressAttempted: Error { let underlying: Error }

struct VoiceChatReuseSettings: Equatable {
    static let enabledKey = "reuseLastCreatedVoiceChat"
    static let pinnedOnlyKey = "reuseVoiceChatOnlyIfPinned"
    static let rememberedKey = "lastHChatCreatedVoiceChat"
    static let enabledDefault = false
    static let pinnedOnlyDefault = false
    let enabled: Bool
    let pinnedOnly: Bool
    let rememberedThread: UUID?

    init(defaults: UserDefaults = .standard) {
        // Ethan, 8 Dec 2026: existing-chat opening is experimental and defaults off.
        // Preserve each explicit saved choice; the UI uses this same missing-value default.
        // — GPT-6.1 Sol
        enabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? Self.enabledDefault
        // Ethan, 7 Dec 2026: the experimental "Only if still pinned" condition now
        // defaults OFF for fresh installs (this overrides the 28 Nov on-default for
        // this one switch only). A saved true or false is still read unchanged, and
        // reuse's own default above is separate. Keep `pinnedOnlyDefault` as the one
        // source: Settings' @AppStorage fallback reads it too. — Claude Opus 5.5
        pinnedOnly = defaults.object(forKey: Self.pinnedOnlyKey) as? Bool ?? Self.pinnedOnlyDefault
        rememberedThread = defaults.string(forKey: Self.rememberedKey).flatMap(UUID.init(uuidString:))
    }

    enum Eligibility: Equatable {
        case disabled, noRememberedChat, unavailable, notPinned, pinUnknown
        case eligible(UUID)
    }

    func eligibility(metadata: VoiceChatReuseMetadata?, pinned: Bool?) -> Eligibility {
        guard enabled else { return .disabled }
        guard let rememberedThread else { return .noRememberedChat }
        guard let metadata, metadata.thread == rememberedThread, metadata.available,
              !metadata.archived, metadata.voiceCreated else { return .unavailable }
        if pinnedOnly {
            guard let pinned else { return .pinUnknown }
            guard pinned else { return .notPinned }
        }
        return .eligible(rememberedThread)
    }
}

struct VoiceChatReuseMetadata: Equatable {
    let thread: UUID
    let createdAtMilliseconds: Int64?
    let available: Bool
    let archived: Bool
    let voiceCreated: Bool

    static func live(thread: UUID) -> Self? {
        let catalogue = VoiceTimeline.databaseURL()
        let home = catalogue.deletingLastPathComponent().deletingLastPathComponent()
        guard let database = try? FileManager.default.contentsOfDirectory(at: home, includingPropertiesForKeys: nil)
            .filter({ $0.lastPathComponent.range(of: #"^state_[0-9]+\.sqlite$"#, options: .regularExpression) != nil })
            .sorted(by: { $0.lastPathComponent.compare($1.lastPathComponent, options: .numeric) == .orderedDescending }).first else { return nil }
        return read(thread: thread, stateDatabase: database, catalogueDatabase: catalogue)
    }

    // Same read-only private catalogue/state owners as VoiceTimeline and reply
    // origin validation. Missing/changed schemas remain unknown, never eligible.
    static func read(thread: UUID, stateDatabase: URL, catalogueDatabase: URL) -> Self? {
        func open(_ url: URL) -> OpaquePointer? {
            var db: OpaquePointer?
            guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
                if let db { sqlite3_close(db) }; return nil
            }
            return db
        }
        guard let state = open(stateDatabase) else { return nil }
        defer { sqlite3_close(state) }
        guard let catalogue = open(catalogueDatabase) else { return nil }
        defer { sqlite3_close(catalogue) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        func query(_ db: OpaquePointer, _ sql: String) -> OpaquePointer? {
            var result: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &result, nil) == SQLITE_OK, let result else { return nil }
            let text = thread.uuidString.lowercased()
            guard sqlite3_bind_text(result, 1, text, -1, transient) == SQLITE_OK else {
                sqlite3_finalize(result); return nil
            }
            return result
        }
        guard let row = query(state, "SELECT created_at_ms, archived, thread_source FROM threads WHERE lower(id)=?") else { return nil }
        defer { sqlite3_finalize(row) }
        let status = sqlite3_step(row)
        if status == SQLITE_DONE {
            return .init(thread: thread, createdAtMilliseconds: nil, available: false, archived: false, voiceCreated: false)
        }
        guard status == SQLITE_ROW, sqlite3_column_type(row, 1) == SQLITE_INTEGER,
              let kind = sqlite3_column_text(row, 2) else { return nil }
        let created = sqlite3_column_type(row, 0) == SQLITE_INTEGER ? sqlite3_column_int64(row, 0) : nil
        let archived = sqlite3_column_int(row, 1) != 0
        let voiceCreated = String(cString: kind) == "voice_chat"
        guard sqlite3_step(row) == SQLITE_DONE,
              let entry = query(catalogue, "SELECT missing_candidate FROM local_thread_catalog WHERE host_id='local' AND lower(thread_id)=?") else { return nil }
        defer { sqlite3_finalize(entry) }
        switch sqlite3_step(entry) {
        case SQLITE_DONE:
            return .init(thread: thread, createdAtMilliseconds: created, available: false, archived: archived, voiceCreated: voiceCreated)
        case SQLITE_ROW:
            guard sqlite3_column_type(entry, 0) == SQLITE_INTEGER else { return nil }
            let available = sqlite3_column_int(entry, 0) == 0
            guard sqlite3_step(entry) == SQLITE_DONE else { return nil }
            return .init(thread: thread, createdAtMilliseconds: created, available: available, archived: archived, voiceCreated: voiceCreated)
        default: return nil
        }
    }
}

// This tracker can only be armed at a successful ordinary new-chat dispatch.
// Observing a manual call, opening Show Voice or restarting H Chat cannot arm it.
// Native call identity still comes from the existing VoicePeerReceipt owner.
struct VoiceChatCreationTracker {
    struct Pending {
        let sent: Date
        let pid: Int32
        var call: VoicePeerCall?
        var settledBeforeCreation: Date?
    }
    private(set) var pending: Pending?

    mutating func arm(sent: Date, pid: Int32) {
        pending = pid > 0 && Self.milliseconds(sent) != nil ? .init(sent: sent, pid: pid, call: nil) : nil
    }
    mutating func cancel() { pending = nil }

    // A key arriving before Codex even created the chat used to invalidate creation
    // while Model Bar continued with a new baseline. Never relax the guard on a
    // bound call, a click, further input, or an already-created chat. — GPT-6.3 Astra
    mutating func acceptSettledInput(from old: [UInt32], to quiet: [UInt32], at now: Date) -> Bool {
        guard var launch = pending, launch.call == nil, launch.settledBeforeCreation == nil,
              old.count == 4, old.dropFirst() == quiet.dropFirst(), old[0] &+ 1 == quiet.first,
              (0..<30).contains(now.timeIntervalSince(launch.sent)) else { cancel(); return false }
        launch.settledBeforeCreation = now
        pending = launch
        return true
    }

    mutating func observe(_ state: VoicePeerReceipt, metadata: VoiceChatReuseMetadata?,
                          uninterrupted: Bool, at now: Date) -> UUID? {
        guard var pending else { return nil }
        guard uninterrupted, (0...30).contains(now.timeIntervalSince(pending.sent)) else {
            self.pending = nil; return nil
        }
        if pending.call != nil, state.status == .inactive { self.pending = nil; return nil }
        guard state.status == .active, let call = state.call else { return nil }
        guard call.pid == pending.pid, pending.call == nil || pending.call == call else {
            self.pending = nil; return nil
        }
        guard let sent = Self.milliseconds(pending.sent), let nowMilliseconds = Self.milliseconds(now),
              let started = state.startedAtMilliseconds, started >= sent, started <= nowMilliseconds else { return nil }
        // Bind before awaiting metadata: a later replacement cannot take over
        // the original launch merely because the first catalogue row was late.
        pending.call = call; self.pending = pending
        guard let metadata else { return nil }
        // A new Voice session can precede insertion into both local catalogues.
        if metadata.thread == call.thread, !metadata.available, metadata.createdAtMilliseconds == nil,
           !metadata.archived, !metadata.voiceCreated { return nil }
        if let settled = pending.settledBeforeCreation {
            guard let boundary = Self.milliseconds(settled), started > boundary,
                  let created = metadata.createdAtMilliseconds, created > boundary else {
                self.pending = nil; return nil
            }
        }
        guard metadata.thread == call.thread, !metadata.archived,
              metadata.voiceCreated, let created = metadata.createdAtMilliseconds,
              created >= sent, created <= nowMilliseconds else {
            self.pending = nil; return nil
        }
        // A new thread can reach the state database before the catalogue. Keep
        // its already-bound call until a metadata event or the same finite expiry.
        guard metadata.available else { return nil }
        self.pending = nil
        return call.thread
    }

    private static func milliseconds(_ date: Date) -> Int64? {
        let value = date.timeIntervalSince1970 * 1000
        return value.isFinite && value >= 0 && value < Double(Int64.max) ? Int64(value) : nil
    }
}

extension VoiceTimeline {
    // 19 Dec: Codex granted the first tool turn 52 seconds after Start.
    // Use only exact local session metadata. A second turn, a different call,
    // a missing boundary or an End cannot authorize a late speed change.
    // No transcript, title or message content is read. — GPT-6.3 Astra
    static func firstVoiceHandoff(_ call: VoicePeerCall, database: URL = databaseURL()) -> Date? {
        var db: OpaquePointer?
        guard sqlite3_open_v2(database.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              let db else { if let db { sqlite3_close(db) }; return nil }
        defer { sqlite3_close(db) }
        let sql = """
            SELECT json_extract(payload_json,'$.type'),json_extract(payload_json,'$.occurredAtMs'),
                   json_extract(payload_json,'$.sessionId'),json_extract(payload_json,'$.turnId')
            FROM thread_timeline_ledger
            WHERE host_id='local' AND thread_id=? AND json_extract(payload_json,'$.type')
                  IN ('session-started','session-ended','voice-work-claimed')
            ORDER BY sequence LIMIT 3
            """
        var query: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &query, nil) == SQLITE_OK, let query else { return nil }
        defer { sqlite3_finalize(query) }
        sqlite3_bind_text(query, 1, call.thread.uuidString.lowercased(), -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        func boundary(_ name: String) -> Int64? {
            guard sqlite3_step(query) == SQLITE_ROW, let kind = sqlite3_column_text(query, 0),
                  String(cString: kind) == name, sqlite3_column_type(query, 1) == SQLITE_INTEGER,
                  let session = sqlite3_column_text(query, 2), UUID(uuidString: String(cString: session)) == call.session else { return nil }
            return sqlite3_column_int64(query, 1)
        }
        guard let start = boundary("session-started"), let handoff = boundary("voice-work-claimed"), handoff >= start,
              let turn = sqlite3_column_text(query, 3), UUID(uuidString: String(cString: turn)) != nil,
              sqlite3_step(query) == SQLITE_DONE else { return nil }
        return Date(timeIntervalSince1970: Double(handoff) / 1000)
    }
}
