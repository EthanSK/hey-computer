import SwiftUI

// Home and the group switch share the same list of commands. A group remembers
// only which switches it turned off; enabled commands still have a single owner.
enum HomeIntegration: String, CaseIterable, Identifiable {
    case codex, modelBar, video, agentFlow, spotify, audio, hue
    var id: String { rawValue }
    var title: String {
        switch self {
        case .agentFlow: "Agent Flow"
        case .video: "Agent Flow Bridge"
        case .codex: "Codex Voice"
        case .modelBar: "Codex Model Bar"
        case .spotify: "Spotify"
        case .hue: "Philips Hue"
        case .audio: "Speaker destinations"
        }
    }
    var symbol: String {
        switch self {
        case .agentFlow: "waveform"
        case .video: "play.rectangle"
        case .codex: "phone"
        case .modelBar: "speedometer"
        case .spotify: "music.note"
        case .hue: "lightbulb"
        case .audio: "hifispeaker"
        }
    }
    var detail: String {
        switch self {
        case .agentFlow: "Dictation requires Agent Flow. Sending to a chat also needs Codex."
        case .video: "Video and exact zoom levels require Google Chrome, the Agent Flow Bridge app and its Chrome extension."
        case .codex: "Calls require the Codex app with Voice available."
        case .modelBar: "Changing a Voice chat’s settings requires Codex and Codex Model Bar with Accessibility access."
        case .spotify: "Volume control requires the Spotify app and permission to control it. For playback, see Music."
        case .hue: "Adjust lights that are already on. Requires Node.js and a Hue Bridge connected in Lights Action settings in Hey Mac."
        case .audio: "Choose a connected Mac output. A relay route also needs its own helper app."
        }
    }
    private static let catalogue = Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.members) })
    var commands: [HomeCommand] { Self.catalogue[self] ?? [] }
    private var members: [HomeCommand] {
        let slots: [PhraseSlot]
        switch self {
        case .agentFlow: slots = [.agentFlowPhrase, .stopAgentFlowPhrase, .sendAgentFlowPhrase]
        case .video: slots = PhraseSlot.videoSlots + [.setZoomPhrase]
        case .codex: slots = PhraseSlot.homeVoiceSlots + [.showChatPhrase]
        case .modelBar: slots = [.setSpeedPhrase]
        case .spotify: slots = [.spotifyVolumePhrase]
        case .hue: slots = PhraseSlot.allCases.filter(\.isHueControl)
        case .audio: return [.speakerOutput]
        }
        return HomeCommand.all.filter { $0.slots.contains(where: slots.contains) }
    }
    var savedGroup: String { "extensions.restore." + rawValue }
}

// Shared commands belong to the Mac even when the current player is Spotify
// or the frontmost app is Chrome. Partition the existing catalogue once. — GPT-6.3 Astra
enum MacCommandGroup: String, CaseIterable, Identifiable {
    case music, sound, desktop
    var id: String { rawValue }
    var title: String {
        switch self {
        case .music: "Music"
        case .sound: "Sound and input"
        case .desktop: "Apps and navigation"
        }
    }
    var symbol: String {
        switch self {
        case .music: "playpause"
        case .sound: "speaker.wave.2"
        case .desktop: "macwindow"
        }
    }
    private static let groups: [Self: [HomeCommand]] = {
        let owned = Set(HomeIntegration.allCases.flatMap { $0.commands.map(\.id) })
        return Dictionary(grouping: HomeCommand.all.filter { !owned.contains($0.id) }) { command in
            switch command.slots.first {
            case .switchInputPhrase, .outputVolumePhrase: return Self.sound
            case let slot? where slot.controlsMusic: return Self.music
            default: return Self.desktop
            }
        }
    }()
    var commands: [HomeCommand] { Self.groups[self] ?? [] }
}

// Ethan's headings organise one list. The saved key stays independent of
// wording changes. A missing or retired heading keeps the command visible.
struct CommandSection: Identifiable, Hashable {
    let id: String
    let title: String
    static let lighting = Self(id: "lighting", title: LightsActionApp.name)
    static let notifications = Self(id: "notifications", title: "Notification replies")
    static let custom = Self(id: "custom", title: "Custom commands")
    static let choices = MacCommandGroup.allCases.map(\.section)
        + HomeIntegration.allCases.map(\.section) + [lighting, notifications, custom]
    static func resolve(_ key: String?) -> Self { choices.first { $0.id == key } ?? .custom }
    var assignment: String? { self == .custom ? nil : id }
}

extension MacCommandGroup {
    var section: CommandSection { .init(id: id, title: title) }
}
extension HomeIntegration {
    var section: CommandSection { .init(id: id, title: title) }
}

struct HomeExtensions: View {
    @ObservedObject var model: GateModel
    var body: some View {
        ForEach(HomeIntegration.allCases) { group in
            IntegrationRow(model: model, group: group, availability: model.commandAvailability,
                           conflict: group == .audio ? model.speakerOutputConflict : nil,
                           fields: PhraseFields(model: model, configuration: model.phraseConfiguration,
                               slots: group.commands.flatMap(\.slots), rewindSeconds: model.rewindVideoSeconds,
                               integration: group)).equatable()
        }
        LightingCommands(model: model, actions: model.lightActions)
        NotificationReplySettingsSection.live(model: model, onHome: true)
    }
}

struct DisclosureArrow: View {
    let expanded: Bool
    var body: some View {
        Image(systemName: expanded ? "chevron.down" : "chevron.right")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(.secondary).frame(width: 14, height: 20)
            .accessibilityHidden(true)
    }
}

struct ExtensionLabel: View {
    let symbol: String
    let title: String
    var detail = ""
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        HStack(alignment: .center, spacing: 9) {
            // Wide symbols such as play.rectangle previously overflowed their
            // 20pt frame at large interface zoom and lost the left edge. — GPT-6.3 Astra
            Image(systemName: symbol).resizable().scaledToFit()
                .frame(width: 19, height: 18)
                .foregroundStyle(.tint)
                .frame(width: 32, height: 32)
                .background(.tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.bold).foregroundStyle(HChatInk.accent(scheme, contrast))
                    .fixedSize(horizontal: false, vertical: true)
                if !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// Ethan wants each extension open by default. Keep disclosure independent
// of enablement and never collapse a sibling above the clicked header. — GPT-6.3 Astra
// “Collapse All” only changes the view. Each actual group, including
// Custom commands, has one entry here regardless of its enablement.
@Observable final class CommandGroupVisibility {
    private var hidden: Set<String> = []
    private static let ids = Set(CommandSection.choices.map(\.id))
    var allHidden: Bool { hidden == Self.ids }
    var action: String { allHidden ? "Expand All" : "Collapse All" }
    func toggleAll() { hidden = allHidden ? [] : Self.ids }
    func shows(_ section: CommandSection) -> Bool { !hidden.contains(section.id) }
    func set(_ expanded: Bool, for section: CommandSection) {
        if expanded { hidden.remove(section.id) }
        else { hidden.insert(section.id) }
    }
}

struct CommandsHeading: View {
    let groups: CommandGroupVisibility
    var body: some View {
        HStack {
            HChatSectionTitle(title: "Commands", symbol: "desktopcomputer")
            Spacer()
            Button(groups.action, systemImage: groups.allHidden ? "chevron.down" : "chevron.up",
                   action: groups.toggleAll)
                .textCase(nil).buttonStyle(.borderless).accessibilityIdentifier("allCommandGroups")
                .help(groups.allHidden ? "Show every command group." : "Hide all the command rows. The commands stay available.")
        }
    }
}

// Ethan’s “remove the pre-installed commands” is reversible. These are
// references to the existing owners, never copies of phrases or settings.
struct BuiltInCommand: Identifiable, Equatable {
    let id: String
    let title: String
    init(id: String, title: String) { self.id = id; self.title = title }
    init(_ command: HomeCommand) { self.init(id: command.id, title: command.title) }
}

extension CommandSection {
    private static let builtinGroups: [String: [BuiltInCommand]] = {
        var rows = [String: [BuiltInCommand]]()
        for group in MacCommandGroup.allCases { rows[group.id] = group.commands.map(BuiltInCommand.init) }
        for group in HomeIntegration.allCases { rows[group.id] = group.commands.map(BuiltInCommand.init) }
        rows[notifications.id] = NotificationReplyControl.allCases.map {
            BuiltInCommand(id: $0.spellingKey, title: $0.title)
        }
        var seen = Set<String>()
        let lights = MicLightAction.switches + MicLightAction.commands([], reserved: [], shared: true)
        rows[lighting.id] = lights.compactMap { action in
            let id = action.builtInID
            guard seen.insert(id).inserted else { return nil }
            return BuiltInCommand(id: id, title: action.target == .all ? "Set Lights Action room" : action.words)
        }
        return rows
    }()

    static let allBuiltIns = choices.flatMap(\.builtIns)
    var builtIns: [BuiltInCommand] { Self.builtinGroups[id] ?? [] }
}

struct BuiltInCommandMenu: View {
    let section: CommandSection
    let model: GateModel
    let availability: CommandAvailability
    let reveal: () -> Void
    private func action(_ item: BuiltInCommand, restore: Bool) -> some View {
        Button {
            model.setBuiltIn(item, enabled: restore)
            if restore { reveal() }
        } label: {
            Label(item.title, systemImage: restore ? "arrow.uturn.backward" : "minus.circle")
        }
        .accessibilityIdentifier((restore ? "restore." : "remove.") + item.id)
        .help(restore ? "Listen for this command again with its saved phrases and settings." : "Stop listening for this command. You can restore it here.")
    }

    var body: some View {
        let hidden = HomeIntegration(rawValue: section.id) == nil ? availability.disabledIDs : availability.removedIDs
        let removed = section.builtIns.filter { hidden.contains($0.id) }
        let active = section.builtIns.filter { !hidden.contains($0.id) }
        let title = removed.isEmpty ? "Manage built-in commands" : "Restore commands (\(removed.count))"
        Menu {
            if !removed.isEmpty {
                SwiftUI.Section("Restore command") {
                    ForEach(removed) { item in action(item, restore: true) }
                }
            }
            if !active.isEmpty {
                SwiftUI.Section("Remove command") {
                    ForEach(active) { item in action(item, restore: false) }
                }
            }
        } label: {
            Image(systemName: removed.isEmpty ? "ellipsis.circle" : "arrow.uturn.backward.circle")
                .font(.system(size: 15)).frame(width: 24, height: 24).contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help(removed.isEmpty ? "Remove built-in commands from this group. Your settings are kept." : "Restore or remove built-in commands in this group.")
        .accessibilityLabel(title + " in " + section.title)
        .accessibilityIdentifier("builtIns." + section.id)
    }
}

struct ExtensionGroup<Label: View, Controls: View, Content: View>: View {
    let section: CommandSection
    var manager: GateModel? = nil
    @Environment(\.customCommandContext) private var custom
    @ViewBuilder let label: () -> Label
    @ViewBuilder let controls: () -> Controls
    @ViewBuilder let content: () -> Content
    @Environment(CommandGroupVisibility.self) private var groups: CommandGroupVisibility?
    @State private var standalone = true
    private var expanded: Bool {
        get { groups?.shows(section) ?? standalone }
        nonmutating set {
            if let groups { groups.set(newValue, for: section) }
            else { standalone = newValue }
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Button { expanded.toggle() } label: {
                    HStack(spacing: 6) {
                        DisclosureArrow(expanded: expanded)
                        label()
                    }.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("disclosure." + section.id)
                .help(expanded ? "Hide this group without turning anything off." : "Show the commands and settings in this group.")
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                if let manager, !section.builtIns.isEmpty {
                    BuiltInCommandMenu(section: section, model: manager, availability: manager.commandAvailability) {
                        expanded = true
                    }
                }
                if let custom {
                    Button {
                        custom.open(section, nil)
                    } label: {
                        Image(systemName: "plus").fontWeight(.medium).frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("addCustomCommand." + section.id)
                    .accessibilityLabel("Add a command to " + section.title)
                    .disabled(custom.commands == nil)
                    .help(custom.commands == nil ? "Fix CustomPhrases.json before adding commands." : "Add a custom command to " + section.title + ".")
                }
                controls()
            }
            if expanded {
                VStack(alignment: .leading, spacing: 12) {
                    content()
                    if let custom, let commands = custom.commands {
                        ForEach(custom.indices(in: section), id: \.self) { index in
                            CustomCommandRow(command: commands[index], number: index + 1) {
                                custom.open(section, index)
                            }
                        }
                    }
                }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 20)
                    .overlay(alignment: .leading) {
                        Capsule().fill(.tint.opacity(0.18)).frame(width: 2).padding(.leading, 6)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
            }
        }.padding(.vertical, 3)
        .onChange(of: custom?.saved?.id) { _, _ in
            if custom?.saved?.section == section { expanded = true }
        }
    }
}

struct VideoSpeechSetting: View {
    @ObservedObject var model: GateModel
    let disabled: Bool
    var showReduction = false
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Toggle("Pause video while speaking", isOn: $model.pauseVideoDuringVoice)
                .toggleStyle(.checkbox)
                .disabled(disabled && !model.pauseVideoDuringVoice)
                .accessibilityIdentifier("pauseVideoDuringVoice")
                .help(disabled ? "Turn on a video command first." : "Pause a Chrome video when the command microphone picks up nearby speech.")
            Text(disabled ? "Turn on a video command in Agent Flow Bridge to use this." :
                 "Uses the command microphone while Hey Mac is listening. No Voice call is needed.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Toggle("Pause video while Codex speaks", isOn: $model.pauseVideoDuringCodexReplies)
                .toggleStyle(.checkbox)
                .disabled(disabled && !model.pauseVideoDuringCodexReplies)
                .accessibilityIdentifier("pauseVideoDuringCodexReplies")
                .help(disabled && !model.pauseVideoDuringCodexReplies
                      ? "Turn on a video command in Agent Flow Bridge first."
                      : "Pause a Chrome video during spoken replies in a Codex Voice call. This works with the microphone option off.")
            if model.pauseVideoDuringCodexReplies && !disabled {
                VideoReplyStatus(monitor: model.videoMonitor)
            }
            if showReduction {
                Stepper(value: $model.videoResumeQuietMilliseconds, in: VideoSpeechDetector.quietRange, step: 50) {
                    Text("Resume after \(model.videoResumeQuietMilliseconds) ms of quiet").monospacedDigit()
                }
                .accessibilityIdentifier("videoResumeQuietMilliseconds")
                .help("Wait for a gap in speech before resuming the same video. 500 ms is half a second.")
                Text("With both options on, the video waits for you and Codex to finish speaking.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                VideoReductionSetting(model: model)
            }
            HStack {
                Button("View audio graph", systemImage: "chart.xyaxis.line") {
                    openWindow(id: VideoSpeechMonitor.windowID)
                }
                .accessibilityIdentifier("videoSpeechGraph")
                .help("See what the filter removes from your microphone and when speech pauses a video.")
                if model.nearbyVoiceDetected {
                    Label("Voice detected", systemImage: "waveform").font(.caption)
                }
            }
        }
    }
}

private struct VideoReplyStatus: View {
    @ObservedObject var monitor: VideoSpeechMonitor

    var body: some View {
        Text(message).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private var message: String {
        switch monitor.reply {
        case .unavailable: return "Waiting for Codex audio"
        case .speaking: return "Codex speech detected"
        case .quiet: return "Listening for a Codex reply"
        case .collecting, nil: return "Waiting for a Codex Voice call"
        }
    }
}

private struct IntegrationRow: View, Equatable {
    let model: GateModel
    let group: HomeIntegration
    let availability: CommandAvailability
    let conflict: String?
    let fields: PhraseFields

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.model === rhs.model && lhs.group == rhs.group && lhs.availability == rhs.availability
            && lhs.conflict == rhs.conflict && lhs.fields == rhs.fields
    }
    var body: some View {
        let commands = group.commands.filter { !availability.removedIDs.contains($0.id) }
        let count = commands.filter(availability.isEnabled).count
        let summary = count > 0 && count < commands.count ? "\(count) of \(commands.count) commands on. " : ""
        ExtensionGroup(section: group.section, manager: model) {
            ExtensionLabel(symbol: group.symbol, title: group.title, detail: summary + group.detail)
        } controls: {
            Toggle(group.title, isOn: Binding(get: { count > 0 }, set: { model.setIntegration(group, enabled: $0) }))
                .labelsHidden().toggleStyle(.switch)
                .disabled(commands.isEmpty)
                .help(commands.isEmpty ? "Restore a command from this group’s menu first." : "Turn this group on or off. Removed commands stay removed.")
                .accessibilityIdentifier("extension." + group.id)
        } content: {
            if group == .audio {
                if !availability.removedIDs.contains(HomeCommand.speakerOutput.id) {
                    SpeakerOutputCommandRow(model: model, origin: .home)
                }
                if count > 0, let phrase = conflict {
                    Label("\(HomeCommand.speakerOutput.title) is off because another command already uses “\(phrase)”.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red).accessibilityIdentifier("speakerOutputConflict")
                }
            } else {
                fields.equatable()
                if group == .modelBar { VoiceStartupSettingsRow(model: model) }
                if group == .agentFlow {
                    Text("Add “new chat” to send your dictation to a new Codex chat. Otherwise it goes to the chat selected when recording starts.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if group == .video {
                    VideoSpeechSetting(model: model, disabled: count == 0)
                    BridgeConnection(model: model, availability: availability, bridge: model.videoBridge)
                }
            }
        }
    }
}

struct MacCommands: View {
    @ObservedObject var model: GateModel
    var body: some View {
        ForEach(MacCommandGroup.allCases) { group in
            let slots = group.commands.filter { model.isCommandListed($0, on: .home) }.flatMap(\.slots)
            ExtensionGroup(section: group.section, manager: model) {
                ExtensionLabel(symbol: group.symbol, title: group.title)
            } controls: {
                EmptyView()
            } content: {
                PhraseFields(model: model, configuration: model.phraseConfiguration, slots: slots).equatable()
                if group == .desktop && model.transcriptionPhraseConflict {
                    Text("A custom command already uses a Show live transcription phrase. Change that phrase in its gear to use both commands.")
                        .foregroundStyle(.orange).accessibilityIdentifier("transcriptionPhraseConflict")
                }
            }
        }
    }
}

private struct LightingCommands: View {
    let model: GateModel
    let actions: [MicLightAction]
    var body: some View {
        ExtensionGroup(section: .lighting, manager: model) {
            ExtensionLabel(symbol: "lightbulb.2", title: CommandSection.lighting.title,
                detail: "Say “Open Lights Action” to show the app. The built-in microphone light needs a Philips Hue Bridge, lights and Node.js.")
        } controls: {
            EmptyView()
        } content: {
            CommandLightRow(model: model, bridge: model.lumaBeat)
            MicLightRow(light: model.micLight, model: model)
            MusicLightingRow(bridge: model.lumaBeat, light: model.micLight)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("Light commands").fontWeight(.semibold)
                    Spacer()
                    CommandColourBadge(.micLight, title: "Light commands")
                }
                if !actions.isEmpty {
                    Text(examples).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("lightCommandPhrases")
                }
                Text("Light commands share this flash colour. Choose the colour for any other command beside its name.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    private var examples: String {
        var seen = Set<MicLightAction.Target>()
        return actions.filter { seen.insert($0.target).inserted || MicLightAction.codexAliases.contains($0) }.map(\.words).joined(separator: " · ")
    }
}

private struct CommandLightRow: View {
    @ObservedObject var model: GateModel
    @ObservedObject var bridge: LumaBeatBridge

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                ExtensionLabel(symbol: "lightbulb.max", title: "Command flash")
                Toggle("Command flash", isOn: $model.commandLightPulse)
                    .toggleStyle(.switch).labelsHidden()
                    .accessibilityIdentifier("commandLightPulse")
                    .help("Flash the command’s colour when Hey Mac sends or confirms it.")
            }
            Text("Lights that are already on flash when Last command says Sent or Confirmed. Sent means Hey Mac couldn’t verify the result.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if model.commandLightPulse, let detail = bridge.commandFlashDetail {
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("commandLightPulseStatus")
            }
        }
    }
}

struct MicLightRow: View {
    private static let updatingHelp = "Wait for the lights to finish updating."
    @ObservedObject var light: MicLight
    let model: GateModel
    @State var expanded = false
    @State private var address = ""
    @State private var showSetup = false
    @ObservedObject private var bridge: LumaBeatBridge
    private var loadingRoom: Bool { light.busy || (light.shared && (!bridge.canEnable || !bridge.pending.isEmpty || bridge.report?.updating == true)) }
    private var roomHelp: String {
        if light.shared && !bridge.canEnable { return bridge.explanation("mic") }
        if loadingRoom { return Self.updatingHelp }
        return "Choose one Hue room or use all available rooms."
    }
    init(light: MicLight, model: GateModel, expanded: Bool = false, bridge: LumaBeatBridge? = nil) {
        self.light = light
        self.model = model
        self.bridge = bridge ?? model.lumaBeat
        _expanded = State(initialValue: expanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                let loading = light.busy || (light.shared && bridge.loading("mic"))
                let microphoneUnavailable = loading || (light.shared && !bridge.canEnable && bridge.report?.mic != true)
                let detail = light.shared && (bridge.loading("mic") || bridge.errors["mic"] != nil)
                    ? bridge.explanation("mic") : light.status
                ExtensionLabel(symbol: "lightbulb", title: "Microphone lights",
                               detail: (light.shared ? "Microphone · " : "Philips Hue · ") + detail)
                if loading { ProgressView().controlSize(.small).accessibilityLabel("Updating Lights Action") }
                Toggle("Microphone lights", isOn: Binding(get: {
                    light.shared ? (bridge.pending["mic"] ?? (bridge.report?.mic == true)) : light.enabled
                }, set: { on in
                    if light.shared { bridge.change("mic", to: on); return }
                    if on && (!light.installed || light.rooms.isEmpty) { expanded = true }
                    Task {
                        if on { await light.turnOn() } else { await light.apply(.off) }
                    }
                })).toggleStyle(.switch).labelsHidden()
                    .disabled(microphoneUnavailable)
                    .accessibilityIdentifier("micLightEnabled")
                    .help(microphoneUnavailable ? (light.busy ? Self.updatingHelp : bridge.explanation("mic"))
                        : "Change the brightness of Hue lights as you speak. Other light effects stay as they are.")
                CommandSettingsButton(title: "Microphone lights") {
                    expanded = true
                }
            }
            .settingsSheet(isPresented: $expanded) {
                AppOptionsDialog(title: "Lights Action", symbol: "lightbulb.fill") {
                    Text("One light in each selected room follows your mic level. Lights Action picks a contrasting colour and stays on after a call. Changing the lights yourself takes priority.")
                        .fixedSize(horizontal: false, vertical: true)
                    Text(light.shared ? "Choose a room in either app. Lights Action controls the lamps for both speech and music." :
                         "Only the sound level goes to the local Hue controller. It gets no recordings or words.")
                        .font(.caption).foregroundStyle(.secondary)
                    if !light.installed {
                        Text("Install Node.js 22 or later on this Mac, then refresh to connect your Hue Bridge.")
                            .fixedSize(horizontal: false, vertical: true)
                        Link("Get Node.js", destination: URL(string: "https://nodejs.org/en/download")!)
                            .help("Open the Node.js download page in your browser.")
                    } else if !light.rooms.isEmpty {
                        Picker("Room", selection: Binding(get: { light.selected }, set: { value in Task { await light.choose(value) } })) {
                            Text("All eligible rooms").tag(MicLightAction.Target.all)
                            ForEach(light.rooms) { room in
                                Text(room.name + (room.protected ? " · protected" : room.available ? "" : " · unavailable"))
                                    .tag(MicLightAction.Target.room(room.id)).disabled(!room.selectable)
                                    .help(room.protected ? "This room is protected." : room.available ? "Use this room for lighting." : "No lights available in this room.")
                            }
                        }.disabled(loadingRoom).help(roomHelp)
                            .accessibilityIdentifier("micLightRoom")
                        if let example = light.rooms.first(where: { $0.selectable && .room($0.id) == light.selected })
                            ?? light.rooms.first(where: \.selectable) {
                            Text("While on, say “Set Lights Action \(example.name)”, “Set Lights Action all rooms” or “Stop Lights Action”.")
                                .font(.caption).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if light.shared {
                        Text("“Stop Lights Action” pauses all lighting. “Start Lights Action” resumes the same sources. Add “mic”, “Codex voice” or “music” to change just one. “AI voice” also means Codex replies.")
                            .font(.caption).fixedSize(horizontal: false, vertical: true)
                    }
                    if light.shared || !light.rooms.isEmpty {
                        CommandTimingPicker(mode: Binding(get: { model.commandTiming.mode(for: MicLightAction.key) },
                                               set: { model.setCommandTimingMode($0, key: MicLightAction.key) }),
                                            appEnabled: model.commandTimingEnabled)
                    }
                    if light.canPair {
                        DisclosureGroup("Connect a Hue Bridge", isExpanded: Binding(
                            get: { showSetup || light.rooms.isEmpty }, set: { showSetup = $0 }
                        )) {
                            VStack(alignment: .leading, spacing: 7) {
                                Text("Enter the bridge’s local address from the Hue app. Press the button on the bridge, then click Connect.")
                                    .fixedSize(horizontal: false, vertical: true)
                                TextField("Bridge address", text: $address, prompt: Text("IP address or .local name"))
                                    .help("Enter your Hue Bridge’s local IP address or .local name.")
                                Button("Connect", systemImage: "link") { Task { await light.pair(address: address) } }
                                    .help(light.busy ? Self.updatingHelp : address.isEmpty ? "Enter the bridge address first." : "Pair with this bridge and save its key in Keychain.")
                                    .disabled(address.isEmpty || light.busy)
                            }
                        }
                        .help("Set up a local connection to your Hue Bridge.")
                    }
                    HStack {
                        Button("Refresh rooms", systemImage: "arrow.clockwise") { Task { await light.refresh() } }
                            .help(light.busy ? Self.updatingHelp : "Check for changes to your Hue rooms and lights.")
                            .disabled(light.busy)
                    }
                }
                .task { _ = await light.refresh() }
            }
        }.padding(.vertical, 6)
    }
}

// Music and reply lighting remain settings of the separate LumaBeat app.
struct MusicLightingRow: View {
    @ObservedObject var bridge: LumaBeatBridge
    @ObservedObject var light: MicLight
    @State private var open = false
    private func setting(_ key: String, value: Bool) -> Binding<Bool> {
        Binding(get: { bridge.pending[key] ?? value }, set: { wanted in
            bridge.change(key, to: wanted)
        })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                let summary = light.active != nil && bridge.instance != nil
                    ? "Turn off Hey Mac’s mic effect first. Then you can use both switches together."
                    : bridge.explanation("music")
                ExtensionLabel(symbol: "music.note.house", title: "Music lights", detail: "Lights Action app · " + summary)
                if bridge.loading("music") { ProgressView().controlSize(.small).accessibilityLabel("Updating music lights") }
                let musicUnavailable = light.active != nil || bridge.loading("music") || (!bridge.canEnable && bridge.report?.music != true)
                Toggle("Music lights", isOn: setting("music", value: bridge.report?.music == true))
                    .toggleStyle(.switch).labelsHidden()
                    .disabled(musicUnavailable)
                    .help(musicUnavailable ? summary : "Follow music from the apps you select in Lights Action. Playback stays unchanged.")
                    .accessibilityIdentifier("musicLights")
                CommandSettingsButton(title: "Music lights") {
                    open = true
                }
            }
            .settingsSheet(isPresented: $open) {
                AppOptionsDialog(title: "Music lights", symbol: "music.note.house.fill") {
                    Text("Choose music apps in Lights Action. Turn on both switches to use separate lights for music and your mic.")
                    Text("Say “Start Lights Action music” or “Stop Lights Action music”. Your music keeps playing.")
                        .font(.caption).fixedSize(horizontal: false, vertical: true)
                    if let report = bridge.report {
                        if report.musicActive, let name = report.musicAppName {
                            Text("Playing in \(name)").lineLimit(2)
                        }
                        if let music = report.musicLamps, let voice = report.voiceLamps {
                            Text("Lamps for music  \(music)    ·    Lamps for voice  \(voice)")
                                .font(.callout).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Button("Check connection", systemImage: "arrow.clockwise") { Task { await bridge.recheck() } }
                        .disabled(bridge.busy)
                        .help(bridge.busy ? "Wait for the current request to finish." : "Check that Lights Action is open and ready to control the lights.")
                }
                .task { _ = await bridge.send("status") }
            }
            // Reply lighting follows Codex Voice independently of music.
            if light.shared {
                HStack {
                    ExtensionLabel(symbol: "bubble.left", title: "Codex lights",
                                   detail: "Spoken replies · " + bridge.explanation("replies"))
                    if bridge.loading("replies") {
                        ProgressView().controlSize(.small).accessibilityLabel("Updating Codex lights")
                    }
                    let repliesUnavailable = bridge.loading("replies") || (!bridge.canEnable && bridge.report?.replies != true)
                    Toggle("Codex lights", isOn: setting("replies", value: bridge.report?.replies == true))
                        .toggleStyle(.switch).labelsHidden()
                        .disabled(repliesUnavailable)
                        .accessibilityIdentifier("codexLights")
                        .help(repliesUnavailable ? bridge.explanation("replies") : "Use a different colour for spoken replies. Say “Start Lights Action Codex voice” or “Stop Lights Action AI voice”.")
                }
            }
        }
        .padding(.vertical, 5)
        .task {
            guard Bundle.main.bundleIdentifier == "com.ethansk.HeyChat" else { return }
            while !Task.isCancelled {
                if NSApp.windows.contains(where: { $0.occlusionState.contains(.visible) && $0.title.hasPrefix("Hey Mac") }) {
                    await light.checkCompanion()
                }
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
            }
        }
    }
}
