// H Chat's MCP server: startup, discovery, tools, resources, errors and lifecycle, using the real
// server code over (1) an injected fake Agent Control transport, (2) the real private mailbox in a
// temporary directory with a fixture handler, and (3) the real stdio loop in a child process whose
// home is a fixture folder. Nothing reaches the installed app, a call, a route, a window or media.
// Usage: AgentControlMCPTests <fixture-home> <Resources/AgentGuide.md> — Claude Opus 5.5
import Foundation

@main struct AgentControlMCPTests {
    static var checks = 0
    static func check(_ condition: Bool, _ message: String) { precondition(condition, message); checks += 1 }

    static func main() async {
        if CommandLine.arguments.dropFirst().first == "--serve-mcp-fixture" {
            let offline = CommandLine.arguments.last == "--offline"
            let folder = HControlMailbox.directory.path
            precondition(folder.hasPrefix(ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"]! + "/"))
            if offline { precondition(!FileManager.default.fileExists(atPath: folder), "Offline child needs an empty home") }
            let status = HChatMCP.command()
            if offline { check(!FileManager.default.fileExists(atPath: folder), "The child created no mailbox") }
            exit(status)
        }
        let arguments = CommandLine.arguments
        precondition(arguments.count == 4, "Usage: AgentControlMCPTests <fixture-home> <AgentGuide.md> <AGENTS.md>")
        let home = URL(fileURLWithPath: arguments[1]).resolvingSymlinksInPath()
        precondition(FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path == home.path,
                     "Run with CFFIXED_USER_HOME set to the fixture home")
        precondition(AppPaths.support.path.hasPrefix(home.path), "The default mailbox must be inside the fixture home")
        let guide = try! String(contentsOfFile: arguments[2], encoding: .utf8)
        guideChecks(guide)
        fakeTransportChecks(guide)
        projectInstructionsChecks(guide, project: try! String(contentsOfFile: arguments[3], encoding: .utf8))
        lineReaderChecks()
        await mailboxChecks(guide, home: home)
        await stdioOwnedRequestChecks(home: home)
        stdioChecks(home: home)
        print("AgentControlMCPTests: \(checks) checks passed")
    }

    // MARK: Helpers

    static func json(_ object: [String: Any]) -> Data { try! JSONSerialization.data(withJSONObject: object) }
    static func message(_ data: Data?) -> [String: Any] {
        guard let data, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { preconditionFailure("Expected one JSON object") }
        return object
    }
    static let modernMeta: [String: Any] = ["io.modelcontextprotocol/protocolVersion": "2026-07-28",
                                            "io.modelcontextprotocol/clientInfo": ["name": "fixture", "version": "1"],
                                            "io.modelcontextprotocol/clientCapabilities": [String: Any]()]
    static func request(_ id: Any, _ method: String, _ params: [String: Any]? = nil, modern: Bool = false) -> Data {
        var body: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method]
        var parameters = params ?? [:]
        if modern { parameters["_meta"] = modernMeta }
        if params != nil || modern { body["params"] = parameters }
        return json(body)
    }
    static func call(_ server: HChatMCP, _ id: Int, _ tool: String, _ arguments: [String: Any] = [:], modern: Bool = false) -> [String: Any] {
        let response = message(server.respond(to: request(id, "tools/call", ["name": tool, "arguments": arguments], modern: modern)))
        check(response["id"] as? Int == id && response["error"] == nil, "\(tool) returns a result for its own request ID")
        return response["result"] as! [String: Any]
    }
    static func structured(_ result: [String: Any]) -> [String: Any] { result["structuredContent"] as? [String: Any] ?? [:] }
    static func receipt(_ result: [String: Any]) -> [String: Any] { structured(result)["receipt"] as? [String: Any] ?? [:] }
    static func errorCode(_ data: Data?) -> Int? { (message(data)["error"] as? [String: Any])?["code"] as? Int }

    // MARK: The bundled guide

    static func guideChecks(_ guide: String) {
        let instructions = HChatAgentGuide.instructions(guide)
        check(instructions != HChatAgentGuide.fallback && instructions.contains("hchat_capabilities") && instructions.contains("hchat_result"),
              "Startup instructions come from the marked section of the one guide")
        check(instructions.utf8.count < 4096, "Startup instructions stay short enough to inject")
        check(!instructions.contains("mcp-instructions") && !HChatAgentGuide.fullText(guide).contains("mcp-instructions:start"), "Markers are not shipped text")
        check(HChatAgentGuide.fullText(guide).contains(instructions), "The full guide contains the startup instructions")
        let lowered = guide.lowercased()
        // Public and safe: no personal paths, people, devices or identifiers, and no spoken trigger.
        for forbidden in ["/users/", "ethan", "scarlett", "scarlet ", "epos", "macbook", "bluetoothuid", "00-16-94", "@gmail", "token=",
                          "hello chat", "hey chat", "bye chat", "goodbye chat", "end chat", "start chat", "hellochat", ".codex", "skill"] {
            check(!lowered.contains(forbidden), "The public guide contains no \(forbidden)")
        }
        // Optional Decisions setup legitimately documents API keys; actual credential material
        // must remain absent from every bundled/public guide. — GPT-6.1 Sol
        check(guide.range(of: #"sk-(?:proj-)?[A-Za-z0-9_-]{20,}"#, options: .regularExpression) == nil,
              "The public guide contains no OpenAI secret credential")
        check(guide.contains("\"Hey Mac\"") && guide.contains("\"B Chat\""), "The guide teaches the safe conversational names")
        check(HChatAgentGuide.instructions(nil) == HChatAgentGuide.fallback && HChatAgentGuide.instructions("no markers") == HChatAgentGuide.fallback,
              "A missing or unmarked guide yields the fallback instructions")
    }

    // MARK: Fake Agent Control transport

    final class Fake {
        var submitted: [HControlRequest] = []
        var lookups: [UUID] = []
        var running = true
        var throwUnknownFor: Set<String> = []
        var lookupResult: HControlLookup = .missing
        let operations: [String: Any] = [
            "capabilities": ["kind": "read", "arguments": ["type": "object", "additionalProperties": false, "properties": [:]]],
            "status": ["kind": "read", "arguments": ["type": "object", "additionalProperties": false, "properties": [:]]],
            "commands.list": ["kind": "read", "arguments": ["type": "object", "additionalProperties": false, "properties": ["view": ["type": "string"]]]],
            "settings.read": ["kind": "read", "arguments": ["type": "object", "additionalProperties": false, "properties": [:]]],
            "settings.commandPlurals": ["kind": "settings", "arguments": ["type": "object", "additionalProperties": false,
                "required": ["command", "enabled", "revision"], "properties": ["command": ["type": "string"], "enabled": ["type": "boolean"], "revision": ["type": "string"]]]],
            "shortcut.start": ["kind": "action", "arguments": ["type": "object", "additionalProperties": false, "properties": [:]]],
            "input.selectConfigured": ["kind": "action", "arguments": ["type": "object", "additionalProperties": false, "properties": ["microphone": ["type": "string"]]]],
            "notificationReply.prepare": ["kind": "session", "arguments": ["type": "object"]],
            "notificationReply.status": ["kind": "read", "arguments": ["type": "object"]],
            "future.session": ["kind": "session", "arguments": ["type": "object"]]]
        func submit(_ request: HControlRequest) throws -> Data {
            submitted.append(request)
            guard running else { throw HControlFailure.unavailable("Open Hey Mac on this Mac.") }
            if throwUnknownFor.contains(request.operation) { throw HControlFailure.unknown("No completion receipt arrived. Reuse this exact request to check for its receipt.") }
            let outcome: HControlOutcome
            switch request.operation {
            case "capabilities": outcome = .init(.confirmed, ["version": "fixture", "protocol": 1, "operations": operations])
            case "status": outcome = .init(.confirmed, ["listening": false, "status": "Off"])
            case "commands.list": outcome = .init(.confirmed, ["view": request.arguments["view"] ?? "json"])
            case "settings.read": outcome = .init(.confirmed, ["revision": "r1", "settings": ["plurals": ["speakerOutput": true]]])
            case "settings.commandPlurals":
                outcome = request.arguments["revision"] as? String == "r1" ? .init(.confirmed) : .init(.conflict, message: "Settings changed. Read settings.read again.")
            case "shortcut.start": outcome = .init(.accepted, message: "Hey Mac claimed the request. Resubmit the same envelope to retrieve its final receipt.")
            case "input.selectConfigured": outcome = .init(.unavailable, message: "No microphone for Computer is connected")
            default: outcome = .init(.invalid, message: "Unknown operation.")
            }
            return try outcome.receipt(for: request.id)
        }
    }

    static func fakeServer(_ fake: Fake, guide: String?, now: Double = 1_000_000) -> HChatMCP {
        HChatMCP(environment: .init(submit: { try fake.submit($0) }, lookup: { fake.lookups.append($0); return fake.lookupResult },
                                    guide: { guide }, version: "1.0 (fixture)", now: { now }, newID: { UUID() }))
    }

    static func projectInstructionsChecks(_ guide: String, project: String) {
        let fake = Fake()
        let server = HChatMCP(environment: .init(submit: { try fake.submit($0) }, lookup: { fake.lookups.append($0); return fake.lookupResult },
            guide: { guide }, version: "fixture", now: { 1_000_000 }, newID: { UUID() }, projectInstructions: { project }))
        let legacy = message(server.respond(to: request(800, "initialize", ["protocolVersion": "2025-11-25"])))
        let startup = (legacy["result"] as? [String: Any])?["instructions"] as? String ?? ""
        check(startup.hasSuffix(project) && startup.contains(HChatAgentGuide.instructions(guide)), "Startup includes the complete canonical public AGENTS and control guide")
        let modern = message(server.respond(to: request(801, "server/discover", modern: true)))
        check((modern["result"] as? [String: Any])?["instructions"] as? String == startup, "Both client eras receive identical project instructions")
        let listed = (message(server.respond(to: request(802, "resources/list")))["result"] as! [String: Any])["resources"] as! [[String: Any]]
        check(listed.count == 2 && listed.last?["uri"] as? String == HChatMCP.projectInstructionsURI, "The public AGENTS is independently discoverable")
        check(listed.last?["size"] as? Int == project.utf8.count, "The project resource size matches its original")
        let contents = (message(server.respond(to: request(803, "resources/read", ["uri": HChatMCP.projectInstructionsURI])))["result"] as! [String: Any])["contents"] as! [[String: Any]]
        check(contents.first?["text"] as? String == project, "The full project resource preserves original bytes")
        check(fake.submitted.isEmpty && fake.lookups.isEmpty, "Startup and project discovery submit no native action or private mailbox read")
    }

    static func fakeTransportChecks(_ guide: String) {
        let fake = Fake()
        var server = fakeServer(fake, guide: guide)

        // Before any handshake: only ping and modern requests are served.
        check(errorCode(server.respond(to: request(1, "tools/list"))) == -32602, "A request without _meta or initialize is refused")
        check((message(server.respond(to: request(2, "ping")))["result"] as? [String: Any])?.isEmpty == true, "ping works before initialize")

        // Legacy handshake: negotiated version, capabilities, server info and startup instructions.
        let initialized = message(server.respond(to: request(3, "initialize", ["protocolVersion": "2025-11-25", "capabilities": [:],
                                                                              "clientInfo": ["name": "fixture", "version": "1"]])))
        let start = initialized["result"] as! [String: Any]
        check(start["protocolVersion"] as? String == "2025-11-25", "initialize negotiates the requested supported version")
        check(start["instructions"] as? String == HChatAgentGuide.instructions(guide), "initialize carries the guide's startup instructions")
        check(((start["serverInfo"] as? [String: Any])?["name"] as? String) == "hchat"
              && ((start["capabilities"] as? [String: Any])?["tools"] as? [String: Any]) != nil
              && ((start["capabilities"] as? [String: Any])?["resources"] as? [String: Any]) != nil, "initialize advertises tools and resources")
        check(server.respond(to: json(["jsonrpc": "2.0", "method": "notifications/initialized"])) == nil, "Notifications get no response")
        let older = fakeServer(Fake(), guide: guide)
        check(((message(older.respond(to: request(1, "initialize", ["protocolVersion": "2025-03-26"])))["result"] as? [String: Any])?["protocolVersion"] as? String) == "2025-03-26",
              "An older supported revision is kept")
        let unknownVersion = fakeServer(Fake(), guide: guide)
        check(((message(unknownVersion.respond(to: request(1, "initialize", ["protocolVersion": "2024-01-01"])))["result"] as? [String: Any])?["protocolVersion"] as? String) == "2025-11-25",
              "An unsupported legacy request gets the latest legacy revision")
        check(errorCode(server.respond(to: request(4, "server/discover"))) == -32601, "server/discover is a modern-only method")

        // Tool list: five stable tools with closed schemas and accurate hints.
        let tools = (message(server.respond(to: request(5, "tools/list")))["result"] as! [String: Any])["tools"] as! [[String: Any]]
        check(tools.map { $0["name"] as! String } == ["hchat_capabilities", "hchat_read", "hchat_run", "hchat_result", "hchat_guide"], "The five tools are listed in order")
        for tool in tools {
            let schema = tool["inputSchema"] as! [String: Any], hints = tool["annotations"] as! [String: Any]
            check(schema["type"] as? String == "object" && schema["additionalProperties"] as? Bool == false, "\(tool["name"]!) has a closed object schema")
            check(hints["openWorldHint"] as? Bool == false, "\(tool["name"]!) is local")
            let readOnly = tool["name"] as? String != "hchat_run"
            check(hints["readOnlyHint"] as? Bool == readOnly && (readOnly || hints["destructiveHint"] as? Bool == true), "\(tool["name"]!) declares its effect")
        }

        // Catalogue: live, filtered to what this server may run.
        var result = call(server, 10, "hchat_capabilities")
        let visible = structured(result)["operations"] as! [String: Any]
        check(result["isError"] as? Bool == false && visible["status"] != nil && visible["settings.commandPlurals"] != nil, "The live catalogue is returned")
        check(visible.keys.allSatisfy { !$0.hasPrefix("notificationReply.") } && visible["future.session"] == nil, "Notification relay and session operations are hidden")
        check(fake.submitted.last?.operation == "capabilities" && fake.submitted.last?.arguments.isEmpty == true, "Capabilities is one ordinary read")
        check(call(server, 11, "hchat_capabilities", ["extra": 1])["isError"] as? Bool == true, "hchat_capabilities takes no arguments")

        check(visible["commands.list"] != nil && guide.contains("commands.list"), "The same native inventory is discoverable")
        fake.submitted.removeAll()
        let inventory = call(server, 104, "hchat_read", ["operation": "commands.list", "arguments": ["view": "voice"]])
        check((receipt(inventory)["result"] as? [String: String])?["view"] == "voice"
              && fake.submitted.map(\.operation) == ["capabilities", "commands.list"], "Only the native inventory read is submitted")
        check(call(server, 105, "hchat_run", ["operation": "commands.list"])["isError"] as? Bool == true,
              "The inventory is never an action")
        // Reads: one typed envelope with the protocol's id, expiry and canonical shape.
        fake.submitted.removeAll()
        result = call(server, 12, "hchat_read", ["operation": "status"])
        check(fake.submitted.map(\.operation) == ["capabilities", "status"], "A read checks the live kind, then submits once")
        let status = fake.submitted[1]
        check(status.expires == 1_000_000 + HChatMCP.readLifetime && status.current(at: 1_000_000) && status.arguments.isEmpty, "Reads expire 15 s after submission, inside the 120 s window")
        check((structured(result)["request"] as? [String: Any])?["id"] as? String == status.id.uuidString.lowercased(), "The result names the exact request ID")
        check(receipt(result)["state"] as? String == "confirmed" && receipt(result)["id"] as? String == status.id.uuidString.lowercased(), "H Chat's own receipt is returned")
        check(((result["content"] as? [[String: Any]])?.first?["text"] as? String)?.hasPrefix("status: confirmed.") == true, "Text content summarizes the receipt")
        check(fake.submitted[0].id != status.id, "Every envelope has a fresh ID")

        // Kind checks: reads never run actions, runs never hide reads, relay operations are refused.
        fake.submitted.removeAll()
        check(call(server, 13, "hchat_read", ["operation": "shortcut.start"])["isError"] as? Bool == true
              && !fake.submitted.contains { $0.operation == "shortcut.start" }, "hchat_read refuses an action without sending it")
        check(call(server, 14, "hchat_run", ["operation": "status"])["isError"] as? Bool == true
              && !fake.submitted.contains { $0.operation == "status" }, "hchat_run refuses a read")
        fake.submitted.removeAll()
        check(call(server, 15, "hchat_run", ["operation": "notificationReply.prepare", "arguments": ["eventID": UUID().uuidString]])["isError"] as? Bool == true
              && fake.submitted.isEmpty, "Notification relay operations are refused before anything is sent")
        check(call(server, 16, "hchat_read", ["operation": "notificationReply.status"])["isError"] as? Bool == true, "Relay reads are reserved too")
        check(call(server, 17, "hchat_run", ["operation": "future.session"])["isError"] as? Bool == true
              && !fake.submitted.contains { $0.operation == "future.session" }, "Session operations are never run")
        check(call(server, 18, "hchat_run", ["operation": "no.such.operation"])["isError"] as? Bool == true, "Unknown operations are explained")
        check(call(server, 19, "hchat_run", ["operation": "shortcut.start", "extra": true])["isError"] as? Bool == true, "Unknown tool fields are refused")
        check(call(server, 20, "hchat_run", ["operation": "shortcut.start", "arguments": "x"])["isError"] as? Bool == true, "Operation arguments must be an object")
        check(call(server, 21, "hchat_run", [:])["isError"] as? Bool == true, "An operation name is required")
        check(call(server, 22, "hchat_run", ["operation": String(repeating: "x", count: 101)])["isError"] as? Bool == true, "Operation names are bounded")

        // Settings writes keep the revision rule; conflicts are tool errors with advice.
        fake.submitted.removeAll()
        result = call(server, 23, "hchat_run", ["operation": "settings.commandPlurals", "arguments": ["command": "speakerOutput", "enabled": false, "revision": "r1"]])
        let write = fake.submitted.last!
        check(result["isError"] as? Bool == false && receipt(result)["state"] as? String == "confirmed", "A current revision is applied")
        check(write.arguments["enabled"] as? Bool == false && write.arguments["revision"] as? String == "r1"
              && write.expires == 1_000_000 + HChatMCP.runLifetime, "Arguments pass through unchanged with the action lifetime")
        result = call(server, 24, "hchat_run", ["operation": "settings.commandPlurals", "arguments": ["command": "speakerOutput", "enabled": true, "revision": "stale"]])
        check(result["isError"] as? Bool == true && receipt(result)["state"] as? String == "conflict"
              && (structured(result)["next"] as? String)?.contains("settings.read") == true, "A stale revision is a conflict, never applied")

        // Actions: accepted work is not an error and is never retried; refusals are errors.
        fake.submitted.removeAll()
        result = call(server, 25, "hchat_run", ["operation": "shortcut.start"])
        check(result["isError"] as? Bool == false && receipt(result)["state"] as? String == "accepted"
              && (structured(result)["next"] as? String)?.contains("hchat_result") == true, "Accepted work points to hchat_result")
        check(fake.submitted.filter { $0.operation == "shortcut.start" }.count == 1, "One call sends one action")
        fake.throwUnknownFor = ["shortcut.start"]
        result = call(server, 26, "hchat_run", ["operation": "shortcut.start"])
        check(result["isError"] as? Bool == true && receipt(result)["state"] as? String == "unknown"
              && fake.submitted.filter { $0.operation == "shortcut.start" }.count == 2, "An unknown outcome is reported, never retried")
        fake.throwUnknownFor = []
        result = call(server, 27, "hchat_run", ["operation": "input.selectConfigured", "arguments": ["microphone": UUID().uuidString]])
        check(result["isError"] as? Bool == true && receipt(result)["message"] as? String == "No microphone for Computer is connected", "A refusal keeps H Chat's message")

        // Oversized operation arguments never become an envelope.
        fake.submitted.removeAll()
        result = call(server, 28, "hchat_run", ["operation": "shortcut.start", "arguments": ["blob": String(repeating: "x", count: 70 * 1024)]])
        check(result["isError"] as? Bool == true && receipt(result)["state"] as? String == "invalid"
              && !fake.submitted.contains { $0.operation == "shortcut.start" }, "A request over 64 KiB is invalid and unsent")

        // H Chat not running: the server reports it and never launches anything.
        fake.running = false
        result = call(server, 29, "hchat_read", ["operation": "status"])
        check(result["isError"] as? Bool == true && receipt(result)["state"] as? String == "unavailable"
              && (structured(result)["next"] as? String)?.contains("never opens") == true, "No running app is unavailable")
        fake.running = true

        // Receipt lookup only reads.
        fake.submitted.removeAll()
        let earlier = UUID()
        let stored = try! HControlOutcome(.confirmed, ["listening": true]).receipt(for: earlier)
        for (state, expected, failed) in [(HControlLookup.final(stored), "final", false), (.claimed, "claimed", false), (.waiting(expired: false), "waiting", false),
                                          (.waiting(expired: true), "expired", true), (.missing, "missing", true)] {
            fake.lookupResult = state
            result = call(server, 30, "hchat_result", ["id": earlier.uuidString])
            check(structured(result)["status"] as? String == expected && result["isError"] as? Bool == failed, "hchat_result reports \(expected)")
        }
        fake.lookupResult = .final(stored)
        check(receipt(call(server, 31, "hchat_result", ["id": earlier.uuidString]))["result"] as? [String: Bool] == ["listening": true], "A final receipt is returned unchanged")
        check(fake.submitted.isEmpty && fake.lookups.allSatisfy { $0 == earlier }, "Lookup never submits, repeats or retries a request")
        check(call(server, 32, "hchat_result", ["id": "not-a-uuid"])["isError"] as? Bool == true
              && call(server, 33, "hchat_result", ["id": earlier.uuidString, "extra": 1])["isError"] as? Bool == true, "Lookup needs exactly one UUID")

        // Guide tool and resources.
        result = call(server, 34, "hchat_guide")
        check(((result["content"] as? [[String: Any]])?.first?["text"] as? String) == HChatAgentGuide.fullText(guide), "hchat_guide returns the full guide")
        let resources = (message(server.respond(to: request(35, "resources/list")))["result"] as! [String: Any])["resources"] as! [[String: Any]]
        check(resources.count == 1 && resources[0]["uri"] as? String == HChatMCP.guideURI && resources[0]["mimeType"] as? String == "text/markdown"
              && resources[0]["size"] as? Int == HChatAgentGuide.fullText(guide).utf8.count, "The guide is a discoverable resource")
        let read = (message(server.respond(to: request(36, "resources/read", ["uri": HChatMCP.guideURI])))["result"] as! [String: Any])["contents"] as! [[String: Any]]
        check(read.first?["text"] as? String == HChatAgentGuide.fullText(guide), "resources/read returns the full guide")
        check(errorCode(server.respond(to: request(37, "resources/read", ["uri": "hchat://guide/other"]))) == -32002, "A legacy unknown resource is -32002")
        check(errorCode(server.respond(to: request(38, "resources/read", ["uri": "hchat://guide/other"], modern: true))) == -32602, "A modern unknown resource is -32602")
        check(((message(server.respond(to: request(39, "resources/templates/list")))["result"] as? [String: Any])?["resourceTemplates"] as? [Any])?.isEmpty == true,
              "No resource templates")

        // JSON-RPC and protocol errors.
        check(errorCode(server.respond(to: request(40, "tools/call", ["name": "hchat_shell"]))) == -32602, "Unknown tools are protocol errors")
        check(errorCode(server.respond(to: request(41, "tools/call", ["name": "hchat_read", "arguments": [1]]))) == -32602, "Tool arguments must be an object")
        check(errorCode(server.respond(to: request(42, "prompts/list"))) == -32601, "Unsupported methods are -32601")
        let parse = message(server.respond(to: Data("{not json".utf8)))
        check((parse["error"] as? [String: Any])?["code"] as? Int == -32700 && parse["id"] is NSNull, "Malformed JSON is a parse error with a null ID")
        check(errorCode(server.respond(to: Data("[1,2]".utf8))) == -32600, "Batches are refused")
        check(errorCode(server.respond(to: json(["jsonrpc": "1.0", "id": 1, "method": "ping"]))) == -32600, "Only JSON-RPC 2.0")
        check(errorCode(server.respond(to: json(["jsonrpc": "2.0", "id": true, "method": "ping"]))) == -32600, "Boolean IDs are refused")
        check(errorCode(server.respond(to: json(["jsonrpc": "2.0", "id": 1, "method": "ping", "params": [1]]))) == -32602, "params must be an object")
        check(errorCode(server.respond(to: Data(repeating: 32, count: HChatMCP.maximumMessageBytes + 1))) == -32600, "Oversized messages are refused")
        check(server.respond(to: json(["jsonrpc": "2.0", "id": 9, "result": [:]])) == nil, "Stray responses are ignored")
        check((message(server.respond(to: request("text-id", "ping")))["id"] as? String) == "text-id", "String IDs round-trip")

        // Cancellation withholds this server's reply; H Chat keeps its own receipt.
        check(server.respond(to: json(["jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": 77]])) == nil, "Cancellation is a notification")
        check(server.respond(to: request(77, "tools/call", ["name": "hchat_read", "arguments": ["operation": "status"]])) == nil, "A cancelled request gets no response")
        check(message(server.respond(to: request(77, "ping")))["result"] != nil, "Cancellation applies once")

        // Legacy 2025-03-26 has no structured tool output.
        server = fakeServer(fake, guide: guide)
        _ = server.respond(to: request(1, "initialize", ["protocolVersion": "2025-03-26"]))
        check(call(server, 2, "hchat_read", ["operation": "status"])["structuredContent"] == nil, "2025-03-26 clients get text content only")

        // Modern (stateless) requests.
        let modern = fakeServer(fake, guide: guide)
        let discovered = message(modern.respond(to: request("d", "server/discover", [:], modern: true)))["result"] as! [String: Any]
        check(discovered["supportedVersions"] as? [String] == ["2026-07-28"] && discovered["resultType"] as? String == "complete", "server/discover lists the modern version")
        check(discovered["instructions"] as? String == HChatAgentGuide.instructions(guide), "Modern discovery carries the same instructions")
        check(((discovered["_meta"] as? [String: Any])?["io.modelcontextprotocol/serverInfo"] as? [String: Any])?["name"] as? String == "hchat"
              && discovered["ttlMs"] as? Int == 300_000 && discovered["cacheScope"] as? String == "public", "Discovery has server info and cache hints")
        let modernTools = message(modern.respond(to: request(2, "tools/list", [:], modern: true)))["result"] as! [String: Any]
        check((modernTools["tools"] as? [Any])?.count == 5 && modernTools["resultType"] as? String == "complete", "Modern tools/list works without initialize")
        let modernCall = message(modern.respond(to: request(3, "tools/call", ["name": "hchat_read", "arguments": ["operation": "status"]], modern: true)))["result"] as! [String: Any]
        check(modernCall["structuredContent"] != nil && modernCall["ttlMs"] == nil && modernCall["resultType"] as? String == "complete", "Modern tool results are complete and uncached")
        var future = modernMeta; future["io.modelcontextprotocol/protocolVersion"] = "2099-01-01"
        let unsupported = message(modern.respond(to: json(["jsonrpc": "2.0", "id": 4, "method": "tools/list", "params": ["_meta": future]])))["error"] as! [String: Any]
        check(unsupported["code"] as? Int == -32022 && (unsupported["data"] as? [String: Any])?["supported"] as? [String] == ["2026-07-28"]
              && (unsupported["data"] as? [String: Any])?["requested"] as? String == "2099-01-01", "Unsupported versions get -32022 with the supported list")
        var missing = modernMeta; missing["io.modelcontextprotocol/clientCapabilities"] = nil
        check(errorCode(modern.respond(to: json(["jsonrpc": "2.0", "id": 5, "method": "tools/list", "params": ["_meta": missing]]))) == -32602,
              "Modern requests need client capabilities")

        // No bundled guide: still usable, with fallback instructions and an explicit tool error.
        let bare = fakeServer(Fake(), guide: nil)
        let bareStart = message(bare.respond(to: request(1, "initialize", ["protocolVersion": "2025-06-18"])))["result"] as! [String: Any]
        check(bareStart["instructions"] as? String == HChatAgentGuide.fallback && call(bare, 2, "hchat_guide")["isError"] as? Bool == true, "A missing guide is explicit")
    }

    // MARK: stdio framing

    static func lineReaderChecks() {
        var reader = HChatMCP.LineReader(limit: 16)
        check(reader.append(Data("{\"a\":1}\r\n{\"b\"".utf8)) == [.line(Data("{\"a\":1}".utf8))], "CRLF framing and partial lines")
        check(reader.append(Data(":2}\n\n  \n".utf8)) == [.line(Data("{\"b\":2}".utf8))], "A split line completes; blank lines are skipped")
        check(reader.append(Data(String(repeating: "x", count: 20).utf8)) == [], "An oversized partial line is discarded")
        check(reader.append(Data("yyy\n{}\n".utf8)) == [.oversized, .line(Data("{}".utf8))], "Its end reports one oversized message, then framing resumes")
        check(reader.append(Data((String(repeating: "z", count: 17) + "\n").utf8)) == [.oversized], "A complete oversized line is refused")
    }

    // MARK: Real mailbox in a temporary directory

    final class HandlerLog: @unchecked Sendable {
        private let lock = NSLock()
        private var operations: [String] = []
        func record(_ operation: String) { lock.lock(); operations.append(operation); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return operations }
    }

    static func mailboxChecks(_ guide: String, home: URL) async {
        let directory = home.appendingPathComponent("mcp-mailbox-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = HandlerLog()
        let operations: [String: Any] = [
            "status": ["kind": "read", "arguments": ["type": "object", "additionalProperties": false, "properties": [:]]],
            "fixture.slow": ["kind": "action", "arguments": ["type": "object", "additionalProperties": false, "properties": [:]]]]
        let mailbox = HControlMailbox(directory: directory) { request in
            log.record(request.operation)
            switch request.operation {
            case "capabilities": return .init(.confirmed, ["version": "fixture", "protocol": 1, "operations": operations])
            case "status": return .init(.confirmed, ["status": "Off"])
            case "fixture.slow":
                try? await Task.sleep(nanoseconds: 3_600_000_000) // Longer than the mailbox's 3 s accepted threshold.
                return .init(.confirmed, message: "Fixture action finished.")
            default: throw HControlFailure.invalid("Unknown operation.")
            }
        }
        try! await MainActor.run { try mailbox.start() }
        let server = HChatMCP(environment: .init(submit: { try HControlMailbox.submit($0, directory: directory) },
                                                 lookup: { HControlMailbox.lookup($0, directory: directory) },
                                                 guide: { guide }, version: "fixture", now: { Date().timeIntervalSince1970 }, newID: { UUID() }))
        func offMain(_ body: @escaping @Sendable () -> [String: Any]) async -> [String: Any] { await Task.detached { body() }.value }
        _ = server.respond(to: request(1, "initialize", ["protocolVersion": "2025-11-25"]))

        let read = await offMain { call(server, 2, "hchat_read", ["operation": "status"]) }
        check(receipt(read)["state"] as? String == "confirmed" && log.all == ["capabilities", "status"], "A read crosses the real mailbox once")
        let readID = UUID(uuidString: (structured(read)["request"] as! [String: Any])["id"] as! String)!

        // Duplicate delivery: the exact same envelope replays its stored receipt; changed bytes conflict.
        let stored = try! Data(contentsOf: directory.appendingPathComponent(readID.uuidString.lowercased() + ".request")).dropFirst(37)
        let original = try! HControlRequest(Data(stored))
        let replay = try! HControlMailbox.submit(original, directory: directory)
        check((try! JSONSerialization.jsonObject(with: replay) as! [String: Any])["state"] as? String == "confirmed"
              && log.all.filter { $0 == "status" }.count == 1, "An exact duplicate returns the stored receipt without running again")
        var changed = try! JSONSerialization.jsonObject(with: original.canonical) as! [String: Any]
        changed["arguments"] = ["extra": true]
        do { _ = try HControlMailbox.submit(try HControlRequest(json(changed)), directory: directory); check(false, "A reused ID must conflict") }
        catch let failure as HControlFailure { if case .conflict = failure { check(true, "A reused ID with other arguments conflicts") } else { check(false, "Expected conflict") } }
        catch { check(false, "Expected conflict") }

        // Lookup is a pure read of the same files.
        let before = log.all
        let lookedUp = await offMain { call(server, 3, "hchat_result", ["id": readID.uuidString]) }
        check(structured(lookedUp)["status"] as? String == "final" && receipt(lookedUp)["id"] as? String == readID.uuidString.lowercased()
              && log.all == before, "hchat_result finds the final receipt without dispatching")

        // A long action: accepted after the claim, then claimed, then final; never re-run.
        let slow = await offMain { call(server, 4, "hchat_run", ["operation": "fixture.slow"]) }
        check(receipt(slow)["state"] as? String == "accepted" && slow["isError"] as? Bool == false, "A long action is accepted, not an error")
        let slowID = (structured(slow)["request"] as! [String: Any])["id"] as! String
        let pending = await offMain { call(server, 5, "hchat_result", ["id": slowID]) }
        check(structured(pending)["status"] as? String == "claimed", "While running, lookup reports claimed")
        var final: [String: Any] = [:]
        for _ in 0..<40 {
            final = await offMain { call(server, 6, "hchat_result", ["id": slowID]) }
            if structured(final)["status"] as? String == "final" { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        check(structured(final)["status"] as? String == "final" && receipt(final)["state"] as? String == "confirmed"
              && log.all.filter { $0 == "fixture.slow" }.count == 1, "The final receipt arrives once and lookups never re-run the action")

        // Expiry: the mailbox refuses a stale envelope before delivery; an unclaimed request expires.
        let stale = try! HControlRequest(json(["version": 1, "id": UUID().uuidString, "expiresAt": Date().timeIntervalSince1970 - 1, "operation": "status", "arguments": [:]]))
        do { _ = try HControlMailbox.submit(stale, directory: directory); check(false, "An expired request must be refused") }
        catch let failure as HControlFailure { if case .invalid = failure { check(true, "An expired envelope is invalid") } else { check(false, "Expected invalid") } }
        catch { check(false, "Expected invalid") }
        let quiet = home.appendingPathComponent("mcp-quiet-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: quiet) }
        try! FileManager.default.createDirectory(at: quiet, withIntermediateDirectories: true)
        let expires = Date().timeIntervalSince1970 + 10
        let unclaimed = try! HControlRequest(json(["version": 1, "id": UUID().uuidString, "expiresAt": expires, "operation": "status", "arguments": [:]]))
        let base = quiet.appendingPathComponent(unclaimed.id.uuidString.lowercased())
        try! (Data((UUID().uuidString + "\n").utf8) + unclaimed.canonical).write(to: base.appendingPathExtension("request"))
        check(HControlMailbox.lookup(unclaimed.id, directory: quiet, now: expires - 5) == .waiting(expired: false)
              && HControlMailbox.lookup(unclaimed.id, directory: quiet, now: expires + 1) == .waiting(expired: true), "Unclaimed requests wait, then expire")
        try! Data("forged".utf8).write(to: base.appendingPathExtension("reply"))
        check(HControlMailbox.lookup(unclaimed.id, directory: quiet, now: expires - 5) == .waiting(expired: false), "A reply without the request's hash is ignored")
        try! FileManager.default.removeItem(at: base.appendingPathExtension("reply"))
        try! FileManager.default.createSymbolicLink(at: base.appendingPathExtension("reply"), withDestinationURL: directory.appendingPathComponent(readID.uuidString.lowercased() + ".reply"))
        check(HControlMailbox.lookup(unclaimed.id, directory: quiet, now: expires - 5) == .waiting(expired: false), "A symlinked reply is ignored")
        check(HControlMailbox.lookup(UUID(), directory: quiet) == .missing, "Unknown IDs are missing")
        check(FileManager.default.fileExists(atPath: base.appendingPathExtension("claim").path) == false, "Lookup never claims")

        // A stopped app: the stale owner refuses delivery; nothing is written.
        let stopped = home.appendingPathComponent("mcp-stopped-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: stopped) }
        try! FileManager.default.createDirectory(at: stopped, withIntermediateDirectories: true)
        try! json(["instance": UUID().uuidString, "pid": 999_999]).write(to: stopped.appendingPathComponent("owner"))
        let offline = HChatMCP(environment: .init(submit: { try HControlMailbox.submit($0, directory: stopped) }, lookup: { HControlMailbox.lookup($0, directory: stopped) },
                                                  guide: { guide }, version: "fixture", now: { Date().timeIntervalSince1970 }, newID: { UUID() }))
        _ = offline.respond(to: request(1, "initialize", ["protocolVersion": "2025-11-25"]))
        let refused = await offMain { call(offline, 2, "hchat_read", ["operation": "status"]) }
        check(receipt(refused)["state"] as? String == "unavailable" && receipt(refused)["message"] as? String == "Open Hey Mac on this Mac.", "A stopped app is unavailable")
        check(try! FileManager.default.contentsOfDirectory(atPath: stopped.path) == ["owner"], "Nothing is queued for a stopped app")
    }

    // MARK: Real stdio loop in a child process

    // A client closing stdin must still receive the original request ID for work already
    // admitted through the real mailbox. The handler is harmless and entirely fixture-owned.
    // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
    static func stdioOwnedRequestChecks(home: URL) async {
        let directory = HControlMailbox.directory
        precondition(directory.path.hasPrefix(home.path + "/"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let effects = HandlerLog(), finishes = HandlerLog()
        let started = ProcessInfo.processInfo.systemUptime
        let operations: [String: Any] = ["fixture.slow": ["kind": "action", "arguments": ["type": "object", "properties": [:], "additionalProperties": false]]]
        let mailbox = HControlMailbox { request in
            if request.operation == "capabilities" { return .init(.confirmed, ["operations": operations]) }
            guard request.operation == "fixture.slow" else { return .init(.invalid) }
            effects.record(request.id.uuidString.lowercased())
            try? await Task.sleep(nanoseconds: 3_600_000_000)
            finishes.record("finished")
            return .init(.confirmed)
        }
        try! await MainActor.run { try mailbox.start() }
        let lines = [request(1, "initialize", ["protocolVersion": "2025-11-25"]),
                     request(2, "tools/call", ["name": "hchat_run", "arguments": ["operation": "fixture.slow"]])]
        let (exitCode, data) = await Task.detached { runStdioChild(lines: lines, home: home) }.value
        let responses = data.split(separator: 10).map { message(Data($0)) }
        check(exitCode == 0 && responses.count == 2, "EOF preserves the reply for an admitted slow command")
        guard let response = responses.first(where: { $0["id"] as? Int == 2 }),
              let result = response["result"] as? [String: Any] else { preconditionFailure("The admitted call has no result") }
        let returnedID = (structured(result)["request"] as? [String: Any])?["id"] as? String
        check(returnedID == effects.all.first && effects.all.count == 1, "The client receives the same durable request UUID, dispatched once")
        check(["accepted", "confirmed"].contains(receipt(result)["state"] as? String ?? ""), "The pending command has a truthful receipt")
        var finished = false
        for _ in 0..<40 {
            if let returnedID, let id = UUID(uuidString: returnedID), case .final = HControlMailbox.lookup(id) { finished = true; break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        if !finished || effects.all.count != 1 {
            // Failure-only fixed metadata survives disposable-profile cleanup; no payload/body.
            // Keep the original wait and all once-only assertions. — GPT-6.1 Sol
            let state = returnedID.flatMap(UUID.init(uuidString:)).map { String(describing: HControlMailbox.lookup($0)) } ?? "no-request-id"
            print("MCP_EOF_FAILURE elapsed=\(ProcessInfo.processInfo.systemUptime - started) handlerFinishes=\(finishes.all.count) effects=\(effects.all.count) lookup=\(state)")
            fflush(stdout)
        }
        check(finished && effects.all.count == 1, "The original request finishes without a replay after EOF")
        withExtendedLifetime(mailbox) {}
    }

    // Shared child transport for the existing framing checks and the owned-request lifecycle check.
    static func runStdioChild(lines: [Data], home: URL, offline: Bool = false) -> (Int32, Data) {
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        process.arguments = ["--serve-mcp-fixture"] + (offline ? ["--offline"] : [])
        process.environment = ["CFFIXED_USER_HOME": home.path, "PATH": "/usr/bin:/bin"]
        process.standardInput = input; process.standardOutput = output; process.standardError = FileHandle.nullDevice
        try! process.run()
        DispatchQueue.global().async {
            for line in lines { input.fileHandleForWriting.write(line + Data([10])) }
            try? input.fileHandleForWriting.close()
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, data)
    }

    static func stdioChecks(home: URL) {
        let lines: [Data] = [
            request(1, "initialize", ["protocolVersion": "2025-11-25", "capabilities": [:], "clientInfo": ["name": "fixture", "version": "1"]]),
            json(["jsonrpc": "2.0", "method": "notifications/initialized"]),
            request(2, "tools/list"),
            request(3, "tools/call", ["name": "hchat_read", "arguments": ["operation": "status"]]),
            Data(repeating: 120, count: HChatMCP.maximumMessageBytes + 10),
            Data("{broken".utf8),
            request(4, "resources/read", ["uri": HChatMCP.guideURI]),
            request(5, "server/discover", [:], modern: true)]
        // The EOF test deliberately creates a real mailbox. Its cleanup cannot
        // establish that a different process started and ended with none.
        let emptyHome = home.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try! FileManager.default.createDirectory(at: emptyHome, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: emptyHome) }
        let (exitCode, data) = runStdioChild(lines: lines, home: emptyHome, offline: true)
        check(exitCode == 0, "The stdio server exits cleanly at end of input")
        let responses = data.split(separator: 10).map { message(Data($0)) }
        check(responses.count == 7, "Every request gets exactly one line; notifications get none")
        let byID = Dictionary(responses.compactMap { response in (response["id"] as? Int).map { ($0, response) } }, uniquingKeysWith: { first, _ in first })
        check(((byID[1]?["result"] as? [String: Any])?["instructions"] as? String)?.isEmpty == false, "The child sends startup instructions")
        check(((byID[2]?["result"] as? [String: Any])?["tools"] as? [Any])?.count == 5, "The child lists tools")
        let status = byID[3]?["result"] as? [String: Any]
        check(status?["isError"] as? Bool == true && ((status?["structuredContent"] as? [String: Any])?["receipt"] as? [String: Any])?["state"] as? String == "unavailable",
              "With no H Chat in the fixture home the child reports unavailable")
        check(responses.filter { ($0["error"] as? [String: Any])?["code"] as? Int == -32600 }.count == 1
              && responses.filter { ($0["error"] as? [String: Any])?["code"] as? Int == -32700 }.count == 1, "Oversized and malformed lines are refused in place")
        check((byID[4]?["result"] as? [String: Any]) != nil || (byID[4]?["error"] as? [String: Any])?["code"] as? Int == -32002,
              "resources/read answers from the bundle, or reports the unbundled test binary's missing guide")
        check(((byID[5]?["result"] as? [String: Any])?["supportedVersions"] as? [String]) == ["2026-07-28"], "The child serves modern discovery too")
    }
}
