import SwiftUI
import UniformTypeIdentifiers

// Keep the sheet on the form. Moving or deleting the row underneath must
// never leave a stale sheet, and a disclosure must never start an edit.
struct CustomCommandContext {
    struct Saved: Identifiable {
        let id = UUID()
        let section: CommandSection
    }
    let commands: [CustomScriptPhrases.Command]?
    let saved: Saved?
    let open: (CommandSection, Int?) -> Void

    func indices(in section: CommandSection) -> [Int] {
        guard let commands else { return [] }
        return commands.indices.filter { CommandSection.resolve(commands[$0].group) == section }
    }
}

extension EnvironmentValues {
    @Entry var customCommandContext: CustomCommandContext? = nil
}

struct CustomCommandEditing: ViewModifier {
    @ObservedObject var model: GateModel
    @State private var edit: Edit?
    @State private var saved: CustomCommandContext.Saved?
    private struct Edit: Identifiable {
        let id = UUID()
        let section: CommandSection
        let index: Int?
        let commands: [CustomScriptPhrases.Command]

        var command: CustomScriptPhrases.Command? { index.map { commands[$0] } }
        // Phrases the other custom commands already own. The file allows each phrase once.
        var otherOwners: [String: String] {
            var owners: [String: String] = [:]
            for (offset, other) in commands.enumerated() where offset != index {
                for phrase in other.phrases { owners[PhraseList.key(phrase)] = other.name }
            }
            return owners
        }
    }

    func body(content: Content) -> some View {
        let snapshot = model.customCommands
        let context = CustomCommandContext(commands: snapshot, saved: saved) { section, index in
            guard let snapshot, index.map(snapshot.indices.contains) ?? true else { return }
            edit = Edit(section: section, index: index, commands: snapshot)
        }
        return content.environment(\.customCommandContext, context)
            .settingsSheet(item: $edit) { draft in
                let remove: (() throws -> Void)? = draft.index.map { index in
                    { try model.removeCustomCommand(at: index, replacing: draft.commands) }
                }
                CustomCommandEditor(command: draft.command, section: draft.section, otherOwners: draft.otherOwners,
                    previewSound: model.previewSound,
                    previewCustom: model.previewCustomSound,
                    timing: draft.command.flatMap(model.customTimingKey).map { model.commandTiming.mode(for: $0) } ?? .inherited,
                    timingEnabled: model.commandTimingEnabled,
                    timingValid: model.commandTiming.loadValid,
                    saveTiming: { command, mode in
                        if let key = model.customTimingKey(command) { model.setCommandTimingMode(mode, key: key) }
                    },
                    rejection: draft.command.flatMap(model.customTimingKey).map { model.commandRejectionWords.entry(for: $0) } ?? .init(),
                    rejectionLoadValid: model.commandRejectionWords.loadValid,
                    saveRejection: { command, entry in
                        if let key = model.customTimingKey(command) { model.setCommandRejectionWords(entry, key: key) }
                    },
                    save: { try model.saveCustomCommand($0, at: draft.index, replacing: draft.commands) },
                    saveWithSound: { command, sound in
                        try model.saveCustomCommand(command, at: draft.index, replacing: draft.commands, sound: sound)
                        saved = .init(section: .resolve(command.group))
                    },
                    delete: remove)
            }
    }
}

struct CustomCommandsSection: View {
    @ObservedObject var model: GateModel
    var body: some View {
        ExtensionGroup(section: .custom) {
            ExtensionLabel(symbol: "terminal", title: CommandSection.custom.title)
        } controls: {
            if model.customCommands != nil {
                Menu {
                    Button("Open CustomPhrases.json", systemImage: "doc.text") { model.openCustomScriptPhrases() }
                        .help("Open the file that stores your custom commands.")
                    Button("Reload CustomPhrases.json", systemImage: "arrow.clockwise") { model.loadCustomScriptPhrases() }
                        .help("Use the latest phrases and scripts saved in the file.")
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Open or reload CustomPhrases.json").accessibilityLabel("Custom commands file")
                .accessibilityIdentifier("customCommandsFileMenu")
            }
        } content: {
            if let commands = model.customCommands {
                if !commands.contains(where: { CommandSection.resolve($0.group) == .custom }) {
                    Text("Use + beside any heading to add a command. Move it here by choosing Custom commands in its settings.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("customCommandsEmpty")
                }
                if !model.customScriptStatus.isEmpty { problem(model.customScriptStatus) }
            } else {
                // An unreadable file is never rewritten. Adding stays unavailable until it loads again.
                problem(model.customScriptStatus)
                Text("Custom commands are off until CustomPhrases.json is fixed. Hey Computer doesn’t change the file.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Open CustomPhrases.json", systemImage: "doc.text") { model.openCustomScriptPhrases() }
                        .accessibilityIdentifier("openCustomCommandsFile")
                        .help("Open CustomPhrases.json to fix it.")
                    Button("Reload", systemImage: "arrow.clockwise") { model.loadCustomScriptPhrases() }
                        .accessibilityIdentifier("reloadCustomCommands")
                        .help("Read CustomPhrases.json again.")
                }
            }
        }
    }

    private func problem(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("customCommandsProblem")
    }
}

// Same row shape as Home's built-in commands: the title, its info button, the saved phrases
// in order underneath and a gear.
struct CustomCommandRow: View {
    let command: CustomScriptPhrases.Command
    let number: Int
    let open: () -> Void

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(command.name)
                    CommandInfoButton(title: command.name, detail: command.runDescription)
                }
                Text(command.phrases.isEmpty ? "No phrases" : command.phrases.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("customCommand\(number)Phrases")
            }
            Spacer(minLength: 12)
            CommandColourBadge(.custom(command.soundIdentity), title: command.name)
            CommandSettingsButton(title: command.name, open: open)
                .accessibilityIdentifier("customCommand\(number)Settings")
        }
    }
}

extension CustomScriptPhrases.Command {
    // Each argument is shown in quotes, so a value with spaces reads as one value.
    var runDescription: String {
        let draft = CustomCommandDraft(self)
        if draft.action == .webhook { return "Send a JSON request to the saved webhook." }
        if let mcp { return "Call \(mcp.name) on the local MCP server." }
        var lines = ["Runs \(executable)"]
        if let arguments, !arguments.isEmpty { lines.append("Arguments: " + arguments.map { "“\($0)”" }.joined(separator: " ")) }
        if let workingDirectory { lines.append("Starts in \(workingDirectory)") }
        return lines.joined(separator: "\n")
    }
}

// One command's gear: its phrases first, then the script it runs. Done saves the whole draft and
// stays off until it can run; Cancel always discards it. — Claude Opus 5.5
struct CustomCommandEditor: View {
    @DismissSettings private var dismiss
    @State private var draft: CustomCommandDraft
    @State private var error: String?
    @State private var scriptCheck: CustomScriptCheck?
    @State private var folderProblem: String?
    @State private var importing = false
    @State private var importTarget = ImportTarget.script
    @State private var confirmingRemove = false
    @State private var soundDraft: FeedbackSounds.CustomSoundDraft
    @State private var soundPreview: Task<Void, Never>?
    @State private var timingDraft: CommandTimingSettings.Mode
    @State private var rejectionDraft: CommandRejectionWords.Entry
    @State private var rejectionValid = true
    private let rejectionLoadValid: Bool
    private let saveRejection: ((CustomScriptPhrases.Command, CommandRejectionWords.Entry) -> Void)?
    private let timingEnabled: Bool
    private let timingValid: Bool
    private let saveTiming: ((CustomScriptPhrases.Command, CommandTimingSettings.Mode) -> Void)?
    private enum ImportTarget { case script, folder, app }

    private let title: String
    private let otherOwners: [String: String]
    private let searchPath: String
    private let save: (CustomScriptPhrases.Command) throws -> Void
    private let saveWithSound: ((CustomScriptPhrases.Command, FeedbackSounds.CustomSoundEdit?) throws -> Void)?
    private let soundDefaults: UserDefaults
    private let previewSound: ((FeedbackSounds.Preview) -> Void)?
    private let previewCustom: ((CustomCommandSound.Identity) -> Task<Void, Never>)?
    private let delete: (() throws -> Void)?

    init(command: CustomScriptPhrases.Command?, section: CommandSection = .custom, otherOwners: [String: String] = [:],
         searchPath: String = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin",
         soundDefaults: UserDefaults = .standard, previewSound: ((FeedbackSounds.Preview) -> Void)? = nil,
         previewCustom: ((CustomCommandSound.Identity) -> Task<Void, Never>)? = nil,
         timing: CommandTimingSettings.Mode = .inherited, timingEnabled: Bool = CommandTimingSettings.defaultEnabled,
         timingValid: Bool = true,
         saveTiming: ((CustomScriptPhrases.Command, CommandTimingSettings.Mode) -> Void)? = nil,
         rejection: CommandRejectionWords.Entry = .init(), rejectionLoadValid: Bool = true,
         saveRejection: ((CustomScriptPhrases.Command, CommandRejectionWords.Entry) -> Void)? = nil,
         save: @escaping (CustomScriptPhrases.Command) throws -> Void,
         saveWithSound: ((CustomScriptPhrases.Command, FeedbackSounds.CustomSoundEdit?) throws -> Void)? = nil,
         delete: (() throws -> Void)? = nil) {
        title = command?.name ?? "Add custom command"
        var initial = CustomCommandDraft(command)
        if command == nil { initial.group = section.assignment }
        _draft = State(initialValue: initial)
        _timingDraft = State(initialValue: timing)
        _rejectionDraft = State(initialValue: rejection)
        self.rejectionLoadValid = rejectionLoadValid; self.saveRejection = saveRejection
        self.timingEnabled = timingEnabled; self.saveTiming = saveTiming
        self.timingValid = timingValid
        _soundDraft = State(initialValue: FeedbackSounds.CustomSoundDraft(identity: initial.command.soundIdentity, defaults: soundDefaults))
        self.soundDefaults = soundDefaults; self.previewSound = previewSound; self.previewCustom = previewCustom
        self.saveWithSound = saveWithSound
        self.otherOwners = otherOwners; self.searchPath = searchPath; self.save = save; self.delete = delete
    }

    private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var issues: [Int: CustomCommandDraft.PhraseIssue] { draft.phraseIssues(otherOwners: otherOwners) }
    private var usesProgram: Bool { draft.action == .script || draft.action == .mcp }
    private var incomplete: Bool { draft.mainPhrase.isEmpty || draft.actionProblem != nil }
    private var saveProblem: String? {
        if draft.mainPhrase.isEmpty { return "Add a phrase to say." }
        if let problem = draft.actionProblem { return problem }
        if usesProgram, let message = scriptCheck?.problem ?? folderProblem { return message }
        if issues.values.contains(where: { $0 != .repeated }) { return "Fix the marked phrases before saving." }
        if !rejectionValid { return "Check the phrases and rejection words before saving." }
        return nil
    }
    // The default sound belongs to the saved name and script definition, not to the phrases. Only
    // a generated selection changes automatically when that identity changes. — GPT-6.1 Sol
    private var soundChanges: Bool {
        guard let original = draft.original else { return false }
        return original.soundIdentity != draft.command.soundIdentity && FeedbackSounds.customChoice(soundDraft.value) == .generated
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    HChatSectionTitle(title: title, symbol: "terminal.fill")
                    Spacer()
                    Button("Cancel", systemImage: "xmark") { dismiss() }.keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("customCommandCancel")
                        .help("Close without saving changes to this command.")
                    let problem = saveProblem
                    Button("Done", systemImage: "checkmark", action: finish).keyboardShortcut(.defaultAction)
                        .disabled(problem != nil).accessibilityIdentifier("customCommandSave")
                        .help(problem ?? "Save without running this command.")
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("customCommandError")
                } else if incomplete, let issue = saveProblem {
                    Text(issue).foregroundStyle(.secondary)
                        .accessibilityIdentifier("customCommandError")
                }
                if soundChanges {
                    Text("Saving gives this command a new sound, because its name or action changed.")
                        .font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("customCommandSoundChange")
                }
            }
            .padding([.horizontal, .top], 20).padding(.bottom, 4)
            Form {
                phraseSection
                Section {
                    LabeledContent("Name") {
                        TextField("Name", text: $draft.name, prompt: Text(draft.mainPhrase.isEmpty ? "Shown on Home" : draft.mainPhrase))
                            .labelsHidden().textFieldStyle(.roundedBorder)
                            .accessibilityIdentifier("customCommandName")
                            .help("Name shown on Home. Leave empty to use the main phrase.")
                    }
                } footer: {
                    Text("Shown on Home. Leave empty to use the main phrase.").font(.caption).foregroundStyle(.secondary)
                }
                actionSection
                if usesProgram { scriptSection }
                if saveTiming != nil {
                    Section { CommandTimingPicker(mode: $timingDraft, appEnabled: timingEnabled, isValid: timingValid) }
                }
                if saveRejection != nil {
                    Section { CommandRejectionWordsEditor(entry: $rejectionDraft, isValid: rejectionLoadValid, validation: { rejectionValid = $0 }) }
                }
                if usesProgram {
                    argumentSection
                    Section {
                        HStack {
                            TextField("Working folder", text: $draft.workingDirectory, prompt: Text("Optional"))
                                .labelsHidden().textFieldStyle(.roundedBorder).font(.body.monospaced())
                                .accessibilityIdentifier("customCommandFolder")
                                .help("Folder the script starts in. Optional.")
                            Button("Choose…", systemImage: "folder") { importTarget = .folder; importing = true }
                                .accessibilityIdentifier("customCommandChooseFolder")
                                .help("Choose the working folder.")
                        }
                        if let folderProblem { problem(folderProblem, identifier: "customCommandFolderStatus") }
                    } header: {
                        Text("Working folder")
                    } footer: {
                        Text("The script starts in this folder.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section {
                    CommandSoundPicker(control: draft.command.soundIdentity.control, title: "Sound", defaultCue: nil,
                        draft: Binding(get: { soundDraft.value }, set: {
                            soundPreview?.cancel(); soundDraft.select($0)
                        }), hasGeneratedDefault: true,
                        previewDefault: previewCustom == nil || incomplete ? nil : previewDefault,
                        defaults: soundDefaults, preview: previewSound)
                        .accessibilityIdentifier("customCommandSound")
                }
                if delete != nil {
                    Section {
                        Button("Remove command…", systemImage: "trash", role: .destructive) { confirmingRemove = true }
                            .accessibilityIdentifier("customCommandRemove")
                            .help("Remove this command and keep its files.")
                    }
                }
            }
            .hchatForm()
        }
        .settingsDialog(width: 540)
        // Checks read only the chosen path's file type and first line. They never run it.
        .onAppear { checkScript(); checkFolder() }
        .onChange(of: draft.executable) { _, _ in checkScript() }
        .onChange(of: draft.workingDirectory) { _, _ in checkFolder() }
        .onChange(of: draft) { _, _ in error = nil }
        .onChange(of: draft.command.soundIdentity) { _, identity in
            soundPreview?.cancel()
            soundDraft.update(identity: identity, defaults: soundDefaults)
        }
        .onDisappear { soundPreview?.cancel() }
        .fileImporter(isPresented: $importing, allowedContentTypes: importTarget == .folder ? [.folder] : (importTarget == .app ? [.applicationBundle] : [.item])) { result in
            switch result {
            case .success(let url):
                let path = url.standardizedFileURL.path
                switch importTarget {
                case .folder: draft.workingDirectory = path
                case .script: draft.executable = path
                case .app: draft.application = path
                }
            case .failure(let failure): error = failure.localizedDescription
            }
        }
        .confirmationDialog("Remove “\(draft.original?.name ?? title)”?", isPresented: $confirmingRemove) {
            Button("Remove", role: .destructive, action: remove)
                .help("Remove the command and keep its files.")
        } message: {
            Text("Its phrases stop working. Your files stay on your Mac.")
        }
    }

    private var phraseSection: some View {
        Section {
            ForEach(draft.phrases.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        TextField(index == 0 ? "Main phrase" : "Phrase \(index + 1)", text: row(\.phrases, index),
                                  prompt: Text(index == 0 ? "Main phrase" : "Another phrase"))
                            .labelsHidden().textFieldStyle(.roundedBorder)
                            .accessibilityIdentifier("customCommandPhrase\(index + 1)")
                            .help(index == 0 ? "Main spoken phrase that runs the script." : "Another phrase that runs the script.")
                        if draft.phrases.count > 1 { removeButton(\.phrases, index, label: "phrase") }
                    }
                    switch issues[index] {
                    case .wordsNeeded: problem("Use words, not only punctuation.", identifier: "customCommandPhrase\(index + 1)Issue")
                    case .usedBy(let owner): problem("Already used by “\(owner)”", identifier: "customCommandPhrase\(index + 1)Issue")
                    case .repeated:
                        Text("Already listed").font(.caption).foregroundStyle(.secondary)
                            .accessibilityIdentifier("customCommandPhrase\(index + 1)Issue")
                    case nil: EmptyView()
                    }
                }
            }
            Button("Add phrase", systemImage: "plus") { draft.phrases.append("") }.accessibilityIdentifier("customCommandAddPhrase")
                .help("Add another way to run this script by voice.")
        } header: {
            Text("Phrases")
        } footer: {
            Text("Say a phrase to run this command. Phrases must match exactly. Capitalization, spaces and punctuation can differ.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var actionSection: some View {
        Section {
            Picker("Group", selection: Binding(
                get: { CommandSection.resolve(draft.group) },
                set: { draft.group = $0.assignment })) {
                ForEach(CommandSection.choices) { section in Text(section.title).tag(section) }
            }
            .accessibilityIdentifier("customCommandGroup")
            .help("Choose where to show this command. Choose Custom commands to remove it from another group.")
            Picker("Action", selection: $draft.action) {
                ForEach(CustomAction.allCases, id: \.self) { action in Text(action.rawValue).tag(action) }
            }
            .accessibilityIdentifier("customCommandAction")
            .help("Choose what happens when you say the phrase.")
            switch draft.action {
            case .script: EmptyView()
            case .application:
                HStack {
                    Text(draft.application.isEmpty ? "No app selected" : URL(fileURLWithPath: draft.application).lastPathComponent)
                        .lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Choose app…", systemImage: "app") { importTarget = .app; importing = true }
                        .help("Choose the Mac app to open or bring to the front.")
                        .accessibilityIdentifier("customCommandApp")
                }
            case .shortcut:
                LabeledContent("Shortcut name") {
                    TextField("Shortcut name", text: $draft.shortcut, prompt: Text("Start my day"))
                        .labelsHidden().help("Enter its exact name in Apple Shortcuts.")
                }
            case .link:
                LabeledContent("Link") {
                    TextField("Link", text: $draft.link, prompt: Text("https://example.com"))
                        .labelsHidden().help("Enter a full web address or an app link.")
                }
            case .webhook:
                LabeledContent("HTTPS address") {
                    TextField("HTTPS address", text: $draft.webhook, prompt: Text("https://example.com/notify"))
                        .labelsHidden().help("Send a single POST request to this address.")
                }
                LabeledContent("JSON body") {
                    TextField("JSON body", text: $draft.payload, axis: .vertical)
                        .labelsHidden().lineLimit(2...6).help("Enter the fixed data to send each time.")
                }
            case .mcp:
                LabeledContent("Tool name") {
                    TextField("Tool name", text: $draft.tool.name, prompt: Text("open_project"))
                        .labelsHidden().help("Enter the exact tool name from your MCP server.")
                }
                LabeledContent("Tool arguments") {
                    TextField("Tool arguments", text: $draft.tool.input, axis: .vertical)
                        .labelsHidden().lineLimit(2...6).help("Enter a JSON object. Use {} if the tool needs no arguments.")
                }
            }
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("Groups organise your commands. Turning off an app’s built-in commands leaves yours on.")
                if draft.action == .mcp {
                    Text("Choose a trusted server that uses standard input and output (stdio). Add its startup arguments below. Each call has 15 seconds.")
                }
                if draft.action == .webhook || draft.action == .mcp || draft.action == .script || draft.action == .link {
                    Text("Keep passwords and tokens out of these fields. They’re saved as plain text. Use Keychain in a local script instead.")
                }
            }.font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var scriptSection: some View {
        Section {
            HStack {
                TextField("Script", text: $draft.executable, prompt: Text("/full/path/to/script"))
                    .labelsHidden().textFieldStyle(.roundedBorder).font(.body.monospaced())
                    .accessibilityIdentifier("customCommandScript")
                    .help("Full path to the script Hey Computer runs.")
                Button("Choose…", systemImage: "doc") { importTarget = .script; importing = true }
                    .accessibilityIdentifier("customCommandChooseScript")
                    .help("Choose the script file.")
            }
            if let check = scriptCheck, !Self.trimmed(draft.executable).isEmpty {
                if let message = check.problem {
                    problem(message, identifier: "customCommandScriptStatus")
                } else if let warning = check.warning {
                    Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("customCommandScriptStatus")
                } else if let interpreter = check.interpreter {
                    Text("Runs with \(interpreter)").font(.caption).foregroundStyle(.secondary)
                        .textSelection(.enabled).accessibilityIdentifier("customCommandScriptStatus")
                }
            }
        } header: {
            Text(draft.action == .mcp ? "Local MCP server" : "Script")
        } footer: {
            DisclosureGroup("Program search folders") {
                Text(searchPath.split(separator: ":").joined(separator: "\n"))
                    .font(.caption.monospaced()).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            .help("Show the folders Hey Computer searches for tools. Your shell profile isn’t loaded.")
        }
    }

    private var argumentSection: some View {
        Section {
            ForEach(draft.arguments.indices, id: \.self) { index in
                HStack {
                    TextField("Argument \(index + 1)", text: row(\.arguments, index), prompt: Text("Value"))
                        .labelsHidden().textFieldStyle(.roundedBorder).font(.body.monospaced())
                        .accessibilityIdentifier("customCommandArgument\(index + 1)")
                        .help("One value given to the script exactly as typed.")
                    removeButton(\.arguments, index, label: "argument")
                }
            }
            Button("Add argument", systemImage: "plus") { draft.arguments.append("") }.accessibilityIdentifier("customCommandAddArgument").help("Add a value given to the script.")
        } header: {
            Text("Arguments")
        } footer: {
            Text("Optional. Each row is one value given to the script exactly as typed, such as --quick or a path with spaces. Quotes, ~ and $ aren’t expanded.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // Bounds-checked rows: a removed row's field can't write past the end while SwiftUI updates.
    private func row(_ list: WritableKeyPath<CustomCommandDraft, [String]>, _ index: Int) -> Binding<String> {
        Binding(get: { draft[keyPath: list].indices.contains(index) ? draft[keyPath: list][index] : "" },
                set: { if draft[keyPath: list].indices.contains(index) { draft[keyPath: list][index] = $0 } })
    }

    private func removeButton(_ list: WritableKeyPath<CustomCommandDraft, [String]>, _ index: Int, label: String) -> some View {
        Button {
            if draft[keyPath: list].indices.contains(index) { draft[keyPath: list].remove(at: index) }
        } label: { Image(systemName: "minus.circle") }
            .buttonStyle(.plain).help("Remove \(label)")
            .accessibilityLabel("Remove \(label) \(index + 1)")
    }

    private func problem(_ text: String, identifier: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier(identifier)
    }

    private func checkScript() { scriptCheck = CustomScriptCheck.script(Self.trimmed(draft.executable), searchPath: searchPath) }
    private func checkFolder() { folderProblem = CustomScriptCheck.folder(Self.trimmed(draft.workingDirectory)) }

    // Only the explicit Preview button requests a recipe/render. Closing the editor cancels this
    // task, without invalidating a newer command cue owned by FeedbackSounds. — GPT-6.1 Sol
    private func previewDefault() {
        soundPreview?.cancel()
        soundPreview = previewCustom?(draft.command.soundIdentity)
    }

    private func finish() {
        guard saveProblem == nil else { return }
        do {
            let command = draft.command
            if let saveWithSound {
                try saveWithSound(command, soundDraft.preparedEdit(identity: command.soundIdentity))
            } else {
                try soundDraft.save(command: command, defaults: soundDefaults, using: save)
            }
            saveTiming?(command, timingDraft)
            saveRejection?(command, rejectionDraft)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func remove() {
        do {
            try delete?()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
