// H Chat's Model Context Protocol server. Ethan, 4 December 2026: an MCP “that agents can use to
// communicate with the app and fully control it”, given “hello” instructions on startup.
//
// `HelloChat --mcp` speaks newline-delimited JSON-RPC 2.0 on stdio. Every tool call becomes one
// Agent Control v1 envelope in the existing private mailbox, so the signed desktop process keeps
// its typed catalogue, exact field validation, expiry, settings revisions, one-action lease,
// durable claim and receipts. This adapter keeps no H Chat state, never launches H Chat, a window
// or a call, and never retries with a fresh request ID. Receipt lookup only reads the mailbox.
//
// Protocol: dual-era per the MCP specification. Modern requests (2026-07-28) carry their version
// and client capabilities in `_meta` and may call `server/discover`. Legacy clients (2025-11-25,
// 2025-06-18, 2025-03-26) open with `initialize`. Both receive the same instructions, tools and
// guide resource. — Claude Opus 5.5
import Foundation
import Darwin

final class HChatMCP: @unchecked Sendable {
    struct Environment {
        var submit: (HControlRequest) throws -> Data
        var lookup: (UUID) -> HControlLookup
        var guide: () -> String?
        var version: String
        var now: () -> Double
        var newID: () -> UUID
        // The public repository AGENTS.md is a separate editable original, bundled unchanged. — GPT-6.1 Sol
        var projectInstructions: () -> String? = { nil }

        static var live: Environment {
            let info = Bundle.main.infoDictionary ?? [:]
            let version = "\(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))"
            return Environment(submit: { try HControlMailbox.submit($0) }, lookup: { HControlMailbox.lookup($0) },
                               guide: { HChatAgentGuide.bundled() }, version: version,
                               now: { Date().timeIntervalSince1970 }, newID: { UUID() },
                               projectInstructions: { HChatAgentGuide.bundledProjectInstructions() })
        }
    }

    static let modernVersions = ["2026-07-28"]
    static let legacyVersions = ["2025-11-25", "2025-06-18", "2025-03-26"]
    static let maximumMessageBytes = 256 * 1024
    static let guideURI = "hchat://guide/agents"
    static let projectInstructionsURI = "hchat://project/AGENTS.md"
    // Freshness for the envelopes this adapter writes. An action that cannot start in time is
    // refused by H Chat rather than running late. Both sit inside the protocol's 120 s window.
    static let readLifetime = 15.0, runLifetime = 30.0
    private static let reservedPrefix = "notificationReply."

    private let environment: Environment
    private let lock = NSLock()
    private var legacyVersion: String?
    private var cancelled = Set<String>()

    init(environment: Environment) { self.environment = environment }

    private enum Era { case modern(String), legacy(String) }
    private struct ProtocolError: Error { let code: Int; let message: String; var data: Any? = nil }

    // MARK: JSON-RPC

    /// One message in; zero or one message out. Safe to call from several threads.
    func respond(to line: Data) -> Data? {
        guard line.count <= Self.maximumMessageBytes else { return Self.encode(Self.failure(nil, .init(code: -32600, message: "Message exceeds 256 KiB."))) }
        guard let parsed = try? JSONSerialization.jsonObject(with: line, options: [.fragmentsAllowed]) else {
            return Self.encode(Self.failure(nil, .init(code: -32700, message: "Parse error.")))
        }
        guard let message = parsed as? [String: Any] else {
            return Self.encode(Self.failure(nil, .init(code: -32600, message: "Send one JSON-RPC object per line; batches are not supported.")))
        }
        let rawID = message["id"]
        let id: Any? = Self.validID(rawID) ? rawID : nil
        guard message["jsonrpc"] as? String == "2.0" else { return Self.encode(Self.failure(id, .init(code: -32600, message: "Expected jsonrpc 2.0."))) }
        guard let method = message["method"] as? String else {
            // A response to a server request. This server sends none, so there is nothing to match.
            return nil
        }
        let params = message["params"]
        guard params == nil || params is [String: Any] else {
            return rawID == nil ? nil : Self.encode(Self.failure(id, .init(code: -32602, message: "params must be an object.")))
        }
        let parameters = params as? [String: Any] ?? [:]
        guard rawID != nil else { notify(method, parameters); return nil }
        guard let id else { return Self.encode(Self.failure(nil, .init(code: -32600, message: "The request ID must be a string or integer."))) }
        do {
            let result = try handle(method, parameters)
            if isCancelled(id) { return nil }
            return Self.encode(["jsonrpc": "2.0", "id": id, "result": result])
        } catch let error as ProtocolError {
            if isCancelled(id) { return nil }
            return Self.encode(Self.failure(id, error))
        } catch {
            return Self.encode(Self.failure(id, .init(code: -32603, message: "Internal error.")))
        }
    }

    /// Tool calls can wait for H Chat; the stdio loop runs them off the reader thread.
    static func isSlow(_ line: Data) -> Bool {
        guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return false }
        return message["method"] as? String == "tools/call" && message["id"] != nil
    }

    private func notify(_ method: String, _ parameters: [String: Any]) {
        // notifications/initialized needs no reply. A cancelled tool call may already have reached
        // H Chat, which keeps its own receipt; only this server's reply is withheld.
        guard method == "notifications/cancelled", let requestID = parameters["requestId"], Self.validID(requestID) else { return }
        lock.lock(); defer { lock.unlock() }
        if cancelled.count > 1000 { cancelled.removeAll() }
        cancelled.insert(Self.key(requestID))
    }
    private func isCancelled(_ id: Any) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled.remove(Self.key(id)) != nil
    }

    private func handle(_ method: String, _ parameters: [String: Any]) throws -> [String: Any] {
        let meta = parameters["_meta"] as? [String: Any]
        if method == "initialize" { return initialize(parameters) }
        let era: Era
        if let requested = meta?["io.modelcontextprotocol/protocolVersion"] {
            guard let version = requested as? String, Self.modernVersions.contains(version) else {
                throw ProtocolError(code: -32022, message: "Unsupported protocol version",
                                    data: ["supported": Self.modernVersions, "requested": requested])
            }
            guard meta?["io.modelcontextprotocol/clientCapabilities"] is [String: Any] else {
                throw ProtocolError(code: -32602, message: "Missing io.modelcontextprotocol/clientCapabilities in _meta.")
            }
            era = .modern(version)
        } else if let version = currentLegacyVersion() {
            era = .legacy(version)
        } else if method == "ping" {
            return [:]
        } else {
            throw ProtocolError(code: -32602, message: "Missing io.modelcontextprotocol/protocolVersion in _meta. Send it on every request, or send initialize first.")
        }
        var result: [String: Any]
        var cacheable = false
        switch method {
        case "server/discover":
            guard case .modern = era else { throw ProtocolError(code: -32601, message: "Method not found: server/discover") }
            result = ["supportedVersions": Self.modernVersions, "capabilities": Self.capabilities, "instructions": instructions]
            cacheable = true
        case "ping": result = [:]
        case "tools/list":
            result = ["tools": Self.tools]; cacheable = true
        case "tools/call": result = try call(parameters, era: era)
        case "resources/list":
            result = ["resources": resources]; cacheable = true
        case "resources/templates/list":
            result = ["resourceTemplates": [Any]()]; cacheable = true
        case "resources/read":
            guard let uri = parameters["uri"] as? String else { throw ProtocolError(code: -32602, message: "resources/read needs a uri.") }
            let text: String?
            switch uri {
            case Self.guideURI: text = environment.guide().map(HChatAgentGuide.fullText)
            case Self.projectInstructionsURI: text = environment.projectInstructions()
            default: text = nil
            }
            guard let text else {
                if case .legacy = era { throw ProtocolError(code: -32002, message: "Resource not found", data: ["uri": uri]) }
                throw ProtocolError(code: -32602, message: "Resource not found", data: ["uri": uri])
            }
            result = ["contents": [["uri": uri, "mimeType": "text/markdown", "text": text]]]
            cacheable = true
        default:
            throw ProtocolError(code: -32601, message: "Method not found: \(method)")
        }
        if case .modern = era {
            result["resultType"] = "complete"
            result["_meta"] = ["io.modelcontextprotocol/serverInfo": serverInfo]
            if cacheable { result["ttlMs"] = 300_000; result["cacheScope"] = "public" }
        }
        return result
    }

    private func initialize(_ parameters: [String: Any]) -> [String: Any] {
        let requested = parameters["protocolVersion"] as? String ?? ""
        let version = Self.legacyVersions.contains(requested) ? requested : Self.legacyVersions[0]
        lock.lock(); legacyVersion = version; lock.unlock()
        return ["protocolVersion": version, "capabilities": Self.capabilities, "serverInfo": serverInfo, "instructions": instructions]
    }
    private func currentLegacyVersion() -> String? { lock.lock(); defer { lock.unlock() }; return legacyVersion }

    private static let capabilities: [String: Any] = ["tools": ["listChanged": false], "resources": ["listChanged": false, "subscribe": false]]
    private var serverInfo: [String: Any] {
        ["name": "hchat", "title": "Hey Mac", "version": environment.version,
         "description": "Controls the Hey Mac app running on this Mac through its Agent Control protocol."]
    }
    private var instructions: String {
        let control = HChatAgentGuide.instructions(environment.guide())
        guard let project = environment.projectInstructions() else { return control }
        // Ethan asked for the full project AGENTS.md at startup. Keep its actual public bytes,
        // rather than a copied policy or the current user's private global instructions. — GPT-6.1 Sol
        return control + "\n\nProject maintenance context follows from the public repository's AGENTS.md. "
            + "Its relative links refer to the source repository, not this MCP server. "
            + "This is agent-only context; do not read it aloud.\n\n" + project
    }
    private var resources: [[String: Any]] {
        var result = [guideResource]
        if let project = environment.projectInstructions() {
            result.append(["uri": Self.projectInstructionsURI, "name": "hchat-project-agents",
                "title": "Hey Mac project instructions", "description": "The full public repository AGENTS.md, bundled unchanged for source maintenance context.",
                "mimeType": "text/markdown", "size": project.utf8.count,
                "annotations": ["audience": ["assistant"], "priority": 1.0]])
        }
        return result
    }
    private var guideResource: [String: Any] {
        var resource: [String: Any] = ["uri": Self.guideURI, "name": "hchat-agent-guide", "title": "Hey Mac agent guide",
            "description": "What Hey Mac does, how to use its tools, receipts, settings revisions and safe naming.",
            "mimeType": "text/markdown", "annotations": ["audience": ["assistant"], "priority": 1.0]]
        if let text = environment.guide() { resource["size"] = HChatAgentGuide.fullText(text).utf8.count }
        return resource
    }

    // MARK: Tools

    static let tools: [[String: Any]] = {
        func tool(_ name: String, _ title: String, _ description: String, _ schema: [String: Any], readOnly: Bool) -> [String: Any] {
            var annotations: [String: Any] = ["title": title, "readOnlyHint": readOnly, "openWorldHint": false]
            if readOnly { annotations["idempotentHint"] = true } else { annotations["destructiveHint"] = true; annotations["idempotentHint"] = false }
            return ["name": name, "title": title, "description": description, "inputSchema": schema, "annotations": annotations]
        }
        let none: [String: Any] = ["type": "object", "additionalProperties": false]
        func operation(_ kinds: String) -> [String: Any] {
            ["type": "object", "additionalProperties": false, "required": ["operation"], "properties": [
                "operation": ["type": "string", "minLength": 1, "maxLength": 100,
                              "description": "An operation name from hchat_capabilities whose kind is \(kinds)."],
                "arguments": ["type": "object",
                              "description": "Exactly the fields in that operation's argument schema. Omit or use {} when it has none."]] as [String: Any]]
        }
        return [
            tool("hchat_capabilities", "Hey Mac capabilities",
                 "List Hey Mac's live operations on this Mac: each one's kind (read, action or settings), exact argument JSON Schema, and current availability with a reason. Call this first; names, enums and ranges come from the installed app.",
                 none, readOnly: true),
            tool("hchat_read", "Read from Hey Mac",
                 "Run one read operation, such as status, settings.read, devices, voice.identity, desktop.apps, output.volume.read, history.commands or archive.read. Reads change nothing. Returns Hey Mac's receipt.",
                 operation("read"), readOnly: true),
            tool("hchat_run", "Run a Hey Mac action or setting",
                 "Run one action or settings operation once, such as shortcut.start, listening.set, video.control, desktop.open, output.switch, input.selectConfigured, or a settings.* edit with the current revision from settings.read. Each call is a new request. If its receipt is accepted or unknown, check it with hchat_result instead of calling again.",
                 operation("action or settings"), readOnly: false),
            tool("hchat_result", "Check a Hey Mac receipt",
                 "Look up the receipt of an earlier hchat_read or hchat_run request by its request.id. This only reads Hey Mac's private mailbox on this Mac; it never sends, repeats or retries a request. Receipts are kept for about five minutes.",
                 ["type": "object", "additionalProperties": false, "required": ["id"],
                  "properties": ["id": ["type": "string", "format": "uuid", "description": "request.id from the earlier result."]]],
                 readOnly: true),
            tool("hchat_guide", "Hey Mac agent guide",
                 "Return Hey Mac's full agent guide: what Hey Mac does, how to use these tools safely, receipts, settings revisions and naming. The same text is the \(guideURI) resource.",
                 none, readOnly: true),
        ]
    }()

    private func call(_ parameters: [String: Any], era: Era) throws -> [String: Any] {
        guard let name = parameters["name"] as? String else { throw ProtocolError(code: -32602, message: "tools/call needs a tool name.") }
        guard parameters["arguments"] == nil || parameters["arguments"] is [String: Any] else {
            throw ProtocolError(code: -32602, message: "Tool arguments must be an object.")
        }
        let arguments = parameters["arguments"] as? [String: Any] ?? [:]
        let structured: Bool
        if case .legacy(let version) = era { structured = version != "2025-03-26" } else { structured = true }
        let outcome: ToolOutcome
        switch name {
        case "hchat_capabilities":
            guard arguments.isEmpty else { outcome = .error("hchat_capabilities takes no arguments."); break }
            switch catalogue() {
            case .failure(let failed): outcome = failed
            case .success(let catalogue):
                var visible = catalogue
                visible["operations"] = (catalogue["operations"] as? [String: Any] ?? [:]).filter { Self.exposed($0.key, $0.value) }
                outcome = .value(visible, summary: "Hey Mac operations on this Mac.", failed: false)
            }
        case "hchat_read": outcome = operation(arguments, read: true)
        case "hchat_run": outcome = operation(arguments, read: false)
        case "hchat_result": outcome = result(arguments)
        case "hchat_guide":
            guard arguments.isEmpty else { outcome = .error("hchat_guide takes no arguments."); break }
            if let text = environment.guide() { outcome = .text(HChatAgentGuide.fullText(text)) }
            else { outcome = .error("The bundled guide is missing. Reinstall Hey Mac.") }
        default:
            throw ProtocolError(code: -32602, message: "Unknown tool: \(name)")
        }
        return outcome.result(structured: structured)
    }

    private enum ToolOutcome {
        case value([String: Any], summary: String, failed: Bool)
        case text(String)
        case error(String)
        func result(structured: Bool) -> [String: Any] {
            switch self {
            case .text(let text): return ["content": [["type": "text", "text": text]], "isError": false]
            case .error(let text): return ["content": [["type": "text", "text": text]], "isError": true]
            case .value(let value, let summary, let failed):
                let json = (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes]))
                    .map { String(decoding: $0, as: UTF8.self) } ?? "{}"
                var result: [String: Any] = ["content": [["type": "text", "text": summary + "\n" + json]], "isError": failed]
                if structured { result["structuredContent"] = value }
                return result
            }
        }
    }

    private static func exposed(_ name: String, _ description: Any) -> Bool {
        !name.hasPrefix(reservedPrefix) && (description as? [String: Any])?["kind"] as? String != "session"
    }

    private enum Catalogue { case success([String: Any]), failure(ToolOutcome) }
    private func catalogue() -> Catalogue {
        let (receipt, request) = submit("capabilities", [:], lifetime: 10)
        guard let receipt, receipt["state"] as? String == "confirmed", let value = receipt["result"] as? [String: Any],
              value["operations"] is [String: Any] else {
            return .failure(receiptOutcome(receipt, request: request))
        }
        return .success(value)
    }

    private func operation(_ arguments: [String: Any], read: Bool) -> ToolOutcome {
        let tool = read ? "hchat_read" : "hchat_run"
        guard Set(arguments.keys).isSubset(of: ["operation", "arguments"]) else {
            return .error("\(tool) accepts only operation and arguments; put the operation's fields inside arguments.")
        }
        guard let name = arguments["operation"] as? String, !name.isEmpty, name.utf8.count <= 100 else {
            return .error("Supply an operation name from hchat_capabilities.")
        }
        guard arguments["arguments"] == nil || arguments["arguments"] is [String: Any] else {
            return .error("arguments must be an object with the operation's fields.")
        }
        let fields = arguments["arguments"] as? [String: Any] ?? [:]
        if name.hasPrefix(Self.reservedPrefix) {
            return .error("\(name) is reserved for Hey Mac's own notification relay.")
        }
        let operations: [String: Any]
        switch catalogue() {
        case .failure(let failed): return failed
        case .success(let catalogue): operations = catalogue["operations"] as? [String: Any] ?? [:]
        }
        guard let description = operations[name] as? [String: Any], let kind = description["kind"] as? String, Self.exposed(name, description) else {
            return .error("Hey Mac on this Mac has no operation named \(name). Call hchat_capabilities for the current list.")
        }
        if read, kind != "read" { return .error("\(name) is a \(kind) operation. Use hchat_run.") }
        if !read, kind == "read" { return .error("\(name) is a read operation. Use hchat_read.") }
        if !read, kind != "action" && kind != "settings" { return .error("\(name) cannot run through this server.") }
        let (receipt, request) = submit(name, fields, lifetime: read ? Self.readLifetime : Self.runLifetime)
        return receiptOutcome(receipt, request: request)
    }

    private struct Envelope { let id: UUID; let operation: String; let expires: Double }
    private func submit(_ operation: String, _ arguments: [String: Any], lifetime: Double) -> ([String: Any]?, Envelope?) {
        let id = environment.newID(), expires = environment.now() + lifetime
        let envelope = Envelope(id: id, operation: operation, expires: expires)
        let object: [String: Any] = ["version": 1, "id": id.uuidString.lowercased(), "expiresAt": expires,
                                     "operation": operation, "arguments": arguments]
        guard JSONSerialization.isValidJSONObject(object), let data = try? JSONSerialization.data(withJSONObject: object),
              let request = try? HControlRequest(data) else {
            let failure = try? HControlOutcome(.invalid, message: "The request is not valid JSON or exceeds 64 KiB.").receipt(for: id)
            return (failure.flatMap(Self.object), envelope)
        }
        let bytes: Data
        do { bytes = try environment.submit(request) }
        catch let failure as HControlFailure { bytes = (try? failure.outcome.receipt(for: id)) ?? Data() }
        catch { bytes = (try? HControlOutcome(.unknown, message: "The request's outcome is unknown.").receipt(for: id)) ?? Data() }
        return (Self.object(bytes), envelope)
    }

    private func receiptOutcome(_ receipt: [String: Any]?, request: Envelope?) -> ToolOutcome {
        guard let receipt, let state = receipt["state"] as? String else {
            return .error("Hey Mac returned no readable receipt. Check with hchat_result before trying anything again.")
        }
        var value: [String: Any] = ["receipt": receipt]
        if let request {
            value["request"] = ["id": request.id.uuidString.lowercased(), "operation": request.operation, "expiresAt": request.expires]
        }
        let next = Self.next(state)
        if let next { value["next"] = next }
        let message = (receipt["message"] as? String).map { " " + $0 } ?? ""
        let summary = "\(request?.operation ?? "Request"): \(state).\(message)" + (next.map { " " + $0 } ?? "")
        return .value(value, summary: summary, failed: ["invalid", "conflict", "unavailable", "unknown"].contains(state))
    }

    static func next(_ state: String) -> String? {
        switch state {
        case "sent": return "Hey Mac submitted the native action; its effect is not verified."
        case "accepted": return "Hey Mac accepted the work and may still be running it. Through this server, checking the same request means hchat_result with request.id; or read status. Do not send it again."
        case "unknown": return "The final effect is unknown. Through this server, checking the same request means hchat_result with request.id; or read status. Never retry with a new request: a second toggle can undo the first."
        case "conflict": return "Read the current state first (settings.read for a new revision) and decide again."
        case "invalid": return "Correct the operation or arguments using hchat_capabilities."
        case "unavailable": return "Hey Mac or this capability isn't available now. If Hey Mac isn't running, ask the user to open it; this server never opens it."
        default: return nil
        }
    }

    private func result(_ arguments: [String: Any]) -> ToolOutcome {
        guard Set(arguments.keys) == ["id"], let raw = arguments["id"] as? String, let id = UUID(uuidString: raw) else {
            return .error("Supply the request.id UUID from an earlier Hey Mac result.")
        }
        let key = id.uuidString.lowercased()
        switch environment.lookup(id) {
        case .final(let bytes):
            guard let receipt = Self.object(bytes) else { return .error("The stored receipt for \(key) is unreadable.") }
            var outcome = receiptOutcome(receipt, request: nil)
            if case .value(var value, let summary, let failed) = outcome {
                value["request"] = ["id": key]; value["status"] = "final"
                outcome = .value(value, summary: "Final receipt for \(key): " + summary, failed: failed)
            }
            return outcome
        case .claimed:
            return .value(["request": ["id": key], "status": "claimed",
                           "next": "Hey Mac claimed this request and has no final receipt yet. Check again shortly. If Hey Mac stopped, the outcome stays unknown."],
                          summary: "\(key): claimed, no final receipt yet.", failed: false)
        case .waiting(let expired):
            return .value(["request": ["id": key], "status": expired ? "expired" : "waiting",
                           "next": expired ? "Hey Mac never claimed it and it has expired, so it will not run." : "Delivered but not claimed yet. Check again shortly."],
                          summary: expired ? "\(key): expired before Hey Mac claimed it; it will not run." : "\(key): waiting for Hey Mac.", failed: expired)
        case .missing:
            return .value(["request": ["id": key], "status": "missing",
                           "next": "No request with this ID is in this Mac's mailbox. It was never sent here or was removed after about five minutes."],
                          summary: "\(key): not found.", failed: true)
        }
    }

    // MARK: Encoding

    private static func validID(_ value: Any?) -> Bool {
        if value is String { return true }
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return false }
        return number.doubleValue.rounded() == number.doubleValue && number.doubleValue.isFinite
    }
    private static func key(_ id: Any) -> String {
        if let text = id as? String { return "s:" + text }
        return "n:" + ((id as? NSNumber)?.stringValue ?? "")
    }
    private static func object(_ data: Data) -> [String: Any]? { try? JSONSerialization.jsonObject(with: data) as? [String: Any] }
    private static func failure(_ id: Any?, _ error: ProtocolError) -> [String: Any] {
        var body: [String: Any] = ["code": error.code, "message": error.message]
        if let data = error.data { body["data"] = data }
        return ["jsonrpc": "2.0", "id": id ?? NSNull(), "error": body]
    }
    static func encode(_ message: [String: Any]) -> Data? {
        // No pretty printing: one message per line, and JSON escapes any newline inside strings.
        try? JSONSerialization.data(withJSONObject: message, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    // MARK: stdio

    /// Reads requests until standard input closes. Diagnostics go nowhere: stdout carries only MCP messages.
    static func command() -> Int32 {
        signal(SIGPIPE, SIG_IGN)
        let server = HChatMCP(environment: .live)
        let output = FileHandle.standardOutput
        let writer = NSLock()
        func write(_ data: Data?) {
            guard let data else { return }
            writer.lock(); defer { writer.unlock() }
            output.write(data + Data([10]))
        }
        let workers = DispatchQueue(label: "HelloChat.mcp.calls", attributes: .concurrent)
        let group = DispatchGroup()
        var reader = LineReader(limit: maximumMessageBytes)
        while true {
            let chunk = FileHandle.standardInput.availableData
            if chunk.isEmpty { break }
            for item in reader.append(chunk) {
                switch item {
                case .oversized:
                    write(encode(failure(nil, .init(code: -32600, message: "Message exceeds 256 KiB."))))
                case .line(let line):
                    if isSlow(line) {
                        group.enter()
                        workers.async { write(server.respond(to: line)); group.leave() }
                    } else {
                        write(server.respond(to: line))
                    }
                }
            }
        }
        // EOF closes admission, not an already-submitted command. The mailbox's own finite
        // expiry/accepted-receipt boundary bounds this work; return its receipt and request ID
        // before exiting, just like --agent-control-v1. No second grace timer or replay.
        // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
        group.wait()
        return 0
    }

    struct LineReader {
        enum Item: Equatable { case line(Data), oversized }
        let limit: Int
        private var buffer = Data()
        private var discarding = false
        init(limit: Int) { self.limit = limit }
        mutating func append(_ chunk: Data) -> [Item] {
            var items: [Item] = []
            var rest = chunk[...]
            while let newline = rest.firstIndex(of: 10) {
                let piece = rest[rest.startIndex..<newline]
                rest = rest[rest.index(after: newline)...]
                if discarding || buffer.count + piece.count > limit {
                    discarding = false; buffer.removeAll(); items.append(.oversized); continue
                }
                buffer.append(piece)
                if buffer.last == 13 { buffer.removeLast() }
                let line = buffer
                buffer = Data()
                if !line.allSatisfy({ $0 == 32 || $0 == 9 }) { items.append(.line(line)) }
            }
            if !discarding {
                if buffer.count + rest.count > limit { buffer.removeAll(); discarding = true }
                else { buffer.append(rest) }
            }
            return items
        }
    }
}

// The one editable original is Resources/AgentGuide.md, bundled unchanged. Its marked section is
// the startup instructions; the whole file, without markers, is the full guide. — Claude Opus 5.5
enum HChatAgentGuide {
    static let start = "<!-- mcp-instructions:start -->", end = "<!-- mcp-instructions:end -->"
    static let fallback = "Hey Mac's agent guide is missing from this installation. Call hchat_capabilities before any other Hey Mac tool, use hchat_read for reads and hchat_run for actions, and never retry an action with a new request."
    static func bundled(_ bundle: Bundle = .main) -> String? { bundledText("AgentGuide", bundle: bundle) }
    static func bundledProjectInstructions(_ bundle: Bundle = .main) -> String? { bundledText("ProjectAGENTS", bundle: bundle) }
    private static func bundledText(_ name: String, bundle: Bundle) -> String? {
        guard let url = bundle.url(forResource: name, withExtension: "md"),
              let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        // Bound the read itself, including a corrupt resource; no whole-file allocation first. — GPT-6.1 Sol
        guard let data = try? file.read(upToCount: 256 * 1024 + 1), data.count <= 256 * 1024 else { return nil }
        return String(data: data, encoding: .utf8)
    }
    static func instructions(_ guide: String?) -> String {
        guard let guide, let open = guide.range(of: start), let close = guide.range(of: end, range: open.upperBound..<guide.endIndex) else { return fallback }
        let text = guide[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? fallback : text
    }
    static func fullText(_ guide: String) -> String {
        guide.components(separatedBy: "\n").filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed != start && trimmed != end
        }.joined(separator: "\n")
    }
}
