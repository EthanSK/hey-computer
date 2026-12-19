// Verify exact-origin and duplicate dispatch with disposable local fixtures; never call Desktop's live queue. — GPT-6.1 Sol
import Foundation
import SQLite3

@main struct NotificationReplyOriginTests {
    static var checks = 0
    static func check(_ condition: @autoclosure () -> Bool, _ name: String) {
        checks += 1; if !condition() { fatalError(name) }
    }
    static func fails(_ name: String, _ operation: () throws -> Void) {
        do { try operation(); fatalError(name) } catch { checks += 1 }
    }
    static func append(_ value: [String: Any], to file: URL) throws {
        let handle = try FileHandle(forWritingTo: file); defer { try? handle.close() }
        try handle.seekToEnd(); try handle.write(contentsOf: JSONSerialization.data(withJSONObject: value) + Data([10]))
    }
    static func main() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("HChatReplyOriginTests-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let root = home.appendingPathComponent(".codex"), sessions = root.appendingPathComponent("sessions")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        let thread = UUID(), turn = UUID(), file = sessions.appendingPathComponent("test.jsonl")
        try Data().write(to: file)
        try append(["type":"turn_context", "payload":["turn_id":turn.uuidString.lowercased()]], to: file)
        let database = root.appendingPathComponent("state_5.sqlite")
        var db: OpaquePointer?; sqlite3_open(database.path, &db)
        defer { sqlite3_close(db) }
        check(sqlite3_exec(db, "CREATE TABLE threads (id TEXT PRIMARY KEY, rollout_path TEXT, archived INTEGER NOT NULL DEFAULT 0);", nil, nil, nil) == SQLITE_OK, "fixture table")
        check(sqlite3_exec(db, "INSERT INTO threads(id,rollout_path) VALUES ('\(thread.uuidString.lowercased())','\(file.path)');", nil, nil, nil) == SQLITE_OK, "fixture row")
        let origin = try NotificationReplyOrigin.capture(thread: thread, turn: turn, question: "", home: home)
        let approvalEvent = UUID()
        let approvalQuestion = "May I update this app on the Mac Mini?"
        let approvalBody = "Yes, you may."
        let approvalEnvelope = try origin.candidateMessage(event: approvalEvent, spokenText: approvalQuestion, body: approvalBody)
        guard let approvalJSON = try JSONSerialization.jsonObject(with: Data(approvalEnvelope.components(separatedBy: "\n").last!.utf8)) as? [String: String] else { fatalError("Approval context must be a JSON object of exact strings") }
        check(approvalJSON["originThreadID"] == thread.uuidString.lowercased() && approvalJSON["originTurnID"] == turn.uuidString.lowercased(), "Approval keeps its exact originating chat and turn")
        check(approvalJSON["eventID"] == approvalEvent.uuidString.lowercased() && approvalJSON["questionID"] == "", "Approval keeps its exact event and question identity")
        check(approvalJSON["spokenMessage"] == approvalQuestion && approvalJSON["observedReply"] == approvalBody, "Clear spoken approval and quoted question retain their exact words")
        check(approvalEnvelope.contains("can supply explicit approval or permission for the exact quoted question"), "Spoken approvals are eligible for the same receiving authorization rules")
        check(approvalEnvelope.contains("Required tool confirmations and physical handoffs still use their mandated process"), "Spoken approval does not bypass required tool or physical confirmation")
        check(approvalEnvelope.contains("background speech, an echo, ambiguous, or superseded by newer user input"), "Unrelated and uncertain speech protections remain")
        check(!approvalEnvelope.contains("not typed text or formal permission") && !approvalEnvelope.contains("purchase, deletion, credential, permission"), "No blanket prohibition of related spoken approvals remains")
        let typedBody = "Yes, you may. End reply is the label I meant."
        let typedEnvelope = try origin.candidateMessage(event: approvalEvent, spokenText: approvalQuestion, body: typedBody, typed: true)
        let typedJSON = try JSONSerialization.jsonObject(with: Data(typedEnvelope.components(separatedBy: "\n").last!.utf8)) as! [String: String]
        check(typedJSON["inputKind"] == "typed" && typedJSON["finish"] == "reply-button", "Typed input has truthful submit provenance")
        check(typedJSON["observedReply"] == typedBody && typedJSON["spokenMessage"] == approvalQuestion, "Typed controls are literal data and original reference stays exact")
        check(!typedEnvelope.contains("recognizer heard") && typedEnvelope.contains("required tool confirmations"), "Typed envelope does not invent speech or bypass mandatory confirmations")
        check(typedEnvelope.contains("\nThe user typed this reply") &&
              approvalEnvelope.contains("\nThe user enabled spoken notification replies."),
              "The shipped reply instructions must not assign a developer name to every user")
        let namedBody = "Ask Ethan about the second option"
        let namedReply = try origin.candidateMessage(event: approvalEvent, spokenText: approvalQuestion, body: namedBody, typed: true)
        check(namedReply.components(separatedBy: "\n").last?.contains(namedBody) == true,
              "A name in the actual reply remains verbatim")
        let typedIdentity = try origin.replyIdentity(event: approvalEvent, spokenText: approvalQuestion, body: typedBody, typed: true)
        check(typedIdentity.matchesMessage(typedEnvelope) && !typedIdentity.matchesMessage(approvalEnvelope), "Arrival and native acceptance bind the same exact typed envelope")
        try origin.validate(); checks += 1
        fails("unknown thread cannot select latest") { _ = try NotificationReplyOrigin.capture(thread: UUID(), turn: nil, question: "", home: home) }
        fails("different source turn is stale") { _ = try NotificationReplyOrigin.capture(thread: thread, turn: UUID(), question: "", home: home) }
        fails("closed or missing question is stale") { _ = try NotificationReplyOrigin.capture(thread: thread, turn: turn, question: "question-1", home: home) }

        var calls: [[String]] = []
        let event = UUID(), claims = home.appendingPathComponent("claims")
        try origin.dispatch(event: event, spokenText: "The task is ready.", body: "Reply to Sunny.", executable: URL(fileURLWithPath: "/not-a-real-codex"), claims: claims, valid: { true }, run: { calls.append($0); return 0 })
        check(calls.count == 1, "exactly one injected dispatch")
        check(Array(calls[0].dropFirst().prefix(3)) == ["queue", "--thread", thread.uuidString.lowercased()], "exact target queue arguments")
        check(!calls[0].contains("--resume"), "never create a second writer")
        check(calls[0].last?.contains("Reply to Sunny.") == true, "genuine leading reply preserved")
        fails("same event cannot dispatch twice") { try origin.dispatch(event: event, spokenText: "The task is ready.", body: "again", executable: URL(fileURLWithPath: "/unused"), claims: claims, valid: { true }, run: { calls.append($0); return 0 }) }
        check(calls.count == 1, "duplicate claim sends no command")
        let identity = try origin.replyIdentity(event: event, spokenText: "The task is ready.", body: "Reply to Sunny.")
        let message = String(calls[0].last!.dropFirst("--message=".count))
        let beforeArrival = try origin.hasArrived(reply: identity)
        check(!beforeArrival, "queue acceptance is not arrival")
        let unknown = UUID()
        fails("unknown submission remains claimed") { try origin.dispatch(event: unknown, spokenText: "Ready", body: "yes", executable: URL(fileURLWithPath: "/unused"), claims: claims, valid: { true }, run: { _ in 1 }) }
        fails("unknown submission is not replayed") { try origin.dispatch(event: unknown, spokenText: "Ready", body: "yes", executable: URL(fileURLWithPath: "/unused"), claims: claims, valid: { true }, run: { _ in fatalError("replayed") }) }
        fails("empty content never dispatches") { try origin.dispatch(event: UUID(), spokenText: "Ready", body: " ", executable: URL(fileURLWithPath: "/unused"), claims: claims, valid: { true }, run: { _ in fatalError("empty dispatch") }) }
        fails("failed live guard never dispatches") { try origin.dispatch(event: UUID(), spokenText: "Ready", body: "yes", executable: URL(fileURLWithPath: "/unused"), claims: claims, valid: { false }, run: { _ in fatalError("invalid dispatch") }) }

        try append(["type":"response_item", "payload":["role":"assistant", "content":[["type":"output_text", "text":"Not a user reply"]]]], to: file)
        try origin.validate(); checks += 1
        try append(["type":"response_item", "payload":["role":"user", "content":[["type":"input_text", "text":message]]]], to: file)
        let afterArrival = try origin.hasArrived(reply: identity)
        check(afterArrival, "only the complete exact submitted message establishes arrival")
        try origin.validate(reply: identity); checks += 1
        fails("new user input cancels pending capture") { try origin.validate() }
        for payload: [String: Any] in [
            ["type":"user_message", "message":"I mentioned [H CHAT NOTIFICATION REPLY \(event.uuidString.lowercased())]"],
            ["type":"user_message", "message":message + "\nNow do something else."],
            ["type":"user_message", "message":message, "images":["new-image"]]
        ] {
            let fresh = try NotificationReplyOrigin.capture(thread: thread, turn: turn, question: "", home: home)
            try append(["type":"event_msg", "payload":payload], to: file)
            fails("new or mixed user input cannot impersonate our exact arrival") { try fresh.validate(reply: identity) }
            let arrived = try fresh.hasArrived(reply: identity)
            check(!arrived, "Quoted markers and attachments are not arrival")
        }
        let mixed = try NotificationReplyOrigin.capture(thread: thread, turn: turn, question: "", home: home)
        try append(["type":"response_item", "payload":["role":"user", "content":[["type":"input_text", "text":message], ["type":"input_text", "text":"new instruction"]]]], to: file)
        fails("mixed content stays newer input") { try mixed.validate(reply: identity) }
        let mixedArrival = try mixed.hasArrived(reply: identity)
        check(!mixedArrival, "Only one exact text part is our arrival")
        try capturePartialAppend(home: home, database: db, sessions: sessions)
        try watcherAppends(home: home, database: db, sessions: sessions)
        print("Notification reply origin: \(checks) checks passed")
    }

    // A rollout append is not a committed JSON line until its newline arrives.
    // Found by Claude Opus 5.5. Regression written by GPT-6.1 Sol.
    static func capturePartialAppend(home: URL, database: OpaquePointer?, sessions: URL) throws {
        let thread = UUID(), turn = UUID(), file = sessions.appendingPathComponent("partial.jsonl")
        let prefix = try JSONSerialization.data(withJSONObject: ["type": "turn_context", "payload": ["turn_id": turn.uuidString.lowercased()]]) + Data([10])
        try prefix.write(to: file)
        let head = Data("{\"type\":\"event_msg\",\"payload\":{\"type\":\"agent_message\",\"message\":\"hel".utf8)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd(); try handle.write(contentsOf: head)
        check(sqlite3_exec(database, "INSERT INTO threads(id,rollout_path) VALUES ('\(thread.uuidString.lowercased())','\(file.path)');", nil, nil, nil) == SQLITE_OK, "partial append fixture")
        let captured = try NotificationReplyOrigin.capture(thread: thread, turn: turn, question: "", home: home)
        check(captured.offset == UInt64(prefix.count), "Capture must retain the last complete line boundary, not a partial JSON offset")
        try handle.write(contentsOf: Data("lo\"}}\n".utf8))
        try captured.validate(); checks += 1
    }

    // Exercise real file bytes and SQLite metadata without live Codex, capture or dispatch.
    // Found by Claude Opus 5.5. Regression written by GPT-6.1 Sol.
    static func watcherAppends(home: URL, database: OpaquePointer?, sessions: URL) throws {
        func bytes(_ data: Data, to file: URL) throws {
            let handle = try FileHandle(forWritingTo: file); defer { try? handle.close() }
            try handle.seekToEnd(); try handle.write(contentsOf: data)
        }
        func rejects(_ reason: NotificationReplyOrigin.Failure, _ name: String, _ action: () throws -> Void) {
            do { try action(); fatalError(name) }
            catch let error as NotificationReplyOrigin.Failure { check(error == reason, name) }
            catch { fatalError("Unexpected failure for \(name): \(error)") }
        }
        func fixture(partial: Data = Data(), question: String = "",
                     readTail: (FileHandle, Int, URL) throws -> Data? = { handle, count, _ in try handle.read(upToCount: count) }) throws -> (NotificationReplyOrigin, URL) {
            let thread = UUID(), turn = UUID(), file = sessions.appendingPathComponent(UUID().uuidString + ".jsonl")
            let seed = try JSONSerialization.data(withJSONObject: ["type": "turn_context", "payload": ["turn_id": turn.uuidString.lowercased()]]) + Data([10])
            try (seed + partial).write(to: file)
            check(sqlite3_exec(database, "INSERT INTO threads(id,rollout_path) VALUES ('\(thread.uuidString.lowercased())','\(file.path)');", nil, nil, nil) == SQLITE_OK, "watcher fixture row")
            if !question.isEmpty {
                let directory = home.appendingPathComponent(".codex/state/question-reminders/" + thread.uuidString.lowercased())
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try JSONSerialization.data(withJSONObject: ["thread_id": thread.uuidString.lowercased(), "questions": [["question_id": question, "status": "open"]]])
                    .write(to: directory.appendingPathComponent("pending-questions.json"))
            }
            let origin = try NotificationReplyOrigin.capture(thread: thread, turn: turn, question: question, home: home,
                readTail: { try readTail($0, $1, file) })
            return (origin, file)
        }
        let head = Data("{\"type\":\"event_msg\",\"payload\":{\"type\":\"agent_message\",\"message\":\"hel".utf8)
        let tail = Data("lo\"}}\n".utf8)
        let (origin, file) = try fixture()
        try bytes(head, to: file)
        let pendingAppend = try origin.checkForUpdates()
        check(pendingAppend == .pendingAppend, "An ordinary unfinished append is pending in the watcher")
        rejects(.originUnavailable, "Strict validation never accepts an incomplete tail") { try origin.validate() }
        let claims = home.appendingPathComponent("partial-claims"), event = UUID()
        rejects(.originUnavailable, "A pending watcher result does not reserve delivery") {
            try origin.reserve(event: event, claims: claims, valid: { true })
        }
        check(!FileManager.default.fileExists(atPath: claims.appendingPathComponent(event.uuidString.lowercased() + ".claim").path), "Incomplete input creates no delivery claim")
        var sends = 0
        fails("An incomplete tail cannot dispatch a reply") {
            try origin.dispatch(event: UUID(), spokenText: "Ready", body: "yes", executable: URL(fileURLWithPath: "/unused"),
                claims: claims, valid: { true }, run: { _ in sends += 1; return 0 })
        }
        check(sends == 0, "No send occurs during a pending append")
        try bytes(tail, to: file)
        let completeAppend = try origin.checkForUpdates()
        check(completeAppend == .unchanged, "The completed assistant row is harmless")
        try origin.validate(); checks += 1

        let (human, humanFile) = try fixture()
        try append(["type": "event_msg", "payload": ["type": "user_message", "message": "new instruction"]], to: humanFile)
        try bytes(head, to: humanFile)
        rejects(.originStale, "A complete newer human row wins before a trailing partial row") { _ = try human.checkForUpdates() }

        let (malformed, malformedFile) = try fixture()
        try bytes(Data("not-json\n".utf8) + head, to: malformedFile)
        fails("A complete malformed row is not hidden by an unfinished suffix") { _ = try malformed.checkForUpdates() }

        let unicode = Data("{\"type\":\"event_msg\",\"payload\":{\"type\":\"agent_message\",\"message\":\"💬\"}}\n".utf8)
        let split = unicode.range(of: Data("💬".utf8))!.lowerBound + 2
        let first = Data(unicode.prefix(split)), last = Data(unicode.dropFirst(split))
        check(String(data: first, encoding: .utf8) == nil, "The fixture actually splits a UTF8 character")
        let (utf8, utf8File) = try fixture(partial: first)
        let pendingUTF8 = try utf8.checkForUpdates()
        check(pendingUTF8 == .pendingAppend, "A partial UTF8 suffix at capture is pending")
        try bytes(last, to: utf8File)
        try utf8.validate(); checks += 1
        let completeUTF8 = try utf8.checkForUpdates()
        check(completeUTF8 == .unchanged, "A completed multibyte row parses from its real boundary")

        let (truncated, truncatedFile) = try fixture(partial: head)
        let truncator = try FileHandle(forWritingTo: truncatedFile)
        try truncator.truncate(atOffset: truncated.offset); try truncator.close()
        rejects(.originStale, "Removing only the observed partial suffix is still truncation") { _ = try truncated.checkForUpdates() }

        let (replaced, replacedFile) = try fixture(partial: head)
        try (Data(contentsOf: replacedFile)).write(to: replacedFile, options: .atomic)
        rejects(.originStale, "Replacement cannot be mistaken for a pending append") { _ = try replaced.checkForUpdates() }

        let (oversized, oversizedFile) = try fixture()
        try bytes(Data(repeating: 32, count: 2 * 1024 * 1024 + 1), to: oversizedFile)
        rejects(.originStale, "The existing two-MiB append limit still applies") { _ = try oversized.checkForUpdates() }

        let (archived, archivedFile) = try fixture()
        try bytes(head, to: archivedFile)
        check(sqlite3_exec(database, "UPDATE threads SET archived=1 WHERE id='\(archived.thread.uuidString.lowercased())';", nil, nil, nil) == SQLITE_OK, "archive fixture")
        rejects(.originStale, "An incomplete suffix cannot hide an archived origin") { _ = try archived.checkForUpdates() }

        let (question, questionFile) = try fixture(question: "still-open")
        try bytes(head, to: questionFile)
        let pending = home.appendingPathComponent(".codex/state/question-reminders/\(question.thread.uuidString.lowercased())/pending-questions.json")
        try JSONSerialization.data(withJSONObject: ["thread_id": question.thread.uuidString.lowercased(), "questions": [["question_id": "still-open", "status": "resolved"]]]).write(to: pending)
        rejects(.questionClosed, "An incomplete suffix cannot hide a resolved question") { _ = try question.checkForUpdates() }

        let (arrival, arrivalFile) = try fixture()
        let replyEvent = UUID(), identity = try arrival.replyIdentity(event: replyEvent, spokenText: "Ready", body: "yes")
        let message = try arrival.candidateMessage(event: replyEvent, spokenText: "Ready", body: "yes")
        try append(["type": "response_item", "payload": ["role": "user", "content": [["type": "input_text", "text": message]]]], to: arrivalFile)
        try bytes(head, to: arrivalFile)
        let pendingArrival = try arrival.checkForUpdates(reply: identity, awaitingArrival: true)
        check(pendingArrival == .pendingAppend, "A partial tail grants no new arrival confirmation")
        fails("The direct arrival boundary stays strict") { _ = try arrival.hasArrived(reply: identity) }
        rejects(.originUnavailable, "The claimed-reply validator stays strict") { try arrival.validate(reply: identity) }
        try bytes(tail, to: arrivalFile)
        let completeArrival = try arrival.checkForUpdates(reply: identity, awaitingArrival: true)
        check(completeArrival == .arrived, "A complete exact arrival is still accepted")

        let (completedDuringRead, _) = try fixture(partial: head, readTail: { handle, count, file in
            let result = try handle.read(upToCount: count); try bytes(tail, to: file); return result
        })
        try completedDuringRead.validate(); checks += 1
        let (newHumanDuringRead, _) = try fixture(readTail: { handle, count, file in
            let result = try handle.read(upToCount: count)
            try append(["type": "event_msg", "payload": ["type": "user_message", "message": "new instruction"]], to: file)
            return result
        })
        rejects(.originStale, "A human append during capture is not swallowed into the baseline") { try newHumanDuringRead.validate() }
        rejects(.originStale, "Capture detects removing its partial suffix during the read") {
            _ = try fixture(partial: head, readTail: { handle, count, file in
                let result = try handle.read(upToCount: count), writer = try FileHandle(forWritingTo: file)
                try writer.truncate(atOffset: UInt64(count - head.count)); try writer.close(); return result
            })
        }
        rejects(.originStale, "Capture detects replacing its inode during the read") {
            _ = try fixture(readTail: { handle, count, file in
                let result = try handle.read(upToCount: count)
                try Data(contentsOf: file).write(to: file, options: .atomic); return result
            })
        }
    }
}
