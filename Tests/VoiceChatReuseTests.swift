// Reuse ownership/defaults and real read-only metadata queries on disposable databases.
// No desktop call, navigation, microphone, recording, model or native action. — GPT-6.1 Sol
import Foundation
import SQLite3

@main enum VoiceChatReuseTests {
    static func main() throws {
        var checks = 0
        func check(_ value: @autoclosure () -> Bool, _ why: String) {
            precondition(value(), why); checks += 1
        }
        let domain = "HelloChat.VoiceReuseTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let thread = UUID(), session = UUID()
        let call = VoicePeerCall(token: "\(thread):\(session):123")!
        let sent = Date(timeIntervalSince1970: 100), now = sent.addingTimeInterval(1)
        func metadata(_ id: UUID = thread, created: Int64? = 100_100,
                      available: Bool = true, archived: Bool = false, voice: Bool = true) -> VoiceChatReuseMetadata {
            .init(thread: id, createdAtMilliseconds: created, available: available, archived: archived, voiceCreated: voice)
        }
        let active = VoicePeerReceipt(status: .active, call: call, startedAtMilliseconds: 100_200)
        var settings = VoiceChatReuseSettings(defaults: defaults)
        check(!settings.enabled && !settings.pinnedOnly && settings.rememberedThread == nil,
              "Fresh profiles keep experimental reuse off without inventing a remembered chat")
        check(settings.eligibility(metadata: metadata(), pinned: nil) == .disabled, "Unset reuse uses the normal new-chat path")
        check(settings.eligibility(metadata: metadata(), pinned: true) == .disabled, "A pinned chat does not implicitly enable reuse")
        check(defaults.object(forKey: VoiceChatReuseSettings.enabledKey) == nil, "Reading the default does not save a choice")
        defaults.set(true, forKey: VoiceChatReuseSettings.pinnedOnlyKey)
        check(!VoiceChatReuseSettings(defaults: defaults).enabled, "A saved nested condition cannot enable its experimental parent")
        defaults.removeObject(forKey: VoiceChatReuseSettings.pinnedOnlyKey)
        defaults.set(false, forKey: VoiceChatReuseSettings.enabledKey)
        check(!VoiceChatReuseSettings(defaults: defaults).enabled, "An existing explicit off choice survives the new default")
        defaults.set(true, forKey: VoiceChatReuseSettings.enabledKey)
        settings = .init(defaults: defaults)
        check(settings.eligibility(metadata: metadata(), pinned: true) == .noRememberedChat, "No remembered chat uses the normal new-chat path")
        defaults.set("not-a-uuid", forKey: VoiceChatReuseSettings.rememberedKey)
        check(VoiceChatReuseSettings(defaults: defaults).rememberedThread == nil, "Malformed saved identity is ineligible")
        defaults.set(thread.uuidString, forKey: VoiceChatReuseSettings.rememberedKey)
        settings = .init(defaults: defaults)
        // Absent pinned-only value (fresh default off): a valid unpinned or unresolved-pin chat qualifies.
        check(settings.eligibility(metadata: metadata(), pinned: false) == .eligible(thread), "Fresh default: a valid unpinned chat qualifies")
        check(settings.eligibility(metadata: metadata(), pinned: nil) == .eligible(thread), "Fresh default: no pin lookup is needed")
        // An explicit saved true is preserved exactly (the prior on-default users and anyone who opts in).
        defaults.set(true, forKey: VoiceChatReuseSettings.pinnedOnlyKey)
        settings = .init(defaults: defaults)
        check(settings.pinnedOnly, "An explicit saved pinned-only true survives the new off default")
        check(settings.eligibility(metadata: metadata(), pinned: true) == .eligible(thread), "Exact available Voice-created pinned chat qualifies")
        check(settings.eligibility(metadata: metadata(), pinned: false) == .notPinned, "Unpinning disables reuse with pinned-only on")
        check(settings.eligibility(metadata: metadata(), pinned: nil) == .pinUnknown, "Unresolved current-account pin cannot authorize reuse")
        for data in [nil, metadata(UUID()), metadata(available: false), metadata(archived: true), metadata(voice: false)] {
            check(settings.eligibility(metadata: data, pinned: true) == .unavailable, "Missing, archived, manual or wrong-ID chat refuses reuse")
        }
        defaults.set(false, forKey: VoiceChatReuseSettings.pinnedOnlyKey)
        settings = .init(defaults: defaults)
        check(settings.eligibility(metadata: metadata(), pinned: false) == .eligible(thread), "Explicit pinned-only off allows a valid unpinned chat")
        check(settings.eligibility(metadata: metadata(), pinned: nil) == .eligible(thread), "Pin lookup is unnecessary only when the user disabled that condition")
        check(VoiceChatReuseSettings(defaults: UserDefaults(suiteName: domain)!).rememberedThread == thread,
              "The same preferences domain retains the exact identity across owner recreation")

        var tracker = VoiceChatCreationTracker()
        // 19 December startup. A single late shortcut before chat creation.
        let baseline: [UInt32] = [10,2,3,4], quiet: [UInt32] = [11,2,3,4]
        let later = VoicePeerReceipt(status: .active, call: call, startedAtMilliseconds: 103_000)
        let opened = sent.addingTimeInterval(6)
        tracker.arm(sent: sent, pid: 123)
        check(tracker.acceptSettledInput(from: baseline, to: quiet, at: now), "Accept one pre-creation key")
        check(tracker.observe(later, metadata: metadata(created: nil, available: false, voice: false),
                              uninterrupted: true, at: opened) == nil && tracker.pending?.call == call, "Wait for state row")
        check(tracker.observe(later, metadata: metadata(created: 102_800), uninterrupted: true, at: opened) == thread,
              "Confirmed new chat can use the same settled baseline")
        for input: [UInt32] in [[12,2,3,4],[10,3,3,4],[11,2,4,4],[11,2,3,5],[]] {
            tracker.arm(sent: sent, pid: 123)
            check(!tracker.acceptSettledInput(from: baseline, to: input, at: now) && tracker.pending == nil, "Cancel on real input")
        }
        for stamp: Int64 in [100_100,101_000] {
            tracker.arm(sent: sent, pid: 123)
            _ = tracker.acceptSettledInput(from: baseline, to: quiet, at: now)
            check(tracker.observe(later, metadata: metadata(created: stamp), uninterrupted: true, at: opened) == nil
                    && tracker.pending == nil, "Never absorb a key after chat creation")
        }
        tracker.arm(sent: sent, pid: 123)
        _ = tracker.observe(active, metadata: nil, uninterrupted: true, at: now)
        check(!tracker.acceptSettledInput(from: baseline, to: quiet, at: now), "Keep bound chat input guard")
        var prefs = VoiceStartupActions.read(defaults)
        check(prefs.applyDefaults && prefs.commandID.isEmpty, "No custom action on upgrade")
        prefs.applyDefaults = false; prefs.commandID = "chosen"; prefs.save(defaults)
        check(VoiceStartupActions.read(defaults) == prefs, "Read one saved selection")
        let request = UUID()
        for test in 0...7 {
            var grant = VoiceStartupCommand(launch: request, call: call, generation: 1, input: quiet,
                                            deadline: opened, commandID: "chosen")
            let actual = grant.take(launch: test == 1 ? UUID() : request,
                                    call: test == 2 ? .init(status: .inactive) : test == 3 ? .init(status: .active) : active,
                                    generation: test == 4 ? 2 : 1, selection: test == 5 ? "other" : "chosen",
                                    input: test == 6 ? baseline : quiet, now: test == 7 ? opened : now)
            check(actual == (test == 0 ? "chosen" : nil), "Recheck startup ownership and choice")
            check(grant.take(launch: request, call: active, generation: 1, selection: "chosen", input: quiet, now: now) == nil,
                  "Never replay a side effect")
        }
        check(tracker.observe(active, metadata: metadata(), uninterrupted: true, at: now) == nil,
              "Manual/Show Voice observations cannot remember a chat without our dispatch")
        tracker.arm(sent: sent, pid: 123)
        check(tracker.observe(.init(status: .inactive), metadata: nil, uninterrupted: true, at: now) == nil && tracker.pending != nil,
              "Before identity arrives the existing observer may report inactive")
        check(tracker.observe(active, metadata: metadata(), uninterrupted: true, at: now) == thread && tracker.pending == nil,
              "A fresh call and genuinely new Voice-created chat resolve the app-owned launch once")
        check(tracker.observe(active, metadata: metadata(), uninterrupted: true, at: now) == nil, "Repeated observations never remember twice")
        tracker.arm(sent: sent, pid: 123)
        _ = tracker.observe(active, metadata: nil, uninterrupted: true, at: now)
        tracker.arm(sent: sent.addingTimeInterval(0.3), pid: 123)
        check(tracker.observe(active, metadata: metadata(), uninterrupted: true, at: now) == nil && tracker.pending?.call == nil,
              "An older metadata result cannot adopt the old call after a newer launch is armed")
        tracker.arm(sent: sent, pid: 123)
        check(tracker.observe(active, metadata: nil, uninterrupted: true, at: now) == nil && tracker.pending?.call == call,
              "Bind the first fresh session while metadata is incomplete")
        let replacement = VoicePeerCall(token: "\(UUID()):\(UUID()):123")!
        check(tracker.observe(.init(status: .active, call: replacement, startedAtMilliseconds: 100_300),
                              metadata: metadata(replacement.thread), uninterrupted: true, at: now) == nil && tracker.pending == nil,
              "A replacement call cannot take a launch whose metadata was delayed")
        tracker.arm(sent: sent, pid: 123)
        _ = tracker.observe(active, metadata: nil, uninterrupted: true, at: now)
        check(tracker.observe(.init(status: .unknown), metadata: metadata(), uninterrupted: true, at: now) == nil && tracker.pending?.call == call,
              "Unknown reads retain ownership without promoting stale metadata")
        check(tracker.observe(.init(status: .inactive), metadata: metadata(), uninterrupted: true, at: now) == nil && tracker.pending == nil,
              "The bound call ending retires the pending creation")
        tracker.arm(sent: sent, pid: 123)
        check(tracker.observe(active, metadata: metadata(available: false), uninterrupted: true, at: now) == nil && tracker.pending?.call == call,
              "State arriving before the catalogue retains the exact first new-call identity")
        check(tracker.observe(active, metadata: metadata(), uninterrupted: true, at: now) == thread,
              "A later catalogue event completes that same app-created chat")
        for data in [metadata(created: nil), metadata(created: 99_999), metadata(created: 200_000),
                     metadata(archived: true), metadata(voice: false), metadata(UUID())] {
            tracker.arm(sent: sent, pid: 123)
            check(tracker.observe(active, metadata: data, uninterrupted: true, at: now) == nil && tracker.pending == nil,
                  "An old, future, unavailable, archived, manual or different chat is never adopted")
        }
        for time in [sent.addingTimeInterval(-1), sent.addingTimeInterval(31)] {
            tracker.arm(sent: sent, pid: 123)
            check(tracker.observe(active, metadata: metadata(), uninterrupted: true, at: time) == nil && tracker.pending == nil,
                  "Expired or backwards-clock launch cannot remember a chat")
        }
        tracker.arm(sent: sent, pid: 123)
        check(tracker.observe(active, metadata: metadata(), uninterrupted: false, at: now) == nil && tracker.pending == nil,
              "Physical input that could introduce a concurrent manual call relinquishes remembering")
        for time in [Date(timeIntervalSince1970: .infinity), Date(timeIntervalSince1970: -.infinity),
                     Date(timeIntervalSince1970: .nan), Date(timeIntervalSince1970: -1)] {
            tracker.arm(sent: time, pid: 123)
            check(tracker.pending == nil, "Malformed launch clocks never overflow or arm an identity")
        }
        tracker.arm(sent: sent, pid: 0)
        check(tracker.pending == nil, "No process identity means no pending ownership")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("HChatReuse-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let stateURL = folder.appendingPathComponent("state.sqlite"), catalogueURL = folder.appendingPathComponent("catalogue.sqlite")
        func database(_ path: URL, sql: String) throws {
            var db: OpaquePointer?
            guard sqlite3_open(path.path, &db) == SQLITE_OK, let db else { throw CocoaError(.fileWriteUnknown) }
            defer { sqlite3_close(db) }
            guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
        }
        let id = thread.uuidString.lowercased()
        try database(stateURL, sql: "CREATE TABLE threads(id TEXT,created_at_ms INTEGER,archived INTEGER,thread_source TEXT); INSERT INTO threads VALUES('\(id)',100100,0,'voice_chat');")
        try database(catalogueURL, sql: "CREATE TABLE local_thread_catalog(host_id TEXT,thread_id TEXT,missing_candidate INTEGER); INSERT INTO local_thread_catalog VALUES('local','\(id)',0);")
        try database(catalogueURL, sql: "CREATE TABLE thread_timeline_ledger(host_id TEXT, thread_id TEXT, payload_json TEXT, sequence INTEGER);")
        func add(_ type: String, _ stamp: Int, _ token: UUID) throws {
            let record: [String: Any] = ["type": type, "sessionId": token.uuidString, "occurredAtMs": stamp, "turnId": UUID().uuidString]
            let json = String(decoding: try JSONSerialization.data(withJSONObject: record), as: UTF8.self)
            try database(catalogueURL, sql: "INSERT INTO thread_timeline_ledger VALUES('local','\(id)','\(json)',\(stamp));")
        }
        try add("session-started", 103000, session)
        check(VoiceTimeline.firstVoiceHandoff(call, database: catalogueURL) == nil, "No handoff on connection alone")
        try add("voice-work-claimed", 152000, session)
        let firstTurn = VoiceTimeline.firstVoiceHandoff(call, database: catalogueURL)
        check(firstTurn == sent.addingTimeInterval(52), "Late first tool handoff is bound to its exact session")
        check(VoiceTimeline.firstVoiceHandoff(VoicePeerCall(token: "\(thread):\(UUID()):123")!, database: catalogueURL) == nil, "Wrong session")
        let choice = NewVoiceDefaults(model: "gpt-6.3-astra", speed: "fast", reasoning: "medium")
        var handoff = VoiceDefaultsHandoff(call: call, input: quiet, deadline: sent.addingTimeInterval(30), preferences: choice, target: choice)
        let laterTurn = sent.addingTimeInterval(55)
        handoff.delegateUnattempted()
        check(handoff.take(for: call, input: quiet, at: laterTurn, preferences: choice, openingTurn: firstTurn) == nil,
              "Never revive a native setup operation")
        handoff.finish(.init(status: "confirmed", thread: thread, speed: nil, model: choice.model))
        check(handoff.take(for: call, input: baseline, at: laterTurn, preferences: choice, openingTurn: firstTurn) == nil,
              "Later input cancels the grant")
        check(handoff.take(for: call, input: quiet, at: sent.addingTimeInterval(82), preferences: choice, openingTurn: firstTurn) == nil,
              "The new opportunity expires from the handoff, not from this read")
        check(handoff.take(for: call, input: quiet, at: laterTurn, preferences: choice, openingTurn: firstTurn) == ["speed": "fast"],
              "Only unresolved per-chat Fast can be granted")
        check(handoff.take(for: call, input: quiet, at: laterTurn, preferences: choice, openingTurn: firstTurn) == nil, "One grant only")
        try add("voice-work-claimed", 160000, session)
        check(VoiceTimeline.firstVoiceHandoff(call, database: catalogueURL) == nil, "Another handoff cannot refresh the grant")
        try database(catalogueURL, sql: "DELETE FROM thread_timeline_ledger WHERE sequence=160000")
        try add("session-ended", 161000, session)
        check(VoiceTimeline.firstVoiceHandoff(call, database: catalogueURL) == nil, "Ended call")
        func read() -> VoiceChatReuseMetadata? { .read(thread: thread, stateDatabase: stateURL, catalogueDatabase: catalogueURL) }
        check(read() == metadata(), "Actual read-only queries decode the current two private schemas")
        let stateBefore = try Data(contentsOf: stateURL), catalogueBefore = try Data(contentsOf: catalogueURL)
        _ = read()
        let stateAfter = try Data(contentsOf: stateURL), catalogueAfter = try Data(contentsOf: catalogueURL)
        check(stateAfter == stateBefore, "Metadata lookup never writes the state database")
        check(catalogueAfter == catalogueBefore, "Metadata lookup never writes the catalogue")
        try database(stateURL, sql: "UPDATE threads SET archived=1;")
        check(read()?.archived == true, "Read the actual current archived flag")
        try database(stateURL, sql: "UPDATE threads SET archived=0,thread_source='user';")
        check(read()?.voiceCreated == false, "Ordinary/manual chat provenance cannot impersonate a Voice-created thread")
        try database(stateURL, sql: "UPDATE threads SET thread_source='voice_chat';")
        try database(catalogueURL, sql: "UPDATE local_thread_catalog SET missing_candidate=1;")
        check(read()?.available == false, "Removed catalogue entry is ineligible")
        try database(catalogueURL, sql: "UPDATE local_thread_catalog SET missing_candidate=0; INSERT INTO local_thread_catalog VALUES('local','\(id)',0);")
        check(read() == nil, "Duplicate matching catalogue rows make evidence unknown")
        try database(catalogueURL, sql: "DELETE FROM local_thread_catalog; INSERT INTO local_thread_catalog VALUES('remote','\(id)',0);")
        check(read()?.available == false, "Remote catalogue state cannot qualify local navigation")
        try database(stateURL, sql: "DELETE FROM threads;")
        check(read()?.available == false, "Missing native state cannot qualify a remembered chat")
        check(VoiceChatReuseMetadata.read(thread: thread, stateDatabase: folder.appendingPathComponent("missing.sqlite"), catalogueDatabase: catalogueURL) == nil,
              "Read-only open never creates a missing database")
        check(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("missing.sqlite").path), "No missing database was created")
        print("\(checks) Voice chat reuse ownership/settings/metadata checks passed; no call or native action.")
    }
}
