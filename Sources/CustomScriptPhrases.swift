import Foundation
import Darwin

struct CustomScriptPhrases {
    struct Command: Codable, Equatable {
        let name: String
        let phrases: [String]
        let executable: String
        let arguments: [String]?
        let workingDirectory: String?
        var group: String? = nil
        var mcp: CustomToolCall? = nil
        // Only the picker opts into guided editing. A legacy script invoking
        // open, shortcuts or curl must keep its literal editor and arguments.
        var guided: Bool? = nil
    }

    static let file = AppPaths.support.appendingPathComponent("CustomPhrases.json")
    private let commands: [String: Command]
    let longestKey: Int
    let entries: [Command]
    var count: Int { entries.count }

    // “Stop Skydive” and “End Skydive” share one directional helper. Only reuse
    // its registered stop invocation, never a display name or a spoken alias. — GPT-6.3 Astra
    var skydiveStop: Command? {
        let helper = AppPaths.support.appendingPathComponent("Scripts/StartSkydive").path
        let matches = entries.filter { $0.mcp == nil && $0.executable == helper && $0.arguments == ["--stop"] && $0.workingDirectory == nil }
        return matches.count == 1 ? matches.first : nil
    }

    init(data: Data = Data("[]".utf8)) throws {
        try self.init(entries: JSONDecoder().decode([Command].self, from: data))
    }

    init(entries: [Command]) throws {
        var commands: [String: Command] = [:]
        for entry in entries {
            let keys = Set(entry.phrases.map(PhraseList.key))
            guard !entry.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !keys.isEmpty, !keys.contains(""), entry.executable.hasPrefix("/"), entry.mcp?.problem == nil,
                  entry.workingDirectory?.hasPrefix("/") != false else { throw ConfigError.invalidEntry }
            for key in keys {
                guard commands[key] == nil else { throw ConfigError.duplicatePhrase }
                commands[key] = entry
            }
        }
        self.commands = commands
        longestKey = commands.keys.map(\.count).max() ?? 0
        self.entries = entries
    }

    func containsCompactKey(_ key: String) -> Bool { commands[key] != nil }
    func command(for utterance: String) -> Command? {
        commands[PhraseList.key(utterance)]
    }

    // R11 CUST-N1 (Astra r10p1 custom occurrence acceptance): every complete saved phrase inside a
    // run of whole words, with its exact word range. The unit is the stored compact key of one
    // configured phrase: never a substring of a word, never the surrounding utterance, never a
    // guessed word. command(for:) keeps its exact whole-key meaning for settings and conflicts.
    // Leftmost first, then the longest exact key whose words `fits` (the caller's real timing
    // rule, the shared 1–2 s articulation limit), bounded by the registry's longest key. Spoken
    // words never become script arguments.
    //
    // REGRESSION CUST-R12 (Ethan's literal policy; GPT-6.2 Astra r11 F3): two distinct complete
    // occurrences are two runs. The former adjacent-alias collapse (one attempt for “fixture lamp
    // fixture lamp” unless 0.72 s apart) and the 0.72 s cut of the longest key (Lamp over Lamp
    // Bright although Lamp Bright fits) are removed: a gap between valid words is not evidence of
    // intent, and no silence threshold merges disjoint occurrences. A longer complete key still owns
    // its shorter prefix when its own words fit. Only the same recorded occurrence republished is
    // refused, by its claim/audio ledger, never by this scan. — Claude Opus 5.5
    struct Occurrence: Equatable {
        let range: Range<Int>
        let command: Command
    }
    func occurrences(in words: [String], from lower: Int = 0, fits: (Range<Int>) -> Bool = { _ in true }) -> [Occurrence] {
        guard longestKey > 0 else { return [] }
        var found: [Occurrence] = []
        var start = max(0, lower)
        while start < words.count {
            var key = "", end = start
            var best: (end: Int, command: Command)?
            while end < words.count {
                key += words[end]; end += 1
                if key.count > longestKey { break }
                if let command = commands[key], fits(start..<end) { best = (end, command) }
            }
            guard let best else { start += 1; continue }
            found.append(Occurrence(range: start..<best.end, command: best.command))
            start = best.end
        }
        return found
    }
    // A still-viable longer saved command can own the current partial tail.
    // The existing complete scan already prefers its longest exact match.
    func awaitsLongerOccurrence(_ occurrence: Occurrence, in words: [String], fits: (Range<Int>) -> Bool) -> Bool {
        let tail = occurrence.range.lowerBound..<words.count
        var compact = ""
        for word in words[tail] {
            compact += word
            if compact.count >= longestKey { return false }
        }
        return fits(tail) && commands.contains { key, owner in
            owner != occurrence.command && key.count > compact.count && key.hasPrefix(compact)
        }
    }

    // A delivered utterance with no word clock (a recording check, a provider without spans): the
    // same scan as text, which is the shared text-only convention (PhraseMatcher.closeInTime with
    // no timings). An utterance that is itself one exact saved phrase is returned unchanged.
    func textOccurrences(in utterance: CustomCommandUtterance) -> [CustomCommandUtterance] {
        if command(for: utterance.text) != nil { return [utterance] }
        let words = PhraseMatcher.words(utterance.text), offset = utterance.wordRange.lowerBound
        guard words.count == utterance.wordRange.count else { return [] }
        return occurrences(in: words).map {
            CustomCommandUtterance(words[$0.range].joined(separator: " "),
                                   wordRange: (offset + $0.range.lowerBound)..<(offset + $0.range.upperBound))
        }
    }

    // R12: `repeatedAttempt` (a whole run of one command's aliases as ONE attempt, ahead of every
    // other rule) is removed with its listener hook. Saying a command twice now runs it twice; see
    // CUST-R12 above. — Claude Opus 5.5

    static func load(from file: URL = file) throws -> Self {
        try readIfPresent(from: file) ?? .init()
    }

    // A permissions failure is not an empty registry. One read supplies both the runtime
    // and commands.list. The inventory never opens the script file. — GPT-6.2 Astra
    static func readIfPresent(from file: URL = file) throws -> Self? {
        do { return try .init(data: Data(contentsOf: file)) }
        catch CocoaError.fileReadNoSuchFile { return nil }
    }

    // An editor may be open while the JSON file is changed or reloaded elsewhere.
    // Keep the old file intact if its current entries differ or fail to decode.
    func save(replacing expected: [Command], to file: URL = file) throws {
        // Done on an untouched editor preserves hand formatting too. Validate
        // the current file first, so a stale editor cannot silently succeed. — GPT-6.1 Sol
        guard try Self.load(from: file).entries == expected else { throw ConfigError.changed }
        if entries == expected { return }
        let directory = file.deletingLastPathComponent()
        let temporary = directory.appendingPathComponent(".custom-phrases-\(UUID().uuidString)")
        let manager = FileManager.default
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(entries) + Data([0x0a])
        try manager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard manager.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        defer { try? manager.removeItem(at: temporary) }
        guard try Self.load(from: file).entries == expected else { throw ConfigError.changed }
        guard rename(temporary.path, file.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    static func openableFile() throws -> URL {
        if !FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("[]\n".utf8).write(to: file, options: .withoutOverwriting)
        }
        return file
    }

    enum ConfigError: LocalizedError {
        case invalidEntry, duplicatePhrase, changed
        var errorDescription: String? {
            switch self {
            case .invalidEntry: return "Give each command a name, a phrase and a full script path starting with /."
            case .duplicatePhrase: return "Two custom commands use the same phrase."
            case .changed: return "Custom commands changed while you were editing. Close this editor and try again."
            }
        }
    }
}

extension CustomScriptPhrases.Command {
    func launch(onExit: @escaping @Sendable (Int32) -> Void) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments ?? []
        process.currentDirectoryURL = workingDirectory.map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let mcp { return try mcp.start(process, onExit: onExit) }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { onExit($0.terminationStatus) }
        try process.run()
        return process
    }
}

// Wait for the helper's real exit without blocking recognition. Only this child
// belongs to the opening. A stalled helper must not strand Voice. — GPT-6.3 Astra
@MainActor final class SkydiveStopAttempt {
    private var child: Process?
    private var pending: CheckedContinuation<String, Never>?

    func run(_ command: CustomScriptPhrases.Command, timeout: TimeInterval) async -> String {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                pending = continuation
                guard !Task.isCancelled, timeout > 0 else { finish("cancelled"); return }
                do {
                    child = try command.launch { [weak self] status in
                        Task { @MainActor in self?.finish(status == 0 ? "idle_or_submitted" : "exit_\(status)") }
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in self?.finish("timeout") }
                } catch { finish("launch_failed") }
            }
        } onCancel: {
            Task { @MainActor in self.finish("cancelled") }
        }
    }

    private func finish(_ result: String) {
        guard let pending else { return }
        self.pending = nil
        if let child, child.isRunning { child.terminate() }
        child = nil
        pending.resume(returning: result)
    }
}

// The Home editor's rows as a saved command. A command is its phrases first, then the script
// it runs. Fields left as they were keep their saved text exactly, so opening and saving a
// command never changes its name, script definition, sound identity or JSON. — Claude Opus 5.5
struct CustomCommandDraft: Equatable {
    var name: String
    var phrases: [String] // The first row is the main phrase.
    var executable: String
    var arguments: [String]
    var workingDirectory: String
    var group: String?
    var action = CustomAction.script
    var application = ""
    var shortcut = ""
    var link = ""
    var webhook = ""
    var payload = "{}"
    var tool = CustomToolCall(name: "", input: "{}")
    let original: CustomScriptPhrases.Command?

    init(_ command: CustomScriptPhrases.Command?) {
        original = command
        name = command?.name ?? ""
        phrases = command?.phrases.isEmpty == false ? command!.phrases : [""]
        executable = command?.executable ?? ""
        arguments = command?.arguments ?? []
        workingDirectory = command?.workingDirectory ?? ""
        group = command?.group
        if let mcp = command?.mcp {
            action = .mcp
            tool = mcp
        } else if let command, command.guided == true, command.workingDirectory == nil,
                  let values = command.arguments, let last = values.last {
            // Recognise only exact invocations generated here. Leave every other
            // script, flag, empty argument and working directory untouched.
            for mode in CustomAction.allCases where mode.invocation(target: last, json: values.dropLast(2).last ?? "") == Invocation(path: command.executable, arguments: values) {
                action = mode
                switch mode {
                case .application: application = last
                case .shortcut: shortcut = last
                case .link: link = last
                case .webhook:
                    webhook = last
                    payload = values[values.count - 3]
                default: break
                }
                executable = ""
                arguments = []
                break
            }
        }
    }

    private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    // Nonempty phrases in typed order. A repeat such as “finger bot” beside “Fingerbot” matches the
    // same speech; it is kept, like a repeated phrase on Home, and only marked.
    var cleanedPhrases: [String] { phrases.map(Self.trimmed).filter { !$0.isEmpty } }
    var mainPhrase: String { cleanedPhrases.first ?? "" }

    enum PhraseIssue: Equatable { case wordsNeeded, repeated, usedBy(String) }
    // Per-row issues: a repeat of an earlier row is only noted; punctuation alone or another
    // command's phrase can't be saved.
    func phraseIssues(otherOwners: [String: String]) -> [Int: PhraseIssue] {
        var issues: [Int: PhraseIssue] = [:]
        var seen = Set<String>()
        for (index, phrase) in phrases.enumerated() where !Self.trimmed(phrase).isEmpty {
            let key = PhraseList.key(phrase)
            if key.isEmpty { issues[index] = .wordsNeeded }
            else if let owner = otherOwners[key] { issues[index] = .usedBy(owner) }
            else if !seen.insert(key).inserted { issues[index] = .repeated }
        }
        return issues
    }

    var target: String {
        switch action {
        case .application: application
        case .link: link
        case .shortcut: shortcut
        case .webhook: webhook
        case .script, .mcp: executable
        }
    }

    var actionProblem: String? {
        let value = Self.trimmed(target)
        if value.isEmpty { return action.missing }
        if value.utf8.contains(0) || value.contains(where: \.isNewline) { return "Use a single line." }
        switch action {
        case .application:
            guard value.hasPrefix("/"), value.lowercased().hasSuffix(".app"), Bundle(path: value)?.executableURL != nil
            else { return "Choose a Mac app." }
        case .link, .webhook:
            guard let url = URL(string: value, encodingInvalidCharacters: false), let scheme = url.scheme?.lowercased(),
                  !["javascript","data","file"].contains(scheme), value.count > scheme.count + 1,
                  url.user == nil, url.password == nil, !(url.host?.isEmpty ?? true) || !["http","https"].contains(scheme)
            else { return "Enter a full link without login details." }
            if action == .webhook {
                guard scheme == "https" else { return "Use an HTTPS address." }
                guard CustomToolCall.object(payload) != nil else { return "Use a JSON object for the request body." }
            }
        case .shortcut: if value.hasPrefix("-") { return "Choose a shortcut name that starts with a word." }
        case .mcp: return tool.problem
        case .script: break
        }
        return nil
    }

    var command: CustomScriptPhrases.Command {
        let finalName: String
        if let original, Self.trimmed(name) == Self.trimmed(original.name) { finalName = original.name }
        else { finalName = Self.trimmed(name).isEmpty ? mainPhrase : Self.trimmed(name) }
        let finalPhrases = original.map(\.phrases) == phrases ? original!.phrases : cleanedPhrases
        if let call = action.invocation(target: Self.trimmed(target), json: payload) {
            return .init(name: finalName, phrases: finalPhrases, executable: call.path,
                         arguments: call.arguments, workingDirectory: nil, group: group, guided: true)
        }
        let finalExecutable: String
        if let original, Self.trimmed(executable) == Self.trimmed(original.executable) { finalExecutable = original.executable }
        else { finalExecutable = Self.trimmed(executable) }
        // Arguments are literal values: never trimmed, split or expanded. Only rows left empty
        // in a changed list are dropped; an untouched list keeps its saved form, nil or [].
        let finalArguments: [String]?
        if original?.guided != true, arguments == (original?.arguments ?? []) { finalArguments = original?.arguments }
        else {
            let values = arguments.filter { !$0.isEmpty }
            finalArguments = values.isEmpty ? nil : values
        }
        let finalFolder: String?
        if Self.trimmed(workingDirectory) == Self.trimmed(original?.workingDirectory ?? "") { finalFolder = original?.workingDirectory }
        else { finalFolder = Self.trimmed(workingDirectory).isEmpty ? nil : Self.trimmed(workingDirectory) }
        return .init(name: finalName, phrases: finalPhrases, executable: finalExecutable,
                     arguments: finalArguments, workingDirectory: finalFolder, group: group, mcp: action == .mcp ? tool : nil)
    }
}

// Why a saved script path can't run directly, using the same rules as the launcher: an absolute
// path, used literally, with no shell, PATH search or ~ expansion. A script needs execute
// permission and a #! first line; anything else must be a Mac program. — Claude Opus 5.5
struct CustomScriptCheck: Equatable {
    let problem: String?     // Blocks saving: the launch can't work.
    let warning: String?     // Shown with the path; the script may still fail at its first line.
    let interpreter: String? // A script's first line after #!, such as /bin/bash.

    private static let machOMagic: Set<[UInt8]> = [
        [0xcf, 0xfa, 0xed, 0xfe], [0xce, 0xfa, 0xed, 0xfe], [0xfe, 0xed, 0xfa, 0xcf], [0xfe, 0xed, 0xfa, 0xce],
        [0xca, 0xfe, 0xba, 0xbe], [0xca, 0xfe, 0xba, 0xbf], [0xbe, 0xba, 0xfe, 0xca], [0xbf, 0xba, 0xfe, 0xca]]

    static func script(_ path: String, searchPath: String? = ProcessInfo.processInfo.environment["PATH"],
                       files: FileManager = .default) -> Self {
        func problem(_ message: String) -> Self { .init(problem: message, warning: nil, interpreter: nil) }
        if path.isEmpty { return problem("Choose the script to run.") }
        if path.hasPrefix("~") { return problem("Use the full path, starting with /. ~ isn’t expanded.") }
        if path.utf8.count >= Int(PATH_MAX) { return problem("This path is too long. Use Choose… to select the script.") }
        var isDirectory = ObjCBool(false)
        guard path.hasPrefix("/"), files.fileExists(atPath: path, isDirectory: &isDirectory) else {
            if path.hasPrefix("\"") || path.hasPrefix("'") || path.contains("\\ ") {
                return problem("Remove the quotes or backslashes. Spaces in a path work as typed.")
            }
            if !path.hasPrefix("/") { return problem("Use the full path, starting with /. Hey Mac doesn’t search PATH for it.") }
            // “/usr/bin/say hello” is a program followed by an argument, not one file.
            let programPrefix = path.indices.filter { path[$0] == " " }.contains { space in
                var folder = ObjCBool(false)
                let prefix = String(path[..<space])
                return files.fileExists(atPath: prefix, isDirectory: &folder) && !folder.boolValue && files.isExecutableFile(atPath: prefix)
            }
            return problem(programPrefix ? "No file at this path. Add arguments below, one per row." : "No file at this path.")
        }
        if isDirectory.boolValue {
            return problem(path.hasSuffix(".app") || path.hasSuffix(".app/")
                ? "This is an app. Choose /usr/bin/open as the script, then add this app’s path as an argument."
                : "Choose a file, not a folder.")
        }
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        let attributes = try? files.attributesOfItem(atPath: resolved.path)
        guard attributes?[.type] as? FileAttributeType == .typeRegular else {
            return problem("Choose a script or program file.")
        }
        guard files.isExecutableFile(atPath: path) else {
            return problem("This file isn’t executable. Run chmod +x on it, or choose /bin/bash and add this file as the first argument.")
        }
        // A selected path may be a FIFO or change after the first check. Open
        // without waiting, then inspect that exact descriptor before reading.
        // Normal executable symlinks still work. Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
        let descriptor = Darwin.open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return .init(problem: nil, warning: nil, interpreter: nil) }
        var opened = stat()
        guard fstat(descriptor, &opened) == 0,
              opened.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else {
            Darwin.close(descriptor)
            return problem("Choose a script or program file.")
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        let head = [UInt8]((try? handle.read(upToCount: 512)) ?? Data())
        if head.starts(with: [0x23, 0x21]) {
            let line = String(decoding: head.dropFirst(2).prefix { $0 != 0x0a }, as: UTF8.self)
            let interpreter = line.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
            return .init(problem: nil, warning: interpreterWarning(interpreter, searchPath: searchPath, files: files),
                         interpreter: interpreter.isEmpty ? nil : interpreter)
        }
        if head.count >= 4, machOMagic.contains(Array(head.prefix(4))) { return .init(problem: nil, warning: nil, interpreter: nil) }
        return problem("Add a first line such as #!/bin/bash, so macOS knows how to run this script.")
    }

    // The first line runs in H Chat's environment, not Terminal's: env searches H Chat's PATH.
    private static func interpreterWarning(_ line: String, searchPath: String?, files: FileManager) -> String? {
        if line.hasSuffix("\r") { return "Save this script with Unix line endings. Its first line ends with a Windows line break." }
        let words = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard let program = words.first else { return "Add the program after #!, such as #!/bin/bash." }
        func runnable(_ path: String) -> Bool {
            var folder = ObjCBool(false)
            return files.fileExists(atPath: path, isDirectory: &folder) && !folder.boolValue && files.isExecutableFile(atPath: path)
        }
        guard program == "/usr/bin/env" else {
            if runnable(program) { return nil }
            // macOS splits a #! line at its first space, so a spaced interpreter path can't work.
            return line.contains(" ") && runnable(line) ? "A #! line can’t use a path with spaces. Move this program to a folder without spaces."
                : "Its first line runs \(program), which isn’t on this Mac."
        }
        guard let tool = words.dropFirst().first(where: { !$0.hasPrefix("-") && !$0.contains("=") }) else { return nil }
        if tool.contains("/") { return runnable(tool) ? nil : "Its first line runs \(tool), which isn’t on this Mac." }
        let folders = (searchPath ?? "/usr/bin:/bin").split(separator: ":").map(String.init)
        if folders.contains(where: { runnable(($0 as NSString).appendingPathComponent(tool)) }) { return nil }
        return "Hey Mac’s PATH doesn’t include \(tool). Use its full path in the first line, such as #!/opt/homebrew/bin/\(tool)."
    }

    static func folder(_ path: String, files: FileManager = .default) -> String? {
        if path.isEmpty { return nil }
        if path.hasPrefix("~") { return "Use the full path, starting with /. ~ isn’t expanded." }
        guard path.hasPrefix("/") else { return "Use the full path, starting with /." }
        var isDirectory = ObjCBool(false)
        guard files.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else { return "No folder at this path." }
        return nil
    }
}

struct CustomSpeechFinals {
    private var lastEnd = -Double.infinity

    // R12: the end of the audio already run, so a scan resumes after it. — Claude Opus 5.5
    var acceptedThrough: Double { lastEnd }
    // Apple final results may be repeated or revised for the same span. Only a new span can run a script. — GPT-6.2 Sol
    mutating func accept(start: Double, end: Double) -> Bool {
        guard start.isFinite, end.isFinite, end > start, start + 1e-6 >= lastEnd else { return false }
        lastEnd = end
        return true
    }
}

struct CustomCommandUtterance: Equatable {
    let text: String
    let wordRange: Range<Int>

    init(_ text: String, wordRange: Range<Int>? = nil) {
        self.text = text
        self.wordRange = wordRange ?? 0..<PhraseMatcher.words(text).count
    }
}

struct TimedCustomSpeech {
    // Nemotron emits word spans on an encoder clock. Live-style fixtures put
    // up to 640 ms between the two words of one command. Punctuation can still
    // close the sentence when it shares a frame with the first following word.
    // R12: only the registry-less grouping below still uses this gap; the saved-phrase scan no
    // longer cuts or merges occurrences at it. — Claude Opus 5.5
    static let groupGap = 0.72
    private struct Segment {
        let utterance: CustomCommandUtterance?
        let start: Double
        let end: Double
    }

    private var pending: [Segment] = []
    private var finals = CustomSpeechFinals()
    // REGRESSION CUST-LEDGER (R12; GPT-6.2 Astra r11 F3). Three counters could lose or replay
    // speech. `hasTimings` stayed true after one measured partial, so an unaligned surrounding
    // final skipped the text path while its pending match had been cleared: now it describes the
    // latest update. `usedFallback` ended every later custom command of the context after one
    // fallback: now that emission joins the ledger below and only its own words are spent. The
    // `emittedWords` index skipped fresh speech when an editable prefix shrank: with an aligned
    // measured clock the scan now resumes after the audio already run (the physical ledger,
    // CustomSpeechFinals); without one, only when the words through the last emission are
    // unchanged. An edited prefix with no clock cannot tell a re-finalized old occurrence from a
    // new one and stays refused, as the former rule refused it. No time is invented and arrival
    // points are never promoted to measured evidence (update requires real spans). — Claude Opus 5.5
    private var hasTimings = false
    private var emittedMatch = false
    private var emittedPrefix: [String] = []
    private var untimedEmission = false
    private var emittedWords: Int { emittedPrefix.count }
    private var alignedTimings: [(word: String, start: Double, end: Double)] = []

    private func freshStart(_ words: [String], timings: [(word: String, start: Double, end: Double)]?) -> Int? {
        guard emittedMatch else { return 0 }
        let wordLedger = words.starts(with: emittedPrefix) ? emittedPrefix.count : nil
        guard let timings, timings.count == words.count else { return wordLedger }
        let audio = timings.firstIndex { $0.start + 1e-6 >= finals.acceptedThrough } ?? words.count
        guard untimedEmission else { return audio }
        return wordLedger.map { max($0, audio) }
    }
    private mutating func recordUntimed(_ words: [String], through end: Int) {
        emittedMatch = true; untimedEmission = true
        emittedPrefix = Array(words.prefix(end))
    }

    // Nemotron's token clock can identify a pause when room noise prevents the
    // microphone from going quiet. Keep the same standalone pause and require real spans. — GPT-6.2 Sol
    mutating func update(_ text: String, timings: [(word: String, start: Double, end: Double)]?,
                         matches: (String) -> Bool = { _ in false }, registry: CustomScriptPhrases? = nil) {
        let words = PhraseMatcher.words(text)
        let range = words.indices
        guard let timings, timings.map(\.word) == words,
              DesktopSpeechBoundaries.hasAudioSpans(timings, in: range) else {
            pending.removeAll()
            alignedTimings = []
            hasTimings = false
            return
        }
        hasTimings = true
        alignedTimings = timings
        // R11 CUST-N1 / R12: with the saved registry, the pending units are the complete saved
        // phrases themselves, found in the fresh aligned words, each with its exact range. Written
        // stops, quotation, acoustic sentence roots and group gaps neither group nor split them;
        // only the shared articulation rule (PhraseMatcher.closeInTime, so measured 1–2 s gaps
        // inside one phrase still count) does, for a whole text that is one saved phrase exactly as
        // for one inside longer speech. Quiet finality (completed below) and the audio identity are
        // unchanged, so a revised or re-primed frame of the same recording is admitted once, while
        // two spoken occurrences are two. A whole saved phrase whose clock is distorted waits for
        // the quiet-final exception below. — Claude Opus 5.5
        if let registry, registry.longestKey > 0 {
            guard let fresh = freshStart(words, timings: timings) else { pending = []; return }
            let found = registry.occurrences(in: words, from: fresh,
                fits: { PhraseMatcher.closeInTime(start: $0.lowerBound, end: $0.upperBound, tokens: words, timings: timings) })
            pending = found.map { occurrence in
                let run = timings[occurrence.range]
                return Segment(utterance: CustomCommandUtterance(words[occurrence.range].joined(separator: " "), wordRange: occurrence.range),
                               start: run.first!.start, end: run.map(\.end).max()!)
            }
            return
        }
        var context = StandaloneWake()
        context.update(text, at: 0, timings: timings)
        // Preserve the existing short pause between separate commands. Inside
        // one exact saved phrase the speaker can pause between required words.
        let audioBoundaries = matches(text) ? [] : DesktopSpeechBoundaries.indices(words: words, timings: timings, gap: Self.groupGap)
        let separate = audioBoundaries.filter { !CommandPhraseTiming.acceptsContinuationGap(timings[$0].start - timings[$0 - 1].end) }
        let hard = Set(context.sentenceStarts + separate)
        let boundaries = Set([0, words.count] + audioBoundaries + hard).sorted()
        var segmentEnds = [0], index = 0
        while index + 1 < boundaries.count {
            let start = boundaries[index]
            var chosen = index + 1
            // Only join complete acoustic groups that actually spell one saved
            // literal. Its compact key bounds the search even in a long transcript.
            if !audioBoundaries.isEmpty, start >= emittedWords, let registry, registry.longestKey > 0 {
                var key = words[start..<boundaries[chosen]].joined()
                var length = key.count
                if length < registry.longestKey, !registry.containsCompactKey(key) {
                    search: for next in (index + 2)..<boundaries.count {
                        let last = boundaries[next - 1], end = boundaries[next]
                        if hard.contains(last) { break }
                        for word in words[last..<end] {
                            length += word.count
                            if length > registry.longestKey { break search }
                            key += word
                        }
                        if registry.containsCompactKey(key),
                           PhraseMatcher.closeInTime(start: start, end: end, tokens: words, timings: timings) {
                            chosen = next
                            break
                        }
                    }
                }
            }
            index = chosen
            segmentEnds.append(boundaries[index])
        }
        // LITERAL POLICY (Ethan, 6 December 2026): a saved script phrase counts where it is
        // spoken. The former negation, left/right reference-word, quotation and direct-address
        // vetoes are removed. A saved phrase inside a quotation, a negative sentence or
        // played-back speech can now run its script. R11: with a registry, the exact saved span
        // inside longer speech comes from the occurrence scan above; this grouping remains only
        // for a whole text that is one saved phrase and for callers without a registry.
        // — Claude Opus 5.5
        pending = zip(segmentEnds, segmentEnds.dropFirst()).map { start, end in
            let spans = timings[start..<end]
            return Segment(utterance: CustomCommandUtterance(words[start..<end].joined(separator: " "), wordRange: start..<end),
                           start: spans.first!.start, end: spans.map(\.end).max()!)
        }
    }

    mutating func completed(through decodedTime: Double, quietFinals: [CustomCommandUtterance],
                            matches: (String) -> Bool = { _ in true },
                            registry: CustomScriptPhrases? = nil) -> [CustomCommandUtterance] {
        // The recognizer's quiet final can contain one exact command even when the
        // token clock split its words. Never re-run a previously emitted
        // matching group from the same recognition context.
        // Ethan's 4 December “Codex height full codex height tall” context: Full ran, but
        // Tall never started. Any emitted command used to disable this fallback for the
        // rest of the context, and a fallback disabled every later command in it. Only words
        // after an emitted command are eligible now, and the same audio identity as timed
        // groups refuses replays. Found and fixed by Claude Opus 5.5. — Claude Opus 5.5
        // R12: the exception keeps its finality and audio identity, without a sentence veto: a
        // quiet final that is exactly one saved phrase with a written stop inside it (“Fixture.
        // Lamp.”) counts, as the same words always did inside longer speech. — Claude Opus 5.5
        let unheard = quietFinals.compactMap { unemitted($0) }
        if let exact = unheard.first(where: { matches($0.utterance.text) }) {
            return emitFallback(exact.utterance, finalWords: exact.finalWords)
        }
        if !hasTimings {
            // R11 CUST-N1 / R12: no aligned word clock for the latest words, so the complete saved
            // phrases inside the quiet final count as text (the shared text-only convention), each
            // with its exact range. They join the word ledger; later words of this context stay
            // eligible. — Claude Opus 5.5
            guard let registry, let final = unheard.first else { return [] }
            let found = registry.textOccurrences(in: final.utterance)
            if let last = found.last { recordUntimed(final.finalWords, through: last.wordRange.upperBound) }
            return found
        }
        var outputs: [CustomCommandUtterance] = []
        while let first = pending.first,
              !quietFinals.isEmpty || decodedTime - first.end + 1e-9 >= SpeechOnset.pauseSeconds {
            pending.removeFirst()
            if let utterance = first.utterance, matches(utterance.text),
               finals.accept(start: first.start, end: first.end) {
                emittedMatch = true
                emittedPrefix = alignedTimings.prefix(utterance.wordRange.upperBound).map(\.word)
                outputs.append(utterance)
            }
        }
        return outputs
    }

    // A quiet final's words not yet covered by an emitted command. Before any command it is
    // the whole final, as before. Afterwards it is only its fresh words (freshStart), and
    // only for a whole-context final, which is what Nemotron reports. — Claude Opus 5.5
    private func unemitted(_ final: CustomCommandUtterance) -> (utterance: CustomCommandUtterance, finalWords: [String])? {
        let words = PhraseMatcher.words(final.text)
        guard emittedMatch else { return (final, words) }
        guard final.wordRange.lowerBound == 0,
              let cut = freshStart(words, timings: alignedTimings.map(\.word) == words ? alignedTimings : nil),
              cut < words.count else { return nil }
        guard cut > 0 else { return (final, words) }
        return (CustomCommandUtterance(words[cut...].joined(separator: " "), wordRange: cut..<words.count), words)
    }

    // Record a fallback's audio span with the same identity rule as timed groups, so neither
    // path can replay it while later groups in this context still run. Without aligned spans for
    // the same words it joins the word ledger (R12; formerly it ended the context). — Claude Opus 5.5
    private mutating func emitFallback(_ utterance: CustomCommandUtterance, finalWords: [String]) -> [CustomCommandUtterance] {
        let span = utterance.wordRange
        guard alignedTimings.map(\.word) == finalWords, span.lowerBound >= 0, span.upperBound <= alignedTimings.count,
              DesktopSpeechBoundaries.hasAudioSpans(alignedTimings, in: span) else {
            recordUntimed(finalWords, through: span.upperBound)
            return [utterance]
        }
        let spans = alignedTimings[span]
        guard finals.accept(start: spans.first!.start, end: spans.map(\.end).max()!) else { return [] }
        emittedMatch = true
        emittedPrefix = Array(finalWords.prefix(span.upperBound))
        return [utterance]
    }
}
