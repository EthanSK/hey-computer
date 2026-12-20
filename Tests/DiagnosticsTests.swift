import Foundation
import Darwin

@main enum DiagnosticsTests {
    static func testDevelopmentTiming(directory: URL) throws {
        let files = FileManager.default
        defer { try? files.removeItem(at: directory) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let end = now.addingTimeInterval(10_800)
        let path = directory.appendingPathComponent("development-timing.jsonl")
        let first = DevelopmentTiming(directory: directory)
        precondition(first.start(build: nil, now: now) == nil && !files.fileExists(atPath: directory.path))
        precondition(first.start(build: "123", now: now) == end)
        first.append("speech.performance", at: now, numbers: ["frames": 42, "secret": 10])
        first.append("secret", at: now, result: "secret")
        first.append("command.history", at: now, result: "secret")
        first.append("command.history", at: now, result: "Sent")
        let text = try String(contentsOf: path, encoding: .utf8)
        precondition(!text.contains("secret") && text.contains("42") && text.contains("Sent"))
        let next = DevelopmentTiming(directory: directory)
        precondition(next.start(build: "123", now: now.addingTimeInterval(60)) == end)
        next.append("main.wait", at: end, numbers: ["wait_ms": 4000])
        precondition(!files.fileExists(atPath: path.path))
        precondition(next.start(build: "123", now: end) == nil)
        precondition(next.start(build: "124", now: end) != nil)
        next.append("started", at: end)
        next.clear()
        precondition(!files.fileExists(atPath: path.path) && next.start(build: "124", now: end) == nil)
        precondition(next.start(build: "125", now: end) != nil)
        next.append("started", at: end)
        precondition(DevelopmentTiming(directory: directory).start(build: "125", now: end.addingTimeInterval(11_000)) == nil)
        precondition(!files.fileExists(atPath: path.path))
        precondition(next.start(build: "126", now: end) != nil)
        next.append("started", at: end)
        precondition(DevelopmentTiming(directory: directory).start(build: nil, now: end) == nil)
        precondition(!files.fileExists(atPath: path.path))
    }
    static func main() throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try testDevelopmentTiming(directory: directory.appendingPathComponent("private"))
        let log = Diagnostics(directory: directory, limit: 1024)
        for index in 0..<100 { log.record("fixture.event", numbers: ["index": Double(index)], info: ["scope": "test"]) }
        log.flush()
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        precondition(files.count == 3, "Keep only current/previous bounded logs and the shared lock")
        for file in files where file.pathExtension == "jsonl" {
            let data = try Data(contentsOf: file)
            precondition(data.count <= 1024)
            for line in data.split(separator: 10) { _ = try JSONSerialization.jsonObject(with: Data(line)) }
            let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
            precondition((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        }
        let tail = log.tail().split(separator: "\n")
        precondition(tail.count == 8)
        let last = try JSONSerialization.jsonObject(with: Data(tail.last!.utf8)) as! [String: Any]
        precondition(last["index"] as? Double == 99)
        func descriptorCount() -> Int { (0..<getdtablesize()).reduce(0) { $0 + (fcntl($1, F_GETFD) >= 0 ? 1 : 0) } }
        let descriptorsBefore = descriptorCount()
        // App and headless reader may log at the same time. Their appends and
        // rotations must remain whole JSON lines, with one bounded lock file.
        let other = Diagnostics(directory: directory, limit: 1024)
        DispatchQueue.concurrentPerform(iterations: 100) { index in
            (index.isMultiple(of: 2) ? log : other).record("parallel.fixture", numbers: ["index": Double(index)])
        }
        log.flush(); other.flush()
        precondition(descriptorCount() <= descriptorsBefore, "Diagnostic lock descriptors must close after each write")
        let finalFiles = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        precondition(finalFiles.count == 3)
        for file in finalFiles where file.pathExtension == "jsonl" {
            let data = try Data(contentsOf: file)
            precondition(data.count <= 1024)
            for line in data.split(separator: 10) { _ = try JSONSerialization.jsonObject(with: Data(line)) }
        }
        log.record("command.history", numbers: ["spoken_at": 4], info: ["receipt": "a", "command": "Rewind video", "result": "Heard", "summary": "Rewind video · Heard"])
        log.record("command.history", numbers: ["spoken_at": 5], info: ["receipt": "b", "command": "Switch speakers", "result": "Confirmed", "summary": "Switch speakers · Confirmed"])
        log.record("command.history", numbers: ["spoken_at": 4], info: ["receipt": "a", "command": "Rewind video", "result": "Confirmed", "summary": "Rewound the video by 6 seconds"])
        log.record("command.history", numbers: ["spoken_at": 3], info: ["receipt": "c", "command": "Pause music", "result": "Sent", "summary": "Pause music · Sent"])
        let historyText = try String(contentsOf: log.exportCommandHistory(), encoding: .utf8)
        precondition(historyText.contains("Rewound the video by 6 seconds") && historyText.contains("Pause music · Sent"))
        precondition(!historyText.contains("parallel.fixture"))
        precondition(log.latestCommandSummary() == "Switch speakers · Confirmed")
        let exported = try String(contentsOf: log.exportCommandHistory(), encoding: .utf8)
        precondition(!exported.contains("Rewind video · Heard") && exported.contains("Rewound the video by 6 seconds"))
        // OI199: restore only a shown, finished command. A never-started root, a near-miss note and
        // an interrupted attempt stay in history; equal spoken times keep admission order. UNRUN.
        // — Claude Opus 5.5
        let restore = Diagnostics(directory: directory.appendingPathComponent("restore"), limit: 64 * 1024)
        func history(_ at: Double?, _ receipt: String?, _ command: String, _ result: String, _ summary: String,
                     shown: Bool, startedAt: Double? = nil) {
            var info = ["command": command, "result": result, "summary": summary, "display": String(shown)]
            if let receipt { info["receipt"] = receipt }
            var numbers = at.map { ["spoken_at": $0] } ?? [:]
            if let startedAt { numbers["start_order"] = startedAt }
            restore.record("command.history", numbers: numbers, info: info)
        }
        history(10, "shown", "Pause video", "Running", "Pause video · Running", shown: true)
        history(10, "shown", "Pause video", "Confirmed", "Paused the video", shown: true)
        history(11, "refused", "Zoom in", "Couldn’t run", "Zoom in · Couldn’t run", shown: false)
        history(nil, nil, "Volume", "Not run", "Volume · Not run", shown: false)
        precondition(restore.latestCommandSummary() == "Paused the video", "Never-started roots and near-misses are not restored")
        history(12, "interrupted", "Show Voice", "Running", "Show Voice · Running", shown: true)
        precondition(restore.latestCommandSummary() == "Paused the video", "An interrupted attempt is not restored as still running")
        history(20, "first", "Go back", "Running", "Go back · Running", shown: true)
        history(20, "second", "Go forward", "Running", "Go forward · Running", shown: true)
        history(20, "second", "Go forward", "Sent", "Go forward · Sent", shown: true)
        history(20, "first", "Go back", "Sent", "Go back · Sent", shown: true)
        precondition(restore.latestCommandSummary() == "Go forward · Sent", "Equal times keep admission order, not completion order")
        // OI199: a delayed older utterance can start last. Restore the actual attempt that
        // owned the visible row, while exported history retains its spoken order.
        history(40, "newer-spoken", "Open app", "Running", "Open app · Running", shown: true, startedAt: 100)
        history(30, "delayed", "Switch audio", "Running", "Switch audio · Running", shown: true, startedAt: 101)
        history(30, "delayed", "Switch audio", "Confirmed", "Audio changed", shown: true, startedAt: 101)
        history(40, "newer-spoken", "Open app", "Confirmed", "App opened", shown: true, startedAt: 100)
        precondition(restore.latestCommandSummary() == "Audio changed", "Completion and speech order cannot replace actual start order")
        history(30, "delayed", "Switch audio", "Running", "Switch audio · Running", shown: true)
        precondition(restore.latestCommandSummary() == "App opened", "An interrupted value reapply is not restored as a finished attempt")
        history(30, "delayed", "Switch audio", "Confirmed", "Revised audio changed", shown: false)
        precondition(restore.latestCommandSummary() == "Revised audio changed", "Later phases retain a shown receipt's original start and visibility")
        history(50, "same-start-first", "Zoom in", "Running", "Zoom in · Running", shown: true, startedAt: 102)
        history(45, "same-start-second", "Zoom out", "Running", "Zoom out · Running", shown: true, startedAt: 102)
        history(45, "same-start-second", "Zoom out", "Sent", "Zoom out · Sent", shown: true)
        history(50, "same-start-first", "Zoom in", "Sent", "Zoom in · Sent", shown: true)
        precondition(restore.latestCommandSummary() == "Zoom out · Sent", "Same start times keep actual start order even with reversed speech and completion")
        let ordered = try restore.commandHistory(limit: 100).map { $0["summary"]! }
        precondition(ordered.firstIndex(of: "Revised audio changed")! < ordered.firstIndex(of: "App opened")!, "History stays in speech order")
        // A surviving final event carries start_order even when its start line was rotated away.
        let rotated = Diagnostics(directory: directory.appendingPathComponent("rotated-restore"), limit: 64 * 1024)
        rotated.record("command.history", numbers: ["spoken_at": 5, "start_order": 200],
                       info: ["receipt": "late", "command": "Switch audio", "result": "Confirmed", "summary": "Late route", "display": "true"])
        rotated.record("command.history", numbers: ["spoken_at": 10, "start_order": 199],
                       info: ["receipt": "early", "command": "Open app", "result": "Confirmed", "summary": "Earlier app", "display": "true"])
        precondition(rotated.latestCommandSummary() == "Late route", "Final events retain actual start ordering without the original start line")
        let restoredHistory = try String(contentsOf: restore.exportCommandHistory(), encoding: .utf8)
        precondition(restoredHistory.contains("Zoom in · Couldn’t run") && restoredHistory.contains("Volume · Not run"), "History keeps the notes")
        let readable = Diagnostics.recentEvents(in: """
        {"time":"2026-12-02T15:56:48Z","event":"voice_clarity.engine.failed","reason":"callback","callbacks":11,"enabled":false,"nested":{"value":1}}
        {"time":"2026-12-02T15:56:48.123Z","event":"command.history","summary":"Spotify volume · Couldn’t run"}
        {"event":"partial
        {"event":"unknown.event","time":"not-a-date","value":null}
        """)
        precondition(readable.count == 4 && readable[0].title == "Voice clarity engine failed")
        precondition(readable[0].time != nil && readable[1].time != nil && readable[3].time == nil)
        precondition(readable[0].summary == "callback" && readable[1].summary == "Spotify volume · Couldn’t run")
        precondition(readable[0].details.first { $0.id == "callbacks" }?.value == "11")
        precondition(readable[0].details.first { $0.id == "enabled" }?.value == "false")
        precondition(readable[0].details.first { $0.id == "nested" }?.value == "{\"value\":1}")
        precondition(readable[2].title == "Incomplete event" && readable[3].details.first { $0.id == "value" }?.value == "null")
        let duplicate = "{\"event\":\"same.event\"}"
        let duplicates = Diagnostics.recentEvents(in: duplicate + "\n" + duplicate)
        precondition(duplicates.count == 2 && duplicates[0].id != duplicates[1].id)
        precondition(Diagnostics.recentEvents(in: "\n   \n").isEmpty)
        let shifted = Diagnostics.recentEvents(in: "{\"event\":\"earlier\"}\n" + duplicate)
        precondition(shifted.last?.id == duplicates.first?.id, "Refresh preserves the exact event disclosure identity")
        print("Passed diagnostics checks: valid ordered JSON, bounded rotation, private file permissions, readable events and malformed-entry recovery.")
    }
}
