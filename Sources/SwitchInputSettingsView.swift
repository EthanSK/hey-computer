import SwiftUI

// Ethan, 4 December 2026: “where's the UI to configure what input each one corresponds to?”
// Switch input's gear now reads top to bottom as one sentence: its phrases (the rows above
// this view), then the microphone each spoken name selects, then what a phrase without a
// name does. Choosing a device here only saves it; it never selects the Mac microphone.
// Replaces InputSwitchSettingsView, which sat above the phrases and offered one destination.
// UX and fix by Claude Opus 5.5. — Claude Opus 5.5
struct SwitchInputSettingsView: View {
    @ObservedObject var model: GateModel
    @ObservedObject var inputs: MicrophoneInputs
    @ObservedObject var commandInputs: MicrophoneInputs
    @State private var editingPriority = false
    @State private var editingFallbacks: FallbackSheet?
    @FocusState private var focusedName: NameField?
    @State private var addedName: NameField?

    // Focus follows the row that was just added. — Claude Opus 5.5
    struct NameField: Hashable {
        let microphone: UUID
        let index: Int
    }
    struct FallbackSheet: Identifiable { let id: UUID }

    private var microphones: [SwitchInputMicrophone] { model.switchInputNamedMicrophones.microphones }
    private var prefix: String {
        let phrase = model.switchInputPhrase.trimmingCharacters(in: .whitespacesAndNewlines)
        return phrase.isEmpty ? PhraseSlot.switchInputPhrase.defaultText : phrase
    }
    private var exampleName: String { microphones.first { $0.isComplete }?.title ?? "Headset" }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            namedMicrophones
            Divider()
            withoutName
        }
        .onAppear { inputs.refresh() }
        // Same pattern as CommandPhrasesView's added phrase row.
        .onChange(of: addedName) { _, field in
            if let field { focusedName = field; addedName = nil }
        }
        .settingsSheet(isPresented: $editingPriority) { MicrophonePriorityEditor(inputs: inputs, title: "Mac input") }
        .settingsSheet(item: $editingFallbacks) { sheet in
            SwitchInputFallbackEditor(model: model, inputs: inputs, commandInputs: commandInputs, id: sheet.id, prefix: prefix)
        }
    }

    // MARK: Named microphones

    private var namedMicrophones: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Microphones").font(.headline).accessibilityAddTraits(.isHeader)
            Text("Say a phrase, then a name, such as “\(prefix) to \(exampleName)”. Each name switches to its own microphone. Choosing one here doesn’t switch to it.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if microphones.isEmpty {
                Text("Add a microphone to switch to it by name.")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("switchInputNoMicrophones")
            }
            ForEach(microphones) { entry in
                card(entry)
            }
            // A configuration error, not a command outcome, so it stays beside the list it describes.
            if let issue = model.switchInputNamedIssue {
                Label(issue, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.red)
                    .accessibilityIdentifier("switchInputMicrophoneIssue")
            } else if model.switchInputNamedMicrophones.hasIncomplete {
                Text("Choose a microphone and enter a name for each one. Until then, that name isn’t used.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("switchInputMicrophoneIncomplete")
            }
            Button("Add microphone", systemImage: "plus") { addMicrophone() }
                .accessibilityIdentifier("switchInputAddMicrophone")
                .help("Add a microphone with its own spoken names.")
        }
    }

    private func card(_ entry: SwitchInputMicrophone) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Picker("Microphone", selection: deviceBinding(entry.id)) {
                    Text("Choose microphone…").tag(String?.none)
                    Text("Command microphone (\(commandInputs.selectedName))")
                        .tag(String?.some(SwitchInputMicrophone.commandMicrophone))
                    ForEach(inputs.devices) { device in
                        Text(device.name).tag(String?.some(device.uid))
                    }
                    // A disconnected choice stays saved and named; it is never replaced.
                    if let uid = entry.uid, !uid.isEmpty, !inputs.devices.contains(where: { $0.uid == uid }) {
                        Text("\(entry.deviceName.isEmpty ? "Saved microphone" : entry.deviceName) (not connected)")
                            .tag(String?.some(uid))
                    }
                }
                .accessibilityIdentifier("switchInputMicrophoneDevice")
                .help("Choose the microphone for these names. This won’t switch the Mac input now.")
                fallbacks(entry)
                Text("Names").font(.caption).foregroundStyle(.secondary)
                ForEach(Array(entry.names.indices), id: \.self) { index in
                    HStack {
                        TextField(index == 0 ? "Name, such as Headset" : "Another name or spelling",
                                  text: nameBinding(entry.id, index))
                            .textFieldStyle(.roundedBorder)
                            .focused($focusedName, equals: NameField(microphone: entry.id, index: index))
                            .accessibilityIdentifier("switchInputMicrophoneName")
                            .help(index == 0 ? "Name said after the phrase to choose this microphone, such as “Headset”." : "Another name or spelling for this microphone.")
                        Button { removeName(entry.id, at: index) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                            .help(entry.names.count == 1 ? "Keep at least one name for this microphone." : "Remove this name from the command.")
                            .accessibilityLabel("Remove name")
                            .disabled(entry.names.count == 1)
                    }
                }
                HStack {
                    Button("Add name", systemImage: "plus") { addName(to: entry.id) }
                        .accessibilityIdentifier("switchInputAddMicrophoneName")
                        .help("Add another name or spelling for this microphone.")
                    Spacer()
                    Button("Remove microphone", systemImage: "trash", role: .destructive) { removeMicrophone(entry.id) }
                        .accessibilityIdentifier("switchInputRemoveMicrophone")
                        .help("Remove this microphone and its names from this command.")
                }
            }
            .padding(4)
        } label: {
            Text(entry.title.isEmpty ? "New microphone" : entry.title)
        }
    }

    // Ethan, 4 December 2026: each pairing has its own ordered fallback devices. The button
    // and its explanation sit together under the microphone they back up. — Claude Opus 5.5
    private func fallbacks(_ entry: SwitchInputMicrophone) -> some View {
        let names = entry.fallbacks.map { fallback in
            inputs.devices.first { $0.uid == fallback.uid }?.name ?? (fallback.name.isEmpty ? "Saved microphone" : fallback.name)
        }
        return VStack(alignment: .leading, spacing: 4) {
            Button(names.isEmpty ? "Add fallbacks…" : "Edit fallbacks…", systemImage: names.isEmpty ? "plus" : "pencil") { editingFallbacks = FallbackSheet(id: entry.id) }
                .disabled(entry.uid == nil)
                .accessibilityIdentifier("switchInputMicrophoneFallbacks")
                .help(entry.uid == nil ? "Choose a microphone first." : "Choose which microphones to try, in order, when this one isn’t connected.")
            Text(names.isEmpty ? "If it isn’t connected, this name doesn’t switch."
                 : "If it isn’t connected: " + names.joined(separator: ", then ") + ". If none is, it doesn’t switch.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("switchInputMicrophoneFallbackSummary")
        }
    }

    // MARK: Without a name

    // The 3 December destination, unchanged: command microphone by default, or its own
    // microphone/priority order. Kept below the named list because it is the fallback. — Claude Opus 5.5
    private var withoutName: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Without a name").font(.headline).accessibilityAddTraits(.isHeader)
            Toggle("Use command microphone", isOn: $model.switchInputUseCommandMicrophone)
                .accessibilityIdentifier("switchInputUseCommandMicrophone")
                .help("Use the microphone from Home when you say the command without a name.")
            Text("When on, “\(prefix)” on its own uses the microphone chosen on Home. Turn off to choose a different microphone or priority order.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if model.switchInputUseCommandMicrophone {
                Text(commandInputs.selectedName).foregroundStyle(.secondary)
                    .accessibilityIdentifier("switchInputResolvedCommandMicrophone")
            } else {
                MicrophoneSettings(inputs: inputs, title: "Mac input", showsInfo: false) { editingPriority = true }
                    .accessibilityIdentifier("switchInputMicrophoneSettings")
            }
        }
    }

    // MARK: Editing

    // Each change saves immediately, like phrase rows; GateModel debounces the recognizer
    // restart. Blank rows are kept while editing and ignored for matching. — Claude Opus 5.5
    private func update(_ id: UUID, _ change: (inout SwitchInputMicrophone) -> Void) {
        guard let index = model.switchInputNamedMicrophones.microphones.firstIndex(where: { $0.id == id }) else { return }
        var entry = model.switchInputNamedMicrophones.microphones[index]
        change(&entry)
        guard entry != model.switchInputNamedMicrophones.microphones[index] else { return }
        model.switchInputNamedMicrophones.microphones[index] = entry
    }
    private func deviceBinding(_ id: UUID) -> Binding<String?> {
        Binding(get: { microphones.first { $0.id == id }?.uid },
                set: { uid in
                    let name = uid.flatMap { uid in inputs.devices.first { $0.uid == uid }?.name }
                    update(id) { entry in
                        // Choosing a listed fallback moves it out of the fallbacks. — Claude Opus 5.5
                        entry.choose(uid: uid, deviceName: name ?? (uid?.isEmpty != false ? "" : entry.deviceName))
                    }
                })
    }
    private func nameBinding(_ id: UUID, _ index: Int) -> Binding<String> {
        Binding(get: {
                    guard let names = microphones.first(where: { $0.id == id })?.names, names.indices.contains(index) else { return "" }
                    return names[index]
                },
                set: { text in update(id) { if $0.names.indices.contains(index) { $0.names[index] = text } } })
    }
    private func addMicrophone() {
        let entry = SwitchInputMicrophone()
        model.switchInputNamedMicrophones.microphones.append(entry)
        addedName = NameField(microphone: entry.id, index: 0)
    }
    private func addName(to id: UUID) {
        var added: Int?
        update(id) { $0.names.append(""); added = $0.names.count - 1 }
        if let added { addedName = NameField(microphone: id, index: added) }
    }
    private func removeName(_ id: UUID, at index: Int) {
        focusedName = nil
        update(id) { if $0.names.count > 1, $0.names.indices.contains(index) { $0.names.remove(at: index) } }
    }
    private func removeMicrophone(_ id: UUID) {
        focusedName = nil
        model.switchInputNamedMicrophones.microphones.removeAll { $0.id == id }
    }
}

// One pairing's ordered fallbacks, in the Command microphone's shared priority rows. Edits save
// at once through GateModel like the rest of the gear; Done only closes and nothing is selected.
// The last row states the refusal: with nothing listed connected, the name doesn't switch.
// — Claude Opus 5.5
struct SwitchInputFallbackEditor: View {
    @ObservedObject var model: GateModel
    @ObservedObject var inputs: MicrophoneInputs
    @ObservedObject var commandInputs: MicrophoneInputs
    let id: UUID
    let prefix: String
    @DismissSettings private var dismiss

    var body: some View {
        let entry = model.switchInputNamedMicrophones.microphones.first { $0.id == id }
        let fallbacks = entry?.fallbacks ?? []
        let addable = inputs.devices.filter { device in device.uid != entry?.uid && !fallbacks.contains { $0.uid == device.uid } }
        let resolved = entry?.resolve(commandMicrophone: commandInputs.selected, devices: inputs.devices)
        let title = entry?.title.isEmpty == false ? entry?.title ?? "" : "This name"
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    HChatSectionTitle(title: "Fallbacks for \(title)", symbol: "mic.fill")
                    Spacer()
                    Button("Done", systemImage: "checkmark") { dismiss() }.keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("switchInputFallbackDone")
                            .help("Close the list. Changes to the fallback order are saved as you edit.")
                }
                Text("When \(chosenName(entry)) isn’t connected, “\(prefix) \(title)” uses the first connected microphone below. Adding one here doesn’t switch to it.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if resolved?.fallback == false {
                    Text("Connected now, so “\(prefix) \(title)” uses \(chosenName(entry)) rather than a fallback.")
                        .font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("switchInputFallbackChosenActive")
                }
            }
            .padding([.horizontal, .top], 20).padding(.bottom, 4)
            MicrophonePriorityList(entries: fallbacks, devices: inputs.devices, addable: addable,
                                   activeUID: resolved?.fallback == true ? resolved?.input.uid : nil,
                                   emptyText: "Add microphones in the order Hey Computer should try them.",
                                   identifier: "switchInputFallback",
                                   move: { uid, offset in edit { $0.move(uid: uid, by: offset) } },
                                   remove: { uid in edit { $0.remove(uid: uid) } },
                                   add: { input in edit { $0.add(input) } }) {
                Text("If none is connected, \(title) doesn’t switch.")
                    .foregroundStyle(.secondary).lineLimit(2)
                    .padding(.leading, 30) // Lines up with the numbered names above.
                    .accessibilityIdentifier("switchInputFallbackNone")
            }
        }
        .settingsDialog(width: 520)
        .onAppear { inputs.refresh() }
    }
    private func chosenName(_ entry: SwitchInputMicrophone?) -> String {
        guard let uid = entry?.uid else { return "its microphone" }
        if uid == SwitchInputMicrophone.commandMicrophone { return "the command microphone" }
        return inputs.devices.first { $0.uid == uid }?.name ?? (entry?.deviceName.isEmpty == false ? entry?.deviceName ?? "" : "its microphone")
    }
    private func edit(_ change: (inout MicrophonePriority) -> Void) {
        guard let index = model.switchInputNamedMicrophones.microphones.firstIndex(where: { $0.id == id }) else { return }
        var entry = model.switchInputNamedMicrophones.microphones[index]
        entry.editFallbacks(change)
        guard entry != model.switchInputNamedMicrophones.microphones[index] else { return }
        model.switchInputNamedMicrophones.microphones[index] = entry
    }
}

// Home's Switch input row lists the names it can switch to, below its phrases. — Claude Opus 5.5
enum SwitchInputCaption {
    static func microphones(_ named: SwitchInputNamedMicrophones) -> String {
        let titles = named.microphones.compactMap { entry -> String? in
            guard !entry.title.isEmpty else { return nil }
            return entry.isComplete ? entry.title : entry.title + " (choose a microphone)"
        }
        return titles.isEmpty ? "No microphones added" : "Microphones: " + titles.joined(separator: " · ")
    }
}
