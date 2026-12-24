// Previously Hey Chat, Hello Chat and Hey Computer. Product name: Hey Mac; spoken wake phrase: Hello Chat.
import AppKit
import ApplicationServices
import Combine
import SwiftUI
import CoreML
import FluidAudio
import AVFoundation
import UniformTypeIdentifiers
import Darwin

@main enum Main {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments == ["--speech-worker-spec"] {
            guard let data = try? WarmSpeechWorker.specification() else { exit(1) }
            print(String(decoding: data, as: UTF8.self)); return
        }
        if URL(fileURLWithPath: CommandLine.arguments[0]).lastPathComponent == WarmSpeechProtocol.executableName {
            guard arguments.count == 2, arguments[0] == "--speech-worker" else { exit(2) }
            Task {
                do { try await WarmSpeechWorker.run(root: URL(fileURLWithPath: arguments[1])); exit(0) }
                catch { exit(1) }
            }
            dispatchMain()
        }
        // The normal app cannot accidentally enter the worker role or fall
        // through a malformed helper invocation into a second GUI/listener.
        if arguments.first == "--speech-worker" { exit(2) }
        if arguments == ["--agent-control-v1"] { exit(HControlMailbox.command()) }
        // A stdio MCP server over the same mailbox. Like the CLI above, it never starts H Chat,
        // listening, a window or a call; it only reaches an already running desktop. — Claude Opus 5.5
        if arguments == ["--mcp"] { exit(HChatMCP.command()) }
        if arguments.first == "--codex-window-frame" {
            guard let command = CodexWindowWidth.FrameCommand(arguments: Array(arguments.dropFirst())) else {
                print("invalid-window-frame"); exit(2)
            }
            let screens = MainActor.assumeIsolated { CodexWindowWidth.screens() }
            guard let native = CodexWindowWidth.Native(display: command.display, screens: screens) else {
                print("window-unavailable"); exit(1)
            }
            let outcome = CodexWindowWidth(environment: native.environment).perform(frame: command.frame)
            Diagnostics.shared.record("custom.window_frame", info: ["result": outcome.rawValue])
            Diagnostics.shared.flush()
            print(outcome.rawValue)
            exit(outcome == .confirmed || outcome == .unchanged ? 0 : 1)
        }
        if arguments.first == "--codex-window-size" {
            guard let command = CodexWindowWidth.Command(arguments: Array(arguments.dropFirst())) else {
                print("invalid-window-size"); exit(2)
            }
            // Run only the existing guarded native window controller. This utility does not
            // start another listener, show H Chat, change a call or play a cue. — GPT-6.1 Sol
            let screens = MainActor.assumeIsolated { CodexWindowWidth.screens() }
            guard let native = CodexWindowWidth.Native(display: command.display, screens: screens) else {
                print("window-unavailable"); exit(1)
            }
            let outcome = CodexWindowWidth(environment: native.environment).perform(fraction: command.fraction, dimension: command.dimension)
            Diagnostics.shared.record("custom.window_size", numbers: ["fraction": command.fraction],
                info: ["dimension": command.dimension.rawValue, "result": outcome.rawValue])
            Diagnostics.shared.flush()
            print(outcome.rawValue)
            exit(outcome == .confirmed || outcome == .unchanged ? 0 : 1)
        }
        if arguments == ["--preview-notification-replies"] || Bundle.main.object(forInfoDictionaryKey: "HChatNotificationReplyPreview") as? Bool == true {
            MainActor.assumeIsolated { NotificationReplyPreview.run() }; return
        }
        if arguments.count == 2, arguments[0] == "--check-spotify-volume-phrase" {
            let aliases = PhraseList.decode(UserDefaults.standard.object(forKey: PhraseList.defaultsKey))
            let configuration = PhraseConfiguration(rows: Dictionary(uniqueKeysWithValues: PhraseSlot.allCases.map {
                ($0, [$0.savedValue()] + (aliases[$0] ?? []))
            }))
            let dictionaries = PhraseDictionaries(savedByTrigger: UserDefaults.standard.object(forKey: "phraseDictionaries") as? [String: [String]] ?? [:], active: configuration)
            let prefixes = configuration.phrases(for: .spotifyVolumePhrase).map {
                PhrasePattern(slot: .spotifyVolumePhrase, text: $0, similar: UserDefaults.standard.object(forKey: "similarPhrases") as? Bool ?? true, dictionaries: dictionaries)
            }
            // The installed parser and saved settings only: no model, capture,
            // Apple Event, receipt, cue or playback action. — GPT-6.1 Sol
            var detector = SpotifyCommandVolumePhrase()
            detector.audio(level: 0.2, seconds: 0.1, at: 0)
            detector.update(arguments[1], at: 1, timings: nil); detector.endUtterance()
            let commands = detector.poll(at: 1, prefixes: prefixes)
            let report: [String: Any] = ["volumes": commands.compactMap { command -> Int? in if case .percent(let value) = command.value { return value }; return nil },
                "relativeChanges": commands.compactMap { command -> Int? in if case .relative(let value) = command.value { return value }; return nil },
                "repeatEnabled": CommandRepetition.enabled(PhraseSlot.spotifyVolumePhrase.rawValue),
                "title": PhraseSlot.spotifyVolumePhrase.settingsTitle]
            print(String(decoding: try! JSONSerialization.data(withJSONObject: report, options: .sortedKeys), as: UTF8.self))
            return
        }
        if arguments.count == 2, arguments[0] == "--check-youtube-volume-phrase" {
            // Parser and saved phrases only, like the Spotify check: no bridge request, Chrome,
            // receipt, cue or playback action. Lists the YouTube and Video volume rows. — Claude Opus 5.5
            let aliases = PhraseList.decode(UserDefaults.standard.object(forKey: PhraseList.defaultsKey))
            let configuration = PhraseConfiguration(rows: Dictionary(uniqueKeysWithValues: PhraseSlot.allCases.map {
                ($0, [$0.savedValue()] + (aliases[$0] ?? []))
            }))
            let dictionaries = PhraseDictionaries(savedByTrigger: UserDefaults.standard.object(forKey: "phraseDictionaries") as? [String: [String]] ?? [:], active: configuration)
            let phrases = configuration.phrases(for: .youtubeVolumePhrase)
            let prefixes = phrases.map {
                PhrasePattern(slot: .youtubeVolumePhrase, text: $0, similar: UserDefaults.standard.object(forKey: "similarPhrases") as? Bool ?? true, dictionaries: dictionaries)
            }
            var detector = VolumeCommandPhrase()
            detector.audio(level: 0.2, seconds: 0.1, at: 0)
            detector.update(arguments[1], at: 1, timings: nil); detector.endUtterance()
            let commands = detector.poll(at: 1, prefixes: prefixes)
            let report: [String: Any] = ["volumes": commands.compactMap { command -> Int? in command.value.isRelative ? nil : command.value.amount },
                "relativeChanges": commands.compactMap { command -> Int? in command.value.isRelative ? command.value.amount : nil },
                "phrases": phrases, "title": PhraseSlot.youtubeVolumePhrase.settingsTitle]
            print(String(decoding: try! JSONSerialization.data(withJSONObject: report, options: .sortedKeys), as: UTF8.self))
            return
        }
        if arguments.first == "--codex-chat-speed" {
            guard arguments.count == 3, let thread = UUID(uuidString: arguments[1]),
                  arguments[2] == "check" || CodexChatSpeed.Speed.allCases.contains(where: { $0.rawValue.lowercased() == arguments[2] })
            else { print("invalid"); exit(2) }
            let speed = CodexChatSpeed.Speed.allCases.first { $0.rawValue.lowercased() == arguments[2] }
            func emit(_ result: CodexChatSpeed.Result) -> Never {
                Diagnostics.shared.flush()
                print(String(decoding: try! JSONEncoder().encode(result), as: UTF8.self))
                exit(result.succeeded ? 0 : 1)
            }
            Task {
                if let speed { emit(await CodexVoiceSpeed.shared.existingChatSpeed(thread: thread, speed: speed)) }
                emit(await CodexVoiceSpeed.shared.observe(thread: thread))
            }
            // dispatchMain can run this on another pthread; AppKit then recurses.
            // Keep the actual main thread live. — GPT-6.1 Sol
            RunLoop.main.add(Port(), forMode: .default)
            RunLoop.main.run()
            exit(1)
        }
        if arguments.first == "--voice-command-receipt" {
            // The skill supplies the real session and input frame time. Only a live local call can
            // grant an exclusive fallback. A read-only check can still explain an already-ended call.
            guard arguments.count == 9, let thread = UUID(uuidString: arguments[1]),
                  let session = UUID(uuidString: arguments[2]), let frame = UUID(uuidString: arguments[3]),
                  let from = Double(arguments[4]), let through = Double(arguments[5]),
                  ["check", "claim"].contains(arguments[8]) else { print("invalid"); exit(2) }
            let action = arguments[6], supplied = arguments[7]
            let supported = Set(PhraseSlot.allCases.map(\.rawValue) + VoiceAudioAction.allCases.map(\.rawValue) + ["app", "speakerOutput"])
            // OI-178/OI-186: Zoom in/out receipts carry no value for a step or count, and “N%” for a
            // percentage (ZoomRequest.receiptTarget), so either form is valid there. — Claude Opus 5.5
            let optionalValue = [PhraseSlot.zoomInPhrase.rawValue, PhraseSlot.zoomOutPhrase.rawValue].contains(action)
            guard supported.contains(action), supplied.count <= 160,
                  optionalValue || (action == "app" || action == "speakerOutput" || [PhraseSlot.spotifyVolumePhrase.rawValue, PhraseSlot.outputVolumePhrase.rawValue, PhraseSlot.youtubeVolumePhrase.rawValue, PhraseSlot.setSpeedPhrase.rawValue, PhraseSlot.setZoomPhrase.rawValue, PhraseSlot.lightBrightnessPhrase.rawValue, PhraseSlot.lightColourPhrase.rawValue].contains(action)) == !supplied.isEmpty else { print("invalid"); exit(2) }
            let target: String
            switch action {
            case "app": target = AppNameSpellings(saved: UserDefaults.standard.object(forKey: AppNameSpellings.defaultsKey)).commandTarget(supplied)
            case "speakerOutput":
                // A plural name (“Headsets”) resolves only under the switches recognition uses for
                // it: Switch audio's Plurals choice and alternate spellings. — Claude Opus 5.5
                let plurals = CommandPlurals.load().isEnabled(.speakerOutput)
                    && (UserDefaults.standard.object(forKey: "similarPhrases") as? Bool ?? true)
                guard let output = SpeakerOutputSettings.load().receiptTarget(supplied, plurals: plurals) else { print("unknownSpeaker"); return }
                target = output
            case PhraseSlot.spotifyVolumePhrase.rawValue:
                guard ["normal", "lowered"].contains(supplied) || VolumeAdjustment.receipt(supplied) != nil else { print("invalid"); exit(2) }
                target = supplied
            case PhraseSlot.outputVolumePhrase.rawValue:
                if let value = VolumeAdjustment.receipt(supplied) { target = value.receiptTarget }
                // Preserve the old absolute receipt normalization (for example 010 → 10).
                else if let volume = Int(supplied), (0...100).contains(volume) { target = String(volume) }
                else { print("invalid"); exit(2) }
            case PhraseSlot.lightBrightnessPhrase.rawValue, PhraseSlot.lightColourPhrase.rawValue:
                guard let slot = PhraseSlot(rawValue: action), HueChange.fromReceipt(supplied, slot: slot) != nil else { print("invalid"); exit(2) }
                target = supplied
            case PhraseSlot.youtubeVolumePhrase.rawValue:
                // Same receipt rules as Output volume, including relative:±N. — Claude Opus 5.5
                guard let value = VolumeAdjustment.receipt(supplied) else { print("invalid"); exit(2) }
                target = value.receiptTarget
            case PhraseSlot.setSpeedPhrase.rawValue:
                guard let speed = CodexSpeed.allCases.first(where: { $0.relayValue == supplied.lowercased() }) else { print("invalid"); exit(2) }
                target = speed.relayValue
            case PhraseSlot.setZoomPhrase.rawValue:
                // OI-178/OI-186: H Chat records Set zoom's receipt as the heard amount with “%”
                // (ZoomRequest.receiptTarget, “150%”). Accept “150” or “150%” and compare that same
                // form; anything else is not a Set zoom amount. — Claude Opus 5.5
                let digits = supplied.hasSuffix("%") ? String(supplied.dropLast()) : supplied
                guard let percent = Int(digits), percent > 0 else { print("invalid"); exit(2) }
                target = "\(percent)%"
            case PhraseSlot.zoomInPhrase.rawValue, PhraseSlot.zoomOutPhrase.rawValue:
                // Empty for a step or count; otherwise the same “N%” form as Set zoom.
                if supplied.isEmpty { target = "" }
                else {
                    let digits = supplied.hasSuffix("%") ? String(supplied.dropLast()) : supplied
                    guard let percent = Int(digits), percent > 0 else { print("invalid"); exit(2) }
                    target = "\(percent)%"
                }
            default: target = ""
            }
            let callKey = thread.uuidString.lowercased() + ":" + session.uuidString.lowercased()
            let claim = arguments[8] == "claim"
            // OI-187: a combined Chat request can be partly applied while its receipt is missing or
            // failed. Only H Chat's own read-first owner may act on it, so a claim is answered as
            // a check and never grants a fallback. Spoken mic is directional too (8 December 2026):
            // a fallback toggle could invert it, so it gets the same answer. — Claude Opus 5.5
            let fallbackAllowed = claim && VoiceAudioPhrase(rawValue: action)?.direction == nil
            if claim {
                let current = VoicePeerControl.localStatus()
                guard current.status == .active, current.call?.thread == thread, current.call?.session == session
                else { print("inactiveOrUnknown"); return }
            }
            do {
                print(try SpokenCommandJournal.shared.decide(action: action, target: target, session: callKey,
                    frame: frame, from: from, through: through, allowFallback: fallbackAllowed))
            } catch { print("journalUnavailable"); exit(1) }
            return
        }
        if arguments == ["--browser-rewind-status"] || arguments == ["--browser-custom-rewind-status"] {
            Task { @MainActor in
                let bridge = VideoBridge()
                bridge.probeRewind(custom: arguments == ["--browser-custom-rewind-status"]) { supported in
                    withExtendedLifetime(bridge) { print(supported ? "supported" : "unavailable") }
                    exit(supported ? 0 : 1)
                }
            }
            RunLoop.main.run()
            return
        }
        if arguments.count == 2, arguments[0] == "--browser-video", let requested = VideoCommand(rawValue: arguments[1]) {
            let command = requested.resolved(rewindSeconds: VideoCommand.rewindSeconds())
            Task { @MainActor in
                let bridge = VideoBridge()
                bridge.sendIfAvailable(command) { outcome in
                    withExtendedLifetime(bridge) { print(outcome.diagnostic) }
                    exit(outcome.confirms(command) ? 0 : 1)
                }
            }
            RunLoop.main.run()
            return
        }
        if arguments == ["--show-current-voice"] {
            Task { @MainActor in
                let result = await ShowVoiceCommand.perform()
                print(result.message)
                // R6: success means macOS accepted the link and Codex is in front (Sent) or the chat
                // was positively shown (Confirmed); a possible send without that is a failure exit,
                // and the message says which. — Claude Opus 5.5
                exit(result.accepted ? 0 : 1)
            }
            RunLoop.main.run()
            return
        }
        if let receipt = VoicePeerMailbox.command(arguments) {
            let data = try! JSONEncoder().encode(receipt)
            print(VoicePeerReceipt.wirePrefix + String(decoding: data, as: UTF8.self))
            return
        }
        if CommandLine.arguments.contains("--consume-startup-speech") {
            // The Voice skill's file handoff must exit before app startup,
            // instance ownership, microphone capture or native Voice control.
            let arguments = CommandLine.arguments
            func value(_ flag: String) -> String? {
                guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
                return arguments[index + 1]
            }
            guard let seconds = value("--voice-created-at").flatMap(Double.init), seconds.isFinite, seconds > 0,
                  let threadID = value("--voice-thread-id").flatMap(UUID.init(uuidString:)) else {
                print("{\"status\":\"invalid_arguments\"}"); exit(2)
            }
            do {
                let result = try StartupSpeechFile(onEvent: {
                    Diagnostics.shared.record($0.name, numbers: $0.numbers, info: $0.info)
                }).consume(voiceCreatedAt: Date(timeIntervalSince1970: seconds), threadID: threadID, validateReusedCall: { binding in
                    let current = VoicePeerControl.localStatus()
                    return current.status == .active && current.call?.thread == binding.thread
                        && current.call?.session == binding.session && current.call?.pid == binding.pid
                        && current.startedAtMilliseconds == binding.startedAtMilliseconds
                })
                Diagnostics.shared.flush()
                print(String(decoding: try JSONEncoder().encode(result), as: UTF8.self)); exit(0)
            } catch {
                Diagnostics.shared.failure("voice.startup_speech.consume_failed", error)
                Diagnostics.shared.flush()
                let failure = error as NSError
                let status = failure.domain == NSPOSIXErrorDomain && failure.code == Int(EWOULDBLOCK) ? "busy" : "unavailable"
                print("{\"status\":\"\(status)\"}"); exit(1)
            }
        }
        if arguments.count == 2, arguments[0] == "--import-speech-models" {
            // For an installer, before it replaces an older H Chat whose bundle still has
            // every model: copies (never moves) the pinned files from the named LocalSpeech
            // folder into this H Chat's model cache, hashing each copy. No capture, network,
            // UI or instance lock; the bundled default is skipped. — Claude Opus 5.5
            guard let store = SpeechModelStore.live else { print("{\"status\":\"catalog_unavailable\"}"); exit(2) }
            let source = URL(fileURLWithPath: arguments[1], isDirectory: true)
            var report: [String: String] = [:], rejected = false
            for id in store.catalog.assets.keys.sorted() where !store.catalog.bundled.contains(id) {
                do { report[id] = try store.importModel(id, from: source).rawValue }
                catch { report[id] = "rejected"; rejected = true; fputs("\(id): \(error.localizedDescription)\n", stderr) }
            }
            store.removeAbandonedItems()
            print(String(decoding: try! JSONSerialization.data(withJSONObject: report, options: .sortedKeys), as: UTF8.self))
            exit(rejected ? 1 : 0)
        }
        if CommandLine.arguments.contains("--preview-speech-models") {
            // Fixture states only: no GateModel, model store, download, capture or saved preferences.
            SpeechModelsPreviewApp.main(); return
        }
        if CommandLine.arguments.contains("--preview-speaker-settings") {
            SpeakerOutputPreviewApp.main(); return // Isolated editor: no listening, routing or saved preferences.
        }
        if CommandLine.arguments.contains("--preview-microphone-priority") {
            // Listed devices and a temporary preferences domain: no CoreAudio listener, capture or route change. — Claude Opus 5.5
            MicrophonePriorityPreviewApp.main(); return
        }
        ModelHub.offlineMode = true
        if CommandLine.arguments.contains("--preview-phrase-highlights") || Bundle.main.object(forInfoDictionaryKey: "HelloChatPhrasePreview") as? Bool == true {
            // Shared view only: no GateModel, capture, archive, Voice or sound.
            PhraseHighlightPreviewApp.main(); return
        }
        if CommandLine.arguments.contains("--check-phrase-variants") {
            // Actual compiled matcher, text only. Never dispatch Voice, capture
            // a microphone, save a transcript or play a command sample.
            var off = PhraseMatcher(), on = PhraseMatcher()
            let wakes = off.consume("as well chat", wake: "Hello Chat", sleep: "Bye Chat", similar: true) == .wake
            let safeEnd = on.consume("as well chat", wake: "", sleep: "Bye Chat", similar: true) == nil
            var context = StandaloneWake()
            context.audio(level: 0.2, seconds: 0.1)
            context.update("I said hello chat", at: 1)
            context.audio(level: 0, seconds: 0.8)
            let mentionIgnored = !context.poll(at: 2, phrase: "Hello Chat", similar: true)
            let ordinarySpeechIgnored = PhraseMatcher.matches(in: PhraseMatcher.words("it's too high at low speed"),
                phrase: "Hello Chat", similar: true).isEmpty
            let safeNamesIgnored = ["B Chat", "be chat", "bee chat", "H Chat", "UI Chat", "U I C H A T"].allSatisfy { text in
                var matcher = PhraseMatcher()
                return matcher.consume(text, wake: "Hello Chat", sleep: "Bye Chat", similar: true) == nil
            }
            var endContext = StandaloneWake()
            endContext.audio(level: 0.2, seconds: 0.1)
            endContext.update("I said bye chat", at: 1)
            let endMentionIgnored = !endContext.pollEnd(at: 1, phrase: "Bye Chat", similar: true)
            endContext.resetContext()
            endContext.update("Bye Chat", at: 2)
            endContext.audio(level: 0, seconds: StandaloneWake.commandPauseSeconds)
            let directEndAccepted = endContext.pollEnd(at: 2, phrase: "Bye Chat", similar: true)
            let variants = PhraseMatcher.defaultVariantCounts
            let report: [String: Any] = ["wakeSpellings": variants.wake, "endSpellings": variants.end,
                "weakWakeSpellings": variants.weakWake, "screenshotWakes": wakes,
                "screenshotCannotEnd": safeEnd, "mentionIgnored": mentionIgnored,
                "ordinarySpeechIgnored": ordinarySpeechIgnored, "safeNamesIgnored": safeNamesIgnored,
                "endMentionIgnored": endMentionIgnored, "directEndAccepted": directEndAccepted]
            let data = try! JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
            print(String(decoding: data, as: UTF8.self))
            exit(wakes && safeEnd && mentionIgnored && ordinarySpeechIgnored && safeNamesIgnored && endMentionIgnored && directEndAccepted ? 0 : 1)
        }
        let selectedModel: SpeechModel
        if let index = CommandLine.arguments.firstIndex(of: "--model") {
            guard index + 1 < CommandLine.arguments.count,
                  let model = SpeechModel(rawValue: CommandLine.arguments[index + 1]) else {
                fputs("Unknown speech model.\n", stderr); exit(2)
            }
            selectedModel = model
        } else { selectedModel = .defaultModel }
        let customRecording = CommandLine.arguments.firstIndex(of: "--check-custom-recording")
        let customDispatch = CommandLine.arguments.firstIndex(of: "--check-custom-dispatch-recording")
        if let index = customDispatch ?? customRecording ?? CommandLine.arguments.firstIndex(of: "--check-recording") ?? CommandLine.arguments.firstIndex(of: "--check-standalone-recording") ?? CommandLine.arguments.firstIndex(of: "--check-startup-recording") {
            guard index + 1 < CommandLine.arguments.count else { exit(2) }
            let url = URL(fileURLWithPath: CommandLine.arguments[index + 1])
            Task { @MainActor in
                let startup = CommandLine.arguments.contains("--check-startup-recording")
                let customPhrases: CustomScriptPhrases?
                do {
                    if customDispatch != nil {
                        // Always use an inert process. A recording must never run commands from the user's file.
                        let args = CommandLine.arguments
                        let phrases = args.indices.dropLast().filter { args[$0] == "--fixture-phrase" }.map { args[$0 + 1] }
                        let fixture = CustomScriptPhrases.Command(name: "Fixture", phrases: phrases,
                                                                  executable: "/usr/bin/true", arguments: nil, workingDirectory: nil)
                        customPhrases = try CustomScriptPhrases(entries: [fixture])
                    } else {
                        customPhrases = customRecording == nil ? nil : try CustomScriptPhrases.load()
                    }
                }
                catch { fputs("Couldn't load custom phrases.\n", stderr); exit(2) }
                let result = await SpeechCheck().run(url: url, model: selectedModel, standalone: CommandLine.arguments.contains("--check-standalone-recording"), captureStartup: startup, customPhrases: customPhrases, runFixture: customDispatch != nil)
                var report: [String: Any] = ["model": selectedModel.rawValue, "text": result.text, "segments": result.segments, "detections": result.detections,
                    "gaps": result.gaps, "resets": result.resets, "utteranceEnds": result.utteranceEnds,
                    "startupSpeech": result.startupSpeech, "startupReady": result.startupReady, "startupAtVoiceOpen": result.startupAtVoiceOpen,
                    "startupBoundary": result.startupBoundary,
                    "cpuSeconds": result.cpuSeconds, "audioSeconds": result.audioSeconds,
                    "memoryMB": ResourceUsage.footprintMB(), "anePlanShare": selectedModel.neuralPlacementKnown ? result.neuralShare as Any : NSNull()]
                if customDispatch != nil {
                    report["word_spans"] = result.fixtureWordSpans
                    report["highlighted"] = result.fixtureHighlights
                }
                if let data = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]) { print(String(decoding: data, as: UTF8.self)) }
                if customDispatch != nil {
                    exit(result.detections.contains { ($0["exit_status"] as? Int) == 0 } ? 0 : 1)
                }
                if customRecording != nil { exit(result.detections.isEmpty ? 1 : 0) }
                exit(startup ? (result.startupReady && !result.startupSpeech.isEmpty ? 0 : 1) : (result.commands.isEmpty ? 1 : 0))
            }
            RunLoop.main.run(); return
        }
        if CommandLine.arguments.contains("--check-capture-lifecycle") {
            // Real selected-input capture only: no transcript, archive, Voice,
            // playback, global input-device changes or keyboard events.
            Task { @MainActor in
                var listener: SpeechListener? = SpeechListener(diagnostics: nil)
                weak var released = listener
                let inputs = MicrophoneInputs()
                listener?.model = selectedModel
                listener?.inputDevice = {
                    guard let input = inputs.selected else { throw BridgeError.message("Selected microphone is unavailable.") }
                    return input.id
                }
                var passed = true
                for iteration in 1...6 {
                    do {
                        try await listener!.start()
                        try await Task.sleep(nanoseconds: 2_000_000_000)
                        let seconds = listener!.resultAudioSeconds
                        listener!.stop(); await listener!.waitUntilStopped()
                        let ok = seconds >= 0.5
                        passed = passed && ok
                        let row: [String: Any] = ["iteration": iteration, "passed": ok, "audioSeconds": seconds,
                            "memoryMB": ResourceUsage.footprintMB(), "neuralMemoryMB": ResourceUsage.neuralFootprintMB()]
                        let data = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
                        print(String(decoding: data, as: UTF8.self)); fflush(stdout)
                    } catch {
                        listener!.stop(); await listener!.waitUntilStopped()
                        let failure = error as NSError
                        print("capture_failed domain=\(failure.domain) code=\(failure.code)")
                        passed = false; break
                    }
                }
                listener = nil
                await Task.yield()
                let deallocated = released == nil
                print("listener_deallocated=\(deallocated)")
                exit(passed && deallocated ? 0 : 1)
            }
            RunLoop.main.run(); return
        }
        if CommandLine.arguments.contains("--stress-speech") {
            Task { @MainActor in
                let args = CommandLine.arguments
                let count = args.firstIndex(of: "--iterations").flatMap { $0 + 1 < args.count ? Int(args[$0 + 1]) : nil } ?? 10
                guard (1...100).contains(count),
                      let positive = Bundle.main.url(forResource: "SpeechCheck", withExtension: "wav"),
                      let negative = Bundle.main.url(forResource: "SpeechNegative", withExtension: "wav") else { exit(2) }
                var passed = true
                for iteration in 1...count {
                    let good = await SpeechCheck().run(url: positive, recoverBeforeAudio: iteration % 3 == 0, model: selectedModel)
                    let other = await SpeechCheck().run(url: negative, model: selectedModel)
                    let ok = good.commands == [.wake, .sleep] && other.commands.isEmpty && PhraseMatcher.words(other.text).contains("weather")
                        && good.gaps == 0 && other.gaps == 0 && good.detections.allSatisfy { $0["after_flush"] as? Bool == false }
                    passed = passed && ok
                    let report: [String: Any] = ["model": selectedModel.rawValue, "iteration": iteration, "passed": ok, "detections": good.detections,
                        "negativeCommands": other.commands.count, "memoryMB": ResourceUsage.footprintMB(), "neuralMemoryMB": ResourceUsage.neuralFootprintMB(),
                        "gaps": good.gaps + other.gaps, "resets": good.resets + other.resets,
                        "cpuSeconds": good.cpuSeconds + other.cpuSeconds, "audioSeconds": good.audioSeconds + other.audioSeconds,
                        "anePlanShare": selectedModel.neuralPlacementKnown ? good.neuralShare as Any : NSNull(), "pipeline": "production SpeechListener file input; no microphone, playback or Voice call"]
                    if let data = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]) { print(String(decoding: data, as: UTF8.self)); fflush(stdout) }
                }
                exit(passed ? 0 : 1)
            }
            RunLoop.main.run(); return
        }
        if CommandLine.arguments.contains("--check-speech") || CommandLine.arguments.contains("--check-audio-recovery") {
            Task { @MainActor in
                guard let positiveURL = Bundle.main.url(forResource: "SpeechCheck", withExtension: "wav"),
                      let negativeURL = Bundle.main.url(forResource: "SpeechNegative", withExtension: "wav") else { exit(2) }
                let recovery = CommandLine.arguments.contains("--check-audio-recovery")
                let positive = await SpeechCheck().run(url: positiveURL, recoverBeforeAudio: recovery, model: selectedModel)
                let negative = await SpeechCheck().run(url: negativeURL, recoverBeforeAudio: recovery, model: selectedModel)
                let passed = positive.commands == [.wake, .sleep] && negative.commands.isEmpty && PhraseMatcher.words(negative.text).contains("weather")
                let report: [String: Any] = ["model": selectedModel.rawValue, "passed": passed, "positive": positive.text, "negative": negative.text,
                    "wakeDetected": positive.commands.contains(.wake), "endDetected": positive.commands.contains(.sleep),
                    "negativeCommands": negative.commands.count, "estimatedEncoderANEShare": selectedModel.neuralPlacementKnown ? positive.neuralShare as Any : NSNull(),
                    "recognitionProcessCPUSeconds": positive.cpuSeconds + negative.cpuSeconds,
                    "audioSeconds": positive.audioSeconds + negative.audioSeconds, "audioGapRecoveryChecked": recovery]
                if let json = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]) { print(String(decoding: json, as: UTF8.self)) }
                exit(passed ? 0 : 1)
            }
            RunLoop.main.run()
            return
        }
        if CommandLine.arguments.contains("--check-meter-isolation") {
            Task { @MainActor in
                let model = GateModel(enableSpotifyControl: false)
                var wholeWindowUpdates = 0
                let observation = model.objectWillChange.sink { wholeWindowUpdates += 1 }
                for index in 0..<100 {
                    let time = Double(index) / 10
                    model.meter.show(.init(rmsAmplitude: 0.1, peakAmplitude: 0.2, capturedAt: time), now: time)
                }
                model.meter.reset()
                model.meter.show(.init(rmsAmplitude: 0.125, peakAmplitude: 0.25, capturedAt: 20), now: 20)
                let accurate = abs((model.meter.display.rmsDBFS ?? 0) - 20 * log10(0.125)) < 0.001
                model.meter.show(.init(rmsAmplitude: 0.01, peakAmplitude: 0.02, capturedAt: 20.1), now: 20.1)
                let releasing = model.meter.display.shownDBFS > -40
                model.meter.show(.silence(at: 20.2), now: 20.2)
                let silent = model.meter.display.rmsDBFS == -.infinity && model.meter.display.shownDBFS == MicrophoneMeterScale.minimumDBFS
                model.meter.show(.init(rmsAmplitude: 0.5, peakAmplitude: 1, capturedAt: 21), now: 21)
                let clipped = model.meter.display.clipping
                model.meter.reset()
                withExtendedLifetime(observation) {}
                print("100 meter updates; \(wholeWindowUpdates) whole-window updates")
                exit(wholeWindowUpdates == 0 && accurate && releasing && silent && clipped && model.meter.display == .init() ? 0 : 1)
            }
            RunLoop.main.run()
            return
        }
        if CommandLine.arguments.contains("--check-agent-flow") {
            Task { @MainActor in
                let monitor = AgentFlowRecordingMonitor()
                print("{\"phrasesPaused\":false,\"recordingOrUnknown\":\(monitor.recordingOrUnknown)}")
                exit(0)
            }
            RunLoop.main.run(); return
        }
        if CommandLine.arguments.contains("--check-voice-controls") || CommandLine.arguments.contains("--check-end-controls") || CommandLine.arguments.contains("--check-output-controls") {
            // Read-only diagnostic: never activates Codex or sends a shortcut.
            for depth in [32, 96] {
                let state = VoiceBridge.snapshot(maximumDepth: depth, requireEnd: CommandLine.arguments.contains("--check-end-controls"), readOutput: CommandLine.arguments.contains("--check-output-controls"))
                var info = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(state))) as? [String: Any] ?? [:]
                info["maximumDepth"] = depth
                if let json = try? JSONSerialization.data(withJSONObject: info, options: .sortedKeys) { print(String(decoding: json, as: UTF8.self)) }
            }
            return
        }
        if CommandLine.arguments.contains("--status") {
            let state = VoiceBridge.snapshot(readMicrophone: false)
            var info = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(state))) as? [String: Any] ?? [:]
            let savedModel = SpeechModel.saved()
            info["recognition"] = savedModel.title
            // A saved model that isn't downloaded keeps its preference; listening uses the default.
            info["recognitionInUse"] = (savedModel == .appleLocal || savedModel.directory != nil ? savedModel : .defaultModel).title
            info["neuralEngineAvailable"] = MLComputeDevice.allComputeDevices.contains { if case .neuralEngine = $0 { return true }; return false }
            info["microphonePermission"] = AVCaptureDevice.authorizationStatus(for: .audio).rawValue
            info["postEventAllowed"] = CGPreflightPostEventAccess()
            if let json = try? JSONSerialization.data(withJSONObject: info, options: .sortedKeys) { print(String(decoding: json, as: UTF8.self)) }
            return
        }
        if CommandLine.arguments.contains("--check-spotify-volume") {
            // Metadata-only diagnostic, before ordinary startup. No volume,
            // playback, microphone, shortcut or permission-prompt side effects.
            do {
                let volume = try SpotifyVolumeControl.read()
                let report: [String: Any] = ["running": volume != nil, "volume": volume as Any? ?? NSNull()]
                print(String(decoding: try JSONSerialization.data(withJSONObject: report, options: .sortedKeys), as: UTF8.self))
            } catch SpotifyControlError.permissionRequired { print("{\"permissionRequired\":true}") }
            catch { print("{\"unavailable\":true}") }
            return
        }
        if StartupOwnership.handoffIfNeeded() { return }
        do {
            let url = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/Hey Chat/instance.lock")
            let instance = try AppInstanceLock(url: url)
            guard instance.acquired else { return }
            try AppPaths.migrateLegacyData()
            AppPaths.removeRetiredPreferences()
            // Refresh an owned installation. A missing skill is a Home choice.
            // A user-managed collision must not prevent listening or change it.
            do {
                if StartupSpeechSkillInstaller.bundledState() == .update {
                    let result = try StartupSpeechSkillInstaller.installBundled()
                    Diagnostics.shared.record("voice.startup_skill.install", info: ["result": result.rawValue])
                }
            } catch { Diagnostics.shared.failure("voice.startup_skill.install_failed", error) }
            let development = Bundle.main.object(forInfoDictionaryKey: "HChatDevelopmentTiming") as? Bool == true
            let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
            Diagnostics.shared.startDevelopmentTiming(build: development ? build : nil)
            withExtendedLifetime(instance) { HelloChatApp.main() }
        } catch {
            fputs("Could not acquire HelloChat instance lock: \(error)\n", stderr)
        }
    }
}

@MainActor final class InterfaceZoom: ObservableObject {
    @Published private(set) var scale: Double = min(1.8, max(0.8, UserDefaults.standard.object(forKey: "interfaceZoom") as? Double ?? 1)) {
        didSet { UserDefaults.standard.set(scale, forKey: "interfaceZoom") }
    }
    var canIncrease: Bool { scale < 1.8 }
    var canDecrease: Bool { scale > 0.8 }
    var increaseHelp: String { canIncrease ? "Make the app’s text larger." : "Text is already at its largest size." }
    var decreaseHelp: String { canDecrease ? "Make the app’s text smaller." : "Text is already at its smallest size." }
    static let resetHelp = "Reset text size to 100%."
    func increase() { scale = min(1.8, (scale * 10 + 1).rounded() / 10) }
    func decrease() { scale = max(0.8, (scale * 10 - 1).rounded() / 10) }
    func reset() { scale = 1 }
}

// One bundle-backed version for the header and Settings; no separate UI value.
enum AppVersion {
    static var windowTitle: String { "Hey Mac · \(display)" }
    static let settingsTitle = "Hey Mac Settings"
    static var display: String {
        let info = Bundle.main.infoDictionary ?? [:]
        return "\(info["CFBundleShortVersionString"] as? String ?? "?") (build \(info["CFBundleVersion"] as? String ?? "?"))"
    }
}

struct HelloChatApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model: GateModel
    @StateObject private var zoom: InterfaceZoom
    @StateObject private var updater: AppUpdater
    private let agentControl: HAgentControl
    private let initialHomeFrame: String?
    init() {
        // "Last updated": confirm any install handover before a window can show it.
        // One small file read; nothing here waits on the installer. — Claude Opus 5.5
        _ = InstalledBuildRecord.atLaunch
        initialHomeFrame = UserDefaults.standard.string(forKey: "NSWindow Frame main")
        let model = GateModel()
        model.applyTheme()
        model.connectMicLight()
        Task { await model.speechModels.checkInstalledAppleSpeech() }
        let zoom = InterfaceZoom()
        let updater = AppUpdater()
        _model = StateObject(wrappedValue: model)
        _zoom = StateObject(wrappedValue: zoom)
        _updater = StateObject(wrappedValue: updater)
        agentControl = HAgentControl(model, zoom: zoom, updater: updater)
        agentControl.start()
        // Tooltips stay visible while Ethan reads H Chat beside another active app. — Claude Opus 5.5
        InactiveWindowToolTips.install()
        HChatShortcutActions.handler = { [weak model] action in
            guard let model else { throw HChatShortcutError.unavailable }
            return try await model.performShortcut(action)
        }
    }
    var body: some Scene {
        Window(AppVersion.windowTitle, id: "main") {
            MainView(model: model, zoom: zoom, updater: updater)
                .modifier(HControlWindow(control: agentControl))
                .background(InitialWindowPlacement(savedFrameName: "main", initialSavedFrame: initialHomeFrame, windowFound: model.phraseWindow.attach))
                .onAppear {
                    delegate.model = model
                    delegate.updater = updater
                    model.initializeListening()
                    updater.start(model: model, prepareToQuit: { await delegate.prepareForUpdate() },
                                  restoreAfterAbort: { await delegate.restoreAfterFailedUpdate() })
                }
        }
        .defaultSize(width: 474, height: 630)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…", systemImage: "arrow.clockwise") { updater.checkForUpdates() }.disabled(!updater.canCheck)
                    .help(updater.checkHelp)
            }
            CommandGroup(replacing: .appSettings) {
                OpenSettingsButton().keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(replacing: .appTermination) {
                Button("Quit Hey Mac", systemImage: "power") { model.quit() }.keyboardShortcut("q")
                    .help(MenuView.quitHelp)
            }
            CommandGroup(after: .toolbar) {
                Divider()
                Button("Zoom In", systemImage: "plus.magnifyingglass") { zoom.increase() }
                    .keyboardShortcut("+", modifiers: .command).disabled(!zoom.canIncrease)
                    .help(zoom.increaseHelp)
                Button("Zoom Out", systemImage: "minus.magnifyingglass") { zoom.decrease() }
                    .keyboardShortcut("-", modifiers: .command).disabled(!zoom.canDecrease)
                    .help(zoom.decreaseHelp)
                Button("Actual Size", systemImage: "arrow.counterclockwise") { zoom.reset() }.keyboardShortcut("0", modifiers: .command)
                    .help(InterfaceZoom.resetHelp)
            }
            CommandGroup(replacing: .help) {
                Link("Hey Mac Help", destination: URL(string: "https://ethansk.github.io/hey-mac/#setup")!)
                    .help("Open the setup guide in your browser.")
                Link("Report an Issue", destination: URL(string: "https://github.com/EthanSK/hey-mac/issues")!)
                    .help("Open GitHub to look for a known issue or report a new one.")
            }
        }
        Window(VideoSpeechMonitor.title, id: VideoSpeechMonitor.windowID) {
            VideoSpeechChart(model: model, monitor: model.videoMonitor)
                .modifier(SettingsPalette())
                .background(InitialWindowPlacement())
        }
        .defaultSize(width: 580, height: 430)
        .windowResizability(.contentMinSize)
        .restorationBehavior(.disabled)
        Window(AppVersion.settingsTitle, id: "settings") {
            SettingsView(model: model, zoom: zoom, updater: updater)
                .modifier(SettingsPalette())
                .modifier(HChatHeaderBar(title: AppVersion.settingsTitle))
                .modifier(SettingsArtwork(motion: model.artwork))
                .ignoresSafeArea(.container, edges: .top)
                .modifier(HControlWindow(control: agentControl))
                .background(InitialWindowPlacement())
        }
        .defaultSize(width: 560, height: 660)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        MenuBarExtra {
            MenuView(model: model).modifier(HControlWindow(control: agentControl))
        } label: {
            MenuBarIcon(enabled: model.enabled)
        }
    }
}

private struct HControlWindow: ViewModifier {
    @Environment(\.openWindow) var openWindow
    let control: HAgentControl

    func body(content: Content) -> some View {
        content.onAppear {
            let open = openWindow
            let show: (String) -> Void = { id in
                open(id: id); NSApp.activate(ignoringOtherApps: true)
            }
            control.openWindow = show
            control.model.openHome = { show("main") }
        }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: GateModel?
    weak var updater: AppUpdater?
    private var terminating = false
    private var readyToTerminate = false
    // Sparkle's first termination request must be accepted. Finish the same
    // call-preserving cleanup used by Quit before invoking its install handler.
    func prepareForUpdate() async -> Bool {
        if readyToTerminate { return true }
        guard !terminating else { return false }
        terminating = true
        let ready = await model?.prepareToQuit(preservingSpotify: true) ?? true
        readyToTerminate = ready
        if !ready { terminating = false }
        return ready
    }
    func restoreAfterFailedUpdate() async {
        readyToTerminate = false; terminating = false
        await model?.restoreAfterFailedUpdate()
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if readyToTerminate { return .terminateNow }
        guard let model else { return .terminateNow }
        guard !terminating else { return .terminateCancel }
        terminating = true
        Task {
            let ready = await model.prepareToQuit()
            if ready {
                readyToTerminate = true
                // Return from the current Swift actor job before asking AppKit
                // again. terminateLater's nested event loop can otherwise hold
                // that actor job while the cleanup Task waits for its executor.
                DispatchQueue.main.async { sender.terminate(nil) }
            } else { terminating = false }
        }
        return .terminateCancel
    }
    // "Last updated": only an exit that hands over to an installer leaves a note: an
    // admitted local warm Quit, or a Sparkle install that Sparkle reported as going ahead
    // or set to install on quit (AppUpdater clears it on skip, early dismiss or a
    // cancelled authorization). A local warm install wins over a waiting Sparkle build,
    // because it replaces the app now. If a note turns out wrong, the next launch drops
    // it unless a new app folder with exactly that newer build arrived within the same
    // proven minute. — Claude Opus 5.5
    func applicationWillTerminate(_ notification: Notification) {
        if model?.quittingForLocalUpdate == true {
            InstalledBuildRecord.noteHandover(method: .localWarm, expectedBuild: model?.localUpdateTargetBuild,
                                              expectedVersion: model?.localUpdateTargetVersion,
                                              expectedCodeHash: model?.localUpdateTargetCodeHash)
        } else if let build = updater?.expectedInstallBuild {
            InstalledBuildRecord.noteHandover(method: .sparkle, expectedBuild: build)
        }
    }
}

// Ethan's Legend uses the actual transcript colours and makes Trial matches
// visible without changing Last Command or playing a cue. — GPT-6.3 Astra
struct TranscriptLegend: View {
    let trials: [SentenceTrialHistory.Observation]
    private let rows: [(TranscriptHighlightStyle.Role, String, String)] = [
        (.heard, "Command", "Heard"),
        (.argument, "10 seconds", "Volume, duration, name or count"),
        (.sent, "Sent", "Sent without confirmation"),
        (.confirmed, "Confirmed", "Confirmed by the app"),
        (.skipped, "Skipped", "Deliberately skipped"),
        (.failed, "Couldn’t run", "Failed before sending")
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 9) {
                ForEach(rows.indices, id: \.self) { index in
                    let (role, title, explanation) = rows[index]
                    GridRow {
                        Text(title).bold().underline(role == .confirmed)
                            .foregroundStyle(role.color).padding(.horizontal, 3).background(role.background)
                            .overlay {
                                if role == .skipped {
                                    RoundedRectangle(cornerRadius: 3).strokeBorder(role.color, lineWidth: 1)
                                }
                            }
                        Text(explanation)
                    }
                }
            }
            if !trials.isEmpty {
                Divider()
                Text("Recent trial matches").font(.headline)
                ForEach(trials.indices.reversed().prefix(5), id: \.self) { index in
                    let observation = trials[index]
                    let command = HomeCommand.all.first { $0.id == observation.key }?.title
                        ?? NotificationReplyControl.allCases.first { $0.spellingKey == observation.key }?.rawValue.capitalized
                        ?? "Custom command"
                    HStack {
                        Text(observation.date, style: .time).foregroundStyle(.secondary)
                        Text("“\(observation.match.word)” \(observation.match.side.rawValue) \(command)")
                    }
                }
                Text("Trial matches don’t block commands.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14).frame(width: 360).fixedSize(horizontal: false, vertical: true).hchatSheet()
    }
}

// Keep the title and status together, moving the controls as one unit if needed. — GPT-6.3 Astra
struct LiveTranscriptionHeader<Controls: View>: View {
    @ObservedObject var bridge: VideoBridge
    @ViewBuilder let controls: () -> Controls

    var body: some View {
        TranscriptionHeading(playing: bridge.showsVideoPlaying, controls: controls)
    }
}

struct TranscriptionHeading<Controls: View>: View {
    let playing: Bool
    @ViewBuilder let controls: () -> Controls

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    private var accent: Color { HChatInk.accent(scheme, contrast) }

    // Ethan wants the heading to belong to the transcription area. The native
    // section owns one outline and clips the tint to its two top corners.
    static func fill(_ scheme: ColorScheme, _ contrast: ColorSchemeContrast) -> Color {
        if contrast == .increased { return scheme == .light ? .white : .black }
        return scheme == .light ? Color(red: 0.94, green: 0.95, blue: 1)
                                : Color(red: 0.15, green: 0.18, blue: 0.31)
    }

    private var title: some View {
        HStack(spacing: 7) {
            MenuBarIcon(enabled: true)
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background {
                    HChatArtwork { frame in
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(LinearGradient(colors: [frame.mix(HChatInk.cobalt), frame.mix(HChatInk.deep)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                    }
                }
                .accessibilityHidden(true)
            Text("Live transcription")
                .font(.system(.headline, design: .rounded)).foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("liveTranscriptionTitle")
            if playing {
                Label("Video playing", systemImage: "play.fill")
                    .font(.caption.weight(.medium))
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(accent)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(accent.opacity(contrast == .increased ? 0 : 0.08), in: Capsule())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Video playing")
                    .accessibilityIdentifier("videoPlayingBadge")
            }
        }
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                title.fixedSize()
                Spacer(minLength: 6)
                controls().fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                title
                HStack { Spacer(); controls() }
            }
        }
        .textCase(nil)
        .font(.system(.body, design: .rounded).weight(.medium))
        .tint(accent)
        .padding(.horizontal, 10).padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Self.fill(scheme, contrast))
        .overlay(alignment: .bottom) {
            Rectangle().fill(accent.opacity(contrast == .increased ? 1 : 0.14)).frame(height: 1)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

// Keep the title and native text view in one grouped Form row. Extend only
// the heading into the standard 10-point gutter. Text retains its own inset.
struct TranscriptionPanel<Heading: View, Transcript: View>: View {
    @ViewBuilder var heading: () -> Heading
    @ViewBuilder var transcript: () -> Transcript

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading()
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 12, topTrailingRadius: 12))
                .padding([.horizontal, .top], -10)
            transcript()
        }
    }
}

private struct SettingsArtwork: ViewModifier {
    let motion: HChatMotion
    @State private var visible = false
    func body(content: Content) -> some View {
        content.environment(\.hchatMotion, visible ? motion : nil)
            .background(WindowRenderingVisibility(onChange: { visible = $0 }))
    }
}

enum ControlHelp {
    static let busy = "Wait for the current task to finish."
    static func listening(isOn: Bool) -> String {
        isOn ? "Stop listening for commands. This can also end the current Codex Voice call."
            : "Use the command microphone to listen for enabled phrases on this Mac."
    }
}

struct MainView: View {
    @ObservedObject var model: GateModel
    @ObservedObject var zoom: InterfaceZoom
    @ObservedObject var updater: AppUpdater
    @Environment(\.openWindow) private var openWindow
    @State private var editingMicrophonePriority = false
    @State private var speechModelDownload: SpeechModel?
    @State private var showingTranscriptLegend = false
    @State private var transcriptShowNewestRequest = 0
    @State private var homeRenderingVisible = true
    @State private var commandGroups = CommandGroupVisibility()
    @State private var startupSkill: StartupSpeechSkillInstaller.State = .available
    private var preparing: Bool { (model.busy && model.status == "Starting") || model.changingModel }
    var body: some View {
        GeometryReader { viewport in
            ScrollViewReader { scroll in
            Form {
                VoiceChatReuseExperimentBanner()
                VoiceStartupSkillRow(status: $startupSkill)
                Section {
                    TranscriptionPanel {
                        LiveTranscriptionHeader(bridge: model.videoBridge) {
                            Button { showingTranscriptLegend.toggle() } label: {
                                HStack(spacing: 4) { Text("Legend"); Image(systemName: "chevron.down").font(.caption) }
                            }
                            .buttonStyle(.borderless).accessibilityIdentifier("transcriptLegend")
                            .help("See what the colours and outlines in the transcript mean.")
                            .popover(isPresented: $showingTranscriptLegend) {
                                TranscriptLegend(trials: model.sentenceTrials.recent).foregroundStyle(Color.primary)
                            }
                            // Ethan, 3 December 2026: "the refresh button should reset it and scrol to
                            // bottom". Refresh first returns the transcript to its newest words, a view
                            // reset that leaves saved transcripts alone, then rechecks chat status as
                            // before. It stays enabled while a Voice action is busy so the view reset
                            // is always available; refreshVoice() already ignores that press. — Claude Opus 5.5
                            Button {
                                transcriptShowNewestRequest &+= 1
                                model.refreshVoice()
                            } label: {
                                Image(systemName: "arrow.clockwise")
                            }
                            .buttonStyle(.borderless).help("Show newest words and refresh chat status")
                            .accessibilityLabel("Show newest words and refresh chat status")
                            .accessibilityIdentifier("voiceRefreshButton")
                        }
                    } transcript: {
                        TranscriptPane(segments: model.transcript.isEmpty ? [] : [model.transcript], phrase: model.wakePhrase, endPhrase: model.sleepPhrase,
                                       similar: model.similarPhrases, enabled: model.enabled,
                                       viewportHeight: viewport.size.height, scale: zoom.scale,
                                       controlPhrases: model.controlPhrases, patterns: model.phrasePatterns,
                                       accepted: model.customTranscriptHighlights + model.commandOutcomeHighlights, commandPrefix: model.transcriptCommandPrefix,
                                       history: model.transcriptHistory, liveDocument: model.transcriptDocument,
                                       showNewestRequest: transcriptShowNewestRequest,
                                       renderingAllowed: homeRenderingVisible)
                    }
                    // One place for command outcomes. The model words each result; this row shows it
                    // as written, with any reason from the command, and links to the history.
                    LastCommandRow(message: model.lastCommandMessage, detail: model.lastCommandDetail,
                        spotifyPermission: model.lastCommandNeedsSpotifyPermission ? model.spotifyVolume : nil) { model.openCommandHistory() }
                }.id(GateModel.HomeSection.liveTranscription.rawValue)
                if updater.waitingToInstall {
                    Section {
                        Text("Update ready.")
                        Button("Restart to update", systemImage: "arrow.clockwise") { updater.restartToUpdate() }
                            .disabled(model.busy || model.checkingSpeech)
                            .help(model.busy || model.checkingSpeech ? ControlHelp.busy : "Restart Hey Mac to install the downloaded update.")
                    }
                }
                if let notice = model.shortcutNotice {
                    Section {
                        Label(notice, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange).textSelection(.enabled)
                            .accessibilityIdentifier("shortcutNotice")
                    }
                }
                if let error = model.error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red).textSelection(.enabled)
                            .accessibilityIdentifier("errorMessage")
                    }
                }
                Section {
                    HStack {
                        Toggle(isOn: Binding(get: { model.listeningToggleOn }, set: { _ in model.toggle() })) {
                        HStack(spacing: 6) {
                            Text("Listening enabled").fontWeight(.medium)
                            CommandInfoButton(title: "Listening enabled", detail: "When on, Hey Mac listens for the phrases below with the command microphone. Speech is recognized on this Mac.")
                        }
                    }.disabled(model.busy && !preparing && !model.enabled)
                        .accessibilityIdentifier("listeningToggle")
                        .help(model.busy && !preparing && !model.enabled ? ControlHelp.busy : ControlHelp.listening(isOn: model.listeningToggleOn))
                        ListeningSettingsButton(model: model)
                    }
                    ListeningOverrideNotice(model: model)
                    // Preserve Ethan's removal of redundant always-visible status/instruction rows.
                    // Explain only preparation, dock waiting or interrupted capture on Home.
                    if preparing || model.status.hasPrefix("Waiting") || model.status == "Needs attention"
                        || (model.enabled && !model.detectionRunning) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(model.status).accessibilityIdentifier("listeningStatus")
                            Text(model.detail).foregroundStyle(.secondary)
                                .accessibilityIdentifier("listeningDetail")
                        }
                    }
                    // Permission problems stop listening or commands, so they stay beside the toggle.
                    if !model.micAllowed {
                        if model.micPermissionDenied {
                            Link("Microphone settings…", destination: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
                                .accessibilityIdentifier("microphoneSettingsLink")
                                .help("Open System Settings to allow microphone access.")
                        } else {
                            Button("Allow Microphone", systemImage: "mic") { model.requestAudioPermissions() }
                                .help("Ask macOS for microphone access so Hey Mac can hear phrases.")
                        }
                    }
                    if !model.accessibilityAllowed {
                        Button("Accessibility settings…", systemImage: "accessibility") { model.requestAccessibilityPermission() }
                            .accessibilityIdentifier("accessibilitySettingsLink")
                            .help("Open System Settings to allow keyboard shortcuts and access to Voice controls.")
                        Text("Allow Hey Mac to send shortcuts and read Codex Voice controls.").foregroundStyle(.secondary)
                    }
                    // Ethan wants to change the microphone from the home page.
                    // Home owns the only microphone editor; Settings keeps advanced options.
                    // Ethan, 7 December 2026: “we shouldn't have a whole row for recommended
                    // microphone setup. That should just be like a star icon … under the command
                    // microphone icon”. Home passes the guide link into the row; the separate
                    // full-width Link row is gone. — Claude Opus 5.5
                    MicrophoneSettings(inputs: model.inputs, editingDisabled: model.commandEditor != nil,
                                       setupURL: MicrophoneSettings.recommendedSetupURL,
                                       readBattery: homeRenderingVisible) {
                        editingMicrophonePriority = true
                    }
                    NativeMeter(meter: model.meter, active: model.detectionRunning, starting: preparing,
                                renderingAllowed: homeRenderingVisible).equatable()
                    if InputNoiseReductionAvailability.isAvailable {
                InputNoiseReductionSettings(enabled: $model.inputNoiseReductionEnabled, state: model.inputNoiseReductionState, waiting: model.inputNoiseReductionWaiting)
            }
                    // The only speech model selector. Its gear opens Settings → Speech Models.
                    SpeechModelPicker(library: model.speechModels, selection: model.speechSelection,
                                      wordHintsEnabled: $model.wordHintsEnabled, english: $model.nemotronEnglish,
                                      includeOtherPhrases: $model.includeOtherPhrases, hintCount: model.wordHintCount,
                                      switchWaiting: model.speechModelSwitchWaiting,
                                      disabled: model.busy || model.checkingSpeech || model.changingModel,
                                      disabledReason: model.checkingSpeech ? "Wait for the speech check to finish." :
                                          model.changingModel ? "Switching models. You can choose again when the new model is ready." :
                                          "You can choose a model when the current command finishes.",
                                      request: { choice in
                                          if model.requestSpeechModel(choice) == .needsDownload { speechModelDownload = choice }
                                      },
                                      askToDownload: { speechModelDownload = $0 },
                                      retry: { model.downloadSpeechModel($0, select: true) },
                                      cancel: { model.cancelSpeechModelDownload($0) },
                                      openLibrary: {
                                          model.speechModels.revealRequest = UUID()
                                          openWindow(id: "settings")
                                      }).id(GateModel.HomeSection.speechModel.rawValue)
                } header: {
                    HStack {
                        HChatSectionTitle(title: "Settings", symbol: "slider.horizontal.3")
                        Spacer()
                        Button("More…", systemImage: "gearshape", action: openAppSettings)
                            .buttonStyle(.borderless).help(OpenSettingsButton.helpText)
                            .accessibilityLabel("More settings").accessibilityIdentifier("moreSettings")
                    }
                }
                Section {
                    MacCommands(model: model)
                    HomeExtensions(model: model)
                    CustomCommandsSection(model: model)
                } header: {
                    CommandsHeading(groups: commandGroups)
                }
                .environment(commandGroups)
                .id(GateModel.HomeSection.commands.rawValue)
            }
            .hchatForm()
            .modifier(CustomCommandEditing(model: model))
            .font(.system(size: 13 * zoom.scale))
            .controlSize(zoom.scale >= 1.3 ? .large : .regular)
            .coordinateSpace(name: TranscriptPane.coordinateSpace)
            // Unseen Home windows stop optional display work, not speech recognition. — GPT-6.1 Sol
            .background(WindowRenderingVisibility(onChange: { visible in
                homeRenderingVisible = visible
                model.videoBridge.setHomeVisible(visible)
            }))
            .onDisappear { model.videoBridge.setHomeVisible(false) }
            // Presented from the whole Form, not its row, so live layout changes can't dismiss it. — Claude Opus 5.5
            .settingsSheet(isPresented: $editingMicrophonePriority) { MicrophonePriorityEditor(inputs: model.inputs) }
            // A model that isn't downloaded is fetched only after this explicit confirmation.
            .confirmationDialog(Text(speechModelDownload.map { "Download \($0.title)?" } ?? "Download speech model?"),
                                isPresented: Binding(get: { speechModelDownload != nil }, set: { if !$0 { speechModelDownload = nil } }),
                                titleVisibility: .visible, presenting: speechModelDownload) { choice in
                Button("Download", systemImage: "arrow.down.circle") { model.downloadSpeechModel(choice, select: true) }
                    .accessibilityIdentifier("speechModelConfirmDownload")
                    .help("Download this model and use it for speech recognition when it’s ready.")
                Button("Cancel", role: .cancel) {}
                    .help("Keep your current speech model without downloading another.")
            } message: { choice in
                Text(SpeechModelText.downloadMessage(choice, bytes: model.speechModels.status(choice).bytes, running: model.runningSpeechModel))
            }
            .onAppear {
                startupSkill = StartupSpeechSkillInstaller.bundledState()
                revealHome(using: scroll)
            }
            // Recheck on activation, even when no row was last rendered. Avoid
            // reading and hashing the two files on each live transcript change.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                startupSkill = StartupSpeechSkillInstaller.bundledState()
            }
            .onChange(of: model.homeRevealRequest) { _ in revealHome(using: scroll) }
            }
        }
        .frame(minWidth: 380, minHeight: 380)
        .modifier(CommandSettingsHost(model: model, origin: .home))
        .modifier(SettingsPalette())
        .modifier(HChatHeaderBar(title: AppVersion.windowTitle, settings: openAppSettings))
        .environment(\.hchatMotion, homeRenderingVisible ? model.artwork : nil)
        .ignoresSafeArea(.container, edges: .top)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshPermissions(); model.refreshVideoBridge() // A status check only; no playback change.
            Task { await model.speechModels.checkInstalledAppleSpeech() }
        }
    }
    // Ethan's “More…” and the toolbar gear both open general Settings. Only
    // the model gear asks the window to reveal Speech Models. — GPT-6.3 Astra
    private func openAppSettings() { openWindow(id: "settings") }

    private func revealHome(using scroll: ScrollViewProxy) {
        guard let request = model.homeRevealRequest else { return }
        scroll.scrollTo(request.section.rawValue, anchor: .top)
        model.didRevealHome(request)
    }
}

// The most recent command outcome, directly under what was heard. The text is shown as the
// model words it; the history opens as a text file with recent outcomes in order.
struct LastCommandRow: View {
    let message: String?
    let detail: String?
    var spotifyPermission: SpotifyVoiceVolume? = nil
    let openHistory: () -> Void
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Last command").font(.system(.caption, design: .rounded, weight: .bold)).foregroundStyle(.tint)
                Text(message ?? "None yet")
                    .foregroundStyle(message == nil ? .secondary : .primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("lastCommandMessage")
                if let detail, detail != message {
                    Text(detail).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("lastCommandDetail")
                }
                if let spotifyPermission {
                    SpotifyPermissionButton(volume: spotifyPermission, identifier: "lastCommandAllowSpotifyControl")
                }
            }
            Spacer(minLength: 8)
            Button(action: openHistory) { Image(systemName: "clock.arrow.circlepath") }
                .buttonStyle(.borderless)
                .accessibilityLabel("Show command history")
                .help("Opens a list of recent commands and what happened to each")
                .accessibilityIdentifier("commandHistoryButton")
        }
    }
}

// Real loads only. Quick results never flash a spinner; slow ones show it after a short delay.
private struct DelayedProgress: View {
    let label: String
    var showsLabel = false
    @State private var visible = false
    var body: some View {
        Group {
            if showsLabel { ProgressView(label) } else { ProgressView().controlSize(.small) }
        }
        .opacity(visible ? 1 : 0)
        .accessibilityHidden(!visible)
        .accessibilityLabel(label)
        .task {
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            visible = true
        }
    }
}


struct PhraseHighlightPreviewApp: App {
    var body: some Scene {
        Window("Hey Mac · \(AppVersion.display)", id: "phrase-preview") {
            Form {
                Section("Live transcription") {
                    HeardTranscript(text: "Hello chat. Mute chat. Silent chat. Silence chat. Bye chat. By chat. Hello chance.",
                                    phrase: "Hello Chat", endPhrase: "Bye Chat", similar: true, enabled: true)
                    HeardTranscript(text: "Start Lantern. End Lantern. Hello Chat and Bye Chat stay unchanged with custom phrases.",
                                    phrase: "Start Lantern", endPhrase: "End Lantern", similar: true, enabled: true)
                }
            }
            .hchatForm().textSelection(.enabled)
            .frame(minWidth: 380, minHeight: 220)
            .background(InitialWindowPlacement())
        }
        .defaultSize(width: 560, height: 400)
    }
}

struct OpenSettingsButton: View {
    static let helpText = "Open settings for speech recognition, Voice and updates."
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("Settings…", systemImage: "gearshape") { openWindow(id: "settings") }
            .help(Self.helpText)
    }
}

private struct SpeakerOutputPreviewApp: App {
    @State private var settings = SpeakerOutputSettings(destinations: [SpeakerDestination(names: "Studio", output: "Example output")])
    var body: some Scene {
        Window("Speaker settings preview", id: "speaker-preview") {
            SpeakerOutputEditor(initial: settings, otherPatterns: []) { settings = $0; return true }
                .modifier(SettingsPalette())
        }
    }
}

// Display-only fixture for the Command microphone row and its priority order editor, with an
// Active row, a disconnected row and connected microphones to add. The button simulates unplugging
// the USB microphone so the system default fallback can be checked. — Claude Opus 5.5
private struct MicrophonePriorityPreviewApp: App {
    @StateObject private var preview = MicrophonePriorityPreview()
    @State private var editing = true
    var body: some Scene {
        Window("Command microphone preview", id: "microphone-preview") {
            Form {
                Section("Commands", symbol: "waveform") {
                    MicrophoneSettings(inputs: preview.inputs, setupURL: MicrophoneSettings.recommendedSetupURL) { editing = true }
                    Button(preview.unplugged ? "Plug in USB microphone" : "Unplug USB microphone", systemImage: "cable.connector") { preview.toggleUSB() }
                        .help("Simulate a change to the microphone list in this preview.")
                        .accessibilityIdentifier("microphonePreviewToggleUSB")
                }
            }
            .hchatForm()
            .frame(minWidth: 380, minHeight: 220)
            .settingsSheet(isPresented: $editing) { MicrophonePriorityEditor(inputs: preview.inputs) }
            .modifier(SettingsPalette())
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in preview.discard() }
        }
        .defaultSize(width: 560, height: 360)
    }
}

@MainActor private final class MicrophonePriorityPreview: ObservableObject {
    private final class Devices { var connected: [MicrophoneInput] = [] }
    private static let builtIn = MicrophoneInput(id: 1, uid: "preview-built-in", name: "MacBook Pro Microphone")
    private static let usb = MicrophoneInput(id: 2, uid: "preview-usb", name: "Studio USB Microphone")
    private static let webcam = MicrophoneInput(id: 3, uid: "preview-webcam", name: "Desk Webcam")
    let inputs: MicrophoneInputs
    @Published private(set) var unplugged = false
    private let devices: Devices
    private let defaults: UserDefaults
    private let suite: String
    init() {
        let devices = Devices(), suite = "HelloChat.MicrophonePriorityPreview." + UUID().uuidString
        // A unique, non-global suite name always yields a domain; standard preferences are never used.
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(MicrophonePriority(enabled: true, entries: [.init(uid: Self.usb.uid, name: Self.usb.name),
            .init(uid: "preview-headset", name: "Travel Headset")]).saved, forKey: MicrophonePriority.defaultsKey)
        devices.connected = [Self.builtIn, Self.usb, Self.webcam]
        let systemDefault = Self.builtIn.id
        inputs = MicrophoneInputs(defaults: defaults, hardware: .init(devices: { devices.connected }, systemDefault: { systemDefault }))
        self.devices = devices; self.defaults = defaults; self.suite = suite
    }
    func toggleUSB() {
        unplugged.toggle()
        devices.connected = unplugged ? [Self.builtIn, Self.webcam] : [Self.builtIn, Self.usb, Self.webcam]
        inputs.refresh() // What the CoreAudio device-list listener calls in the app.
    }
    func discard() { defaults.removePersistentDomain(forName: suite) }
}

// One saved editor for speaker command prefixes and destination names. Editing the draft does
// not reset live recognition until Save, and choosing a device never changes the current route.
struct SpeakerOutputEditor: View {
    @DismissSettings private var dismiss
    @State private var draft: SpeakerOutputSettings
    @State private var devices: [String] = []
    @State private var saveError: String?
    @State private var soundDraft = "default"
    // Saved with the speakers by Done, like the sound; Cancel leaves the stored choice alone.
    @State private var repeatDraft: Bool
    @State private var enabledDraft: Bool
    // Plurals is saved by Done too, like Repeat count. — Claude Opus 5.5
    @State private var pluralsDraft: Bool?
    @State private var timingDraft: CommandTimingSettings.Mode
    @State private var rejectionDraft: CommandRejectionWords.Entry
    @State private var rejectionValid = true
    private let initialRejection: CommandRejectionWords.Entry
    private let rejectionLoadValid: Bool
    private let saveRejection: (CommandRejectionWords.Entry) -> Void
    private let initialTiming: CommandTimingSettings.Mode
    private let timingEnabled: Bool
    private let timingValid: Bool
    private let saveTiming: (CommandTimingSettings.Mode) -> Void
    private let initial: SpeakerOutputSettings
    private let initialRepeat: Bool
    private let initialSound: String
    private let initialPlurals: Bool?
    private let pluralsEnabled: Bool
    let saveEnabled: (Bool) -> Void
    let savePlurals: (Bool?) -> Void
    @State private var spellingPrefix: String?
    @AppStorage("similarPhrases") private var alternateSpellings = true
    @AppStorage(FeedbackSounds.preferenceKey("speakerOutput")) private var savedSound = "default"
    let otherPatterns: [PhrasePattern]
    let literalPhrases: [String]
    let save: (SpeakerOutputSettings) -> Bool
    let preview: ((FeedbackSounds.Preview) -> Void)?
    // Validation expands every phrase, spelling and name, so it runs once per draft change rather
    // than on every render. Done stays off until the draft is valid; Cancel always discards it.
    private struct Validation {
        let problem: String?
        let spellings: [String: [String]]
        let pluralExample: String?
    }
    @State private var validation: Validation
    private var problem: String? { validation.problem }
    @State private var loadingDevices = true
    @State private var hasReconnectHelper = true // Former hasOutputHelper; connected routing is now bundled.
    init(initial: SpeakerOutputSettings, otherPatterns: [PhrasePattern], literalPhrases: [String] = [], initialEnabled: Bool = true,
         saveEnabled: @escaping (Bool) -> Void = { _ in }, initialPlurals: Bool? = nil, pluralsEnabled: Bool = true, savePlurals: @escaping (Bool?) -> Void = { _ in },
         initialTiming: CommandTimingSettings.Mode = .inherited, timingEnabled: Bool = CommandTimingSettings.defaultEnabled,
         timingValid: Bool = true,
         saveTiming: @escaping (CommandTimingSettings.Mode) -> Void = { _ in },
         initialRejection: CommandRejectionWords.Entry = .init(), rejectionLoadValid: Bool = true,
         saveRejection: @escaping (CommandRejectionWords.Entry) -> Void = { _ in },
         preview: ((FeedbackSounds.Preview) -> Void)? = nil, save: @escaping (SpeakerOutputSettings) -> Bool) {
        _draft = State(initialValue: initial); self.otherPatterns = otherPatterns; self.literalPhrases = literalPhrases; self.preview = preview; self.save = save
        self.initial = initial; self.saveEnabled = saveEnabled; self.savePlurals = savePlurals
        self.initialTiming = initialTiming; self.timingEnabled = timingEnabled; self.saveTiming = saveTiming
        self.timingValid = timingValid
        _timingDraft = State(initialValue: initialTiming)
        _rejectionDraft = State(initialValue: initialRejection)
        self.initialRejection = initialRejection; self.rejectionLoadValid = rejectionLoadValid; self.saveRejection = saveRejection
        initialRepeat = CommandRepetition.enabled(RepeatCountToggle.speakerOutput)
        initialSound = UserDefaults.standard.string(forKey: FeedbackSounds.preferenceKey("speakerOutput")) ?? "default"
        self.initialPlurals = initialPlurals; self.pluralsEnabled = pluralsEnabled
        _enabledDraft = State(initialValue: initialEnabled)
        _validation = State(initialValue: Self.validate(initial, avoiding: otherPatterns, literalPhrases: literalPhrases))
        _repeatDraft = State(initialValue: initialRepeat)
        _pluralsDraft = State(initialValue: initialPlurals)
    }
    private static func validate(_ settings: SpeakerOutputSettings, avoiding otherPatterns: [PhrasePattern], literalPhrases: [String]) -> Validation {
        // The same steps as GateModel.saveSpeakerOutputSettings, so Done is never on for a draft it rejects.
        let cleaned = settings.cleaned()
        let effective = cleaned.omittingConflictingBuiltIns(avoiding: otherPatterns)
        let issue = effective.issue ?? effective.conflictingPhrase(with: otherPatterns).map { "Another command already uses “\($0)”." }
        // Plurals never change validity; they are only kept when unambiguous. The caption names
        // one that recognition would actually use: a prefix plural, otherwise a speaker name's
        // plural after the first phrase, such as “Switch audio to Headsets”. — Claude Opus 5.5
        var example: String?
        if issue == nil {
            func forms(_ settings: SpeakerOutputSettings) -> Set<String> {
                Set((SpeakerOutputSettings.lines(settings.prefixes) + (settings.prefixSpellings ?? [:]).values.flatMap { $0 }).map(PhraseList.key))
            }
            let plural = cleaned.omittingConflictingBuiltIns(avoiding: otherPatterns, plurals: true, literalPhrases: literalPhrases)
            let added = forms(plural).subtracting(forms(effective))
            let spoken = SpeakerOutputSettings.lines(cleaned.prefixes).flatMap { [$0] + (effective.prefixSpellings?[PhraseList.key($0)] ?? []) }
            example = CommandPluralsToggle.example(phrases: spoken) { _, candidate in added.contains(PhraseList.key(candidate)) }
            if example == nil, let prefix = SpeakerOutputSettings.lines(cleaned.prefixes).first {
                let saved = Set(cleaned.destinations.flatMap { SpeakerOutputSettings.lines($0.names) }.map(PhraseList.key))
                example = plural.destinations.lazy.flatMap { SpeakerOutputSettings.lines($0.names) }
                    .first { !saved.contains(PhraseList.key($0)) }.map { "\(prefix) to \($0)" }
            }
        }
        return Validation(problem: issue, spellings: effective.prefixSpellings ?? [:], pluralExample: example)
    }
    // A speaker still being added isn't a conflict. Show the next step in grey and keep red for real problems.
    private var incomplete: Bool {
        draft.destinations.contains {
            $0.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || SpeakerOutputSettings.lines($0.names).isEmpty
        }
    }
    // Turning off an invalid saved command must not require repairing its phrases first. — GPT-6.1 Sol
    private var onlyDisabling: Bool {
        !enabledDraft && draft == initial && repeatDraft == initialRepeat && soundDraft == initialSound && pluralsDraft == initialPlurals && timingDraft == initialTiming && rejectionDraft == initialRejection && rejectionValid
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    HChatSectionTitle(title: HomeCommand.speakerOutput.title, symbol: "speaker.wave.2.fill")
                    Spacer()
                    Button("Cancel", systemImage: "xmark") { dismiss() }.keyboardShortcut(.cancelAction)
                        .help("Discard changes to speaker names, outputs and command settings.")
                    Button("Done", systemImage: "checkmark") { finish() }
                        .disabled(!rejectionValid || problem != nil && !onlyDisabling)
                        .keyboardShortcut(.defaultAction).accessibilityIdentifier("speakerOutputSave")
                        .help(!rejectionValid ? "Check the phrases and rejection words before saving."
                            : onlyDisabling ? "Turn off this command and keep your saved speakers."
                            : (problem ?? "Save these choices without switching speakers."))
                }
                Text("Say a phrase, then a speaker name, such as “Switch audio to Kitchen”.")
                    .foregroundStyle(.secondary)
                CommandEnabledToggle(command: .speakerOutput, isOn: $enabledDraft)
                CommandTimingPicker(mode: $timingDraft, appEnabled: timingEnabled, isValid: timingValid)
                CommandRejectionWordsEditor(entry: $rejectionDraft, isValid: rejectionLoadValid, validation: { rejectionValid = $0 })
                RepeatCountToggle(command: RepeatCountToggle.speakerOutput, example: "Switch audio to Kitchen", draft: $repeatDraft)
                CommandPluralsToggle(command: .speakerOutput, choice: $pluralsDraft, appEnabled: pluralsEnabled,
                                     example: alternateSpellings ? validation.pluralExample : nil, hasAlternateSpellings: alternateSpellings)
                if !alternateSpellings { AlternateSpellingsOffNote() }
                if !loadingDevices && devices.isEmpty {
                    Label("Couldn't list audio outputs. Check macOS Sound settings, then reopen this gear.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                }
                if let saveError {
                    Label(saveError, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                        .accessibilityIdentifier("speakerOutputIssue")
                } else if incomplete {
                    Text("Choose an output and enter a name for each speaker.").foregroundStyle(.secondary)
                        .accessibilityIdentifier("speakerOutputIssue")
                } else if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                        .accessibilityIdentifier("speakerOutputIssue")
                }
            }
            .padding([.horizontal, .top], 20).padding(.bottom, 4)
            // One scroll container. A Form inside a ScrollView clipped the last speaker and
            // showed field titles as a label column.
            Form {
                Section("Phrases", symbol: "quote.bubble.fill") {
                    SpeakerPhraseRows(text: $draft.prefixes, field: "Phrase", add: "Add phrase") { prefix in
                        let key = PhraseList.key(prefix)
                        if !key.isEmpty {
                            let listed = draft.prefixSpellings?[key] ?? SpeakerOutputSettings.builtInSpellings(for: prefix)
                            let unused = max(0, listed.count - (validation.spellings[key] ?? listed).count)
                            SpellingCountButton(count: listed.count, unused: alternateSpellings ? unused : 0) {
                                spellingPrefix = prefix
                            }
                        }
                    }
                    if SpeakerOutputSettings.lines(draft.prefixes).isEmpty {
                        Text("Add a phrase to use this command.").foregroundStyle(.secondary)
                    } else if draft.cleaned().prefixes != SpeakerOutputSettings.defaultPrefixes {
                        Button("Restore default phrases", systemImage: "arrow.counterclockwise") { draft.prefixes = SpeakerOutputSettings.defaultPrefixes }
                            .help("Replace the phrases you say before a speaker name. Keep your speakers and their names.")
                    }
                }
                ForEach($draft.destinations) { $destination in
                    Section {
                        Picker("Output", selection: $destination.output) {
                            // The list loads in the background. A saved output isn't called
                            // unavailable until loading has finished.
                            Text(loadingDevices ? "Finding outputs…" : devices.isEmpty ? "No outputs found" : "Choose output…").tag("")
                            ForEach(devices, id: \.self) { name in Text(name).tag(name) }
                            if !destination.output.isEmpty && !devices.contains(destination.output) {
                                Text(loadingDevices ? destination.output : destination.output + " (not available)").tag(destination.output)
                            }
                        }.accessibilityLabel("Output device")
                            .help(destination.command?.isEnabled == true && destination.command?.thenSelectOutput != true
                                  ? "Identifies this destination. Its custom command handles playback without changing the Mac's default output."
                                  : "Mac output this speaker switches to.")
                        SpeakerPhraseRows(text: $destination.names, field: "Speaker name", add: "Add name") { _ in
                            EmptyView()
                        }
                        SpeakerDestinationCommandFields(command: $destination.command)
                    } header: {
                        HStack {
                            Text(SpeakerOutputSettings.lines(destination.names).first ?? "New speaker")
                            Spacer()
                            Button("Remove speaker", systemImage: "trash") { draft.destinations.removeAll { $0.id == destination.id } }
                                .help("Remove this speaker and its names from the command without disconnecting it.")
                        }.textCase(nil)
                    }
                }
                Section {
                    if draft.destinations.isEmpty {
                        Text("Add a speaker to use this command.").foregroundStyle(.secondary)
                    }
                    Button("Add speaker", systemImage: "plus") { draft.destinations.append(SpeakerDestination(names: "", output: "")) }
                        .accessibilityIdentifier("speakerOutputAdd")
                        .help("Add another output with its own spoken names.")
                } footer: {
                    Text(hasReconnectHelper ? "Lists connected outputs and saved Bluetooth speakers. Choosing one here doesn't switch to it." : "Lists connected Mac outputs. Connect a Bluetooth speaker in macOS Sound settings first. Choosing one here doesn't switch to it.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let preview {
                    Section {
                        CommandSoundPicker(control: FeedbackSounds.DedicatedCommand.speakerOutput.rawValue, title: "Sound", defaultCue: FeedbackSounds.DedicatedCommand.speakerOutput.cue, draft: $soundDraft, preview: preview)
                    }
                }
            }
            .hchatForm()
        }
        .settingsDialog(width: 600)
        .onAppear { soundDraft = savedSound }
        .onChange(of: draft) { _, settings in
            validation = Self.validate(settings, avoiding: otherPatterns, literalPhrases: literalPhrases)
            saveError = nil
        }
        .task {
            let inventory = await Task.detached { (SpeakerOutput.helperInstalled, SpeakerOutput.available()) }.value
            hasReconnectHelper = inventory.0
            devices = inventory.1
            loadingDevices = false
        }
        .settingsSheet(isPresented: Binding(get: { spellingPrefix != nil }, set: { if !$0 { spellingPrefix = nil } })) {
            if let prefix = spellingPrefix {
                let key = PhraseList.key(prefix)
                PhraseDictionaryEditor(slot: nil, phrase: prefix, dictionary: Binding(
                    get: { draft.prefixSpellings?[key] }, set: { entries in
                        var spellings = draft.prefixSpellings ?? [:]
                        spellings[key] = entries
                        draft.prefixSpellings = spellings
                    }), builtIn: SpeakerOutputSettings.builtInSpellings(for: prefix), similar: alternateSpellings,
                    validate: { [draft, otherPatterns] entries in
                        var proposed = draft
                        var spellings = proposed.prefixSpellings ?? [:]
                        spellings[key] = entries
                        proposed.prefixSpellings = spellings
                        return Self.validate(proposed, avoiding: otherPatterns, literalPhrases: literalPhrases).problem
                    })
            }
        }
    }
    private func finish() {
        if onlyDisabling { saveEnabled(false); dismiss(); return }
        if save(draft) {
            savedSound = soundDraft
            if repeatDraft != CommandRepetition.enabled(RepeatCountToggle.speakerOutput) {
                CommandRepetition.setEnabled(repeatDraft, command: RepeatCountToggle.speakerOutput)
            }
            if pluralsDraft != initialPlurals { savePlurals(pluralsDraft) }
            if timingDraft != initialTiming { saveTiming(timingDraft) }
            if rejectionDraft != initialRejection { saveRejection(rejectionDraft) }
            saveEnabled(enabledDraft)
            dismiss()
        } else {
            // The model rechecks against the current commands, which can change while this is open.
            saveError = "Another command changed while this was open. Cancel, then open \(HomeCommand.speakerOutput.title) again."
        }
    }
}

// The speaker editor keeps its saved newline format. A trailing blank can stay
// in the editor while the user adds a row; only nonempty phrases are recognized.
// A destination may own a replacement script. The device remains its recognition
// identity; enabling this never switches devices or runs the script in the editor.
// — GPT-6.1 Sol
struct SpeakerDestinationCommandFields: View {
    @Binding var command: SpeakerDestinationCommand?
    var body: some View {
        Toggle("Run a custom command instead", isOn: Binding(get: { command?.isEnabled == true }, set: { enabled in
            if enabled && command == nil { command = .init(executable: "") }
            else { command?.enabled = enabled }
        }))
            .help("Run the saved command instead of changing the Mac's default output. Turning this off keeps its saved details.")
            .accessibilityIdentifier("speakerDestinationCustomCommand")
        if command?.isEnabled == true {
            TextField("Command path", text: Binding(get: { command?.executable ?? "" }, set: { command?.executable = $0 }))
                .help("Full path to an executable file. Hey Mac runs it directly without a shell.")
                .accessibilityIdentifier("speakerDestinationCommandPath")
            ForEach(command?.arguments.indices ?? 0..<0, id: \.self) { index in
                HStack {
                    TextField("Argument", text: Binding(get: {
                        guard let command, command.arguments.indices.contains(index) else { return "" }
                        return command.arguments[index]
                    }, set: {
                        guard command?.arguments.indices.contains(index) == true else { return }
                        command?.arguments[index] = $0
                    }))
                        .help("One saved argument passed exactly as entered. Spoken words are never added.")
                    Button("Remove argument", systemImage: "minus.circle") {
                        guard command?.arguments.indices.contains(index) == true else { return }
                        command?.arguments.remove(at: index)
                    }
                        .help("Remove this argument from the saved command.")
                }
            }
            Button("Add argument", systemImage: "plus") { command?.arguments.append("") }
                .help("Add one argument to the command.")
            TextField("Working folder (optional)", text: Binding(get: { command?.workingDirectory ?? "" }, set: { command?.workingDirectory = $0.isEmpty ? nil : $0 }))
                .help("Full path to the folder the command runs in. Leave blank to use Hey Mac's working folder.")
            TextField("Expected state (optional)", text: Binding(get: { command?.expectedState ?? "" }, set: { command?.expectedState = $0.isEmpty ? nil : $0 }))
                .help("Require a successful JSON result with ok true and this exact state. Without it, only a successful exit is confirmed.")
            Toggle("Then select this output", isOn: Binding(get: { command?.thenSelectOutput == true }, set: { command?.thenSelectOutput = $0 }))
                .help("After the command succeeds, select the saved output. Leave off when the command handles routing itself.")
            // Headset mode departure (8 December 2026): an explicit, typed binding, never inferred
            // from the path or arguments. Switching to any other speaker then runs this executable's
            // fixed status/stop commands first. Turning it off leaves the saved command unchanged.
            // — Claude Opus 5.5
            Toggle(SpeakerModeProvider.scarlettRelayV1.title, isOn: Binding(
                get: { command?.modeProvider == .scarlettRelayV1 },
                set: { command?.provider = $0 ? SpeakerModeProvider.scarlettRelayV1.rawValue : nil }))
                .help("Only for Scarlett to Headset Relay's relayctl. Hey Mac also runs it with status and stop. Spoken words are never added.")
                .accessibilityIdentifier("speakerDestinationModeProvider")
            // Describe relay cleanup only while its explicit binding is enabled.
            // Found and fixed by GPT-6.1 Sol.
            if command?.isEnabled == true, command?.modeProvider == .scarlettRelayV1 {
                Text("Switching to another speaker stops the relay first. Hey Mac won't switch if the relay doesn't confirm it stopped.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("This replaces output selection. Hey Mac won't switch devices if the command fails.")
                .foregroundStyle(.secondary)
        }
    }
}

private struct SpeakerPhraseRows<Accessory: View>: View {
    @Binding var text: String
    let field: String
    let add: String
    @ViewBuilder var accessory: (String) -> Accessory
    @FocusState private var focusedRow: Int?

    var body: some View {
        let rows = text.components(separatedBy: .newlines)
        VStack(alignment: .leading, spacing: 7) {
            ForEach(rows.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        // Hidden labels: a grouped Form otherwise repeats the field title beside every row.
                        TextField(field, text: Binding(get: {
                            text.components(separatedBy: .newlines)[safe: index] ?? ""
                        }, set: { value in
                            var lines = text.components(separatedBy: .newlines)
                            guard lines.indices.contains(index) else { return }
                            lines[index] = value
                            text = lines.joined(separator: "\n")
                        }), prompt: Text(field))
                            .labelsHidden().textFieldStyle(.roundedBorder)
                            .accessibilityLabel(field)
                            .focused($focusedRow, equals: index)
                            .help(field == "Speaker name" ? "Name said after the phrase to choose this output, such as “Kitchen”." : "Words said before a speaker name, such as “Switch audio”.")
                        Button {
                            var lines = text.components(separatedBy: .newlines)
                            guard lines.indices.contains(index) else { return }
                            lines.remove(at: index)
                            text = lines.joined(separator: "\n")
                        } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.plain).help("Remove this " + field.lowercased() + ".").accessibilityLabel("Remove " + field.lowercased())
                    }
                    accessory(rows[index])
                }
            }
            Button(add, systemImage: "plus") {
                text += "\n"
                DispatchQueue.main.async { focusedRow = rows.count }
            }
            .help(field == "Speaker name" ? "Add another spoken name for this speaker." : "Add another phrase to say before a speaker name.")
        }
    }
}

// Refactor of PhraseFields/PhraseField: Ethan’s “one settings panel per command” groups
// every trigger and its spellings while retaining the existing saved rows. — GPT-6.1 Sol
private enum PhraseFocus: Hashable { case main(PhraseSlot), row(UUID) }


private extension PhraseSlot {
    var commandHelp: String {
        switch self {
        case .wakePhrase: return "Starts Codex Voice. If a call is already open, it brings its microphone back on."
        case .sleepPhrase: return "Ends the current Codex Voice call."
        case .mutePhrase: return "Mutes the microphone in the current Codex Voice call."
        case .unmutePhrase: return "Turns the microphone back on in the current Codex Voice call."
        case .silentPhrase, .silencePhrase: return "Mutes the sound coming from the current Codex Voice call. Other Mac audio isn’t changed."
        case .unsilencePhrase: return "Turns sound back on in the current Codex Voice call."
        // Combined controls use Ethan's direct-shortcut policy; no state-read guarantee.
        // Tooltip wording by Claude Sonnet 5.5, 11 December 2026.
        case .muteChatPhrase: return "Mutes both the microphone and the sound in the current Codex Voice call. Each shortcut is sent once without checking its state, so one that’s already muted can switch back on. Other Mac audio isn’t changed."
        case .unmuteChatPhrase: return "Turns the microphone and the sound back on in the current Codex Voice call. Each shortcut is sent once without checking its state, so one that’s already on can switch off."
        case .pauseVideoPhrase: return "Pauses the browser video through Agent Flow."
        case .playVideoPhrase: return "Resumes the browser video through Agent Flow."
        case .rewindVideoPhrase, .rewindFivePhrase, .rewindTenPhrase: return "Jumps back in the browser video through Agent Flow. Say a phrase followed by a number of seconds."
        case .pauseMusicPhrase: return "Presses the Mac’s Play/Pause key. If the current media is already paused, it can resume."
        case .playMusicPhrase: return "Leaves Spotify or Apple Music playing when Hey Mac can check it. Otherwise, the Mac’s Play/Pause key can also pause playback."
        case .leftHalfPhrase, .rightHalfPhrase, .topHalfPhrase, .bottomHalfPhrase, .fullWindowPhrase:
            return "Say “Codex window right” or “Safari top half”. Choose left, right, top, bottom or full. Full fills the usable space on the same display. Agentic Mouse needs Accessibility access. Top and bottom require version 1.4.23 or later."
        case .switchAppPhrase, .openAppPhrase: return "Say a phrase followed by an app name. Hey Mac opens it or brings it forward."
        case .switchInputPhrase: return "Switches the Mac microphone. Say a phrase followed by the name of a microphone you’ve added in this command’s settings. On its own, the phrase uses your command microphone or the choice in those settings. Speaker output stays the same."
        // OI-178/OI-186 (Chrome Zoom): drafted by Claude Sonnet per the product-copy guide's tooltip
        // rule, then checked against the zoom owner (GateModel.runZoom, ChromeZoomMath.range): an
        // unnumbered step still reaches every app; a number, and Set zoom, work only in Chrome through
        // the Bridge's tab-zoom support, never clamp, and send nothing elsewhere. — Claude Opus 5.5
        case .zoomInPhrase: return "Sends Zoom In to the app you’re using. With a number, it raises Google Chrome’s zoom by that percent of its current zoom, through Agent Flow Bridge. In other apps, a number sends nothing. A result outside 25% to 500% does nothing. Numbers require the updated bridge."
        case .zoomOutPhrase: return "Sends Zoom Out to the app you’re using. With a number, it lowers Google Chrome’s zoom by that percent of its current zoom, through Agent Flow Bridge. In other apps, a number sends nothing. A result outside 25% to 500% does nothing. Numbers require the updated bridge."
        case .setZoomPhrase: return "Sets Google Chrome’s zoom to the percent you say, from 25 to 500, through Agent Flow Bridge. In other apps, nothing is sent. \(PhraseSlot.setZoomPhrase.historyHelp) Requires the updated bridge."
        case .showVoicePhrase: return "Opens the current Voice chat in Codex, or your last Voice chat if the call has ended."
        case .showChatPhrase: return "Say a phrase followed by an approximate chat name. Hey Mac opens one clear match in Codex. Searches pinned chats by default; change the scope in the gear."
        case .agentFlowPhrase: return "Starts dictation in Agent Flow. If it’s already recording, it keeps recording."
        case .stopAgentFlowPhrase: return "Stops the current Agent Flow recording, even if you started it with the mouse. If it’s idle, nothing starts."
        case .sendAgentFlowPhrase: return "Dictate to the selected Codex chat. Add “new chat” at the end to send it to a new chat instead. Wait for recording to start before you speak."
        case .showTranscriptionPhrase: return "Brings Hey Mac to the front and scrolls Home to Live transcription. The transcript and your Voice call stay as they are."
        case .codexWidthHalfPhrase, .codexWidePhrase: return "Resizes the Codex window on your chosen display, aligned to its right edge. Half uses 50% of usable width; Wide uses your saved size. Height and vertical position stay the same when they fit."
        case .setSpeedPhrase: return "Sets Standard, Fast or Ultrafast in the current Codex Voice chat through Model Bar. Model and reasoning stay the same. Codex may remember this speed for future chats. \(PhraseSlot.setSpeedPhrase.historyHelp)"
        case .nextTrackPhrase: return "Presses Next Track once. If Spotify is playing, Hey Mac checks for a track change."
        case .backPhrase: return "Say “Go back” to send the standard Back mouse button, like Agentic Mouse. The active app decides how to handle it."
        case .forwardPhrase: return "Say “Go forward” or “Go forth” to send the standard Forward mouse button, like Agentic Mouse. The active app decides how to handle it."
        case .youtubeVolumePhrase: return "Sets the chosen YouTube player’s volume from 0 to 100 through Agent Flow. \(PhraseSlot.volumeChangeHelp) \(PhraseSlot.youtubeVolumePhrase.historyHelp) Playing, paused and mute states stay the same. Requires the updated bridge and extension."
        case .lightBrightnessPhrase, .lightColourPhrase:
            return (example ?? "") + " Only lights that are on and available change. Pause lighting effects first."
        case .outputVolumePhrase: return "Sets the current Mac output volume from 0 to 100. \(PhraseSlot.volumeChangeHelp) \(PhraseSlot.outputVolumePhrase.historyHelp) Microphone, alerts, playback and output selection aren’t changed. Outputs without software volume keep their own volume control."
        case .spotifyVolumePhrase: return "Sets Spotify’s volume from 0 to 100. \(PhraseSlot.volumeChangeHelp) \(PhraseSlot.spotifyVolumePhrase.historyHelp) During Voice, Normal restores the saved pre-chat volume; Lower or Lowered uses your maximum volume during Voice. Spotify must already be running. System volume and playback aren’t changed."
        }
    }
}

struct CommandSettingsButton: View {
    @Environment(\.isEnabled) private var enabled
    let title: String
    let open: () -> Void
    var body: some View {
        Button(action: open) { HChatGear() }
            .buttonStyle(HChatGearStyle())
            .help(enabled ? "Open settings for " + title + "." : "Close the current command settings first.")
            .accessibilityLabel("Configure " + title)
    }
}

// Ethan's repeat count for every command, on by default. The key is the pane's first slot (or
// speakerOutput), matching GateModel's repeat lookup. Phrase panes save at once like their rows;
// Switch audio passes a draft that only its Done saves. One original for the in-app wording;
// README's How It Works repeat row uses the same sentences, and the website derives from README.
private struct RepeatCountToggle: View {
    static let speakerOutput = HomeCommand.speakerOutput.id
    static let settingsHelp = "Say how many times after a command, such as “Zoom in three times”. Turn off Repeat count in a command’s gear on Home."
    static let guide: String = {
        guard let url = Bundle.main.url(forResource: "CommandRepetitionHelp", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let content = try? JSONDecoder().decode([String: String].self, from: data),
              let body = content["body"], let examples = content["examples"] else { return settingsHelp }
        return examples + "\n\n" + body
    }()
    let command: String
    let example: String
    let draft: Binding<Bool>?
    @State private var saved: Bool
    init(command: String, example: String, draft: Binding<Bool>? = nil) {
        self.command = command; self.example = example; self.draft = draft
        _saved = State(initialValue: CommandRepetition.enabled(command))
    }
    // Rewind numbers can be a distance. Play checks again for each repeat.
    private var tooltip: String {
        let first = "Say how many times after the command, such as “\(example) three times”. Up to 100."
        switch command {
        case PhraseSlot.rewindVideoPhrase.rawValue:
            return first + " Always include “times”, since a number alone can be a distance."
        case PhraseSlot.spotifyVolumePhrase.rawValue, PhraseSlot.outputVolumePhrase.rawValue, PhraseSlot.youtubeVolumePhrase.rawValue:
            return first + " Always include “times”, since a number alone is the volume."
        // OI-178/OI-186: a number after Set zoom is its zoom amount (repeatCountRequiresTimes). — Claude Opus 5.5
        case PhraseSlot.lightBrightnessPhrase.rawValue, PhraseSlot.lightColourPhrase.rawValue:
            return first + " Always include “times” after the repeat count."
        case PhraseSlot.setZoomPhrase.rawValue:
            return first + " Always include “times”, since a number alone is the zoom."
        case PhraseSlot.playMusicPhrase.rawValue:
            return first + " Hey Mac checks each time. If it can’t read playback, another press can pause the music."
        case PhraseSlot.pauseMusicPhrase.rawValue:
            return first + " Without a number, it runs once. Each run is another Play/Pause press, so an even number can leave playback as it was."
        default:
            return first + " Without a number, it runs once."
        }
    }
    var body: some View {
        HStack(spacing: 5) {
            Toggle("Repeat count", isOn: draft ?? $saved)
            .toggleStyle(.checkbox)
            .help(tooltip)
            .accessibilityIdentifier(command + "RepeatCount")
            .onChange(of: saved) { _, value in CommandRepetition.setEnabled(value, command: command) }
            CommandInfoButton(title: "Repeat count", detail: tooltip)
        }
    }
}

// Shared by Home, custom commands and Notification Replies; display-only fixtures can disable
// preview. A generated default uses the same controls without pretending it is None. — GPT-6.1 Sol
struct CommandSoundPicker: View {
    let control: String
    let title: String
    let defaultCue: FeedbackSounds.Cue?
    let preview: ((FeedbackSounds.Preview) -> Void)?
    let hasGeneratedDefault: Bool
    let previewDefault: (() -> Void)?
    @AppStorage private var choice: String
    let draft: Binding<String>?
    init(control: String, title: String, defaultCue: FeedbackSounds.Cue?, draft: Binding<String>? = nil,
         hasGeneratedDefault: Bool = false, previewDefault: (() -> Void)? = nil, defaults: UserDefaults? = nil,
         preview: ((FeedbackSounds.Preview) -> Void)?) {
        self.control = control; self.title = title; self.defaultCue = defaultCue; self.preview = preview; self.draft = draft
        self.hasGeneratedDefault = hasGeneratedDefault; self.previewDefault = previewDefault
        _choice = AppStorage(wrappedValue: "default", FeedbackSounds.preferenceKey(control), store: defaults)
        _enabled = AppStorage(wrappedValue: true, "soundEffects", store: defaults)
    }
    @AppStorage private var enabled: Bool
    private var value: String { draft?.wrappedValue ?? choice }
    private var selected: FeedbackSounds.Cue? { FeedbackSounds.selected(value, default: defaultCue) }
    private var generated: Bool { hasGeneratedDefault && FeedbackSounds.customChoice(value) == .generated }
    @State private var systemSounds: [FeedbackSoundLibrary.Item] = []
    @State private var imports: [FeedbackSoundLibrary.Item] = []
    @State private var importing = false
    @State private var loading = false
    @State private var importProblem: String?
    @State private var loaded = false
    @State private var selectionWhenOpened = ""
    private var file: Bool { FeedbackSoundLibrary.isFile(value) }
    private var available: Bool { (systemSounds + imports).contains { $0.id == value } }
    private var canPreview: Bool { generated ? previewDefault != nil : (file ? available : selected != nil) && preview != nil }
    private func refresh() async {
        let library = FeedbackSoundLibrary.local
        let items = await Task.detached(priority: .utility) {
            (library.items(systemSounds: true), library.items(systemSounds: false))
        }.value
        guard !Task.isCancelled else { return }
        systemSounds = items.0
        imports = items.1
        loaded = true
    }
    private func importSound(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else {
            if case .failure(let error) = result, (error as? CocoaError)?.code != .userCancelled {
                importProblem = "Couldn’t open the file. Try choosing it again."
            }
            return
        }
        loading = true
        Task {
            defer { loading = false }
            do {
                let id = try await Task.detached(priority: .userInitiated) {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    return try FeedbackSoundLibrary.local.add(url)
                }.value
                await refresh()
                if value == selectionWhenOpened, imports.contains(where: { $0.id == id }) {
                    (draft ?? $choice).wrappedValue = id
                }
            } catch { importProblem = error.localizedDescription }
        }
    }
    private var previewHelp: String {
        if !enabled { return "Turn on Sound effects in Settings first." }
        if file && !available { return "Choose an available sound or add the file again." }
        if !file && !generated && selected == nil { return "Choose a sound to preview." }
        return canPreview ? "Play the selected sound without running the command." : "No preview available for this sound."
    }
    // Non-slot cues use the same command titles as their editors. Keeping them in this shared
    // menu preserves valid legacy selections instead of displaying an empty picker.
    // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
    private func soundTitle(_ command: FeedbackSounds.DedicatedCommand) -> String {
        switch command {
        case .speakerOutput: return "Switch audio"
        case .notificationReply: return NotificationReplyControl.reply.title
        case .notificationEnd: return NotificationReplyControl.end.title
        case .notificationCancel: return NotificationReplyControl.cancel.title
        case .notificationStop: return NotificationReplyControl.stop.title
        case .notificationChat: return NotificationReplyControl.openChat.title
        }
    }
    var body: some View {
        HStack {
            Picker(title, selection: draft ?? $choice) {
                Text(defaultCue == nil && !hasGeneratedDefault ? "None (default)" : "Default").tag("default")
                if defaultCue != nil || hasGeneratedDefault { Text("None").tag("off") }
                if file && !available { Text(loaded ? "Sound missing" : "Loading…").tag(value) }
                if !imports.isEmpty {
                    Section("Your sounds") {
                        ForEach(imports) { item in Text(verbatim: item.title).tag(item.id) }
                    }
                }
                if !systemSounds.isEmpty {
                    Section("System sounds") {
                        ForEach(systemSounds) { item in Text(verbatim: item.title).tag(item.id) }
                    }
                }
                Divider()
                ForEach(PhraseSlot.allCases) { slot in Text(slot.soundTitle).tag(slot.cue.rawValue) }
                Text("Microphone command heard").tag(FeedbackSounds.Cue.microphoneDetected.rawValue)
                ForEach(FeedbackSounds.DedicatedCommand.allCases, id: \.rawValue) { command in
                    Text(soundTitle(command)).tag(command.cue.rawValue)
                }
                Text("Custom command").tag(FeedbackSounds.Cue.customScript.rawValue)
            }.accessibilityIdentifier(control + "SoundPicker")
                .help("Sound used for this command's feedback. A highlighted phrase alone doesn't confirm its action.")
            Button {
                if generated { previewDefault?() }
                else if file && available { preview?(.file(value)) }
                else if let selected { preview?(.cue(selected)) }
            } label: { Image(systemName: "play.fill") }
                .disabled(!enabled || !canPreview)
                .accessibilityLabel("Preview " + title).help(previewHelp)
            Button {
                selectionWhenOpened = value
                importing = true
            } label: {
                Label(loading ? "Adding…" : "Add sound…", systemImage: "plus")
                    .labelStyle(.iconOnly)
            }
            .accessibilityIdentifier(control + "AddSound")
            .help("Add an audio file to use with any command on this Mac. Choose a sound up to 10 seconds and 10 MB.")
        }
        .disabled(loading)
        .task { await refresh() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio], onCompletion: importSound)
        .alert("Couldn’t add the sound", isPresented: Binding(get: { importProblem != nil },
            set: { if !$0 { importProblem = nil } })) {
            Button("OK", role: .cancel) { importProblem = nil }.help("Close this message.")
        } message: { Text(importProblem ?? "") }
    }
}

// Home rows read value snapshots instead of observing the model. Live transcript updates still
// re-render MainView, but these rows only re-render when their phrases or the rewind amount change.
// Each gear sheet observes the model itself.
struct PhraseFields: View, Equatable {
    let model: GateModel
    let configuration: PhraseConfiguration
    let slots: [PhraseSlot]
    let rewindSeconds: Int
    let origin: CommandEditorRequest.Origin
    let visibleGroups: [HomeCommand]
    let extensionAvailability: CommandAvailability?
    let showSwitches: Bool
    let editor: CommandEditorRequest?
    // Switch input's caption also names its microphones, as Switch audio's names its speakers. — Claude Opus 5.5
    let inputMicrophones: String?
    init(model: GateModel, configuration: PhraseConfiguration, slots: [PhraseSlot] = PhraseSlot.voiceSlots,
         rewindSeconds: Int = 10, origin: CommandEditorRequest.Origin = .home,
         integration: HomeIntegration? = nil) {
        self.model = model; self.configuration = configuration; self.slots = slots; self.rewindSeconds = rewindSeconds
        self.origin = origin; self.editor = model.commandEditor
        self.extensionAvailability = integration == nil ? nil : model.commandAvailability
        self.showSwitches = (integration?.commands.count ?? 0) > 1
        let listed = integration?.commands ?? PhraseSlot.settingsGroups(slots).compactMap { $0.first.flatMap(HomeCommand.containing) }
        self.visibleGroups = listed.filter { command in
            if integration != nil { return !model.commandAvailability.removedIDs.contains(command.id) }
            return model.isCommandListed(command, on: origin)
        }
        self.inputMicrophones = slots.contains(.switchInputPhrase) ? SwitchInputCaption.microphones(model.switchInputNamedMicrophones) : nil
    }
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.configuration == rhs.configuration && lhs.slots == rhs.slots && lhs.rewindSeconds == rhs.rewindSeconds
            && lhs.origin == rhs.origin && lhs.visibleGroups == rhs.visibleGroups && lhs.editor == rhs.editor
            && lhs.inputMicrophones == rhs.inputMicrophones && lhs.extensionAvailability == rhs.extensionAvailability
    }
    // Ethan's variable-seconds request; wording drafted by Claude Opus 5.5.
    // Keep every configured caption phrase, including legacy fixed timings. — GPT-6.1 Sol
    private func help(for slot: PhraseSlot) -> String {
        guard slot.isRewind else { return slot.commandHelp }
        let phrase = configuration.phrases(for: .rewindVideoPhrase).first ?? PhraseSlot.rewindVideoPhrase.defaultText
        return "Jumps back in the browser video through Agent Flow. " + RewindAmountField.help(phrase)
            + " Without a number, it uses " + RewindAmountField.amount(rewindSeconds) + " when the phrase finishes. Add ‘now’ to use that amount immediately."
    }
    var body: some View {
        ForEach(visibleGroups) { command in
            let group = command.slots
            if let slot = group.first {
                VStack(alignment: .leading, spacing: 2) {
                    CommandHeading(title: slot.settingsTitle, detail: help(for: slot),
                                   pulse: .home(command), identifier: slot.identifier + "Settings",
                                   enabled: extensionAvailability?.isEnabled(command) ?? true,
                                   toggle: showSwitches ? { model.setCommandEnabled($0, command: command) } : nil,
                                   editing: editor != nil) {
                        model.openCommandSettings(command, from: origin)
                    }
                    let phrases = command.phrases(in: configuration)
                    Text(phrases.isEmpty ? "No phrases" : phrases.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier(command.id + "Phrases")
                    if [.agentFlowPhrase, .stopAgentFlowPhrase, .sendAgentFlowPhrase].contains(slot) {
                        AgentFlowDependencyRow(stop: slot == .stopAgentFlowPhrase, send: slot == .sendAgentFlowPhrase)
                    }
                    if let inputMicrophones, group.contains(.switchInputPhrase) {
                        Text(inputMicrophones)
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("switchInputMicrophones")
                    }
                }
            }
        }
    }
}

// Uses the installed app's declared protocol and real lifecycle events, with the same
// dependency-link pattern as video commands. No extra editable setting or polling. — Codex
@MainActor struct AgentFlowDependencyRow: View {
    let stop: Bool
    var send = false
    @State private var dependency = AgentFlowRecording.Dependency.updateRequired
    var body: some View {
        Group {
            if dependency != .available {
                HStack {
                    Link(dependency == .missing ? "Install Agent Flow" : "Update Agent Flow",
                         destination: AgentFlowRecording.installURL)
                        .help("Agent Flow is required for this recording command.")
                        .accessibilityIdentifier("installAgentFlowRecordingLink")
                    Button { refresh() } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.borderless).help("Check Agent Flow again")
                        .accessibilityLabel("Check Agent Flow again")
                }.font(.caption)
            }
        }
        .task { refresh() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in refresh() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in refresh() }
    }
    private func refresh() { dependency = AgentFlowRecording.dependency(stop: stop, send: send) }
}

// The command gear and Settings compose the same Spotify controls and saved limit. — GPT-6.1 Sol
struct SpotifyVolumeSettings: View {
    @ObservedObject var model: GateModel
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let limit = $model.spotifyVolumeLimit.changes(in: 0...100)
            Toggle("Set volume during Voice", isOn: $model.lowerSpotifyDuringChat)
                .accessibilityIdentifier("lowerSpotifyDuringChat")
                .help("Limit Spotify volume during Voice. If it’s already quieter, it stays quieter.")
            HStack {
                Text("Maximum volume")
                Spacer()
                TextField("Percent", value: limit, format: .number)
                    .labelsHidden().multilineTextAlignment(.trailing).frame(width: 48)
                    .accessibilityLabel("Maximum Spotify volume during Voice, percent").accessibilityIdentifier("spotifyVolumeLimit")
                    .help("Highest Spotify volume during Voice, from 0 to 100.")
                Text("%")
                Stepper("Maximum Spotify volume during Voice", value: limit, in: 0...100).labelsHidden()
                    .help("Highest Spotify volume during Voice, from 0 to 100.")
            }
            Text("This is the maximum Spotify volume during Voice. A louder starting volume is lowered to this number; a quieter starting volume stays lower.")
                .foregroundStyle(.secondary).accessibilityIdentifier("spotifyVoiceVolumeExplanation")
            Text("Normal uses the saved volume from before Voice lowered it. Lower or Lowered uses this maximum. Muting the microphone or silencing Voice restores normal volume. A number is a manual choice that stays after the call.")
                .foregroundStyle(.secondary)
            SpotifyVolumeStatus(volume: model.spotifyVolume)
        }
    }
}

// Refactor of the existing phrase-row editor. All changes still use GateModel’s
// main keys, extra rows, validation and slash-entry commit path. — GPT-6.1 Sol
struct CommandPhrasesView: View {
    @ObservedObject var model: GateModel
    let slots: [PhraseSlot]
    @DismissSettings private var dismiss
    @FocusState private var focus: PhraseFocus?
    @State private var showingAppSpellings = false
    @State private var showingSound = false
    @State private var addedRow: UUID?
    @State private var showingExplicitRewinds = false
    // Rewind phrases take a spoken duration. Legacy fixed timings retain their own sounds
    // and editable spellings below, without defining the supported durations. — Claude Opus 5.5
    private var listedSlots: [PhraseSlot] { slots.filter { !$0.isRewind || $0 == .rewindVideoPhrase } }
    private var explicitRewinds: [PhraseSlot] { slots.filter { $0 == .rewindFivePhrase || $0 == .rewindTenPhrase } }
    // The app cue follows the phrase's first word; new rows with any other verb join Open.
    private func soundTitle(_ slot: PhraseSlot) -> String {
        switch slot {
        case .switchAppPhrase: return "Switch phrases"
        case .openAppPhrase: return "Open, Show and other phrases"
        default: return slot.soundTitle
        }
    }
    var body: some View {
        ScrollViewReader { reader in
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    HChatSectionTitle(title: slots.first?.settingsTitle ?? "Phrases", symbol: "waveform")
                    Spacer()
                    // Rows save as you type, so Done only closes. Escape does the same.
                    Button("Done", systemImage: "checkmark") { commitFocused(); dismiss() }.buttonStyle(HChatButtonStyle(primary: true)).keyboardShortcut(.cancelAction)
                        .help("Finish editing and close. Phrase changes are saved as you type.")
                }
                if let first = slots.first, let command = HomeCommand.containing(first) {
                    VStack(alignment: .leading, spacing: 9) {
                        CommandEnabledToggle(command: command, isOn: Binding(
                            get: { model.commandAvailability.isEnabled(command) },
                            set: { model.setCommandEnabled($0, command: command) }))
                        Divider()
                        CommandTimingPicker(mode: Binding(
                            get: { model.commandTiming.mode(for: command.id) },
                            set: { model.setCommandTimingMode($0, key: command.id) }), appEnabled: model.commandTimingEnabled,
                            isValid: model.commandTiming.loadValid, commandKey: command.id)
                        Divider()
                        CommandRejectionWordsEditor(entry: Binding(
                            get: { model.commandRejectionWords.entry(for: command.id) },
                            set: { model.setCommandRejectionWords($0, key: command.id) }), isValid: model.commandRejectionWords.loadValid)
                    }
                    .padding(12).hchatWell()
                }
                HStack {
                    if let first = slots.first {
                        // Switch and Open rows form one list. New rows join Open, whose short form
                        // and fallback suit any verb, such as “Launch app”.
                        Button("Add phrase", systemImage: "plus") { add(to: first == .switchAppPhrase ? .openAppPhrase : first) }
                            .accessibilityIdentifier(first.identifier + "Add")
                            .help("Add another way to say this command.")
                    }
                    if slots.contains(.switchAppPhrase) {
                        Button("App spellings…", systemImage: "textformat") { showingAppSpellings = true }
                            .accessibilityIdentifier("appSpellingsButton")
                            .help("Edit other names Hey Mac accepts for each app.")
                    }
                    Button("Sound…", systemImage: "speaker.wave.2") { showingSound = true }
                        .accessibilityIdentifier("configureCommandSound")
                        .help("Choose the sound Hey Mac plays for this command.")
                        .popover(isPresented: $showingSound) {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(listedSlots) { slot in
                                    CommandSoundPicker(control: slot.cue.rawValue, title: listedSlots.count == 1 ? "Sound" : soundTitle(slot),
                                                       defaultCue: slot.cue, preview: model.previewSound)
                                }
                                if slots.contains(.mutePhrase) || slots.contains(.unmutePhrase) {
                                    CommandSoundPicker(control: FeedbackSounds.Cue.microphoneDetected.rawValue, title: "Microphone command heard",
                                                       defaultCue: .microphoneDetected, preview: model.previewSound)
                                }
                            }.padding().frame(minWidth: 300).hchatSheet()
                        }
                }
                if let first = slots.first, first != .sendAgentFlowPhrase {
                    RepeatCountToggle(command: first.rawValue, example: repeatExample(first))
                }
                if let first = slots.first, let command = HomeCommand.containing(first), CommandPlurals.applies(to: command) {
                    CommandPluralsToggle(command: command, choice: Binding(
                        get: { model.commandPlurals.choice(for: command) },
                        set: { model.setCommandPlurals($0, command: command) }), appEnabled: model.commandPluralsEnabled, example: pluralExample(command), hasAlternateSpellings: model.similarPhrases)
                }
                if slots.contains(.spotifyVolumePhrase) {
                    GroupBox("Spotify volume during Voice") { SpotifyVolumeSettings(model: model).padding(4) }
                }
                if !model.similarPhrases { AlternateSpellingsOffNote() }
                if slots.contains(.rewindVideoPhrase) {
                    RewindAmountField(seconds: $model.rewindVideoSeconds, phrase: repeatExample(.rewindVideoPhrase))
                }
                if slots.contains(.playVideoPhrase) {
                    Toggle("Use previous Spotify state", isOn: $model.restoreVideoMusicState)
                        .accessibilityIdentifier(VideoMusicResumeContext.preferenceKey)
                        .help("Pause Spotify only if it was paused while watching this video.")
                    Text("Pause Spotify only if it was paused while watching this video. Leave music that played alongside it alone. Missing history leaves Spotify unchanged.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if slots.contains(.showChatPhrase) {
                    Toggle("Search pinned chats only", isOn: $model.showChatPinnedOnly)
                        .accessibilityIdentifier(ShowChatSettings.pinnedOnlyKey)
                        .help("Limit the search to pinned Codex chats. Turn off to include other chats on this Mac.")
                    Text("On: searches the current Codex sidebar’s pinned chats. Off: includes other local Codex chats. Similar names need a clear best match. This opens the chat without starting Voice.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if let slot = slots.first(where: { $0 == .switchAppPhrase || $0 == .spotifyVolumePhrase || $0 == .outputVolumePhrase || $0 == .youtubeVolumePhrase || $0 == .setSpeedPhrase || $0 == .setZoomPhrase || $0.isHueControl }), let example = slot.example {
                    Text(example).font(.caption).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(listedSlots) { phraseRows(for: $0) }
                    // Below the phrases they complete, inside the scrolling list, so a long
                    // microphone list never pushes the phrases off the sheet. — Claude Opus 5.5
                    if slots.contains(.switchInputPhrase) {
                        Divider()
                        SwitchInputSettingsView(model: model, inputs: model.switchInputMicrophones, commandInputs: model.inputs)
                    }
                    if !explicitRewinds.isEmpty {
                        let count = explicitRewinds.reduce(0) { $0 + model.phraseConfiguration.phrases(for: $1).count }
                        DisclosureGroup("Fixed timings (\(count))", isExpanded: $showingExplicitRewinds) {
                            VStack(alignment: .leading, spacing: 12) {
                                ForEach(explicitRewinds) { slot in
                                    HStack {
                                        Text(slot == .rewindFivePhrase ? "5 seconds" : "10 seconds").font(.headline)
                                        Spacer()
                                        CommandSoundPicker(control: slot.cue.rawValue, title: "Sound", defaultCue: slot.cue,
                                                           preview: model.previewSound)
                                            .fixedSize()
                                    }
                                    phraseRows(for: slot)
                                }
                            }.padding(.top, 8)
                        }.accessibilityIdentifier("explicitRewindPhrases")
                            .help("Show or hide phrases that always rewind 5 or 10 seconds.")
                    }
                }.padding(2)
            }
            .padding(20)
            .settingsDialog(width: 570)
            .onChange(of: addedRow) { _, id in
                if let id {
                    reader.scrollTo(id, anchor: .center)
                    focus = .row(id)
                }
            }
        }
        .settingsSheet(isPresented: $showingAppSpellings) { AppSpellingsView(model: model) }
    }
    private func phraseRows(for slot: PhraseSlot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            editor(slot, id: nil, number: 1, current: model[keyPath: model.phraseKeyPath(for: slot)],
                   text: Binding(get: { model[keyPath: model.phraseKeyPath(for: slot)] },
                                 set: { model.renamePhrase(slot, id: nil, old: model[keyPath: model.phraseKeyPath(for: slot)], new: $0) }))
            ForEach(Array((model.phraseAliases[slot] ?? []).enumerated()), id: \.element.id) { index, row in
                editor(slot, id: row.id, number: index + 2, current: row.text,
                       text: Binding(get: { model.phraseAliases[slot]?.first { $0.id == row.id }?.text ?? "" },
                                     set: { model.renamePhrase(slot, id: row.id, old: model.phraseAliases[slot]?.first { $0.id == row.id }?.text ?? "", new: $0) }))
                    .id(row.id)
            }
        }
    }
    // Each row receives value snapshots, so a transcript update while this sheet is open
    // doesn't recompute every row's spellings.
    private func editor(_ slot: PhraseSlot, id: UUID?, number: Int, current: String, text: Binding<String>) -> some View {
        let field: PhraseFocus = id.map { PhraseFocus.row($0) } ?? .main(slot)
        return TriggerPhraseEditor(model: model, slot: slot, value: current, text: text,
                                   commit: PhraseCommit(field: field, focus: $focus, commit: commit),
                                   id: id, number: number, issue: model.phraseIssue(slot, id: id),
                                   saved: model.phraseDictionaries[slot.spellingKey(for: current)],
                                   similar: model.similarPhrases, dictionaries: model.matchingDictionaries)
            .equatable()
    }
    // A plural the current recognizer accepts only because Plurals is on: not a saved row or
    // listed spelling, and checked with the same pattern detection and highlighting use.
    // — Claude Opus 5.5
    private func pluralExample(_ command: HomeCommand) -> String? {
        guard model.similarPhrases else { return nil }
        for slot in command.slots where !slot.isRetiredWindowPreset {
            for phrase in model.phraseConfiguration.phrases(for: slot) {
                let listed = Set(([phrase] + (model.phraseDictionaries[slot.spellingKey(for: phrase)] ?? slot.stockSpellings(for: phrase, in: model.phraseConfiguration)))
                    .map(PhraseList.key))
                let pattern = PhrasePattern(slot: slot, text: phrase, similar: true, dictionaries: model.matchingDictionaries)
                if let example = CommandPluralsToggle.example(phrases: [phrase], recognizes: { _, plural in
                    !listed.contains(PhraseList.key(plural)) && pattern.kind(for: plural) != nil
                }) { return example }
            }
        }
        return nil
    }
    // The tooltip's example uses the current main phrase; Switch app needs an app name after it.
    private func repeatExample(_ slot: PhraseSlot) -> String {
        let phrase = model[keyPath: model.phraseKeyPath(for: slot)].trimmingCharacters(in: .whitespacesAndNewlines)
        let main = phrase.isEmpty ? slot.defaultText : phrase
        if slot == .switchAppPhrase { return main + " Chrome" }
        if slot == .spotifyVolumePhrase || slot == .outputVolumePhrase || slot == .youtubeVolumePhrase { return main + " forty percent" }
        if slot == .setSpeedPhrase { return main + " Ultrafast" }
        if slot == .lightBrightnessPhrase { return main + " plus ten" }
        if slot == .lightColourPhrase { return main + " blue" }
        if slot == .setZoomPhrase { return main + " 150" } // OI-178/OI-186 — Claude Opus 5.5
        return main
    }
    private func add(to slot: PhraseSlot) {
        commitFocused()
        addedRow = model.addPhraseRow(slot)
    }
    private func commitFocused() { if let field = focus { commit(field) } }
    private func commit(_ field: PhraseFocus) {
        switch field {
        case .main(let slot): model.commitPhraseRow(slot, id: nil)
        case .row(let id): if let slot = model.phraseSlot(containing: id) { model.commitPhraseRow(slot, id: id) }
        }
    }
}

// The one rewind amount. Type a duration or step one second at a time. Values are kept
// within the range Agent Flow accepts.
// Ethan's “any number of seconds” wording, from Claude Opus 5.5's first UX draft.
// The saved amount applies only when no duration is spoken. — GPT-6.1 Sol
private struct RewindAmountField: View {
    @Binding var seconds: Int
    let phrase: String
    static func help(_ phrase: String) -> String {
        "Say a phrase followed by a number of seconds, such as “\(phrase) thirty seconds”. Up to \(VideoCommand.durationRange.upperBound.formatted()). Without a number, finish the phrase or add ‘now’ to use the saved amount."
    }
    static func amount(_ seconds: Int) -> String { seconds == 1 ? "1 second" : "\(seconds.formatted()) seconds" }
    var body: some View {
        let range = VideoCommand.durationRange
        let value = $seconds.changes(in: range)
        VStack(alignment: .leading, spacing: 6) {
            Text(Self.help(phrase)).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("rewindVideoSecondsHelp")
            HStack(spacing: 6) {
                Text("Without a number, rewind by")
                TextField("Seconds", value: value, format: .number)
                    .labelsHidden().textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing).frame(width: 64)
                    .accessibilityLabel("Rewind seconds without a number").accessibilityIdentifier("rewindVideoSeconds")
                    .help("Seconds to rewind when the phrase has no number.")
                Stepper("Rewind seconds without a number", value: value, in: range).labelsHidden()
                    .help("Seconds to rewind when the phrase has no number.")
                Text(seconds == 1 ? "second" : "seconds")
            }
        }
    }
}

// One editor within App prefixes. The native app catalog supplies choices; GateModel owns the
// saved configuration shared by Switch and Open. Editing never opens an app. — GPT-6.1 Sol
private struct AppSpellingsView: View {
    private static let finishEditingHelp = "Save or cancel your changes first."
    // Reads only the app spellings, so the long app list isn't rebuilt on every transcript update.
    let model: GateModel
    @State private var names: AppNameSpellings
    @DismissSettings private var dismiss
    @State private var apps: [AppCandidate] = []
    @State private var loaded = false
    @State private var selectedID: String? = nil
    @State private var search = ""
    @State private var editing = false
    @State private var editingExclusions = false
    @State private var draft = ""
    @FocusState private var editorFocused: Bool
    init(model: GateModel) {
        self.model = model
        _names = State(initialValue: model.appNameSpellings)
    }
    private var selected: AppCandidate? { apps.first { $0.id == selectedID } }
    private var filtered: [AppCandidate] {
        let key = AppResolver.key(search)
        return key.isEmpty ? apps : apps.filter { $0.names.contains { AppResolver.key($0).contains(key) } }
    }
    private var validation: String? {
        do {
            let values = try AppNameSpellings.parse(draft)
            guard let selected else { return nil }
            if editingExclusions { return nil }
            let conflicts = names.conflicts(values, for: selected.id, among: apps)
            return conflicts.isEmpty ? nil : "Already used by \(conflicts.joined(separator: ", "))."
        } catch { return error.localizedDescription }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HChatSectionTitle(title: "App spellings", symbol: "app.dashed")
                Spacer()
                Button("Done", systemImage: "checkmark") { dismiss() }.disabled(editing)
                    .accessibilityIdentifier("appSpellingsClose")
                    .help(editing ? Self.finishEditingHelp : "Close the list of app names and spellings.")
            }
            Text("Other names Hey Mac accepts for each app, for every app phrase. App names work unless excluded.")
                .font(.callout).foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Find an app", text: $search).textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("appSpellingSearch")
                        .help(editing ? Self.finishEditingHelp : "Filter the list by app name.")
                    List(filtered, id: \.id, selection: $selectedID) { app in
                        Text(app.displayName).tag(app.id)
                    }.accessibilityIdentifier("appSpellingApps")
                        .help(editing ? Self.finishEditingHelp : "Choose an app to edit its spoken names without opening it.")
                }.frame(width: 180).disabled(editing)
                if let selected {
                    spellingDetail(selected)
                } else {
                    Group {
                        if !loaded { DelayedProgress(label: "Loading apps…", showsLabel: true) }
                        else { Text(filtered.isEmpty ? "No apps found" : "Select an app").foregroundStyle(.secondary) }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }.padding(16).frame(height: 460)
        .settingsDialog(width: 600)
            .interactiveDismissDisabled(editing)
            .onExitCommand { if editing { editing = false } else { dismiss() } }
            .onReceive(model.$appNameSpellings) { names = $0 }
            .task {
                apps = await model.appSpellingChoices()
                selectedID = apps.first { !names.spellings(for: $0.id).isEmpty }?.id ?? apps.first?.id
                loaded = true
            }
    }
    @ViewBuilder private func spellingDetail(_ app: AppCandidate) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(app.displayName).font(.headline).accessibilityIdentifier("appSpellingSelection")
            if editing {
                Text(editingExclusions ? "One per line. Matches whole spoken names only. Leave empty to exclude nothing." :
                    "One per line. Leave empty to use app names only.").font(.caption).foregroundStyle(.secondary)
                TextEditor(text: $draft).font(.body.monospaced()).frame(height: CGFloat(min(14, max(5, draft.components(separatedBy: .newlines).count))) * 20).border(.separator)
                    .accessibilityLabel(editingExclusions ? "Excluded names" : "App spellings")
                    .accessibilityIdentifier(editingExclusions ? "appNameExclusionEditor" : "appSpellingEditor")
                    .help(editingExclusions ? "Spoken names Hey Mac won’t accept for this app, one per line." : "Other names for this app, one per line.")
                    .focused($editorFocused)
                if let validation { Text(validation).font(.caption).foregroundStyle(.red).accessibilityIdentifier("appSpellingError") }
                // An edit inside the sheet uses Save; Done closes the sheet.
                HStack {
                    Button("Cancel", systemImage: "xmark") { editing = false }.accessibilityIdentifier("appSpellingCancel")
                        .help("Discard changes to these names.")
                    Spacer()
                    Button("Save", systemImage: "checkmark") {
                        guard let values = try? AppNameSpellings.parse(draft), validation == nil else { return }
                        if editingExclusions { model.appNameSpellings.exclusionOverrides[app.id] = values }
                        else { model.appNameSpellings.overrides[app.id] = values }
                        editing = false
                    }.disabled(validation != nil).accessibilityIdentifier("appSpellingSave")
                        .help(validation ?? (editingExclusions ? "Ignore these names when switching to this app." : "Accept these spellings when switching to this app."))
                }
            } else {
                let values = names.spellings(for: app.id)
                if values.isEmpty {
                    Text("App names only").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(values, id: \.self) { Text($0).textSelection(.enabled) }
                        .accessibilityIdentifier("appSpellingList")
                        .help("Select and copy an alternate name for this app.")
                }
                HStack {
                    Button("Edit spellings…", systemImage: "pencil") {
                        draft = values.joined(separator: "\n"); editingExclusions = false; editing = true; editorFocused = true
                    }.accessibilityIdentifier("appSpellingEdit")
                        .help("Change the spoken names that open this app.")
                    Spacer()
                    if names.overrides[app.id] != nil {
                        Button("Restore built-in spellings", systemImage: "arrow.counterclockwise") { model.appNameSpellings.overrides[app.id] = nil }
                            .accessibilityIdentifier("appSpellingRestore")
                            .help("Discard edits and use built-in spellings for this app.")
                    }
                }
                let excluded = names.excludedNames(for: app.id)
                Text("Excluded names").font(.callout).accessibilityAddTraits(.isHeader)
                Text(excluded.isEmpty ? "No excluded names" : excluded.joined(separator: ", "))
                    .font(.callout).foregroundStyle(.secondary).lineLimit(2)
                    .accessibilityIdentifier("appNameExclusionList")
                // Keep both actions readable at the app editor's normal width. The horizontal
                // row clipped Restore's label in the installed UI. Found/fixed by GPT-6.1 Sol.
                VStack(alignment: .leading, spacing: 8) {
                    Button("Edit excluded names…", systemImage: "pencil") {
                        draft = excluded.joined(separator: "\n"); editingExclusions = true; editing = true; editorFocused = true
                    }.accessibilityIdentifier("appNameExclusionEdit")
                        .help("Set spoken names Hey Mac won’t accept for this app.")
                    if names.exclusionOverrides[app.id] != nil {
                        Button("Restore built-in excluded names", systemImage: "arrow.counterclockwise") { model.appNameSpellings.exclusionOverrides[app.id] = nil }
                            .accessibilityIdentifier("appNameExclusionRestore")
                            .help("Discard edits and use built-in excluded names for this app.")
                    }
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// Slash entry such as "Open app / Switch app" becomes rows only on Return, leaving the field or
// leaving the window, never while typing. Each field commits only itself.
private struct PhraseCommit: ViewModifier {
    let field: PhraseFocus
    var focus: FocusState<PhraseFocus?>.Binding
    let commit: (PhraseFocus) -> Void
    @Environment(\.controlActiveState) private var activeState
    func body(content: Content) -> some View {
        content
            .focused(focus, equals: field)
            .onSubmit { commit(field) }
            .onChange(of: focus.wrappedValue == field) { focused, now in if focused, !now { commit(field) } }
            .onChange(of: activeState) { _, state in if state == .inactive, focus.wrappedValue == field { commit(field) } }
            .onDisappear { if focus.wrappedValue == field { commit(field) } }
    }
}

// A repeat for the same action is redundant (grey); a phrase another action already owns is
// ignored for this one (red, with the existing warning icon).
private struct PhraseIssueText: View {
    let issue: PhraseConfiguration.Issue?
    let identifier: String
    var body: some View {
        switch issue {
        case .conflict(let owner):
            Label(Self.text(owner), systemImage: "exclamationmark.triangle").foregroundStyle(.red).accessibilityIdentifier(identifier)
        case .duplicate(let owner):
            Text(Self.text(owner)).foregroundStyle(.secondary).accessibilityIdentifier(identifier)
        case nil:
            EmptyView()
        }
    }
    // Every section label is a phrase or prefix name, such as "Already an end phrase".
    static func text(_ owner: PhraseSlot) -> String {
        let name = owner.label.lowercased()
        return "Already \("aeiou".contains(name.first ?? " ") ? "an" : "a") \(name)"
    }
}

// Editing phrases is always available. Video commands need a live Agent Flow connection, so
// the connection notice appears only while it's missing. Outcomes go to Last command.
struct BridgeConnection: View {
    let model: GateModel
    let availability: CommandAvailability
    @ObservedObject var bridge: VideoBridge
    private var available: Bool { bridge.availability.isAvailable }
    var body: some View {
        if !available && HomeIntegration.video.commands.contains(where: availability.isEnabled) {
            HStack(spacing: 5) {
                Image(systemName: "info.circle").foregroundStyle(.secondary).accessibilityHidden(true)
                Link(bridge.availability == .unavailable(.incompatible) ? "Update Agent Flow Bridge" : "Connect Agent Flow Bridge",
                     destination: VideoBridge.installURL)
                    .help(bridge.availability.detail)
                    .accessibilityIdentifier("installAgentFlowBridgeLink")
                Spacer(minLength: 8)
                if bridge.availability == .checking {
                    DelayedProgress(label: "Checking Agent Flow")
                } else {
                    Button { model.refreshVideoBridge() } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.borderless).help("Check Agent Flow Bridge again")
                        .accessibilityLabel("Check Agent Flow Bridge again")
                        .accessibilityIdentifier("videoBridgeRefreshButton")
                }
            }
        }
    }
}

struct SpellingCountButton: View {
    let count: Int
    let unused: Int
    var identifier: String? = nil
    let edit: () -> Void

    private var title: String {
        switch count {
        case 0: return "Add alternate spellings…"
        case 1: return "1 alternate spelling…"
        default: return "\(count) alternate spellings…"
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Button(title, systemImage: count == 0 ? "plus" : "pencil", action: edit)
                .help("Edit other ways speech recognition might write this phrase.")
                .accessibilityIdentifier(identifier ?? "speakerPrefixSpellings")
            if unused > 0 {
                Text("\(unused) not used").foregroundStyle(.secondary)
                    .help("These spellings aren’t used by this phrase.")
            }
        }.font(.caption)
    }
}

private struct AlternateSpellingsOffNote: View {
    var body: some View {
        Text("Alternate spellings are off in Settings.").font(.caption).foregroundStyle(.secondary)
    }
}

// One phrase and its alternate spellings. The count and the editor use one list: this trigger's
// saved spellings, or its built-in ones when none are saved. The list opens in the editor, so the
// row doesn't repeat it. Entries recognition can't use right now are counted as unused.
private struct TriggerPhraseEditor: View, Equatable {
    let model: GateModel
    let slot: PhraseSlot
    let value: String // Snapshot of the text, for comparison; a Binding reads the live value.
    @Binding var text: String
    let commit: PhraseCommit
    let id: UUID?
    let number: Int
    let issue: PhraseConfiguration.Issue?
    let saved: [String]?
    let similar: Bool
    let dictionaries: PhraseDictionaries
    @State private var showingDictionary = false
    init(model: GateModel, slot: PhraseSlot, value: String, text: Binding<String>, commit: PhraseCommit, id: UUID?, number: Int,
         issue: PhraseConfiguration.Issue?, saved: [String]?, similar: Bool, dictionaries: PhraseDictionaries) {
        self.model = model; self.slot = slot; self.value = value; _text = text; self.commit = commit; self.id = id
        self.number = number; self.issue = issue; self.saved = saved; self.similar = similar; self.dictionaries = dictionaries
    }
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.slot == rhs.slot && lhs.value == rhs.value && lhs.id == rhs.id && lhs.number == rhs.number && lhs.issue == rhs.issue
            && lhs.saved == rhs.saved && lhs.similar == rhs.similar && lhs.dictionaries == rhs.dictionaries
    }
    private var builtIn: [String] { slot.stockSpellings(for: value, in: model.phraseConfiguration) }
    private var identifier: String { slot.identifier + (id == nil ? "" : String(number)) }
    private var listed: [String] { saved ?? builtIn }
    private var unused: Int {
        guard similar, !listed.isEmpty else { return 0 }
        let pattern = PhrasePattern(slot: slot, text: value, similar: similar, dictionaries: dictionaries)
        let recognized = Set(PhraseMatcher.knownSpellings(for: value, similar: pattern.similar, ending: slot.ending,
                                                         dictionaries: pattern.dictionaries).dropFirst().map(PhraseList.key))
        return listed.filter { !recognized.contains(PhraseList.key($0)) }.count
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Phrase", text: $text).textFieldStyle(.roundedBorder)
                    .accessibilityLabel("\(slot.label) \(number)").accessibilityIdentifier(identifier)
                    .modifier(commit)
                    .help("A phrase that runs this command. Capitalization and punctuation don’t matter.")
                if let id {
                    Button("Remove", systemImage: "minus.circle") { model.removePhraseRow(slot, id: id) }
                        .accessibilityIdentifier(identifier + "Remove")
                        .help("Remove this phrase and keep the command’s other phrases.")
                } else if !slot.isDefault(value) {
                    Button("Restore default", systemImage: "arrow.counterclockwise") { text = slot.defaultText }
                        .accessibilityIdentifier(identifier + "Reset")
                        .help("Replace this phrase with the original wording.")
                }
            }
            PhraseIssueText(issue: issue, identifier: identifier + "Issue")
            if !PhraseMatcher.words(value).isEmpty {
                SpellingCountButton(count: listed.count, unused: unused, identifier: identifier + "EditSpellings") {
                    showingDictionary = true
                }
            }
        }
        .padding(12).hchatWell()
        .settingsSheet(isPresented: $showingDictionary) {
            PhraseDictionaryEditor(slot: slot, phrase: value, dictionary: Binding(
                get: { model.phraseDictionaries[slot.spellingKey(for: value)] },
                set: { model.phraseDictionaries[slot.spellingKey(for: value)] = $0 }),
                builtIn: builtIn, similar: similar,
                validate: { model.spellingConflict($0, for: slot, phrase: value) })
        }
    }
}

// Refactor of PhraseSpellings’ existing dictionary editor. The owning command panel
// now displays the recognized forms; this sheet only edits that trigger’s dictionary. — GPT-6.1 Sol
struct PhraseDictionaryEditor: View {
    let slot: PhraseSlot?
    let phrase: String
    @Binding var dictionary: [String]?
    let builtIn: [String]
    let similar: Bool
    let validate: ([String]) -> String?
    @DismissSettings private var dismiss
    @State private var draft = ""
    @State private var error: String?
    @State private var importing = false
    // Same finish as the other draft editors: Cancel discards, Done saves a valid list and closes.
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    HChatSectionTitle(title: "Alternate spellings", symbol: "character.book.closed.fill")
                    Text("For “\(phrase)”").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel", systemImage: "xmark") { dismiss() }.keyboardShortcut(.cancelAction)
                    .help("Discard changes to these spellings.")
                Button("Done", systemImage: "checkmark") { finish() }.accessibilityIdentifier("phraseDictionarySave").help("Save these spellings.")
            }
            Text("One per line. Leave empty to use only the phrase.")
                .font(.caption).foregroundStyle(.secondary)
            if !similar {
                Label("Recognize alternate spellings is off in Settings, so these aren't used.", systemImage: "info.circle")
                    .font(.caption)
            }
            TextEditor(text: $draft).font(.body.monospaced()).frame(height: CGFloat(min(14, max(5, draft.components(separatedBy: .newlines).count))) * 20).border(.separator)
                .accessibilityLabel("Alternate spellings").accessibilityIdentifier("phraseDictionaryEditor")
                .help("Other ways speech recognition may write this phrase, one per line.")
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.caption).textSelection(.enabled)
            }
            HStack {
                Button("Import text file…", systemImage: "square.and.arrow.down") { importing = true }.accessibilityIdentifier("phraseDictionaryImport").help("Add spellings from a text file, one per line.")
                if dictionary != nil && !builtIn.isEmpty {
                    Button("Restore built-in spellings", systemImage: "arrow.counterclockwise") { dictionary = nil; dismiss() }
                        .accessibilityIdentifier("phraseDictionaryRestore")
                        .help("Discard edits and use built-in spellings for this phrase.")
                }
                Spacer()
            }
        }
        .padding(20).settingsDialog(width: 540).interactiveDismissDisabled()
        .onAppear { draft = (dictionary ?? builtIn).joined(separator: "\n") }
        .onChange(of: draft) { error = nil }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText]) { result in
            switch result {
            case .success(let url):
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                do { draft = try PhraseDictionary.read(url, for: slot).joined(separator: "\n"); error = nil }
                catch { self.error = error.localizedDescription }
            case .failure(let failure): error = failure.localizedDescription
            }
        }
    }
    private func finish() {
        do {
            let entries = try PhraseDictionary.parse(draft, for: slot)
            if let issue = validate(entries) { error = issue; return }
            let keys = entries.map(PhraseList.key)
            // Store nothing when the list matches the built-in one, so later built-in updates
            // still apply. An empty list with no built-ins also needs no saved entry.
            if keys == builtIn.map(PhraseList.key) || (entries.isEmpty && builtIn.isEmpty) {
                if dictionary != nil { dictionary = nil }
            } else {
                dictionary = entries
            }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

private extension AppUpdater {
    static let unavailableHelp = "Updates aren’t available in this build."
    var checkHelp: String {
        guard configured else { return Self.unavailableHelp }
        return canCheck ? "Look for a newer version of Hey Mac." : "Wait for the updater to finish its current task."
    }
}

struct UpdateSettingsSection: View {
    @ObservedObject var updater: AppUpdater

    var body: some View {
        Section("Updates", symbol: "arrow.down.circle.fill") {
            if !updater.configured { Text(AppUpdater.unavailableHelp).foregroundStyle(.secondary) }
            Button("Check for Updates…", systemImage: "arrow.clockwise") { updater.checkForUpdates() }
                .disabled(!updater.canCheck)
                .help(updater.checkHelp)
            Toggle("Check for updates automatically", isOn: Binding(
                get: { updater.automaticChecks }, set: { updater.automaticChecks = $0 }))
                .disabled(!updater.configured)
                .help(updater.configured ? "Check for new versions in the background." : AppUpdater.unavailableHelp)
            Toggle("Download updates automatically", isOn: Binding(
                get: { updater.automaticDownloads }, set: { updater.automaticDownloads = $0 }))
                .disabled(!updater.configured || !updater.automaticChecks)
                .help(!updater.configured ? AppUpdater.unavailableHelp : updater.automaticChecks ? "Download new versions in the background." : "Turn on automatic update checks first.")
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Restart automatically to install updates", isOn: $updater.automaticRestarts)
                    .toggleStyle(.checkbox)
                    .accessibilityIdentifier(AppUpdater.automaticRestartsKey)
                    .help("Restart Hey Mac to install downloaded updates.")
                Text("Turn off to install downloaded updates when you quit Hey Mac.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct SettingsView: View {
    @AppStorage(VoiceChatReuseSettings.enabledKey) private var reuseVoiceChat = VoiceChatReuseSettings.enabledDefault
    // Same fresh-install fallback as VoiceChatReuseSettings (off since 7 Dec 2026); a
    // saved value always wins. A separate literal here could disagree with the reader.
    @AppStorage(VoiceChatReuseSettings.pinnedOnlyKey) private var reuseVoiceChatOnlyIfPinned = VoiceChatReuseSettings.pinnedOnlyDefault
    @ObservedObject var model: GateModel
    @ObservedObject var zoom: InterfaceZoom
    @ObservedObject var updater: AppUpdater
    @Environment(\.openWindow) private var openWindow
    // This button's own progress and result. model.busy also covers other actions, and the
    // model's error otherwise shows only on Home.
    @State private var settingUltrafast = false
    @State private var ultrafastResult: (message: String, failed: Bool)?
    @State private var showRepeatHelp = false
    @State private var removingSpeechModel: SpeechModel?
    @State private var speechModelRemovalError: String?
    @State private var opensAtSpeechModels: Bool
    @State private var speechModelFrames = SpeechModelRevealFrames()
    @State private var settingsViewport = CGSize.zero
    @State private var settingsWindowAttached = false
    @State private var speechModelScrollAttempt: SpeechModelScrollAttempt?
    @FocusState private var speechModelsFocused: Bool

    // Keep the requested initial focus after acknowledgement, so opening the window
    // cannot pull the scroll back to its first ordinary control. Found and fixed by
    // GPT-6.1 Sol. — GPT-6.1 Sol
    init(model: GateModel, zoom: InterfaceZoom, updater: AppUpdater) {
        _model = ObservedObject(wrappedValue: model)
        _zoom = ObservedObject(wrappedValue: zoom)
        _updater = ObservedObject(wrappedValue: updater)
        _opensAtSpeechModels = State(initialValue: model.speechModels.revealRequest != nil)
    }
    var body: some View {
        if opensAtSpeechModels {
            settingsForm.defaultFocus($speechModelsFocused, true, priority: .userInitiated)
        } else {
            settingsForm
        }
    }
    private var settingsForm: some View {
        ScrollViewReader { scroll in
        Form {
            Section {
                LabeledContent("Version", value: AppVersion.display).accessibilityIdentifier("appVersion")
                // Ethan: "after the build number, show a 'Last updated' label followed by the
                // date and time". The version row above stays byte-identical. — Claude Opus 5.5
                LabeledContent("Last updated", value: InstalledBuildRecord.atLaunchText)
                    .accessibilityIdentifier("appLastUpdated")
                    .help("When this build was installed on this Mac. Unavailable if Hey Mac could not confirm the minute it was installed.")
            } header: {
                HStack(spacing: 6) {
                    MenuBarIcon(enabled: true).accessibilityHidden(true)
                    Text("About").font(.system(.headline, design: .rounded))
                }.textCase(nil).hchatRibbon()
            }
            Section("Automatic video pauses", symbol: "play.rectangle") {
                VideoSpeechSetting(model: model, disabled: !model.hasVideoCommand, showReduction: true)
            }
            VoiceClaritySettingsSection(clarity: model.voiceClarity)
            Section("Voice chats", symbol: "phone.fill") {
                VoiceChatReuseSettingsRows(enabled: $reuseVoiceChat, pinnedOnly: $reuseVoiceChatOnlyIfPinned)
                if model.skydiveStopConfigured || model.stopSkydiveBeforeVoice {
                    Toggle("Stop Skydive before a new Voice call", isOn: $model.stopSkydiveBeforeVoice)
                        .accessibilityIdentifier("stopSkydiveBeforeVoice")
                        .help(model.skydiveStopConfigured ? "Stop Skydive before starting a Voice call with the spoken start phrase." : "Add the Stop Skydive custom command to use this setting.")
                    Text(model.skydiveStopConfigured ? "Only when you say the start phrase." : "The Stop Skydive custom command is missing.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button(settingUltrafast ? "Setting Ultrafast…" : "Set Voice to Ultrafast", systemImage: "bolt") { setUltrafast() }
                    .disabled(model.busy || settingUltrafast).accessibilityIdentifier("setVoiceUltrafast")
                    .help(settingUltrafast ? "Changing the speed for this call…" : model.busy ? ControlHelp.busy : "Try Ultrafast in the current Voice chat. New chat settings stay the same.")
                if let ultrafastResult {
                    Text(ultrafastResult.message).foregroundStyle(ultrafastResult.failed ? Color.red : Color.secondary)
                        .textSelection(.enabled).accessibilityIdentifier("setVoiceUltrafastResult")
                }
            }
            Section("Integrations", symbol: "puzzlepiece.extension") {
                VoiceStartupSettingsRow(model: model)
            }
            NotificationReplySettingsSection.live(model: model)
            // Custom commands, including their file and recovery controls, are edited only on Home.
            Section("Automatic Listening", symbol: "mic.fill") {
                HStack {
                    ListeningAutomationToggle(model: model)
                    ListeningSettingsButton(model: model)
                }
                Text(model.listeningRule.condition.label).foregroundStyle(.secondary)
                DockStatus(dock: model.dock)
            }
            // Home owns phrases, spellings, the microphone and each command's sound. Settings keeps
            // only app-wide choices, with one way back to Home.
            Section("Recognition", symbol: "waveform") {
                // Ethan rarely changes Sentence timing or Plurals. Keep both app settings off Home.
                Toggle(isOn: $model.commandTimingEnabled) {
                    HStack(spacing: 6) {
                        Text(CommandTimingCopy.title)
                        CommandInfoButton(title: CommandTimingCopy.title, detail: CommandTimingCopy.detail)
                    }
                }
                .accessibilityIdentifier("commandTimingEnabled")
                .help(CommandTimingCopy.appHelp)
                Toggle("Plurals", isOn: $model.commandPluralsEnabled)
                    .accessibilityIdentifier("commandPluralsEnabled")
                    .help(CommandPluralsToggle.help)
                Toggle("Recognize alternate spellings", isOn: $model.similarPhrases)
                    .accessibilityIdentifier("similarPhrases")
                    .help("Accept alternate spellings for saved phrases. Turn off to require an exact match.")
                Text(model.similarPhrases ? "Also matches each phrase’s alternate spellings." : "Phrases must match exactly. Capitalization, spaces and punctuation can differ.")
                    .foregroundStyle(.secondary)
                if (model.commandAvailability.isEnabled(.wakePhrase) && !model.hasPhrase(.wakePhrase))
                    || (model.commandAvailability.isEnabled(.sleepPhrase) && !model.hasPhrase(.sleepPhrase)) {
                    Label("Add a wake phrase and an end phrase on Home.", systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                }
                HStack(alignment: .top) {
                    Text(RepeatCountToggle.settingsHelp).foregroundStyle(.secondary)
                    Button { showRepeatHelp = true } label: { Image(systemName: "info.circle") }
                        .buttonStyle(.borderless).accessibilityLabel("About Repeat count")
                        .help("See how to repeat a command by saying a number after it.")
                        .popover(isPresented: $showRepeatHelp) {
                            VStack(alignment: .leading, spacing: 12) {
                                HChatSectionTitle(title: "Repeat count", symbol: "repeat")
                                Text(RepeatCountToggle.guide).textSelection(.enabled)
                            }.padding().frame(width: 350).hchatSheet()
                        }
                }.accessibilityIdentifier("repeatCountHelp")
                Button("Edit phrases on Home", systemImage: "pencil") { model.revealHome(.commands) }
                    .accessibilityIdentifier("phraseSettingsHome")
                    .help("Go to Commands on Home. Open a command’s settings to change its phrases.")
                Button(model.checkingSpeech ? "Checking speech…" : "Check speech recognition", systemImage: "waveform") { model.checkSpeech() }
                    .disabled(model.speechCheckUnavailableReason != nil)
                    .accessibilityIdentifier("speechCheck")
                    .help(model.speechCheckUnavailableReason ?? "Check speech recognition with sample recordings. Listening pauses during the check.")
                Text(model.speechCheckUnavailableReason ?? "Checks bundled recordings locally. Pauses Hey Mac listening during the check.")
                    .font(.caption).foregroundStyle(.secondary)
                if !model.speechCheckText.isEmpty {
                    Text(model.speechCheckText).textSelection(.enabled)
                        .accessibilityIdentifier("speechCheckResult")
                }
            }
            // Ethan's page for downloading and removing models. Choosing one stays on Home.
            SpeechModelLibrarySection(library: model.speechModels, selection: model.speechSelection, error: speechModelRemovalError,
                download: { model.downloadSpeechModel($0, select: model.pendingSpeechModel == $0) },
                cancel: { model.cancelSpeechModelDownload($0) },
                remove: { speechModelRemovalError = nil; removingSpeechModel = $0 },
                chooseOnHome: { model.revealHome(.speechModel) }, headingFocus: $speechModelsFocused)
            DisabledCommandsSection(model: model)
            Section("Resources", symbol: "cpu") {
                ResourceStatus(workerResources: model.speechWorkerResources)
                Text(model.computeText)
                Text(model.computeDetail).foregroundStyle(.secondary)
                Text("CPU includes audio capture, conversion, decoding and app controls. Neural Engine utilization is not measured.")
                    .foregroundStyle(.secondary)
            }
            Section("Sounds", symbol: "speaker.wave.2.fill") {
                Toggle("Sound effects", isOn: $model.soundEffects).accessibilityIdentifier("soundEffects").help("Play the sounds configured for commands. Highlighting alone doesn't mean an action completed.")
                LabeledContent("Volume") {
                    HStack {
                        Slider(value: $model.soundEffectsVolume, in: 0...1)
                            .accessibilityLabel("Sound effects volume").accessibilityIdentifier("soundEffectsVolume")
                            .help(model.soundEffects ? "Adjust command sounds without changing Mac volume." : "Turn on Sound effects first.")
                        Text("\(Int((model.soundEffectsVolume * 100).rounded()))%").monospacedDigit().frame(minWidth: 38)
                    }
                }.disabled(!model.soundEffects)
                Text("Choose each command’s sound from its gear on Home.").foregroundStyle(.secondary)
            }
            Section("Agent Flow", symbol: "waveform") {
                LabeledContent("Minimum time between recording commands") {
                    Stepper(value: $model.agentFlowRecordingIntervalMilliseconds, in: AgentFlowRecording.intervalRange, step: 50) {
                        let milliseconds = model.agentFlowRecordingIntervalMilliseconds
                        Text(milliseconds == 0 ? "Off" : "\(milliseconds) ms").monospacedDigit()
                    }
                    .accessibilityLabel("Minimum time between recording commands")
                    .accessibilityIdentifier(AgentFlowRecording.intervalKey)
                    .help("Set the minimum time between Start and Stop in Agent Flow. Only the last request runs after the wait.")
                }
                Text("The first command runs straight away. If you say Start or Stop again during the wait, Hey Mac keeps only the last request.")
                    .foregroundStyle(.secondary)
            }
            Section("Spotify", symbol: "music.note") { SpotifyVolumeSettings(model: model) }
            Section("Transcript Archive", symbol: "archivebox.fill") {
                Toggle("Save transcripts", isOn: $model.saveTranscripts).accessibilityIdentifier("saveTranscripts").help("Save what Hey Mac hears as local JSON files. Audio isn’t saved.")
                Text("Saves local recognition as JSON with rough phrase timestamps. May include background speech. Audio isn't saved.").foregroundStyle(.secondary)
                Text(TranscriptArchive.directory.path).textSelection(.enabled).accessibilityIdentifier("transcriptArchivePath")
                Text(TranscriptBackupConfiguration.message).foregroundStyle(.secondary)
                    .accessibilityIdentifier("transcriptBackupStatus")
                if let error = model.archiveError { Text(error).foregroundStyle(.red).accessibilityIdentifier("transcriptArchiveError") }
            }
            UpdateSettingsSection(updater: updater)
            Section("Diagnostics", symbol: "stethoscope") { DiagnosticsView() }
            Section("Appearance", symbol: "paintpalette.fill") {
                Toggle("Dark theme", isOn: $model.darkTheme)
                    .accessibilityIdentifier("darkTheme")
                    .help("Use a dark background in Hey Mac.")
                WindowDisplaySettings()
                Toggle("Bring Home forward when a phrase is heard", isOn: $model.bringHomeForward)
                    .accessibilityIdentifier("bringHomeForward")
                    .help("Show Home in front when Hey Mac hears a phrase.")
                LabeledContent("Zoom") {
                    HStack {
                        Button("−") { zoom.decrease() }.disabled(!zoom.canDecrease).accessibilityLabel("Zoom Out").help(zoom.decreaseHelp)
                        Text("\(Int((zoom.scale * 100).rounded()))%").monospacedDigit()
                            .accessibilityIdentifier("zoomValue")
                        Button("+") { zoom.increase() }.disabled(!zoom.canIncrease).accessibilityLabel("Zoom In").help(zoom.increaseHelp)
                        Button("Actual Size", systemImage: "arrow.counterclockwise") { zoom.reset() }.help(InterfaceZoom.resetHelp)
                    }
                }
            }
        }
        .hchatForm()
        .font(.system(size: 13 * zoom.scale))
        .controlSize(zoom.scale >= 1.3 ? .large : .regular)
        .frame(minWidth: 440, idealWidth: 560, maxWidth: .infinity,
               minHeight: 420, idealHeight: 660, maxHeight: .infinity)
        .coordinateSpace(name: SpeechModelLibrarySection.viewportSpace)
        .background(GeometryReader { geometry in
            Color.clear.preference(key: SpeechModelViewportSize.self, value: geometry.size)
        })
        .background(SpeechModelWindowAttachment { attached in
            settingsWindowAttached = attached
            if attached { revealSpeechModels(using: scroll) }
        })
        .onPreferenceChange(SpeechModelRevealFrames.self) { frames in
            speechModelFrames = frames
            revealSpeechModels(using: scroll)
        }
        .onPreferenceChange(SpeechModelViewportSize.self) { size in
            settingsViewport = size ?? .zero
            revealSpeechModels(using: scroll)
        }
        // This nested library is its own observable owner. Published emits before
        // storage changes, so read its current request on the next main-queue turn.
        // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
        .onReceive(model.speechModels.$revealRequest) { request in
            guard let request else { return }
            DispatchQueue.main.async {
                guard model.speechModels.revealRequest == request else { return }
                speechModelsFocused = true
                revealSpeechModels(using: scroll)
            }
        }
        // Presented from the Form, so live download progress can't dismiss it.
        .confirmationDialog(Text(removingSpeechModel.map { "Remove \($0.title)?" } ?? "Remove speech model?"),
                            isPresented: Binding(get: { removingSpeechModel != nil }, set: { if !$0 { removingSpeechModel = nil } }),
                            titleVisibility: .visible, presenting: removingSpeechModel) { choice in
            Button("Remove", role: .destructive) {
                do { try model.removeSpeechModel(choice) } catch { speechModelRemovalError = error.localizedDescription }
            }.accessibilityIdentifier("speechModelConfirmRemove")
                .help("Delete this model’s downloaded files from this Mac.")
            Button("Cancel", role: .cancel) {}
                .help("Keep the downloaded model on this Mac.")
        } message: { choice in
            Text("Deletes its downloaded files\(model.speechModels.status(choice).bytes.map { " (\(SpeechModelText.size($0)))" } ?? ""). You can download it again here later.")
        }
        .modifier(CommandSettingsHost(model: model, origin: .settings))
        }
    }

    private func revealSpeechModels(using scroll: ScrollViewProxy) {
        guard let request = model.speechModels.revealRequest, settingsWindowAttached,
              settingsViewport.width > 0, settingsViewport.height > 0 else { return }
        let viewport = CGRect(origin: .zero, size: settingsViewport).insetBy(dx: -1, dy: -1)
        if let bounds = speechModelFrames.visibleBounds, viewport.contains(bounds) {
            DispatchQueue.main.async {
                guard model.speechModels.revealRequest == request, settingsWindowAttached,
                      let current = speechModelFrames.visibleBounds,
                      CGRect(origin: .zero, size: settingsViewport).insetBy(dx: -1, dy: -1).contains(current) else { return }
                Diagnostics.shared.record("speechModels.navigation", info: ["phase": "revealed"])
                model.speechModels.revealRequest = nil
            }
        } else {
            let attempt = SpeechModelScrollAttempt(request: request, frames: speechModelFrames, viewport: settingsViewport)
            guard speechModelScrollAttempt != attempt else { return }
            speechModelScrollAttempt = attempt
            DispatchQueue.main.async {
                guard model.speechModels.revealRequest == request, settingsWindowAttached else { return }
                speechModelsFocused = true
                scroll.scrollTo(SpeechModelLibrarySection.anchor, anchor: .top)
                Diagnostics.shared.record("speechModels.navigation", info: ["phase": "scroll-requested"])
            }
        }
    }
    // Same action as the menu and Shortcuts; only the shown result differs. Result messages come
    // from GateModel and CodexChatSpeed, so Settings adds no second wording for them.
    private func setUltrafast() {
        settingUltrafast = true
        ultrafastResult = nil
        Task { @MainActor in
            defer { settingUltrafast = false }
            do {
                let message = try await model.performShortcut(.ultrafast)
                ultrafastResult = (message, false)
            } catch is CancellationError {
            } catch {
                ultrafastResult = (error.localizedDescription, true)
            }
        }
    }
}

private struct SpotifyVolumeStatus: View {
    @ObservedObject var volume: SpotifyVoiceVolume
    var body: some View {
        if !volume.message.isEmpty { Text(volume.message).foregroundStyle(.secondary) }
        SpotifyPermissionButton(volume: volume)
    }
}

// Extraction of the existing Settings consent button; Last command uses the same
// explicit macOS permission request, without retaining or replaying a volume action. — GPT-6.1 Sol
struct SpotifyPermissionButton: View {
    @ObservedObject var volume: SpotifyVoiceVolume
    var identifier = "allowSpotifyControl"
    var body: some View {
        if volume.permissionRequired {
            Button("Allow Spotify control", systemImage: "lock.open") { volume.requestPermission() }
                .accessibilityIdentifier(identifier)
                .help("Ask macOS to let Hey Mac change Spotify’s volume.")
        }
    }
}

struct DiagnosticsView: View {
    @State private var recent = ""
    @State private var showingRecent = false
    @State private var timingDeadline: Date?
    var body: some View {
        if let timingDeadline {
            VStack(alignment: .leading, spacing: 6) {
                Text("Extra timing checks are on until \(timingDeadline.formatted(date: .abbreviated, time: .shortened)).")
                Text("Hey Mac deletes these local timings automatically. They don’t include words or audio.")
                    .foregroundStyle(.secondary)
                Button("Stop and clear timings", systemImage: "trash") {
                    Task { self.timingDeadline = await Diagnostics.shared.developmentDeadline(stop: true) }
                }
                .help("Stop the extra checks for this build and delete their timings now.")
            }
        }
        Text("Timing and error logs exclude recognized words. Saved transcripts are in Transcript Archive. Audio isn't saved.").foregroundStyle(.secondary)
            .task {
                timingDeadline = await Diagnostics.shared.developmentDeadline()
                if let timingDeadline {
                    try? await Task.sleep(for: .seconds(max(0, timingDeadline.timeIntervalSinceNow)), clock: .continuous)
                    guard !Task.isCancelled else { return }
                    self.timingDeadline = await Diagnostics.shared.developmentDeadline()
                }
            }
        Button("Show logs in Finder", systemImage: "folder") {
            NSWorkspace.shared.activateFileViewerSelecting([Diagnostics.shared.directory.appendingPathComponent("events.jsonl")])
        }.accessibilityIdentifier("showDiagnosticLogs")
            .help("Show Hey Mac’s timing and error logs in Finder.")
        DisclosureGroup("Recent events", isExpanded: $showingRecent) {
            DiagnosticEventHistory(events: Diagnostics.recentEvents(in: recent))
        }
        .help(showingRecent ? "Hide recent events and stop refreshing this list." : "Show recent timing and error logs. Recognized words aren’t included.")
        // Read the log only while it's shown.
        .task(id: showingRecent) {
            while showingRecent, !Task.isCancelled {
                recent = Diagnostics.shared.tail()
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
            }
        }
    }
}

// Presentation of the existing JSONL tail, with technical fields kept under Details.
// The log producer, payloads, rotation and command-history export stay unchanged. — GPT-6.1 Sol
struct DiagnosticEventHistory: View {
    let events: [Diagnostics.RecentEvent]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if events.isEmpty { Text("No recent events yet.").foregroundStyle(.secondary) }
            ForEach(events) { event in
                VStack(alignment: .leading, spacing: 4) {
                    Text(event.title).fontWeight(.medium)
                    if let time = event.time {
                        Text(time.formatted(date: .abbreviated, time: .standard)).font(.caption).foregroundStyle(.secondary)
                    } else { Text("Time unavailable").font(.caption).foregroundStyle(.secondary) }
                    if let summary = event.summary { Text(summary).fixedSize(horizontal: false, vertical: true) }
                    if !event.details.isEmpty {
                        DisclosureGroup("Details") {
                            ForEach(event.details) { field in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(field.title).font(.caption).foregroundStyle(.secondary)
                                    Text(field.value).fontDesign(.monospaced).fixedSize(horizontal: false, vertical: true)
                                }.padding(.vertical, 2)
                            }
                        }
                        .help("Show or hide the technical details recorded for this event.")
                    }
                }.textSelection(.enabled)
            }
        }.accessibilityIdentifier("diagnosticEvents")
    }
}

// The resolved device is shown in the menu itself, so there's no separate “Using” line.
struct MicrophoneSettings: View {
    @ObservedObject var inputs: MicrophoneInputs
    var editingDisabled = false
    var title = "Command microphone"
    var showsInfo = true
    // Optional equipment guide shown as a circled star under the left info icon. Only Home passes it;
    // Switch input's Mac input row keeps just its gear. — Claude Opus 5.5
    var setupURL: URL? = nil
    var readBattery = false
    var batteryPreview: Int? = nil
    @State private var battery: (input: MicrophoneInput, percent: Int)?
    let editPriority: () -> Void
    var body: some View {
        // The title and gear follow the command rows' layout. With priority order on, the single
        // menu doesn't apply, so the row names the microphone the order chose instead. — Claude Opus 5.5
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(title)
                        // Keep the title readable beside the two icons at narrow Home widths.
                        // The resolved device remains the single-line, truncatable value. — GPT-6.1 Sol
                        .fixedSize(horizontal: false, vertical: true)
                    // Ethan, 8 December 2026: the star belongs “under the info icon, not the settings
                    // cog”, in the row's spare vertical space, “with a circle around it”, and “every
                    // button should have a tooltip”. The info button and the star share one narrow
                    // column beside the (often two-line) title, so the row gets no taller. The gear
                    // stays alone on the right. — Claude Opus 5.5
                    if showsInfo || setupURL != nil {
                        VStack(spacing: 2) {
                            if showsInfo {
                                CommandInfoButton(title: title, detail: "Choose the microphone Hey Mac uses to hear phrases. Choose the call microphone in Codex Voice.")
                            }
                            if let setupURL { RecommendedSetupStar(url: setupURL) }
                        }
                    }
                }
                if inputs.priority.enabled {
                    Text("Priority order").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 12)
            // Stay within the info + star column's existing 46 points. The
            // separate Mac input picker doesn't own a command battery. — GPT-6.3 Astra
            let device = inputs.selected
            let percent = batteryPreview ?? (battery?.input == device ? battery?.percent : nil)
            VStack(alignment: .trailing, spacing: 2) {
                if inputs.priority.enabled {
                    Text(inputs.routeRule == .priorityFallback && inputs.selected != nil ? "System default (\(inputs.selectedName))" : inputs.selectedName)
                        .lineLimit(1)
                        .accessibilityIdentifier("microphonePriorityResolved")
                } else {
                    let systemName = inputs.devices.first { $0.id == inputs.systemDefault }?.name
                    Picker(selection: $inputs.selectedUID) {
                        Text(systemName.map { "System default (\($0))" } ?? "System default").tag("")
                        ForEach(inputs.devices) { input in Text(input.name).tag(input.uid) }
                        if !inputs.selectedUID.isEmpty && inputs.selected == nil {
                            Text("Selected microphone isn't connected").tag(inputs.selectedUID)
                        }
                    } label: {
                        Text(title)
                    }
                    .labelsHidden()
                    .accessibilityIdentifier("microphonePicker")
                    .help(showsInfo ? "Choose the microphone for spoken commands. System default follows macOS." : "Choose the Mac input to use when you say the command without a name.")
                }
                if let percent, device != nil {
                    MicrophoneBatteryLabel(percent: percent)
                }
            }
            .task(id: readBattery ? device : nil) {
                battery = nil
                guard readBattery, let device else { return }
                while !Task.isCancelled {
                    let value = await Task.detached(priority: .utility) { MicrophoneBattery.read(device) }.value
                    guard !Task.isCancelled, inputs.selected == device else { return }
                    battery = value.map { (device, $0) }
                    do { try await Task.sleep(for: .seconds(90)) } catch { return }
                }
            }
            // The gear stays on the right on its own; the setup star moved under the info icon
            // (see RecommendedSetupStar). — Claude Opus 5.5
            CommandSettingsButton(title: title, open: editPriority)
                .disabled(editingDisabled)
                .accessibilityIdentifier("commandMicrophoneSettings")
        }
    }
    // The setup site owns the explanation and dialogue route. Keep this optional
    // guide out of the reusable microphone editor itself. — GPT-6.1 Sol
    static let recommendedSetupHelp = "Open Ethan’s Setup to see the recommended microphone and how it’s mounted."
    static let recommendedSetupURL = URL(string: "https://ethansk.github.io/ethan-setup/#microphone")
}

// Home's “Recommended microphone setup” guide: a circled star (`star.circle`, the same outlined
// style as the `info.circle` above it), opening the setup site's #microphone section.
//
// Ethan reported no tooltip on the old star (8 December 2026). The old view was a SwiftUI `Link`
// with `.help` in a 22×16 hit area. The cause of the missing tooltip is UNPROVEN: no native hover
// has been observed yet. InactiveWindowToolTips already enables background tooltips on H Chat
// windows. Its native flag and the size of the target are testable separately from a real hover.
// This uses the same borderless Button + `.help` construction as the info and gear buttons in the
// same row, with a larger hit area, the same help, spoken name, identifier and URL, and
// `.isLink` for VoiceOver. It stays enabled while a command editor is open because it
// changes no setting. — Claude Opus 5.5, GPT-6.2 Astra
struct RecommendedSetupStar: View {
    let url: URL
    @Environment(\.openURL) private var openURL
    var body: some View {
        Button { openURL(url) } label: {
            Image(systemName: "star.circle")
                .frame(minWidth: 22, minHeight: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(MicrophoneSettings.recommendedSetupHelp)
        .accessibilityLabel("Recommended microphone setup")
        .accessibilityAddTraits(.isLink)
        .accessibilityIdentifier("recommendedMicrophoneSetupLink")
    }
}

// Ethan's “priority order” editor, translated from Agent Flow's Audio Input Priority Order list:
// add connected microphones, move them up or down and remove them. Rows save at once like phrase
// rows, so Done only closes. MicrophoneInputs restarts listening only when the chosen microphone
// changes. The list stays editable while off, so an order can be ready before it takes over. The
// last row shows where priority order goes when nothing listed is connected. — Claude Opus 5.5
struct MicrophonePriorityEditor: View {
    @ObservedObject var inputs: MicrophoneInputs
    var title = "Command microphone"
    @DismissSettings private var dismiss
    var body: some View {
        let entries = inputs.priority.entries
        let unlisted = inputs.devices.filter { input in !entries.contains { $0.uid == input.uid } }
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    HChatSectionTitle(title: title, symbol: "mic.fill")
                    Spacer()
                    Button("Done", systemImage: "checkmark") { dismiss() }.buttonStyle(HChatButtonStyle(primary: true)).keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("microphonePriorityDone")
                        .help("Close the list. Changes to microphone priority are saved as you edit.")
                }
                Toggle("Priority order", isOn: Binding(get: { inputs.priority.enabled }, set: { inputs.setPriorityEnabled($0) }))
                    .toggleStyle(.checkbox)
                    .accessibilityIdentifier("microphonePriorityEnabled")
                    .help("Use the first connected microphone in this list.")
                Text("When on, Hey Mac uses the first connected microphone below.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding([.horizontal, .top], 20).padding(.bottom, 4)
            // The shared rows; Switch input pairings' fallback lists use the same view. — Claude Opus 5.5
            MicrophonePriorityList(entries: entries, devices: inputs.devices, addable: unlisted, activeUID: inputs.activePriorityUID,
                                   emptyText: "Add microphones in the order Hey Mac should try them.",
                                   move: { inputs.movePriority(uid: $0, by: $1) }, remove: { inputs.removeFromPriority(uid: $0) },
                                   add: { inputs.addToPriority($0) }) {
                systemDefaultRow
            }
        }
        .settingsDialog(width: 520)
    }
    private var systemDefaultRow: some View {
        let systemName = inputs.devices.first { $0.id == inputs.systemDefault }?.name
        return HStack(spacing: 8) {
            Text(systemName.map { "System default (\($0))" } ?? "System default")
                .foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            if inputs.routeRule == .priorityFallback && inputs.selected != nil { MicrophonePriorityActiveLabel() }
        }
        .padding(.leading, 30) // Lines up with the numbered names above.
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("microphonePrioritySystemDefault")
    }
}

struct DockStatus: View {
    @ObservedObject var dock: DockMonitor
    var body: some View {
        Text("\(dock.powerText) · \(dock.externalDisplays) external display\(dock.externalDisplays == 1 ? "" : "s")")
            .foregroundStyle(.secondary).accessibilityIdentifier("dockStatus")
    }
}

struct ResourceStatus: View {
    @State private var usage = ResourceUsage()
    @State private var text = "Measuring…"
    var workerResources: () async -> ResourceUsage.Worker? = { nil }
    var body: some View {
        Text(text).monospacedDigit()
            .accessibilityIdentifier("resourceUsage")
            .task {
                while !Task.isCancelled {
                    let worker = await workerResources()
                    guard !Task.isCancelled else { return }
                    text = usage.sample(worker: worker)
                    do { try await Task.sleep(for: .seconds(5)) } catch { return }
                }
            }
    }
}


struct MenuView: View {
    static let quitHelp = "Stop listening and quit Hey Mac. An active Voice call stays open."
    @ObservedObject var model: GateModel
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        // Menu identity uses the same runtime bundle version as Home and Settings. — GPT-6.1 Sol
        Button(action: showHome) {
            Label { Text("Hey Mac \(AppVersion.display)") } icon: { MenuBarIcon(enabled: true).accessibilityHidden(true) }
        }
            .accessibilityIdentifier("menuAppIdentity")
            .help("Show Home without changing listening or Voice.")
        Text("Last updated: \(InstalledBuildRecord.atLaunchText)")
            .accessibilityIdentifier("menuLastUpdated")
        Text(model.status)
        Button(model.listeningToggleOn ? "Stop listening" : "Start listening", systemImage: model.listeningToggleOn ? "mic.slash" : "mic") { model.toggle() }
            .disabled(model.busy && !model.enabled)
            .help(model.busy && !model.enabled ? ControlHelp.busy : ControlHelp.listening(isOn: model.listeningToggleOn))
        Button(model.chatActionTitle, systemImage: model.status == "Connecting" ? "xmark" : model.voice.connected ? "phone.down" : "phone") { model.toggleChat() }
            .disabled(model.busy && model.status != "Connecting")
            .help(model.status == "Connecting" ? "Cancel the connection to Codex Voice." :
            model.busy ? ControlHelp.busy :
            model.voice.connected ? "End the current Codex Voice call." : "Start Codex Voice.")
        Button("Refresh chat status", systemImage: "arrow.clockwise") { model.refreshVoice() }
            .disabled(model.busy)
            .help(model.busy ? ControlHelp.busy : "Check if a Codex Voice call is active.")
        Divider()
        // The history opens in the default text editor, so H Chat doesn't take focus back.
        Button("Show Command History", systemImage: "clock.arrow.circlepath") { model.openCommandHistory() }
            .help("Open recent commands and their results in your text editor.")
        Button("Settings…", systemImage: "gearshape") { openWindow(id: "settings"); NSApp.activate(ignoringOtherApps: true) }
            .help(OpenSettingsButton.helpText)
        Button("Quit Hey Mac", systemImage: "power") { model.quit() }
            .help(Self.quitHelp)
    }
    // The top menu row opens Home without changing listener, call or recording state. — GPT-6.1 Sol
    private func showHome() {
        openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true)
    }
}

// Initial placement only. Native resizing, window zoom and user placement are
// left to macOS; scrolling handles content larger than the chosen window.
struct InitialWindowPlacement: NSViewRepresentable {
    var savedFrameName: String? = nil
    var initialSavedFrame: String? = nil
    var windowFound: ((NSWindow) -> Void)? = nil
    final class Host: NSView {
        var savedFrameName: String?
        var initialSavedFrame: String?
        var windowFound: ((NSWindow) -> Void)?
        private var placed = false
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { windowFound?(window) }
            guard let window, !placed, let screen = WindowDisplay.preferredScreen else { return }
            placed = true
            DispatchQueue.main.async {
                // Native window creation can save its temporary centred frame before this
                // callback. Restore the launch snapshot through AppKit, not that overwritten
                // preference. Settings has no Home snapshot. Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
                if self.savedFrameName != nil, let frame = self.initialSavedFrame {
                    if let exact = SavedWindowFrame.exact(frame, visibleFrames: NSScreen.screens.map(\.visibleFrame)) {
                        window.setFrame(exact, display: true)
                    } else { window.setFrame(from: frame) } // Keep native disconnected/resized-display recovery.
                    return
                }
                if let name = self.savedFrameName, window.setFrameUsingName(name) { return }
                let bounds = screen.visibleFrame.insetBy(dx: screen.visibleFrame.width * 0.1, dy: screen.visibleFrame.height * 0.1)
                let size = NSSize(width: min(window.frame.width, bounds.width), height: min(window.frame.height, bounds.height))
                window.setFrame(NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height), display: true)
            }
        }
    }
    func makeNSView(context: Context) -> Host {
        let host = Host()
        host.savedFrameName = savedFrameName
        host.initialSavedFrame = initialSavedFrame
        host.windowFound = windowFound
        return host
    }
    func updateNSView(_ nsView: Host, context: Context) {
        nsView.savedFrameName = savedFrameName
        nsView.initialSavedFrame = initialSavedFrame
        nsView.windowFound = windowFound
        if let window = nsView.window { windowFound?(window) }
    }
}
