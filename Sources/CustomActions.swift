import Foundation
import Darwin

// Ethan calls these ways of “hooking up my own apps”. Simple actions compile
// to the same saved, literal argv as scripts, with no second command store.
struct Invocation: Equatable {
    let path: String
    let arguments: [String]
}

enum CustomAction: String, CaseIterable {
    case script = "Run a script or CLI"
    case application = "Open an app"
    case shortcut = "Run a Shortcut"
    case link = "Open a link"
    case webhook = "Send a webhook"
    case mcp = "Call an MCP tool"

    var missing: String {
        switch self {
        case .script: "Choose a script or program."
        case .application: "Choose an app."
        case .shortcut: "Enter the shortcut name."
        case .link: "Enter a web address or app link."
        case .webhook: "Enter an HTTPS address."
        case .mcp: "Choose a local MCP server."
        }
    }

    func invocation(target: String, json: String) -> Invocation? {
        switch self {
        case .application: .init(path: "/usr/bin/open", arguments: ["-a", target])
        case .shortcut: .init(path: "/usr/bin/shortcuts", arguments: ["run", target])
        case .link: .init(path: "/usr/bin/open", arguments: ["--", target])
        case .webhook:
            // One POST. No .curlrc, URL expansion, file input, redirects or retries.
            .init(path: "/usr/bin/curl", arguments: ["-q", "--globoff", "--silent", "--fail", "--max-time", "12",
                  "--location", "--max-redirs", "0", "--proto", "=https", "--header", "Content-Type: application/json",
                  "--data-raw", json, "--url", target])
        case .script, .mcp: nil
        }
    }
}

// Stdio MCP only. One user-selected process and one fixed call, never speech,
// credentials from the agent, a model request or a server-selected action.
struct CustomToolCall: Codable, Equatable, Sendable {
    var name: String
    var input: String

    static func object(_ value: String) -> [String: Any]? {
        guard value.utf8.count <= 32_768 else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data(value.utf8))) as? [String: Any]
    }

    var problem: String? {
        guard !name.isEmpty, name.utf8.count <= 128, name.utf8.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 95].contains($0)
        }) else { return "Use the exact tool name with letters, numbers, dots, underscores or hyphens." }
        guard Self.object(input) != nil else { return "Use a JSON object for tool arguments. Use {} for none." }
        return nil
    }

    func start(_ process: Process, timeout: TimeInterval = 15,
               onExit: @escaping @Sendable (Int32) -> Void) throws -> Process {
        guard problem == nil, let params = Self.object(input) else { throw Failure.invalid }
        let request = try Self.line(["jsonrpc": "2.0", "id": 2, "method": "tools/call",
                                     "params": ["name": name, "arguments": params]])
        let toServer = Pipe(), fromServer = Pipe()
        process.standardInput = toServer
        process.standardOutput = fromServer
        process.standardError = FileHandle.nullDevice
        try process.run()
        let writer = toServer.fileHandleForWriting, reader = fromServer.fileHandleForReading
        DispatchQueue.global(qos: .utility).async {
            let until = ProcessInfo.processInfo.systemUptime + timeout
            let session = Session(reader: reader, writer: writer, deadline: until)
            var status: Int32 = 1
            do {
                try session.exchange(request)
                status = 0
            } catch { /* Don't log server content or arguments. Never retry a tool. */ }
            try? writer.close()
            try? reader.close()
            // EOF is the normal stdio shutdown. Limit cleanup to this child.
            for _ in 0..<20 where process.isRunning { usleep(10_000) }
            if process.isRunning { process.terminate() }
            for _ in 0..<20 where process.isRunning { usleep(10_000) }
            if process.isRunning { _ = Darwin.kill(process.processIdentifier, SIGKILL) }
            onExit(status)
        }
        return process
    }

    private enum Failure: Error { case invalid }
    private static func line(_ value: [String: Any]) throws -> Data {
        var data = try JSONSerialization.data(withJSONObject: value)
        data.append(10)
        return data
    }

    private final class Session {
        let reader: FileHandle
        let writer: FileHandle
        let deadline: TimeInterval
        var buffer = Data()
        var remaining = 1_048_576

        init(reader: FileHandle, writer: FileHandle, deadline: TimeInterval) {
            self.reader = reader
            self.writer = writer
            self.deadline = deadline
        }

        func exchange(_ call: Data) throws {
            let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
            let out = writer.fileDescriptor
            guard fcntl(out, F_SETNOSIGPIPE, 1) == 0, fcntl(out, F_SETFL, O_NONBLOCK) == 0 else { throw Failure.invalid }
            try send(line(["jsonrpc": "2.0", "id": 1, "method": "initialize",
                           "params": ["protocolVersion": versions[0], "capabilities": [String: String](),
                                      "clientInfo": ["name": "Hey Mac", "version": "1"]]]))
            let hello = try result(1)
            guard let version = hello["protocolVersion"] as? String, versions.contains(version),
                  let caps = hello["capabilities"] as? [String: Any], caps["tools"] is [String: Any] else { throw Failure.invalid }
            try send(line(["jsonrpc": "2.0", "method": "notifications/initialized"]))
            try send(call)
            let reply = try result(2)
            guard reply["content"] is [[String: Any]],
                  reply["isError"] == nil || (reply["isError"] as? Bool) == false else { throw Failure.invalid }
        }

        func ready(_ fd: Int32, _ events: Int32) throws {
            let left = deadline - ProcessInfo.processInfo.systemUptime
            var p = pollfd(fd: fd, events: Int16(events), revents: 0)
            guard left > 0, Darwin.poll(&p, 1, Int32(min(60_000, ceil(left * 1000)))) > 0,
                  p.revents & Int16(events) != 0 else { throw Failure.invalid }
        }

        func send(_ line: Data) throws {
            try line.withUnsafeBytes { bytes in
                var offset = 0
                while offset < bytes.count {
                    let fd = writer.fileDescriptor
                    try ready(fd, POLLOUT)
                    let n = Darwin.write(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                    guard n > 0 else { throw Failure.invalid }
                    offset += n
                }
            }
        }

        func result(_ id: Int) throws -> [String: Any] {
            while true {
                while let end = buffer.firstIndex(of: 10) {
                    let data = buffer.prefix(upTo: end)
                    buffer.removeSubrange(...end)
                    guard let message = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                          message["jsonrpc"] as? String == "2.0" else { throw Failure.invalid }
                    if let method = message["method"] as? String {
                        if let ping = message["id"] {
                            guard method == "ping" else { throw Failure.invalid }
                            try send(line(["jsonrpc": "2.0", "id": ping, "result": [String: String]()]))
                        }
                        continue
                    }
                    guard message["id"] as? Int == id, message["error"] == nil,
                          let result = message["result"] as? [String: Any] else { throw Failure.invalid }
                    return result
                }
                try ready(reader.fileDescriptor, POLLIN)
                let chunk = reader.availableData
                remaining -= chunk.count
                guard !chunk.isEmpty, remaining >= 0 else { throw Failure.invalid }
                buffer.append(chunk)
            }
        }
    }
}
