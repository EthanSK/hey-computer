import SwiftUI

// Ethan's command colours belong to the same command as its gear, including
// grouped aliases. Keep separate scripts with identical titles independent.
// The artwork marks the start. Room lights use this same colour for Sent or Confirmed.
struct CommandPulse: Equatable {
    enum Hue: String, CaseIterable {
        case turquoise, jade, mint, cyan, azure, violet, lavender, orchid, pink, rose, coral, amber
        // One sRGB value drives the waveform, the colour picker and Mic Light. — GPT-6.3 Astra
        var rgb: Int {
            switch self {
            case .turquoise: 0x00afad
            case .jade: 0x0b9d68
            case .mint: 0x46cc97
            case .cyan: 0x09b8e4
            case .azure: 0x1674ff
            case .violet: 0x7b46ef
            case .lavender: 0xa689fb
            case .orchid: 0xc94edb
            case .pink: 0xf653aa
            case .rose: 0xe33468
            case .coral: 0xf76953
            case .amber: 0xf39b22
            }
        }
        var color: Color {
            let rgb = self.rgb
            return Color(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
                         blue: Double(rgb & 255) / 255)
        }
    }

    let id: String
    let suggested: Hue
    var key: String { "commandPulse." + id }
    func selected(in defaults: UserDefaults = .standard) -> Hue {
        defaults.string(forKey: key).flatMap(Hue.init(rawValue:)) ?? suggested
    }

    static func home(_ command: HomeCommand) -> Self {
        let hue: Hue
        switch command.slots.first {
        case .wakePhrase: hue = .mint
        case .sleepPhrase: hue = .rose
        case .mutePhrase: hue = .coral
        case .unmutePhrase: hue = .turquoise
        case .muteChatPhrase: hue = .rose
        case .unmuteChatPhrase: hue = .jade
        case .silencePhrase, .silentPhrase: hue = .amber
        case .unsilencePhrase: hue = .cyan
        case .pauseVideoPhrase: hue = .coral
        case .playVideoPhrase: hue = .turquoise
        case .rewindVideoPhrase, .rewindFivePhrase, .rewindTenPhrase: hue = .lavender
        case .playMusicPhrase: hue = .jade
        case .pauseMusicPhrase: hue = .pink
        case .nextTrackPhrase: hue = .mint
        case .spotifyVolumePhrase: hue = .turquoise
        case .lightBrightnessPhrase: hue = .amber
        case .lightColourPhrase: hue = .orchid
        case .outputVolumePhrase: hue = .lavender
        case .youtubeVolumePhrase: hue = .rose
        case .switchInputPhrase: hue = .orchid
        case .leftHalfPhrase, .rightHalfPhrase, .topHalfPhrase, .bottomHalfPhrase, .fullWindowPhrase, .switchAppPhrase, .openAppPhrase: hue = .violet
        case .zoomInPhrase: hue = .cyan
        case .zoomOutPhrase: hue = .amber
        case .setZoomPhrase: hue = .orchid
        case .showVoicePhrase: hue = .cyan
        case .backPhrase: hue = .lavender
        case .forwardPhrase: hue = .violet
        case .setSpeedPhrase: hue = .amber
        case .showTranscriptionPhrase: hue = .pink
        case .showChatPhrase: hue = .azure
        case .agentFlowPhrase: hue = .jade
        case .stopAgentFlowPhrase: hue = .coral
        case .sendAgentFlowPhrase: hue = .azure
        case .codexWidthHalfPhrase, .codexWidePhrase, nil: hue = .violet
        }
        return Self(id: command.id, suggested: hue)
    }

    static let micLight = Self(id: MicLightAction.key, suggested: .amber)
    static func notification(_ control: NotificationReplyControl) -> Self {
        let hue: Hue
        switch control {
        case .openChat: hue = .azure
        case .reply: hue = .turquoise
        case .cancel: hue = .coral
        case .stop: hue = .rose
        case .end: hue = .jade
        }
        return Self(id: "notification." + control.rawValue, suggested: hue)
    }

    static func custom(_ script: CustomCommandSound.Identity) -> Self {
        let id = (try? script.preferenceControl()) ?? script.control
        let bucket = id.utf8.reduce(0) { ($0 * 31 + Int($1)) % Hue.allCases.count }
        return Self(id: id, suggested: Hue.allCases[bucket])
    }

    static func spoken(_ action: String, cue: CommandStartCue?) -> Self? {
        if case .custom(let identity) = cue { return custom(identity) }
        if case .dedicated(let owner) = cue,
           let control = NotificationReplyControl.allCases.first(where: { $0.feedbackCommand == owner }) {
            return notification(control)
        }
        if action == MicLightAction.key { return .micLight }
        if case .slot(let slot) = cue, let owner = HomeCommand.containing(slot) { return home(owner) }
        return HomeCommand.forAction(action).map(home)
    }
}

// A small permanent colour reference gains a ring on hover or keyboard focus.
// Use the same preference for palette, accessible value and live feedback. — GPT-6.3 Astra
struct CommandColourBadge: View {
    let command: CommandPulse
    let title: String
    @State private var editing = false
    @State private var hovering = false
    @FocusState private var focused: Bool
    @AppStorage private var choice: String
    @Environment(\.accessibilityReduceMotion) private var still
    init(_ command: CommandPulse, title: String) {
        self.command = command
        self.title = title
        _choice = AppStorage(wrappedValue: "", command.key)
    }
    private var hue: CommandPulse.Hue { CommandPulse.Hue(rawValue: choice) ?? command.suggested }
    private var prominent: Bool { editing || hovering || focused }
    var body: some View {
        Button { editing = true } label: {
            Circle().fill(hue.color)
                .overlay(Circle().stroke(.primary.opacity(0.22), lineWidth: 0.8))
                .frame(width: 12, height: 12)
                .overlay { if prominent { Circle().stroke(hue.color, lineWidth: 1.5).padding(-3) } }
                .scaleEffect(prominent ? 1.1 : 1)
                .animation(still ? nil : .easeOut(duration: 0.12), value: prominent)
                .frame(width: 24, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.borderless).focused($focused)
        .onHover { hovering = $0 }
        .accessibilityLabel("Colour for " + title)
        .accessibilityValue(hue.rawValue.capitalized)
        .accessibilityIdentifier("commandColour." + command.id)
        .help("Choose the colour that pulses when Hey Mac hears " + title + ".")
        .popover(isPresented: $editing) {
            CommandPalette(title: title, hue: hue, usingDefault: choice.isEmpty) { value in
                choice = value?.rawValue ?? ""
                editing = false
            }
        }
    }
}

struct CommandPalette: View {
    let title: String
    let hue: CommandPulse.Hue
    let usingDefault: Bool
    let select: (CommandPulse.Hue?) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline).fixedSize(horizontal: false, vertical: true)
            Text("The wave and sides pulse once when this command starts.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(28)), count: 6), spacing: 8) {
                ForEach(CommandPulse.Hue.allCases, id: \.self) { value in
                    Button {
                        select(value)
                    } label: {
                        Circle().fill(value.color)
                            .overlay { if value == hue {
                                Image(systemName: "checkmark").bold().foregroundStyle(.white)
                                    .padding(3).background(.black.opacity(0.65), in: Circle())
                            }}
                            .frame(width: 26, height: 26)
                    }
                    .buttonStyle(.plain).accessibilityLabel(value.rawValue.capitalized)
                    .accessibilityIdentifier("choosePulse." + value.rawValue)
                    .accessibilityAddTraits(value == hue ? .isSelected : [])
                    .help("Use \(value.rawValue) for this command’s flash.")
                }
            }
            Button("Use default colour", systemImage: "arrow.counterclockwise") { select(nil) }
                .disabled(usingDefault)
                    .help(usingDefault ? "This command already uses its default colour." : "Restore this command’s original flash colour.")
        }.padding().frame(width: 248)
    }
}
