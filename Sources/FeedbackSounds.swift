// Native app-audio playback for short command cues. Keep system alert volume and device routing
// under macOS/user control; each cue has its own gain and a real completion receipt.
import AVFoundation
import Foundation
import CryptoKit

// Ethan calls these "system sounds" and "your own sounds". One local library serves all
// commands, including scripts and notification replies. Preferences never store a source path.
struct FeedbackSoundLibrary: Sendable {
    struct Item: Identifiable, Sendable {
        let id: String
        let title: String
        fileprivate let url: URL
    }
    enum Problem: LocalizedError {
        case invalid, long, unavailable
        var errorDescription: String? {
            switch self {
            case .invalid: return "Choose a playable audio file up to 10 MB."
            case .long: return "Choose a sound that lasts 10 seconds or less."
            case .unavailable: return "This sound is missing. Choose a different sound or add the file again."
            }
        }
    }
    static let local = FeedbackSoundLibrary()
    let system: URL
    let imported: URL
    init(system: URL = URL(fileURLWithPath: "/System/Library/Sounds", isDirectory: true),
         imported: URL = AppPaths.support.appendingPathComponent("Command Sounds", isDirectory: true)) {
        self.system = system
        self.imported = imported
    }
    static func isFile(_ value: String) -> Bool { value.hasPrefix("system:") || value.hasPrefix("import:") }
    private static let limit = 10_000_000
    private static func regular(_ url: URL) -> Bool {
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink != true,
              let size = info.fileSize, (1...limit).contains(size) else { return false }
        return true
    }
    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    func items(systemSounds: Bool) -> [Item] {
        let directory = systemSounds ? system : imported
        guard (try? directory.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true,
              let urls = try? FileManager.default.contentsOfDirectory(at: directory,
                includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey], options: [.skipsHiddenFiles])
        else { return [] }
        var seen = Set<String>()
        return urls.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { url -> Item? in
            guard Self.regular(url) else { return nil }
            let name = url.deletingPathExtension().lastPathComponent
            if systemSounds {
                guard ["aif", "aiff", "caf", "wav"].contains(url.pathExtension.lowercased()) else { return nil }
                return Item(id: "system:" + url.lastPathComponent, title: name, url: url)
            }
            let hash = String(name.prefix(64))
            guard hash.count == 64, hash.allSatisfy({ $0.isHexDigit }), name.hasPrefix(hash + "-"),
                  seen.insert(hash).inserted else { return nil }
            return Item(id: "import:" + hash, title: String(name.dropFirst(65)), url: url)
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
    private func audio(_ url: URL) throws -> Data {
        guard url.isFileURL, Self.regular(url), let data = try? Data(contentsOf: url), data.count <= Self.limit,
              let player = try? AVAudioPlayer(data: data), player.duration.isFinite, player.duration > 0 else { throw Problem.invalid }
        guard player.duration <= 10 else { throw Problem.long }
        return data
    }
    func data(for id: String) throws -> Data {
        // Resolve only from the indexed directories. Never turn an arbitrary preference into a path.
        guard let item = items(systemSounds: id.hasPrefix("system:")).first(where: { $0.id == id }) else { throw Problem.unavailable }
        let data = try audio(item.url)
        if id.hasPrefix("import:"), id != "import:" + Self.digest(data) { throw Problem.unavailable }
        return data
    }
    func add(_ file: URL) throws -> String {
        let data = try audio(file)
        let hash = Self.digest(data)
        let id = "import:" + hash
        try FileManager.default.createDirectory(at: imported, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        guard try imported.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { throw Problem.unavailable }
        let title = file.deletingPathExtension().lastPathComponent.components(separatedBy: .controlCharacters).joined()
        let name = hash + "-" + String((title.isEmpty ? "Sound" : title).unicodeScalars.prefix(42)) + ".audio"
        let url = items(systemSounds: false).first(where: { $0.id == id })?.url ?? imported.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return id
    }
}


enum FeedbackVolume {
    static let defaultsKey = "soundEffectsVolume"
    static let defaultLevel: Float = 0.7 // The existing audible Wake level, now shared by all cues.
    static func level(_ saved: Any?) -> Float {
        guard let value = saved as? Double, value.isFinite else { return defaultLevel }
        return Float(min(1, max(0, value)))
    }
}

// Reuse the existing, verified native-call observer. Unknown reads and initial inactivity are not
// End events. A detection cue and a later confirmed End share one call epoch, without a timer.
struct VoiceEndFeedback {
    private var active = false
    private var identity: String?
    private var epoch = 0
    private var acknowledged: Int?
    private var endedEpoch: Int?
    var activeEpoch: Int? { active ? epoch : nil }
    mutating func observe(_ presence: VoiceCallPresence, callIdentifier: String?) -> Bool {
        switch presence {
        case .active:
            if !active || (identity != nil && callIdentifier != nil && identity != callIdentifier) {
                epoch += 1; acknowledged = nil
            }
            active = true
            if let callIdentifier { identity = callIdentifier }
            return false
        case .unknown: return false
        case .inactive:
            guard active else { return false }
            active = false; identity = nil; endedEpoch = epoch
            return claimConfirmedEnd(for: epoch)
        }
    }
    mutating func detectedEnd() { if active { acknowledged = epoch } }
    mutating func claimConfirmedEnd(for expected: Int?) -> Bool {
        // An asynchronous End for an older call must not acknowledge a newer call's eventual End.
        guard let expected else { return true }
        guard expected == epoch else { return false }
        guard let target = active ? epoch : endedEpoch else { return true }
        guard acknowledged != target else { return false }
        acknowledged = target
        return true
    }
}

// Playback is injected only by inert checks; production keeps AVAudioPlayer.
protocol FeedbackPlayback: AnyObject {
    var currentTime: TimeInterval { get set }
    var volume: Float { get set }
    var duration: TimeInterval { get }
    func play() -> Bool
    func stop()
}
extension AVAudioPlayer: FeedbackPlayback {}

// A native audio-device call can block even for a cached cue. All playback mutations use one
// serial executor, so cue preparation cannot block recognition, command sends or notification
// Stop publication. Fixtures may execute the same work synchronously with silent players.
// Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
final class FeedbackPlaybackExecutor: @unchecked Sendable {
    private let submit: (@escaping @Sendable () -> Void) -> Void
    init(submit: @escaping (@escaping @Sendable () -> Void) -> Void = {
        FeedbackPlaybackExecutor.queue.async(execute: $0)
    }) { self.submit = submit }
    private static let queue = DispatchQueue(label: "com.ethansk.HeyChat.feedback", qos: .userInitiated)
    func perform(_ work: @escaping @Sendable () -> Void) { submit(work) }
}

// Player references cross the executor boundary together, and are mutated only there after
// construction. Capturing them also keeps an evicted custom cue alive until its stop completes.
// Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
private struct FeedbackPlaybackWork: @unchecked Sendable {
    let player: any FeedbackPlayback
    let previous: [any FeedbackPlayback]
    // UserDefaults supports concurrent reads; keeping it in this transfer avoids claiming that
    // arbitrary playback objects are Sendable. — GPT-6.1 Sol
    var preferences: UserDefaults? = nil
}

// Cue requests keep the existing latest-cue ownership while audio is busy. This token never
// owns a command and cannot cancel or replay a command. — GPT-6.1 Sol
private final class FeedbackPlaybackGeneration: @unchecked Sendable {
    private let lock = NSLock()
    private var value = UUID()
    func replace(_ next: UUID) { lock.lock(); value = next; lock.unlock() }
    func contains(_ expected: UUID) -> Bool { lock.lock(); defer { lock.unlock() }; return value == expected }
}

@MainActor final class FeedbackSounds: NSObject, AVAudioPlayerDelegate {
    enum Cue: String, CaseIterable {
        case wake = "Wake", ended = "Ended"
        case microphoneDetected = "MicrophoneDetected", microphoneMuted = "MicrophoneMuted", microphoneUnmuted = "MicrophoneUnmuted"
        case speakersMuted = "SpeakersMuted", speakersUnmuted = "SpeakersUnmuted"
        case silent = "Silent"
        case notificationReplyAccepted = "NotificationReplyAccepted"
        case notificationReplyEnded = "NotificationReplyEnded", notificationReplyCancelled = "NotificationReplyCancelled"
        case notificationSpeakingStopped = "NotificationSpeakingStopped"
        case notificationChatOpened = "NotificationChatOpened"
        case videoPaused = "VideoPaused", videoPlayed = "VideoPlayed", rewind = "Rewind", rewindFive = "RewindFive", rewindTen = "RewindTen"
        case musicPause = "MusicPause", musicPlay = "MusicPlay"
        case spotifyVolume = "SpotifyVolume"
        case setSpeed = "SetSpeed"
        case customScript = "CustomScript"
        case speakerOutput = "SpeakerOutput"
        case lightBrightness = "LightBrightness", lightColour = "LightColour"
        case outputVolume = "OutputVolume", youtubeVolume = "YouTubeVolume"
        case nextTrack = "NextTrack", back = "Back", forward = "Forward"
        case codexWidthHalf = "CodexWidthHalf", codexWide = "CodexWide"
        case switchApp = "SwitchApp", openApp = "OpenApp", zoomIn = "ZoomIn", zoomOut = "ZoomOut", showVoice = "ShowVoice", showTranscription = "ShowTranscription"
        case snapLeft = "SnapLeft", snapRight = "SnapRight", snapTop = "SnapTop", snapBottom = "SnapBottom", snapFull = "SnapFull"
        case showChat = "ShowChat"
        case agentFlow = "AgentFlowRecording", stopAgentFlow = "AgentFlowStopped", sendAgentFlow = "AgentFlowSend"
        case switchInput = "SwitchInput"
        // OI-187: the combined Chat commands own new cue identities and preference keys, so a
        // microphone-only sound choice is never shared. Assets come from
        // scripts/make-feedback-sounds.py. — Claude Opus 5.5
        case chatMuted = "ChatMuted", chatUnmuted = "ChatUnmuted"
        // OI-178/OI-186: absolute Set zoom owns its own cue and preference key, separate from the
        // Zoom in/out sweeps. Asset from scripts/make-feedback-sounds.py. — Claude Opus 5.5
        case setZoom = "SetZoom"
    }
    // Bundled non-slot defaults stay typed. Named custom actions instead own
    // stable recipes in CustomCommandSound.Store; the old CustomScript asset
    // remains available as an explicitly selected legacy sound.
    enum DedicatedCommand: String, CaseIterable {
        case speakerOutput
        // Reply keeps its existing preference key and asset. The other controls now own
        // distinct defaults under Ethan's every-command cue preference. — GPT-6.1 Sol
        case notificationReply = "NotificationReplyAccepted", notificationEnd = "NotificationReplyEnded"
        case notificationCancel = "NotificationReplyCancelled", notificationStop = "NotificationSpeakingStopped"
        case notificationChat = "NotificationChatOpened"
        var cue: Cue {
            switch self {
            case .speakerOutput: return .speakerOutput
            case .notificationReply: return .notificationReplyAccepted
            case .notificationEnd: return .notificationReplyEnded
            case .notificationCancel: return .notificationReplyCancelled
            case .notificationStop: return .notificationSpeakingStopped
            case .notificationChat: return .notificationChatOpened
            }
        }
    }
    private var sounds: [Cue: any FeedbackPlayback] = [:]
    private var customSound: (recipe: UInt32, player: any FeedbackPlayback)?
    private var fileSound: (any FeedbackPlayback)?
    private let library: FeedbackSoundLibrary
    private let playbackGeneration = FeedbackPlaybackGeneration()
    private var requestGeneration = UUID() { didSet { playbackGeneration.replace(requestGeneration) } }
    private var customLevel = 0.1
    private let defaults: UserDefaults
    private let playbackExecutor: FeedbackPlaybackExecutor
    private let createFilePlayer: @Sendable (Data) throws -> any FeedbackPlayback
    private let createCustomPlayer: (Data) throws -> any FeedbackPlayback
    private let resolveCustom: @Sendable (CustomCommandSound.Identity) async throws -> UInt32
    private let record: (String, [String: Double], [String: String]) -> Void
    var loadedCues: Set<Cue> { Set(sounds.keys) }
    init(locate: (Cue) -> URL? = { Bundle.main.url(forResource: $0.rawValue, withExtension: "wav", subdirectory: "Sounds") },
         createPlayer: (URL) throws -> any FeedbackPlayback = { try AVAudioPlayer(contentsOf: $0) },
         createCustomPlayer: @escaping (Data) throws -> any FeedbackPlayback = { try AVAudioPlayer(data: $0) },
         createFilePlayer: @escaping @Sendable (Data) throws -> any FeedbackPlayback = { try AVAudioPlayer(data: $0) },
         resolveCustom: (@Sendable (CustomCommandSound.Identity) async throws -> UInt32)? = nil,
         defaults: UserDefaults = .standard,
         library: FeedbackSoundLibrary = .local,
         playbackExecutor: FeedbackPlaybackExecutor = FeedbackPlaybackExecutor(),
         record: @escaping (String, [String: Double], [String: String]) -> Void = { Diagnostics.shared.record($0, numbers: $1, info: $2) }) {
        self.library = library; self.createFilePlayer = createFilePlayer
        self.defaults = defaults; self.playbackExecutor = playbackExecutor
        self.createCustomPlayer = createCustomPlayer; self.record = record
        let store = CustomCommandSound.Store()
        self.resolveCustom = resolveCustom ?? { identity in
            try await Task.detached(priority: .utility) { try store.recipe(for: identity) }.value
        }
        super.init()
        for cue in Cue.allCases {
            if let url = locate(cue) {
                if cue == .customScript { customLevel = CustomCommandSound.referenceLevel(try? Data(contentsOf: url)) }
                if let player = try? createPlayer(url) {
                    (player as? AVAudioPlayer)?.delegate = self
                    sounds[cue] = player
                }
            }
        }
    }
    nonisolated static func preferenceKey(_ control: String) -> String { "commandSound." + control }
    nonisolated static func selected(_ value: String?, default cue: Cue?) -> Cue? {
        if value == "off" || value.map(FeedbackSoundLibrary.isFile) == true { return nil }
        return value.flatMap(Cue.init(rawValue:)) ?? cue
    }
    enum Preview { case cue(Cue), file(String) }
    enum CustomChoice: Equatable { case generated, cue(Cue), file(String), off }
    nonisolated static func customChoice(_ value: String?) -> CustomChoice {
        if let value, FeedbackSoundLibrary.isFile(value) { return .file(value) }
        if value == "off" { return .off }
        return value.flatMap(Cue.init(rawValue:)).map(CustomChoice.cue) ?? .generated
    }
    // Identity-specific choices shadow legacy names, including explicit Default. Reading never
    // migrates a key, so an untouched editor preserves older choices byte-for-byte. — GPT-6.1 Sol
    nonisolated static func customValue(for identity: CustomCommandSound.Identity, defaults: UserDefaults = .standard) -> String? {
        if let control = try? identity.preferenceControl(), let value = defaults.string(forKey: preferenceKey(control)) { return value }
        return defaults.string(forKey: preferenceKey(identity.control))
    }
    // A prepared edit has no persistence side effect. The command save boundary commits it only
    // after validation and the stale-file check have succeeded. — GPT-6.1 Sol
    struct CustomSoundEdit: Equatable {
        let identity: CustomCommandSound.Identity
        let value: String
        let preferenceControl: String
        init(identity: CustomCommandSound.Identity, value: String) throws {
            self.identity = identity; self.value = FeedbackSounds.customSelection(value)
            preferenceControl = try identity.preferenceControl()
        }
        func commit(to defaults: UserDefaults = .standard) {
            defaults.set(value, forKey: FeedbackSounds.preferenceKey(preferenceControl))
        }
    }
    // The existing editor saves a command as one draft. Sound edits follow that same Done/Cancel
    // boundary; changing a phrase alone never changes the sound's identity. — GPT-6.1 Sol
    struct CustomSoundDraft: Equatable {
        private(set) var value: String
        private var inherited: String
        private var edited: String?
        init(identity: CustomCommandSound.Identity, defaults: UserDefaults = .standard) {
            let value = FeedbackSounds.customSelection(FeedbackSounds.customValue(for: identity, defaults: defaults))
            self.value = value; inherited = value
        }
        mutating func select(_ value: String) {
            self.value = FeedbackSounds.customSelection(value)
            edited = self.value == inherited ? nil : self.value
        }
        mutating func update(identity: CustomCommandSound.Identity, defaults: UserDefaults = .standard) {
            inherited = FeedbackSounds.customSelection(FeedbackSounds.customValue(for: identity, defaults: defaults))
            value = edited ?? inherited
        }
        func preparedEdit(identity: CustomCommandSound.Identity) throws -> CustomSoundEdit? {
            try edited.map { try CustomSoundEdit(identity: identity, value: $0) }
        }
        // The callback is injected for the real model or inert file fixtures. A thrown command
        // save never reaches the sound preference write. — GPT-6.1 Sol
        func save(command: CustomScriptPhrases.Command, defaults: UserDefaults = .standard,
                  using save: (CustomScriptPhrases.Command) throws -> Void) throws {
            let edit = try preparedEdit(identity: command.soundIdentity)
            try save(command)
            edit?.commit(to: defaults)
        }
    }
    nonisolated private static func customSelection(_ value: String?) -> String {
        switch customChoice(value) {
        case .generated: return "default"
        case .off: return "off"
        case .cue(let cue): return cue.rawValue
        case .file(let id): return id
        }
    }
    private var enabled: Bool { defaults.object(forKey: "soundEffects") as? Bool ?? true }
    func play(_ cue: Cue) { play(control: cue.rawValue, default: cue) }
    func play(command: DedicatedCommand) { play(control: command.rawValue, default: command.cue) }
    // A spoken root's frozen start cue, through the same preference keys, master switch, gain and
    // off/override handling as before. Requested without waiting; never a confirmation.
    func play(start cue: CommandStartCue, valid: @escaping () -> Bool = { true }) {
        switch cue {
        case .slot(let slot): play(slot.cue)
        case .dedicated(let command): play(command: command)
        case .custom(let identity): play(custom: identity, valid: valid)
        }
    }
    @discardableResult func play(control: String, default cue: Cue?) -> Task<Void, Never>? {
        requestGeneration = UUID()
        let key = Self.preferenceKey(control)
        let value = defaults.string(forKey: key)
        if let value, FeedbackSoundLibrary.isFile(value) {
            return playFile(value, valid: { [weak self] in self?.defaults.string(forKey: key) == value })
        }
        guard let selected = Self.selected(value, default: cue) else { return nil }
        sampleStatic(selected)
        return nil
    }
    // The process was already accepted by GateModel. Resolve/render away from
    // recognition/UI; an older asynchronous cue cannot overtake a newer cue.
    // Aliases share this identity; explicit legacy choices/off remain a fallback. — GPT-6.1 Sol
    @discardableResult func play(custom identity: CustomCommandSound.Identity,
                                valid: @escaping () -> Bool = { true }) -> Task<Void, Never> {
        let generation = UUID(); requestGeneration = generation
        guard valid() else { return Task {} }
        switch Self.customChoice(Self.customValue(for: identity, defaults: defaults)) {
        case .off: return Task {}
        case .cue(let choice): sampleStatic(choice); return Task {}
        case .file(let id):
            return playFile(id) { [weak self] in
                guard let self else { return false }
                return valid() && Self.customValue(for: identity, defaults: self.defaults) == id
            }
        case .generated: break
        }
        return generated(identity, generation: generation, valid: valid) { [weak self] in
            guard let self else { return false }
            return Self.customChoice(Self.customValue(for: identity, defaults: self.defaults)) == .generated
        }
    }
    // Explicit Preview renders the real stable default, independently of the saved override. It
    // may allocate that identity's recipe, but never saves choices or launches its script. A cancelled
    // preview loses only its own request; it cannot cancel a newer accepted cue. — GPT-6.1 Sol
    @discardableResult func sample(custom identity: CustomCommandSound.Identity,
                                  valid: @escaping () -> Bool = { true }) -> Task<Void, Never> {
        let generation = UUID(); requestGeneration = generation
        return generated(identity, generation: generation, valid: valid, selectionIsCurrent: { true })
    }
    // One generated render/player path for accepted commands and explicit previews. Each await
    // rechecks ownership, cancellation, the global switch and its caller's validity. — GPT-6.1 Sol
    private func generated(_ identity: CustomCommandSound.Identity, generation: UUID,
                           valid: @escaping () -> Bool, selectionIsCurrent: @escaping () -> Bool) -> Task<Void, Never> {
        guard valid() else { return Task {} }
        guard enabled else {
            record("feedback.skipped", [:], ["cue": "CustomScript", "reason": "disabled"])
            return Task {}
        }
        let resolve = resolveCustom, level = customLevel
        return Task { [weak self] in
            guard self?.current(generation, valid: valid, selectionIsCurrent: selectionIsCurrent) == true else { return }
            do {
                let recipe = try await resolve(identity)
                guard let self, self.current(generation, valid: valid, selectionIsCurrent: selectionIsCurrent) else { return }
                if let cached = self.customSound, cached.recipe == recipe {
                    self.sample(cached.player, label: "CustomScript:\(recipe)")
                    return
                }
                let data = await Task.detached(priority: .utility) { CustomCommandSound.wave(recipe: recipe, level: level) }.value
                guard self.current(generation, valid: valid, selectionIsCurrent: selectionIsCurrent) else { return }
                let player = try self.createCustomPlayer(data)
                (player as? AVAudioPlayer)?.delegate = self
                if let old = self.customSound?.player {
                    let work = FeedbackPlaybackWork(player: old, previous: [])
                    self.playbackExecutor.perform { work.player.stop() }
                }
                self.customSound = (recipe, player)
                self.sample(player, label: "CustomScript:\(recipe)")
            } catch {
                guard !Task.isCancelled, let self, self.current(generation, valid: valid, selectionIsCurrent: selectionIsCurrent) else { return }
                self.record("feedback.skipped", [:], ["cue": "CustomScript", "reason": "custom_default_unavailable"])
            }
        }
    }
    private func current(_ generation: UUID, valid: () -> Bool, selectionIsCurrent: () -> Bool) -> Bool {
        !Task.isCancelled && requestGeneration == generation && enabled && valid() && selectionIsCurrent()
    }
    func preview(_ choice: Preview) {
        switch choice {
        case .cue(let cue): sample(cue)
        case .file(let id):
            requestGeneration = UUID()
            playFile(id, valid: { true })
        }
    }
    // User files follow exactly the same master switch, volume and latest-request ownership.
    // Disk reads, decoding and player preparation must never delay the command or its next cue.
    @discardableResult private func playFile(_ id: String, valid: @escaping () -> Bool) -> Task<Void, Never> {
        let generation = requestGeneration, library = library, create = createFilePlayer
        guard enabled, valid() else { return Task {} }
        return Task { [weak self] in
            do {
                let work = try await Task.detached(priority: .userInitiated) {
                    try FeedbackPlaybackWork(player: create(library.data(for: id)), previous: [])
                }.value
                guard let self, self.current(generation, valid: valid, selectionIsCurrent: { true }) else { return }
                (work.player as? AVAudioPlayer)?.delegate = self
                self.sample(work.player, label: "Library")
                self.fileSound = work.player
            } catch {
                guard let self, self.current(generation, valid: valid, selectionIsCurrent: { true }) else { return }
                self.record("feedback.skipped", [:], ["cue": "Library", "reason": "sound_unavailable"])
            }
        }
    }
    func sample(_ cue: Cue) {
        requestGeneration = UUID()
        sampleStatic(cue)
    }
    private func sampleStatic(_ cue: Cue) {
        guard enabled else {
            record("feedback.skipped", [:], ["cue": cue.rawValue, "reason": "disabled"])
            return
        }
        guard let sound = sounds[cue] else {
            record("feedback.skipped", [:], ["cue": cue.rawValue, "reason": "missing_resource"])
            return
        }
        sample(sound, label: cue.rawValue)
    }
    // Extraction of existing sample(Cue) playback: same stop/reset/gain/logging,
    // now also used by the new generated custom-command player.
    private func sample(_ sound: any FeedbackPlayback, label: String) {
        guard enabled else {
            record("feedback.skipped", [:], ["cue": label, "reason": "disabled"])
            return
        }
        let requestedAt = Diagnostics.now
        record("feedback.requested", ["uptime": requestedAt], ["cue": label])
        let work = FeedbackPlaybackWork(player: sound, previous: Array(sounds.values) + [customSound?.player, fileSound].compactMap { $0 }, preferences: defaults)
        let level = FeedbackVolume.level(defaults.object(forKey: FeedbackVolume.defaultsKey))
        let generation = requestGeneration, ownership = playbackGeneration
        playbackExecutor.perform { [weak self] in
            guard ownership.contains(generation), work.preferences?.object(forKey: "soundEffects") as? Bool != false else { return }
            let began = Diagnostics.now
            work.previous.forEach { $0.stop() }
            // A device stop can itself stall. Retire a cue superseded during that call too;
            // it must not emerge after a newer command or a disabled master switch.
            guard ownership.contains(generation), work.preferences?.object(forKey: "soundEffects") as? Bool != false else { return }
            work.player.currentTime = 0
            work.player.volume = level
            let played = work.player.play()
            let numbers = ["play_call_ms": (Diagnostics.now - began) * 1000,
                "request_wait_ms": (began - requestedAt) * 1000,
                "volume": Double(level), "duration_s": work.player.duration]
            Task { @MainActor in
                self?.record("feedback.play", numbers,
                    ["cue": label, "started": String(played), "player": "AVAudioPlayer"])
            }
        }
    }
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let label: String?
        if let cue = sounds.first(where: { $0.value === player })?.key { label = cue.rawValue }
        else if let customSound, customSound.player === player { label = "CustomScript:\(customSound.recipe)" }
        else if let fileSound, fileSound === player { label = "Library" }
        else { label = nil }
        guard let label else { return }
        record("feedback.finished", ["duration_s": player.duration],
            ["cue": label, "completed": String(flag), "player": "AVAudioPlayer"])
    }
}

// OI194 (Ethan, 6 December 2026): every supported command plays its own configured cue when the
// intended command is accepted and starts, while the user waits for the result; confirmation stays
// a separate state. This is the matched owner, frozen when the spoken root is reserved: the actual
// slot (edited phrases, spellings, speaker/input names and extra rows inherit it), the dedicated
// output command, or a saved command's sound identity (aliases share it). Two Voice speaker
// spellings, Switch versus Open app and the requested video slot are distinctions an action key
// loses, so those callers pass their matched slot. Owning tests: FeedbackSoundTests (start cue
// owners), CommandRegressionIntegrationTests (cue owner per root). UNRUN. — Claude Opus 5.5
enum CommandStartCue: Equatable {
    case slot(PhraseSlot)
    case dedicated(FeedbackSounds.DedicatedCommand)
    case custom(CustomCommandSound.Identity)
    // Stable cue-owner/legacy preference control and fixture label. Custom playback resolves an
    // identity-specific choice before its legacy name, without changing this receipt identity.
    // — Claude Opus 5.5; GPT-6.1 Sol
    var control: String {
        switch self {
        case .slot(let slot): return slot.cue.rawValue
        case .dedicated(let command): return command.rawValue
        case .custom(let identity): return identity.control
        }
    }
    // Private custom names stay out of retained diagnostics.
    var diagnosticLabel: String {
        if case .custom = self { return FeedbackSounds.Cue.customScript.rawValue }
        return control
    }
    // Only where the action key itself names one owner. Voice audio, app and saved commands
    // pass their matched owner explicitly; nil keeps the start silent and fails the cue gate.
    static func derived(_ action: String) -> CommandStartCue? {
        if let slot = PhraseSlot(rawValue: action) { return .slot(slot) }
        if action == "speakerOutput" { return .dedicated(.speakerOutput) }
        return nil
    }
}

extension NotificationReplyControl {
    var feedbackCommand: FeedbackSounds.DedicatedCommand {
        switch self {
        case .reply: return .notificationReply
        case .end: return .notificationEnd
        case .cancel: return .notificationCancel
        case .stop: return .notificationStop
        case .openChat: return .notificationChat
        }
    }
}

// Every phrase has its own sound so Ethan can learn commands by ear. Deliberately exhaustive: a new
// phrase slot doesn't compile until it picks a cue, and FeedbackSoundTests checks its asset. The cue
// belongs to the slot, so edited phrase text and spoken app names never change it.
extension PhraseSlot {
    var cue: FeedbackSounds.Cue {
        switch self {
        case .wakePhrase: return .wake
        case .sleepPhrase: return .ended
        case .mutePhrase: return .microphoneMuted
        case .unmutePhrase: return .microphoneUnmuted
        case .silentPhrase: return .silent
        case .silencePhrase: return .speakersMuted
        case .unsilencePhrase: return .speakersUnmuted
        case .muteChatPhrase: return .chatMuted
        case .unmuteChatPhrase: return .chatUnmuted
        case .pauseVideoPhrase: return .videoPaused
        case .playVideoPhrase: return .videoPlayed
        case .rewindVideoPhrase: return .rewind
        case .rewindFivePhrase: return .rewindFive
        case .rewindTenPhrase: return .rewindTen
        case .pauseMusicPhrase: return .musicPause
        case .playMusicPhrase: return .musicPlay
        case .spotifyVolumePhrase: return .spotifyVolume
        case .setSpeedPhrase: return .setSpeed
        case .outputVolumePhrase: return .outputVolume
        case .lightBrightnessPhrase: return .lightBrightness
        case .lightColourPhrase: return .lightColour
        case .youtubeVolumePhrase: return .youtubeVolume
        case .nextTrackPhrase: return .nextTrack
        case .backPhrase: return .back
        case .forwardPhrase: return .forward
        case .leftHalfPhrase: return .snapLeft
        case .rightHalfPhrase: return .snapRight
        case .topHalfPhrase: return .snapTop
        case .bottomHalfPhrase: return .snapBottom
        case .fullWindowPhrase: return .snapFull
        case .switchAppPhrase: return .switchApp
        case .openAppPhrase: return .openApp
        case .zoomInPhrase: return .zoomIn
        case .zoomOutPhrase: return .zoomOut
        case .setZoomPhrase: return .setZoom
        case .showVoicePhrase: return .showVoice
        case .showChatPhrase: return .showChat
        case .switchInputPhrase: return .switchInput
        case .showTranscriptionPhrase: return .showTranscription
        case .agentFlowPhrase: return .agentFlow
        case .stopAgentFlowPhrase: return .stopAgentFlow
        case .sendAgentFlowPhrase: return .sendAgentFlow
        case .codexWidthHalfPhrase: return .codexWidthHalf
        case .codexWidePhrase: return .codexWide
        }
    }
    var soundTitle: String {
        // The phrase editor groups these together; keep their existing sound choices distinct.
        switch self {
        case .mutePhrase, .unmutePhrase, .unsilencePhrase, .muteChatPhrase, .unmuteChatPhrase: return action.settingsTitle
        case .silentPhrase: return "Silent (Codex Voice speakers)"
        case .silencePhrase: return "Silence (Codex Voice speakers)"
        default: break
        }
        if isWindowSize { return "Size window · " + defaultText }
        if self == .switchAppPhrase { return "Switch app" }
        if self == .openAppPhrase { return "Open app" }
        for suffix in [" phrase", " prefix"] where label.hasSuffix(suffix) { return String(label.dropLast(suffix.count)) }
        return label
    }
}
