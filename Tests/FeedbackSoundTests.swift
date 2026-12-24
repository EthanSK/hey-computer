// Every phrase has its own sound: the typed mapping, the shipped assets and their character.
// Reads Resources/Sounds from the repository root. Never plays a sound.
import AppKit
import CryptoKit

private struct Wave { let format: Int; let channels: Int; let rate: Int; let bits: Int; let samples: [Double] }

private func readWave(_ data: Data) -> Wave? {
    let bytes = [UInt8](data)
    func u16(_ index: Int) -> Int { Int(bytes[index]) | Int(bytes[index + 1]) << 8 }
    func u32(_ index: Int) -> Int { u16(index) | u16(index + 2) << 16 }
    guard bytes.count > 12, Array(bytes[0..<4]) == Array("RIFF".utf8), Array(bytes[8..<12]) == Array("WAVE".utf8) else { return nil }
    var offset = 12, format = 0, channels = 0, rate = 0, bits = 0
    var samples: [Double]?
    while offset + 8 <= bytes.count {
        let id = String(decoding: bytes[offset..<(offset + 4)], as: UTF8.self), size = u32(offset + 4), body = offset + 8
        guard body + size <= bytes.count else { return nil }
        if id == "fmt " {
            guard size >= 16 else { return nil }
            format = u16(body); channels = u16(body + 2); rate = u32(body + 4); bits = u16(body + 14)
        }
        if id == "data" { samples = stride(from: body, to: body + size - 1, by: 2).map { Double(Int16(bitPattern: UInt16(u16($0)))) / 32767 } }
        offset = body + size + size % 2
    }
    guard let samples else { return nil }
    return Wave(format: format, channels: channels, rate: rate, bits: bits, samples: samples)
}

// Loudest 100 ms RMS, the generator's own loudness measure.
private func loudness(_ samples: [Double], rate: Int) -> Double {
    let window = rate / 10
    return stride(from: 0, to: max(1, samples.count - window + 1), by: window / 4).map { start in
        (samples[start..<min(samples.count, start + window)].reduce(0) { $0 + $1 * $1 } / Double(window)).squareRoot()
    }.max() ?? 0
}

// A coarse shape: loudness and brightness over eight slices of the first 0.4 s.
private func fingerprint(_ samples: [Double], rate: Int) -> [Double] {
    let windows = 8, size = rate * 4 / 10 / windows
    var envelope: [Double] = [], crossings: [Double] = []
    for slice in 0..<windows {
        let window = (slice * size..<(slice + 1) * size).map { $0 < samples.count ? samples[$0] : 0 }
        envelope.append((window.reduce(0) { $0 + $1 * $1 } / Double(size)).squareRoot())
        // Explicit sample pairs keep the same fingerprint without exhausting Swift's type checker. — GPT-6.1 Sol
        var count = 0
        for (left, right) in zip(window, window.dropFirst()) {
            if (left < 0) != (right < 0) && abs(left) + abs(right) > 1e-3 { count += 1 }
        }
        crossings.append(Double(count) / (Double(size) / Double(rate)) / 2000)
    }
    let peak = envelope.max() ?? 0
    return envelope.map { $0 / (peak > 0 ? peak : 1) } + crossings
}

@main enum FeedbackSoundTests {
    @MainActor static func main() async throws {
        for slot in PhraseSlot.allCases {
            precondition(FeedbackSounds.selected(nil, default: slot.cue) == slot.cue)
            precondition(FeedbackSounds.selected("off", default: slot.cue) == nil)
            for chosen in FeedbackSounds.Cue.allCases {
                precondition(FeedbackSounds.selected(chosen.rawValue, default: slot.cue) == chosen)
            }
        }
        precondition(FeedbackSounds.selected("default", default: nil) == nil)
        precondition(FeedbackSounds.selected("Wake", default: nil) == .wake)
        var checks = 0
        func check(_ condition: Bool, _ message: String) { precondition(condition, message); checks += 1 }
        // Real, silent file decoding. A loaded clip survives removal of the original file.
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("CueTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let library = FeedbackSoundLibrary(imported: temp.appendingPathComponent("imported"))
        let fixture = temp.appendingPathComponent("My chime.wav")
        let originalClip = try Data(contentsOf: URL(fileURLWithPath: "Resources/Sounds/Back.wav"))
        try originalClip.write(to: fixture)
        let added = try library.add(fixture)
        check(try library.add(fixture) == added && library.items(systemSounds: false).count == 1, "One clip is shared across commands")
        try FileManager.default.removeItem(at: fixture)
        check(library.items(systemSounds: false).first?.title == "My chime", "Keep a readable name")
        check(try library.data(for: added) == originalClip && !added.contains("chime"), "Preferences store an ID, never the path")
        check(FeedbackSounds.selected(added, default: .wake) == nil, "Files never fall back to the default sound")
        check(FeedbackSounds.customChoice(added) == .file(added), "The same library handles custom commands")
        let system = library.items(systemSounds: true)
        check(!system.isEmpty, "Enumerate native Mac sounds")
        for item in system {
            check(try !library.data(for: item.id).isEmpty, "Every available system sound decodes")
        }
        try Data([0, 1, 2]).write(to: fixture)
        check((try? library.add(fixture)) == nil, "Reject unreadable audio")
        check((try? library.data(for: "system:../private.wav")) == nil, "Never use an arbitrary path")
        let stored = try FileManager.default.contentsOfDirectory(at: library.imported, includingPropertiesForKeys: nil)[0]
        try FileManager.default.removeItem(at: stored)
        try FileManager.default.createSymbolicLink(at: stored, withDestinationURL: fixture)
        check(library.items(systemSounds: false).isEmpty && (try? library.data(for: added)) == nil, "Ignore links and missing files")
        // Exercise the production executor with an owned silent player. A blocked native play
        // may finish only after the caller returns; no audio or live command is emitted.
        // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
        final class BlockedPlayback: FeedbackPlayback, @unchecked Sendable {
            var currentTime = 0.0
            var volume: Float = 0
            var duration = 0.1
            let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
            func play() -> Bool { entered.signal(); release.wait(); return true }
            func stop() {}
        }
        final class PlaybackResult: @unchecked Sendable {
            var returnedBeforeRelease = false
        }
        let blocked = BlockedPlayback(), result = PlaybackResult(), callerReturned = DispatchSemaphore(value: 0)
        let preferences = UserDefaults(suiteName: "HChatBlockedCue-" + UUID().uuidString)!
        let serialOwner = FeedbackSounds(locate: { $0 == .speakerOutput ? URL(fileURLWithPath: "/never-read/cue") : nil },
            createPlayer: { _ in blocked }, defaults: preferences, record: { _, _, _ in })
        let finished = Task.detached {
            guard blocked.entered.wait(timeout: .now() + 5) == .success else {
                blocked.release.signal(); return
            }
            result.returnedBeforeRelease = callerReturned.wait(timeout: .now() + 2) == .success
            blocked.release.signal()
        }
        serialOwner.play(command: .speakerOutput)
        callerReturned.signal()
        await finished.value
        check(result.returnedBeforeRelease, "A blocked native cue does not block the command caller")
        typealias Cue = FeedbackSounds.Cue
        let commandCues: Set<Cue> = [.silent, .videoPaused, .videoPlayed, .rewind, .rewindFive, .rewindTen, .musicPause, .musicPlay, .spotifyVolume, .outputVolume, .youtubeVolume, .lightBrightness, .lightColour, .nextTrack, .back, .forward, .switchApp, .openApp, .snapLeft, .snapRight, .snapTop, .snapBottom, .snapFull, .switchInput, .zoomIn, .zoomOut, .setZoom, .showVoice, .showChat, .showTranscription, .codexWidthHalf, .codexWide, .setSpeed, .customScript, .speakerOutput, .chatMuted, .chatUnmuted, .agentFlow, .stopAgentFlow, .sendAgentFlow]

        // Each phrase slot owns a distinct sound, including the two ways to silence speakers.
        let slotCues = Set(PhraseSlot.allCases.map(\.cue))
        let dedicatedCues = Set(FeedbackSounds.DedicatedCommand.allCases.map(\.cue))
        let notificationCommands = Set(NotificationReplyControl.allCases.map(\.feedbackCommand))
        let notificationCues = Set(notificationCommands.map(\.cue))
        check(slotCues.isDisjoint(with: dedicatedCues) && dedicatedCues.count == FeedbackSounds.DedicatedCommand.allCases.count,
              "Dedicated commands own distinct defaults outside PhraseSlot")
        check(HomeCommand.all.filter { $0.slots.isEmpty }.map(\.id) == [FeedbackSounds.DedicatedCommand.speakerOutput.rawValue],
              "Every dedicated Home command has a typed cue owner")
        check(notificationCommands == Set(FeedbackSounds.DedicatedCommand.allCases).subtracting([.speakerOutput])
              && notificationCues.count == NotificationReplyControl.allCases.count,
              "Every notification control owns one distinct default outside PhraseSlot")
        check(NotificationReplyControl.reply.feedbackCommand.rawValue == Cue.notificationReplyAccepted.rawValue,
              "Reply retains the existing saved sound-override key")
        for command in FeedbackSounds.DedicatedCommand.allCases {
            check(FeedbackSounds.selected("default", default: command.cue) == command.cue, "Default resolves to the dedicated cue")
            check(FeedbackSounds.selected("off", default: command.cue) == nil, "Explicit off stays silent")
            check(FeedbackSounds.selected("Wake", default: command.cue) == .wake, "Explicit override survives the new default")
        }
        check(slotCues.union(dedicatedCues).union([.microphoneDetected, .customScript]) == Set(Cue.allCases) && !slotCues.contains(.microphoneDetected),
              "Slots, dedicated commands, lifecycle and explicit legacy custom cues account for every bundled cue")
        check(slotCues.count == PhraseSlot.allCases.count, "Every phrase slot has a distinct sound")
        check(PhraseSlot.wakePhrase.cue == .wake && PhraseSlot.sleepPhrase.cue == .ended, "Wake and End keep their chimes")
        check(VoiceAudioAction.allCases.map { $0.slots.map(\.cue) } ==
              [[.microphoneMuted], [.microphoneUnmuted], [.silent, .speakersMuted], [.speakersUnmuted]],
              "Audio wording picks its own confirmed-state sound")
        // OI-187: the combined Chat commands own their own sounds; the four channel sounds are unchanged.
        check(VoiceAudioPhrase.allCases.map { $0.slots.map(\.cue) } ==
              [[.microphoneMuted], [.microphoneUnmuted], [.silent, .speakersMuted], [.speakersUnmuted], [.chatMuted], [.chatUnmuted]],
              "Mute Chat and Unmute Chat have their own sounds")
        check(Set(VoiceAudioPhrase.allCases.flatMap(\.slots)) == Set(PhraseSlot.voiceSlots).subtracting([.wakePhrase, .sleepPhrase]),
              "Audio actions cover exactly the audio phrase fields")
        check(PhraseList.chatAudioSplits.allSatisfy { $0.microphone.cue.rawValue == $0.microphoneCue && $0.chat.cue.rawValue == $0.chatCue },
              "The settings split carries a sound-off choice between the right saved sound keys")
        check(PhraseSlot.muteChatPhrase.soundTitle == "Mute Chat (microphone and Voice sound)" && PhraseSlot.unmuteChatPhrase.soundTitle == "Unmute Chat (microphone and Voice sound)",
              "Sound previews name the combined commands")
        check(VideoCommand.allCases.map(\.slot.cue) == [.videoPaused, .videoPlayed, .rewindFive, .rewindTen, .rewind], "Video commands")
        check([AppCommandKind.switchApp, .openApp].map(\.slot.cue) == [.switchApp, .openApp], "App commands")
        check(ZoomDirection.allCases.map(\.slot.cue) == [.zoomIn, .zoomOut], "Zoom commands")
        // OI-178/OI-186: absolute Set zoom has its own cue, distinct from both steps. — Claude Opus 5.5
        check(PhraseSlot.setZoomPhrase.cue == .setZoom && Cue.setZoom.rawValue == "SetZoom", "Set zoom command")

        // Edited phrases and spoken app names never change which sound plays: the slot decides.
        var video = CommandPhraseDetectors<VideoCommand>()
        video.audio(level: 0.2, seconds: 0.1); video.update("Freeze clip", at: 1)
        let customVideo: [VideoCommand: PhrasePattern] = [
            .pause: PhrasePattern(slot: .pauseVideoPhrase, text: "Freeze clip", similar: true, dictionaries: .init()),
            .play: PhrasePattern(slot: .playVideoPhrase, text: "Resume clip", similar: true, dictionaries: .init())]
        check(video.poll(at: 1, patterns: customVideo).map(\.command.slot.cue) == [.videoPaused], "A custom video phrase keeps its sound")
        func appCue(_ text: String, switchPrefix: String, openPrefix: String) -> [Cue] {
            var detector = AppCommandDetector()
            detector.audio(level: 0.2, seconds: 0.1); detector.update(text, at: 1); detector.audio(level: 0, seconds: 1)
            return detector.poll(switchPrefix: PhrasePattern(slot: .switchAppPhrase, text: switchPrefix, similar: true, dictionaries: .init()),
                                 openPrefix: PhrasePattern(slot: .openAppPhrase, text: openPrefix, similar: true, dictionaries: .init()))
                .map(\.kind.slot.cue)
        }
        for name in ["Chrome", "Safari", "Visual Studio Code"] {
            check(appCue("Jump to \(name)", switchPrefix: "Jump to", openPrefix: "Launch app") == [.switchApp], "Custom switch prefix, any app: \(name)")
            check(appCue("Launch app \(name)", switchPrefix: "Jump to", openPrefix: "Launch app") == [.openApp], "Custom open prefix, any app: \(name)")
        }

        let speakerSlots = VoiceAudioAction.silenceSpeakers.slots
        let overlapping = PhraseDictionaries(["silencevoice": ["silence chat", "quiet speakers"]])
        let speakerPatterns = speakerSlots.map {
            PhrasePattern(slot: $0, text: $0.defaultText, similar: true, dictionaries: overlapping)
        }
        func speakerCue(_ transcript: String, patterns: [PhrasePattern]) -> Cue? {
            var detector = StandaloneWake()
            detector.audio(level: 0.2, seconds: 0.1)
            detector.update(transcript, at: 1)
            guard detector.poll(at: 1, phrase: patterns[0].text, similar: true, rejectNegated: true, patterns: patterns),
                  let index = detector.acceptedPatternIndex else { return nil }
            check(!detector.poll(at: 2, phrase: patterns[0].text, similar: true, rejectNegated: true, patterns: patterns),
                  "An accepted speaker phrase is consumed once")
            return speakerSlots[index].cue
        }
        check(speakerCue("Silence Voice", patterns: speakerPatterns) == .silent, "Renamed primary keeps its original slot sound")
        check(speakerCue("Silence Chat", patterns: speakerPatterns) == .speakersMuted, "Exact phrase takes priority over an overlapping alias")
        check(speakerCue("Quiet speakers", patterns: speakerPatterns) == .silent, "A dictionary alias keeps its slot's sound")
        let edited = zip(speakerSlots, ["Turn down voice", "Quiet now"]).map {
            PhrasePattern(slot: $0, text: $1, similar: true, dictionaries: .init())
        }
        check(speakerCue("Quiet now", patterns: edited) == .speakersMuted, "Edited speaker wording keeps its slot's sound")
        check(speakerCue("I said quiet now", patterns: edited) == .speakersMuted, "An accepted literal phrase retains its owning synthetic cue even inside a report")
        let titles = PhraseSlot.allCases.map(\.soundTitle)
        check(Set(titles).count == titles.count && titles.contains("Silent (Codex Voice speakers)") && titles.contains("Silence (Codex Voice speakers)"),
              "The two speaker-silence previews are independently named")

        // Assets: exactly one short, audible, unclipped 16-bit mono file per cue.
        let directory = URL(fileURLWithPath: "Resources/Sounds", isDirectory: true)
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).filter { $0.pathExtension == "wav" }
        check(Set(files.map { $0.deletingPathExtension().lastPathComponent }) == Set(Cue.allCases.map(\.rawValue)), "No missing or orphaned sound files")
        var waves: [Cue: Wave] = [:], contents: [Data] = []
        for cue in Cue.allCases {
            let data = try Data(contentsOf: directory.appendingPathComponent("\(cue.rawValue).wav"))
            guard let wave = readWave(data) else { preconditionFailure("\(cue.rawValue).wav is not a readable WAVE file") }
            let duration = Double(wave.samples.count) / Double(wave.rate), peak = wave.samples.map(abs).max() ?? 0
            check(wave.format == 1 && wave.channels == 1 && wave.rate == 44_100 && wave.bits == 16, "\(cue.rawValue) is 16-bit mono PCM")
            check(duration >= 0.15 && duration <= 0.45, "\(cue.rawValue) is short")
            check(peak > 0.05 && peak < 0.9, "\(cue.rawValue) is audible and unclipped")
            check(abs(wave.samples.first ?? 1) < 0.01 && abs(wave.samples.last ?? 1) < 0.01, "\(cue.rawValue) starts and ends without a click")
            waves[cue] = wave; contents.append(data)
        }
        check(Set(contents).count == contents.count, "Every cue file is different")
        let original: [Cue: String] = [
            .wake: "0215ae91cead1f983f293bd7dc7852553fc481c12a831e411fea5349443a770a",
            .ended: "a98d42b3e1636710909997b7776db950677fd7ab37663e3c0e1d17a778c6346c",
            .microphoneDetected: "8c55b5e52949c387d6514d4516eb4e874dcd8019e7e13e86a38d3d41c295ae81",
            .microphoneMuted: "4f6047585804db654864dc02a2a7cdf22289aef6a8bb91a5c5489e6568840713",
            .microphoneUnmuted: "47ef7eb9004c618175262ff6849dd1a09614c42894b56aaacdfb0bbf905c0fda",
            .speakersMuted: "4f33ce43310cdff71c9f876a434fbd62b202fcbe2b6dbc1137d100a3b125de0a",
            .speakersUnmuted: "2cf7c9e310ec03dad8768d5031f3fc941ab423d4439e73bb147da07d6b15b689"]
        for (cue, expected) in original {
            let data = try Data(contentsOf: directory.appendingPathComponent("\(cue.rawValue).wav"))
            check(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == expected, "The original \(cue.rawValue) chime is unchanged")
        }
        check(Set(original.keys).union(commandCues).union(notificationCues) == Set(Cue.allCases), "Every cue has one explicit owner")

        // Command sounds match the chimes' level and are clearly unlike every other cue.
        let reference = loudness(waves[.microphoneMuted]!.samples, rate: 44_100)
        let replyLevel = loudness(waves[.notificationReplyAccepted]!.samples, rate: 44_100)
        check(replyLevel > reference * 0.3 && replyLevel < reference * 0.4, "Reply acceptance is quieter than ambient command cues")
        let shapes = waves.mapValues { fingerprint($0.samples, rate: $0.rate) }
        for cue in notificationCues {
            let level = loudness(waves[cue]!.samples, rate: 44_100)
            check(level > reference * 0.3 && level < reference * 0.4, "Notification control cues retain the quiet acknowledgement level")
            for other in Cue.allCases where other != cue {
                let distance = zip(shapes[cue]!, shapes[other]!).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }.squareRoot()
                check(distance >= 0.4, "\(cue.rawValue) differs from \(other.rawValue)")
            }
        }
        for cue in commandCues {
            let level = loudness(waves[cue]!.samples, rate: 44_100)
            check(abs(level - reference) <= reference * 0.1, "\(cue.rawValue) is as loud as the chimes")
            for other in Cue.allCases where other != cue {
                let distance = zip(shapes[cue]!, shapes[other]!).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }.squareRoot()
                check(distance >= 0.4, "\(cue.rawValue) sounds different from \(other.rawValue)")
            }
        }

        // Loading uses the same files without starting playback; missing resources stay harmless.
        let sounds = FeedbackSounds(locate: { directory.appendingPathComponent("\($0.rawValue).wav") })
        check(sounds.loadedCues == Set(Cue.allCases), "Every cue loads with native app-audio playback")
        check(FeedbackSounds(locate: { _ in nil }).loadedCues.isEmpty, "Missing resources load nothing")

        check(FeedbackVolume.level(nil) == 0.7, "All cues default to the existing Wake gain, independent of alert settings")
        check(FeedbackVolume.level(0.4) == 0.4 && FeedbackVolume.level(0.0) == 0, "User sound-effect level is preserved, including explicit silence")
        check(FeedbackVolume.level(2.0) == 1 && FeedbackVolume.level(-1.0) == 0, "Player gain is bounded")
        check(FeedbackVolume.level(Double.nan) == 0.7 && FeedbackVolume.level("invalid") == 0.7, "Invalid saved level uses the sane default")
        var nativeEnd = VoiceEndFeedback()
        check(!nativeEnd.observe(.inactive, callIdentifier: nil), "Initial no-call state is silent")
        check(!nativeEnd.observe(.active, callIdentifier: "call-a"), "Opening is not an End cue")
        check(!nativeEnd.observe(.unknown, callIdentifier: nil), "An incomplete read cannot sound like an End")
        check(nativeEnd.observe(.inactive, callIdentifier: nil), "A verified native call End gets a cue")
        check(!nativeEnd.observe(.inactive, callIdentifier: nil), "Repeated inactive observations stay silent")
        check(!nativeEnd.claimConfirmedEnd(for: 1), "A late successful button callback cannot duplicate the observer's cue")
        var spokenEnd = VoiceEndFeedback()
        _ = spokenEnd.observe(.active, callIdentifier: nil)
        spokenEnd.detectedEnd()
        _ = spokenEnd.observe(.active, callIdentifier: "call-a")
        check(!spokenEnd.observe(.inactive, callIdentifier: nil), "A later saved identity cannot replay a spoken End cue")
        _ = spokenEnd.observe(.active, callIdentifier: "call-b")
        check(spokenEnd.observe(.inactive, callIdentifier: nil), "An earlier acknowledged End cannot suppress a different call")
        var buttonEnd = VoiceEndFeedback()
        _ = buttonEnd.observe(.active, callIdentifier: "call-a")
        let buttonEpoch = buttonEnd.activeEpoch
        check(buttonEnd.claimConfirmedEnd(for: buttonEpoch), "A confirmed button End owns one cue before the observer")
        check(!buttonEnd.observe(.inactive, callIdentifier: nil), "The observer cannot repeat the confirmed button cue")
        _ = buttonEnd.observe(.active, callIdentifier: "call-b")
        check(!buttonEnd.claimConfirmedEnd(for: buttonEpoch), "A stale asynchronous End cannot acknowledge a newer call")
        check(buttonEnd.observe(.inactive, callIdentifier: nil), "The newer call retains its own End cue")
        var idleDetection = VoiceEndFeedback()
        idleDetection.detectedEnd()
        _ = idleDetection.observe(.active, callIdentifier: "later-call")
        check(idleDetection.observe(.inactive, callIdentifier: nil), "An End said while already off cannot suppress a future call")

        for command in VideoCommand.allCases {
            check(VideoCommandOutcome.changed.confirms(command), "Changed video reply owns its result cue")
            check(VideoCommandOutcome.unchanged(command.unchangedReason).confirms(command), "Already-requested state still acknowledges the command")
            for outcome: VideoCommandOutcome in [.unavailable, .rejected, .unconfirmed, .unchanged("no-video"), .unchanged("play-blocked"), .unchanged("video-ended")] {
                check(!outcome.confirms(command), "A failed/unconfirmed video action cannot emit a success cue")
            }
            check(!VideoCommandOutcome.unchanged(command == .pause ? "already-playing" : "already-paused").confirms(command), "Opposite state is not a confirmed video result")
        }

        // OI194 start cue owners: every active slot and the dedicated output command derive their
        // own cue from the action key; owners the key cannot distinguish must be passed. The
        // start request uses the same preference keys, master switch, off and override handling.
        // Fake players only; no audio device. UNRUN. — Claude Opus 5.5
        for slot in PhraseSlot.allCases {
            check(CommandStartCue.derived(slot.rawValue) == .slot(slot) && CommandStartCue.slot(slot).control == slot.cue.rawValue,
                  "\(slot.rawValue) starts with its own cue")
        }
        check(CommandStartCue.derived("speakerOutput") == .dedicated(.speakerOutput)
              && CommandStartCue.dedicated(.speakerOutput).control == "speakerOutput", "Switch audio keeps its lower-case preference key")
        for action in VoiceAudioAction.allCases.map(\.rawValue) + ["app", "customScript", "future-action"] {
            check(CommandStartCue.derived(action) == nil, "\(action) passes its matched owner explicitly")
        }
        let identity = CustomCommandSound.Identity(name: "Private fixture", executable: "/bin/true", arguments: [], workingDirectory: "")
        check(CommandStartCue.custom(identity).control == "customScript.Private fixture"
              && CommandStartCue.custom(identity).diagnosticLabel == Cue.customScript.rawValue, "Custom names stay out of diagnostics")
        final class StartPlayer: FeedbackPlayback {
            let name: String; var plays: (String) -> Void
            init(_ name: String, plays: @escaping (String) -> Void) { self.name = name; self.plays = plays }
            var currentTime = 0.0, volume: Float = 0, duration = 0.1
            func play() -> Bool { plays(name); return true }
            func stop() {}
        }
        let startSuite = "FeedbackStartCues.\(UUID())"
        let startDefaults = UserDefaults(suiteName: startSuite)!
        defer { startDefaults.removePersistentDomain(forName: startSuite) }
        var started: [String] = []
        let startSounds = FeedbackSounds(locate: { URL(fileURLWithPath: "/nonexistent/\($0.rawValue).wav") },
            createPlayer: { url in StartPlayer(url.deletingPathExtension().lastPathComponent) { started.append($0) } },
            createCustomPlayer: { _ in StartPlayer("custom") { started.append($0) } },
            resolveCustom: { _ in 1 }, defaults: startDefaults, playbackExecutor: FeedbackPlaybackExecutor(submit: { $0() }), record: { _, _, _ in })
        startSounds.play(start: .slot(.pauseVideoPhrase))
        startSounds.play(start: .slot(.silentPhrase)); startSounds.play(start: .slot(.silencePhrase))
        startSounds.play(start: .dedicated(.speakerOutput))
        check(started == [Cue.videoPaused.rawValue, Cue.silent.rawValue, Cue.speakersMuted.rawValue, Cue.speakerOutput.rawValue],
              "Each start requests its matched owner's own default once")
        startDefaults.set("off", forKey: FeedbackSounds.preferenceKey(Cue.videoPaused.rawValue))
        startDefaults.set(Cue.wake.rawValue, forKey: FeedbackSounds.preferenceKey("speakerOutput"))
        started = []
        startSounds.play(start: .slot(.pauseVideoPhrase)); startSounds.play(start: .dedicated(.speakerOutput))
        check(started == [Cue.wake.rawValue], "Explicit off stays silent and an explicit override is kept")
        startDefaults.set(false, forKey: "soundEffects"); started = []
        startSounds.play(start: .slot(.playVideoPhrase))
        check(started.isEmpty, "The master switch keeps every start silent")

        print("Passed \(checks) feedback sound checks")
    }
}
