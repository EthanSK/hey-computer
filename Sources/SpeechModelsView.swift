import AppKit
import SwiftUI

// Ethan's model flow (28 Nov 2026): Home keeps the one speech model selector; its gear
// opens Settings → Local speech models, the page that downloads and removes models. Only the
// bundled default works offline from first launch. Picking a model that isn't
// downloaded asks first, shows real progress, and keeps the current model running
// until every file is checked. Views take value snapshots and closures, so the
// display-only preview needs no GateModel, store or network. — Claude Opus 5.5
enum SpeechModelText {
    // Ethan's per-model advice belongs beside the choice, including before a download.
    // Keep it the same on Home, in Settings and in the confirmation. — GPT-6.3 Astra
    static func guidance(_ model: SpeechModel) -> String {
        switch model {
        case .nemotron560:
            return "Start here for English commands. This model comes with Hey Mac and works offline. It recognises English only and doesn’t use word hints."
        case .nemotron35Latin560:
            return "Choose British English or American English on Home. Word hints can help with unusual names in custom commands. If similar words trigger commands, turn off Use word hints."
        case .parakeet320:
            return "A smaller English model that checks for words more often than Nemotron. Try it if you want earlier results. It can miss short commands, especially names."
        case .parakeet160:
            return "This English model checks for words twice as often as the 320 ms version. It can miss more words. Try the 320 ms version or Nemotron Speech EN if you have to repeat yourself."
        case .appleLocal:
            return "Uses the English speech files on your Mac, with British English preferred. Requires macOS 26 or later. Hey Mac gives Apple Speech command phrases for context. Apple controls when text appears."
        }
    }

    static func info(_ model: SpeechModel) -> String {
        let timing = model.latencyMilliseconds == nil ? "" : " The time in ms is how much audio the model reads at once. A command can take longer."
        return guidance(model) + timing + "\n\n" + model.detail
    }

    static func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    static func menuTitle(_ model: SpeechModel, _ status: SpeechModelLibrary.Status) -> String {
        if status.transfer.active { return model.title + " (downloading)" }
        return status.availability == .notDownloaded ? model.title + " (not downloaded)" : model.title
    }

    static func fraction(_ transfer: SpeechModelLibrary.Transfer) -> Double? {
        switch transfer {
        case .downloading(let received, let total?), .verifying(let received, let total?):
            return total > 0 ? min(1, Double(received) / Double(total)) : nil
        default: return nil
        }
    }

    static func progress(_ transfer: SpeechModelLibrary.Transfer) -> String? {
        switch transfer {
        case .downloading(let received, let total):
            guard let total, total > 0 else { return "Downloading · \(size(received)) so far" }
            return "Downloading · \(Int((Double(received) / Double(total) * 100).rounded(.down)))% · \(size(received)) of \(size(total))"
        case .verifying: return "Checking downloaded files…"
        case .installing: return "Finishing…"
        default: return nil
        }
    }

    static func downloadMessage(_ model: SpeechModel, bytes: Int64?, running: SpeechModel) -> String {
        let amount = bytes.map { "about \(size($0))" } ?? "this model"
        return guidance(model) + "\n\nHey Mac downloads \(amount) from Hugging Face and checks every file. "
            + "It keeps using \(running.title) until the download is ready. Speech recognition stays on this Mac."
    }

    static func caption(_ model: SpeechModel, _ status: SpeechModelLibrary.Status, _ selection: SpeechModelSelection) -> String {
        var parts: [String] = []
        if let progress = progress(status.transfer) {
            parts.append(progress)
        } else if case .failed(let message) = status.transfer {
            return message
        } else {
            switch status.availability {
            case .bundled: parts.append("Included with Hey Mac · works offline")
            case .downloaded: parts.append("Downloaded")
            case .notDownloaded: parts.append("Not downloaded")
            case .system: parts.append("Provided by macOS, using its installed English speech assets")
            case .unsupported(let reason): return reason
            }
            if let bytes = status.bytes, status.availability != .system { parts.append(size(bytes)) }
        }
        if model == selection.running { parts.append("In use") }
        else if model == selection.pending { parts.append("Used once it's ready") }
        else if model == selection.saved { parts.append("Selected; \(selection.running.modelName) is used until it's downloaded") }
        return parts.joined(separator: " · ")
    }
}

// Home's row: title, info, the selector and a gear, like Command microphone. A
// status line appears only while a chosen model is downloading, failed or missing.
struct SpeechModelPicker: View {
    @ObservedObject var library: SpeechModelLibrary
    let selection: SpeechModelSelection
    @Binding var wordHintsEnabled: Bool
    @Binding var english: NemotronEnglish
    @Binding var includeOtherPhrases: Bool
    let hintCount: Int
    let switchWaiting: Bool
    let disabled: Bool
    var disabledReason: String? = nil
    let request: (SpeechModel) -> Void
    let askToDownload: (SpeechModel) -> Void
    let retry: (SpeechModel) -> Void
    let cancel: (SpeechModel) -> Void
    let openLibrary: () -> Void

    private var target: SpeechModel? { selection.pending ?? (selection.running != selection.saved ? selection.saved : nil) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                HStack(spacing: 6) {
                    Text("Local speech model")
                    CommandInfoButton(title: "Local speech model", detail: "In use: \(selection.running.title)\n\n"
                        + SpeechModelText.info(selection.running)
                        + "\n\nOpen Local speech models with the gear to compare the options.")
                }
                Spacer(minLength: 12)
                CommandSettingsButton(title: "Local speech models", open: openLibrary)
                    .accessibilityIdentifier("speechModelSettings")
            }
            // Keep hint support and download status in the open menu. The closed
            // choice needs room for the model and latency at 380 pt. — GPT-6.3 Astra
            let shown = selection.pending ?? selection.saved
            LocalSpeechMenu(shown: shown, choices: SpeechModel.allCases.map { choice in
                let status = library.status(choice)
                return .init(model: choice, title: SpeechModelText.menuTitle(choice, status),
                             reason: status.unavailableReason)
            }, disabled: disabled, disabledReason: disabledReason, request: request)
            .frame(maxWidth: .infinity, alignment: .leading)
            if disabled {
                Text(disabledReason ?? "You can choose a model when the current task finishes.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("speechModelBusyReason")
            }
            ForEach(SpeechModel.allCases) { choice in
                if let reason = library.status(choice).unavailableReason {
                    Text("\(choice.modelName) · \(reason)")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let target { notice(for: target) }
            if selection.running.supportsWordHints {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { hintToggle; Spacer(minLength: 0); englishPicker }
                    VStack(alignment: .leading, spacing: 6) { englishPicker; hintToggle }
                }
                if wordHintsEnabled {
                    HStack {
                        Toggle("Include other phrases", isOn: $includeOtherPhrases)
                            .toggleStyle(.checkbox).accessibilityIdentifier("includeOtherPhrases")
                            .help("Include extra phrases for enabled commands. Alternate spellings are checked afterwards.")
                        Spacer(minLength: 4)
                        Text(hintCount == 1 ? "1 hint" : "\(hintCount) hints")
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }.padding(.leading, 18)
                }
                Text(hintExplanation)
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var hintExplanation: String {
        guard wordHintsEnabled else { return "Hey Mac still checks command phrases and alternate spellings after transcription." }
        return includeOtherPhrases
            ? "Hey Mac gives all enabled command phrases more weight. Alternate spellings are checked afterwards."
            : "Alternate spellings are checked afterwards."
    }

    private var hintToggle: some View {
        Toggle("Use word hints", isOn: $wordHintsEnabled)
            .toggleStyle(.checkbox).fixedSize().accessibilityIdentifier("wordHintsEnabled")
            .help("Help the speech model recognize the main phrases for enabled commands.")
    }

    private var englishPicker: some View {
        Picker("English", selection: $english) {
            ForEach(NemotronEnglish.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .labelsHidden().fixedSize().accessibilityLabel("English for speech recognition")
        .accessibilityIdentifier("nemotronEnglish")
        .help("Choose British or American English for speech recognition, even with word hints off.")
    }

    @ViewBuilder private func notice(for model: SpeechModel) -> some View {
        let status = library.status(model)
        VStack(alignment: .leading, spacing: 4) {
            if let progress = SpeechModelText.progress(status.transfer) {
                if let fraction = SpeechModelText.fraction(status.transfer) { ProgressView(value: fraction).controlSize(.small) }
                else { ProgressView().progressViewStyle(.linear).controlSize(.small) }
                HStack(alignment: .firstTextBaseline) {
                    Text("\(model.title): \(progress.lowercasedFirst). Using \(selection.running.title) until it's ready.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button("Cancel", systemImage: "xmark") { cancel(model) }.controlSize(.small)
                        .accessibilityLabel("Cancel downloading \(model.title)").accessibilityIdentifier("speechModelCancel")
                        .help("Stop downloading \(model.title).")
                }
            } else if case .failed(let message) = status.transfer {
                Label("Couldn't download \(model.title). \(message)", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text("Still using \(selection.running.title).").font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Button("Try Again", systemImage: "arrow.clockwise") { retry(model) }.controlSize(.small).accessibilityIdentifier("speechModelRetry").help("Download \(model.title) again.")
                    if model == selection.pending {
                        Button("Cancel", systemImage: "xmark") { cancel(model) }.controlSize(.small).accessibilityIdentifier("speechModelCancel").help("Stop downloading \(model.title).")
                    }
                }
            } else if status.usable {
                Text(switchWaiting ? "\(model.title) is ready. Hey Mac switches to it when the current action finishes."
                                   : "Preparing \(model.title)…")
                    .font(.caption).foregroundStyle(.secondary)
            } else if case .unsupported(let reason) = status.availability {
                Text("\(model.title) can't be used here. \(reason) Using \(selection.running.title).")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(model.title) isn't downloaded. Using \(selection.running.title) for now.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button("Download…", systemImage: "arrow.down.circle") { askToDownload(model) }.controlSize(.small)
                        .accessibilityLabel("Download \(model.title)").accessibilityIdentifier("speechModelDownload")
                        .help("Download \(model.title) to this Mac.")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("speechModelStatus")
    }
}

// Settings → Local speech models: every model's real state, size when recorded, and the
// one Download / Cancel / Try Again / Remove control that applies.
struct SpeechModelLibrarySection: View {
    static let anchor = "speechModels"
    static let viewportSpace = "speechModelsViewport"
    @ObservedObject var library: SpeechModelLibrary
    let selection: SpeechModelSelection
    let error: String?
    let download: (SpeechModel) -> Void
    let cancel: (SpeechModel) -> Void
    let remove: (SpeechModel) -> Void
    let chooseOnHome: () -> Void
    var headingFocus: FocusState<Bool>.Binding? = nil

    var body: some View {
        Section {
            Text("\(SpeechModel.defaultModel.modelName) comes with Hey Mac. Speech recognition runs on this Mac. Click the info button beside a model to see when to use it.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(SpeechModel.allCases) { row($0) }
            if let used = library.downloadedBytes, used > 0 {
                Text("Downloaded models use \(SpeechModelText.size(used)) on this Mac.").foregroundStyle(.secondary)
                    .accessibilityIdentifier("speechModelStorage")
            }
            if let error { Text(error).foregroundStyle(.red).accessibilityIdentifier("speechModelRemovalError") }
            Button("Choose the speech model on Home", systemImage: "house", action: chooseOnHome).accessibilityIdentifier("speechModelChooseOnHome")
                .help("Go to Home to change the model used for local speech recognition.")
        } header: {
            heading
        }
    }

    @ViewBuilder private var heading: some View {
        let text = HChatSectionTitle(title: "Local speech models", symbol: "waveform.circle.fill").id(Self.anchor)
            .background(GeometryReader { geometry in
                Color.clear.preference(key: SpeechModelRevealFrames.self,
                                       value: .init(heading: geometry.frame(in: .named(Self.viewportSpace))))
            })
        if let headingFocus { text.focusable().focusEffectDisabled().focused(headingFocus) }
        else { text }
    }

    private func row(_ model: SpeechModel) -> some View {
        let status = library.status(model)
        var failed = false
        if case .failed = status.transfer { failed = true }
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                // Keep version, hints and latency readable in narrow or zoomed Settings.
                // Found and fixed by GPT-6.1 Sol.
                HStack(spacing: 6) {
                    Text(model.title).fixedSize(horizontal: false, vertical: true)
                    CommandInfoButton(title: model.title, detail: SpeechModelText.info(model))
                        .fixedSize().accessibilityIdentifier("speechModelInfo-\(model.rawValue)")
                }
                Text(SpeechModelText.caption(model, status, selection))
                    .font(.caption).foregroundStyle(failed ? Color.red : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let fraction = SpeechModelText.fraction(status.transfer) { ProgressView(value: fraction).controlSize(.small) }
                else if status.transfer.active { ProgressView().progressViewStyle(.linear).controlSize(.small) }
            }
            Spacer(minLength: 8)
            control(model, status)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("speechModelRow-\(model.rawValue)")
        .background(GeometryReader { geometry in
            if model == .defaultModel {
                Color.clear.preference(key: SpeechModelRevealFrames.self,
                                       value: .init(firstModel: geometry.frame(in: .named(Self.viewportSpace))))
            }
        })
    }

    @ViewBuilder private func control(_ model: SpeechModel, _ status: SpeechModelLibrary.Status) -> some View {
        if status.transfer.active {
            Button("Cancel", systemImage: "xmark") { cancel(model) }
                .accessibilityLabel("Cancel downloading \(model.title)").accessibilityIdentifier("speechModelCancel-\(model.rawValue)")
                .help("Stop downloading \(model.title).")
        } else if case .failed = status.transfer, status.availability == .notDownloaded {
            Button("Try Again", systemImage: "arrow.clockwise") { download(model) }
                .accessibilityLabel("Try downloading \(model.title) again").accessibilityIdentifier("speechModelRetry-\(model.rawValue)")
                .help("Download \(model.title) again.")
        } else if status.availability == .notDownloaded {
            Button("Download", systemImage: "arrow.down.circle") { download(model) }
                .accessibilityLabel("Download \(model.title)").accessibilityIdentifier("speechModelDownload-\(model.rawValue)")
                .help("Download \(model.title) to this Mac.")
        } else if status.availability == .downloaded {
            let protected = selection.protects(model)
            Button("Remove…", systemImage: "trash") { remove(model) }
                .disabled(protected)
                .help(protected ? "Cannot remove model while selected or in use. Choose another speech model on Home first." : "Delete this model's downloaded files")
                .accessibilityLabel("Remove \(model.title)").accessibilityIdentifier("speechModelRemove-\(model.rawValue)")
        }
    }
}

// SwiftUI reports the painted heading, including its layout and transforms, rather
// than treating a native background view's frame as the visible destination. — GPT-6.1 Sol
struct SpeechModelRevealFrames: PreferenceKey, Equatable {
    var heading: CGRect = .null
    var firstModel: CGRect = .null
    var visibleBounds: CGRect? {
        guard !heading.isEmpty, !firstModel.isEmpty else { return nil }
        return heading.union(firstModel)
    }
    static var defaultValue = SpeechModelRevealFrames()
    static func reduce(value: inout Self, nextValue: () -> Self) {
        let next = nextValue()
        if !next.heading.isNull { value.heading = next.heading }
        if !next.firstModel.isNull { value.firstModel = next.firstModel }
    }
}

struct SpeechModelViewportSize: PreferenceKey {
    static var defaultValue: CGSize? = nil
    // Other Form children contribute nil; retain the measured viewport, including
    // a real zero size, instead of erasing it with an empty contribution. Found and fixed by
    // GPT-6.1 Sol. — GPT-6.1 Sol
    static func reduce(value: inout CGSize?, nextValue: () -> CGSize?) {
        if let next = nextValue() { value = next }
    }
}

struct SpeechModelScrollAttempt: Equatable {
    var request: UUID
    var frames: SpeechModelRevealFrames
    var viewport: CGSize
}

// Only reports attachment; scrolling and focus stay with SwiftUI. No window is
// moved, shown or made key by this bridge. — GPT-6.1 Sol
struct SpeechModelWindowAttachment: NSViewRepresentable {
    let changed: (Bool) -> Void
    func makeNSView(context: Context) -> Host { Host() }
    func updateNSView(_ view: Host, context: Context) { view.changed = changed; view.report() }
    final class Host: NSView {
        var changed: ((Bool) -> Void)?
        private var reported = false
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); report() }
        func report() {
            let attached = window != nil
            guard attached != reported else { return }
            reported = attached
            DispatchQueue.main.async { [weak self] in
                guard let self, (self.window != nil) == attached else { return }
                self.changed?(attached)
            }
        }
    }
}

private extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

// Display-only fixture for renders: representative download, failure, missing and
// installed states. No GateModel, store, network, capture or saved preferences. Its
// round sizes are layout placeholders, never measured model sizes.
struct SpeechModelsPreviewApp: App {
    private static let megabyte: Int64 = 1_000_000
    @StateObject private var downloading = SpeechModelLibrary(preview: Self.statuses(parakeet320: .init(availability: .notDownloaded,
        transfer: .downloading(received: 100 * megabyte, total: 300 * megabyte), bytes: 300 * megabyte)))
    @StateObject private var missing = SpeechModelLibrary(preview: Self.statuses(parakeet160: .init(availability: .notDownloaded, bytes: 300 * megabyte)))
    @StateObject private var failed = SpeechModelLibrary(preview: Self.statuses(parakeet320: .init(availability: .notDownloaded,
        transfer: .failed(SpeechModelDownloadError.offline.errorDescription ?? ""), bytes: 300 * megabyte)))
    @StateObject private var library = SpeechModelLibrary(preview: Self.statuses(
        parakeet320: .init(availability: .notDownloaded, transfer: .downloading(received: 100 * megabyte, total: 300 * megabyte), bytes: 300 * megabyte),
        parakeet160: .init(availability: .downloaded, bytes: 300 * megabyte)))

    private static func statuses(parakeet320: SpeechModelLibrary.Status = .init(availability: .notDownloaded, bytes: 300 * megabyte),
                                 parakeet160: SpeechModelLibrary.Status = .init(availability: .notDownloaded)) -> [SpeechModel: SpeechModelLibrary.Status] {
        [.nemotron560: .init(availability: .bundled, bytes: 600 * megabyte), .parakeet320: parakeet320, .parakeet160: parakeet160,
         .appleLocal: .init(availability: .system)]
    }
    private static func selection(saved: SpeechModel, pending: SpeechModel? = nil, usable: Set<SpeechModel>) -> SpeechModelSelection {
        var selection = SpeechModelSelection(saved: saved) { usable.contains($0) }
        if let pending { selection.awaitDownload(pending) }
        return selection
    }

    var body: some Scene {
        Window("Speech models preview", id: "speech-models-preview") {
            Form {
                Text("Fixture states for layout checks. Sizes are placeholders, not measured models.")
                    .font(.caption).foregroundStyle(.secondary)
                Section("Home · downloading a chosen model") {
                    picker(downloading, Self.selection(saved: .nemotron560, pending: .parakeet320, usable: [.nemotron560, .appleLocal]))
                }
                Section("Home · saved model missing after an update") {
                    picker(missing, Self.selection(saved: .parakeet160, usable: [.nemotron560, .appleLocal]))
                }
                Section("Home · download failed offline") {
                    picker(failed, Self.selection(saved: .nemotron560, pending: .parakeet320, usable: [.nemotron560, .appleLocal]))
                }
                SpeechModelLibrarySection(library: library,
                    selection: Self.selection(saved: .nemotron560, pending: .parakeet320, usable: [.nemotron560, .parakeet160, .appleLocal]),
                    error: nil, download: { _ in }, cancel: { _ in }, remove: { _ in }, chooseOnHome: {})
            }
            .hchatForm()
            .frame(minWidth: 480, idealWidth: 560, minHeight: 640)
            .background(InitialWindowPlacement())
        }
        .defaultSize(width: 560, height: 820)
    }

    private func picker(_ library: SpeechModelLibrary, _ selection: SpeechModelSelection) -> some View {
        SpeechModelPicker(library: library, selection: selection, wordHintsEnabled: .constant(true),
                          english: .constant(.british), includeOtherPhrases: .constant(false), hintCount: 42, switchWaiting: false, disabled: false,
                          request: { _ in }, askToDownload: { _ in }, retry: { _ in }, cancel: { _ in }, openLibrary: {})
    }
}
