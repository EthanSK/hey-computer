// The signed desktop process serves the versioned Agent Bridge catalogue using H Chat's live objects.
import AppKit
import Foundation

@MainActor final class HAgentControl {
    typealias Fields = [String: HControlField]
    typealias Arguments = [String: Any]
    struct Operation {
        let kind: String
        let fields: Fields
        let optionalFields: Fields
        let run: (HControlRequest) async throws -> HControlOutcome
        init(kind: String, fields: Fields, optionalFields: Fields = [:], run: @escaping (HControlRequest) async throws -> HControlOutcome) {
            self.kind = kind; self.fields = fields; self.optionalFields = optionalFields; self.run = run
        }
        var schema: [String: Any] {
            ["kind": kind, "arguments": ["type": "object", "additionalProperties": false,
                "required": fields.keys.sorted(), "properties": fields.merging(optionalFields) { first, _ in first }.mapValues(\.schema)] as [String: Any]]
        }
    }
    let model: GateModel
    let updater: AppUpdater
    let zoom: InterfaceZoom
    var openWindow: ((String) -> Void)?
    private var mailbox: HControlMailbox?
    private(set) lazy var operations = catalogue()
    private var activeAction: UUID?
    private var resources = ResourceUsage()

    init(_ model: GateModel, zoom: InterfaceZoom, updater: AppUpdater, openWindow: ((String) -> Void)? = nil) {
        self.model = model; self.zoom = zoom; self.updater = updater; self.openWindow = openWindow
    }

    func start() {
        guard mailbox == nil else { return }
        let service = HControlMailbox { [weak self] request in
            guard let self else { throw HControlFailure.unavailable("Hey Mac is closing.") }
            return try await self.handle(request)
        }
        do { try service.start(); mailbox = service }
        catch { Diagnostics.shared.failure("agent.control.unavailable", error) }
    }

    func handle(_ request: HControlRequest) async throws -> HControlOutcome {
        guard let operation = operations[request.operation] else { throw HControlFailure.unavailable("Unknown operation. Read capabilities on this Mac.") }
        let supplied = Set(request.arguments.keys), required = Set(operation.fields.keys)
        guard required.isSubset(of: supplied), supplied.isSubset(of: required.union(operation.optionalFields.keys)) else {
            throw HControlFailure.invalid("The supplied fields do not match the operation schema.")
        }
        for (key, field) in operation.fields.merging(operation.optionalFields, uniquingKeysWith: { first, _ in first }) {
            guard let value = request.arguments[key] else { continue }
            guard field.accepts(value) else { throw HControlFailure.invalid("Invalid value for " + key + ".") }
        }
        try request.checkExpiry()
        if model.quitting && operation.kind != "read" { throw HControlFailure.unavailable("Hey Mac is closing.") }
        // Cancellation checks the active Start's request and generation, and leaves its reservation
        // with the original task until that task completes.
        if operation.kind == "action", request.operation != "voice.cancelStart" {
            guard activeAction == nil else { throw HControlFailure.unavailable("Another agent control action is still running.") }
            activeAction = request.id
            defer { activeAction = nil }
            return try await operation.run(request)
        }
        return try await operation.run(request)
    }

    private func catalogue() -> [String: Operation] {
        var operations = [String: Operation]()
        func add(_ name: String, _ kind: String = "read", _ fields: Fields = [:], _ run: @escaping (HControlRequest) async throws -> HControlOutcome) {
            operations[name] = Operation(kind: kind, fields: fields, run: run)
        }
        add("capabilities") { [unowned self] _ in
            .init(.confirmed, ["version": AppVersion.display, "protocol": 1, "operations": Dictionary(uniqueKeysWithValues: self.operations.map { name, operation in (name, self.describe(name, operation)) })])
        }
        add("status") { [model] _ in
            .init(.confirmed, ["version": AppVersion.display, "status": model.status, "busy": model.busy, "listening": model.enabled,
                "notificationReplyActive": model.notificationReplies.hasOpenAttempt,
                "activeDisplays": model.dock.activeDisplays, "listeningCheck": model.listeningCheck,
                "listeningOverride": model.manualListeningEnabled ? "on" : model.manualListeningOff ? "off" : "none",
                "startupCommandStatus": model.startupCommandStatus,
                "videoSpeech": model.videoMonitor.diagnostics(now: ProcessInfo.processInfo.systemUptime),
                "recognitionRunning": model.detectionRunning, "dockedDisplays": model.dock.externalDisplays, "onPower": model.dock.onPower,
                "inputNoiseReduction": model.inputNoiseReductionState.diagnostics.merging([
                    "requested": model.inputNoiseReductionEnabled, "waitingForAction": model.inputNoiseReductionWaiting]) { _, new in new },
                "cachedVoice": model.voiceText, "archiveError": model.archiveError as Any? ?? NSNull(),
                "lastCommand": model.lastCommandMessage as Any? ?? NSNull(), "lastCommandDetail": model.lastCommandDetail as Any? ?? NSNull(), "lastEvent": model.lastEvent,
                "speechCheck": model.speechCheckText, "speechCheckRunning": model.checkingSpeech, "localModel": model.computeText,
                "video": model.videoBridge.availability.detail, "spotify": model.spotifyVolume.message, "backup": TranscriptBackupConfiguration.message])
        }
        add("voice.identity") { _ in
            let status = await Task.detached { VoicePeerControl.shortcutStatus() }.value
            return .init(status.status == .unknown ? .unknown : .confirmed, ["status": status.status.rawValue, "call": status.call?.token as Any? ?? NSNull()])
        }
        add("voice.startup", "read", ["call": .text]) { [model] request in
            let bound = try HControlCall(request)
            return .init(.confirmed, try await model.voiceStartup(for: bound, claim: false))
        }
        add("voice.claimStartup", "action", ["call": .text]) { [model] request in
            let bound = try HControlCall(request)
            return .init(.confirmed, try await model.voiceStartup(for: bound, claim: true))
        }
        for verb in ["status","rooms","stop"] {
            add("lumaBeat." + verb, verb == "stop" ? "action" : "read") { [model] request in
                await model.lumaBeat.send(verb, before: request.expires)
            }
        }
        operations["lumaBeat.set"] = Operation(kind: "action", fields: [:], optionalFields: [
            "music": .bool, "replies": .bool, "mic": .bool, "room": .text, "leadMs": .integer(LumaBeatReport.lagRange)
        ]) { [model] request in
            await model.lumaBeat.send("set", arguments: request.arguments, before: request.expires)
        }
        add("micLight.commandPulseCheck") { [model] request in
            await model.lumaBeat.checkCommandPulse(before: request.expires)
        }
        add("micLight.status") { [model] request in
            if model.micLight.shared {
                let read = await model.lumaBeat.send("status", before: request.expires)
                guard read.state == .confirmed else { return read }
            }
            return .init(.confirmed, model.micLight.summary)
        }
        add("micLight.rooms") { [model] _ in
            let light = model.micLight
            guard !light.busy else { return .init(.conflict, message: "Lights Action is still changing.") }
            guard await light.refresh() else { return .init(.unavailable, light.summary, message: light.status) }
            var result = light.summary
            result["rooms"] = try HControlField.json(light.rooms)
            return .init(.confirmed, result)
        }
        add("micLight.set", "action", ["room": .text]) { [model] request in
            let light = model.micLight
            let target: MicLightAction.Target
            switch request.string("room") {
            case "off": target = .off
            case "all": target = .all
            case let id:
                guard let room = UUID(uuidString: id) else { throw HControlFailure.invalid("Use a room ID, all or off.") }
                target = .room(room)
            }
            guard !light.busy else { return .init(.conflict, message: "Lights Action is still changing.") }
            if target == .off && !light.shared && !light.enabled { return .init(.confirmed, light.summary) }
            guard light.installed else { return .init(.unavailable, light.summary, message: light.status) }
            let ok = await light.apply(target, before: request.expires)
            return .init(ok ? .confirmed : .unknown, light.summary, message: light.status)
        }
        add("agentFlow.status") { [model] request in
            await model.agentFlowStatus(before: request.expires)
        }
        add("agentFlow.start", "action") { [model] request in
            await model.controlAgentFlowRecording(stop: false, before: request.expires)
        }
        add("agentFlow.stop", "action") { [model] request in
            await model.controlAgentFlowRecording(stop: true, before: request.expires)
        }
        add("voice.cancelStart", "action", ["startRequestId": .uuid]) { [unowned self] request in
            try request.checkExpiry()
            guard let id = UUID(uuidString: request.string("startRequestId")), self.activeAction == id else {
                throw HControlFailure.conflict("This Start request is no longer opening.")
            }
            try self.model.cancelRemoteStart(request: id)
            return .init(.confirmed, message: "Start cancelled before Hey Mac sent the native Voice shortcut.")
        }
        for shortcut in HChatShortcutAction.allCases {
            let targeted = [.end, .muteMicrophone, .unmuteMicrophone, .silenceSpeakers, .unsilenceSpeakers, .ultrafast].contains(shortcut)
            add("shortcut." + shortcut.rawValue, shortcut == .status ? "read" : "action", targeted ? ["call": .text] : [:]) { [model] request in
                let guardCall = try targeted ? HControlCall(request) : nil
                if shortcut == .end, let guardCall {
                    // End is scoped to the requested session at the native press itself. — GPT-6.2 Astra
                    try await Task.detached {
                        try VoiceBridge.post(command: VoiceBridge.endCommand, pid: guardCall.call.pid, beforePost: guardCall.check)
                    }.value
                    return .init(.sent, message: "End sent to the requested call.")
                }
                let message = try await model.performShortcut(shortcut, remoteGuard: guardCall, remoteStartRequest: shortcut == .start ? request.id : nil, beforeRemoteDispatch: request.checkExpiry)
                switch shortcut {
                case .start, .ultrafast: return .init(.confirmed, message: message)
                case .status: return .init(message.contains("unknown") ? .unknown : .confirmed, message: message)
                case .muteMicrophone, .unmuteMicrophone, .silenceSpeakers, .unsilenceSpeakers: return .init(.sent, message: message)
                case .end: throw HControlFailure.invalid("A current call identity is required.")
                }
            }
        }
        for (name, channels) in [("muteChat", [HChatShortcutAction.muteMicrophone, .silenceSpeakers]),
                                 ("unmuteChat", [HChatShortcutAction.unsilenceSpeakers, .unmuteMicrophone])] {
            add("shortcut." + name, "action", ["call": .text]) { [model] request in
                let call = try HControlCall(request)
                var sent = 0
                do {
                    for channel in channels {
                        _ = try await model.performShortcut(channel, remoteGuard: call, beforeRemoteDispatch: request.checkExpiry)
                        sent += 1
                    }
                } catch {
                    if sent == 0 { throw error }
                    return .init(.unknown, ["shortcutsSent": sent], message: "One Chat shortcut is confirmed sent. The other shortcut and audio state are unconfirmed.")
                }
                return .init(.sent, ["shortcutsSent": sent], message: "Microphone and sound shortcuts sent. Audio state is unconfirmed.")
            }
        }
        add("voice.refresh", "action") { [model] _ in
            guard !model.busy else { throw HControlFailure.unavailable("Hey Mac is busy.") }
            model.refreshVoice(); return .init(.accepted, message: "Hey Mac is refreshing its Voice status.")
        }
        // R6: the request's expiry is checked at the true send edge (not only on arrival), separately
        // from what happens after the link was sent. Possibly sent → unknown; accepted + frontmost →
        // sent; positive selected-chat readback → confirmed; nothing sent → unavailable. — Claude Opus 5.5
        add("voice.show", "action") { request in
            try request.checkExpiry()
            let result = await ShowVoiceCommand.perform(ports: .live,
                authorize: { request.current(at: Date().timeIntervalSince1970) })
            let state: HControlOutcome.State
            switch result.stage {
            case .confirmed: state = .confirmed
            case .sent: state = .sent
            case .attempted: state = .unknown
            case .refused: state = .unavailable
            }
            return .init(state, message: result.message)
        }
        add("paired.configuration") { _ in
            guard let configuration = VoicePeerConfiguration.installed else { return .init(.confirmed, ["enabled": false, "protocol": VoicePeerReceipt.protocolVersion]) }
            return .init(.confirmed, ["enabled": true, "protocol": VoicePeerReceipt.protocolVersion,
                "peer": configuration.machine, "role": configuration.role.rawValue, "schedule": try configuration.schedule.map(HControlField.json) ?? NSNull()])
        }
        add("paired.status") { _ in
            let status = await Task.detached { VoicePeerControl.respond(.init(action: .status, call: nil, expires: Date().timeIntervalSince1970 + 4)) }.value
            return .init(.confirmed, try HControlField.json(status))
        }
        add("paired.confirmEnd", "read", ["call": .text]) { request in
            guard let call = VoicePeerCall(token: request.string("call")) else { throw HControlFailure.invalid("Invalid call identity.") }
            let status = await Task.detached { VoicePeerControl.respond(.init(action: .confirmEnd, call: call, expires: min(request.expires, Date().timeIntervalSince1970 + 4))) }.value
            return .init(status.status == .unknown ? .unknown : .confirmed, try HControlField.json(status))
        }
        for (name, action) in [("paired.resolve", VoicePeerMailbox.Action.resolve), ("paired.end", .end)] {
            add(name, "action", ["call": .text, "otherCall": .text]) { request in
                guard let target = VoicePeerCall(token: request.string("call")), let other = VoicePeerCall(token: request.string("otherCall")) else {
                    throw HControlFailure.invalid("Supply both exact call identities.")
                }
                let receipt = await Task.detached {
                    VoicePeerControl.respond(.init(action: action, call: target, expires: min(request.expires, Date().timeIntervalSince1970 + 12), otherCall: other))
                }.value
                let state: HControlOutcome.State
                switch receipt.status {
                case .resolved, .ended: state = .confirmed
                case .changed: state = .conflict
                case .endRequested: state = .sent
                case .disabled, .inactive: state = .unavailable
                case .active, .unknown: state = .unknown
                }
                return .init(state, try HControlField.json(receipt))
            }
        }
        add("listening.set", "action", ["enabled": .bool]) { [model] request in
            guard !model.busy else { throw HControlFailure.unavailable("Hey Mac is busy.") }
            if model.listeningToggleOn != (request.arguments["enabled"] as? Bool) { model.toggle(preservingCall: true) }
            return .init(.accepted, ["listening": model.enabled, "status": model.status])
        }
        add("recognition.check", "action") { [model] _ in
            if let reason = model.speechCheckUnavailableReason { throw HControlFailure.unavailable(reason) }
            model.checkSpeech(); return .init(.accepted, message: "Read status for the speech check result.")
        }
        add("devices") { [model] _ in
            .init(.confirmed, ["microphones": model.inputs.devices.map { ["uid": $0.uid, "name": $0.name] },
                "displays": NSScreen.screens.map { ["id": WindowDisplay.identifier($0), "name": $0.localizedName] },
                "outputs": await Task.detached { SpeakerOutput.available() }.value])
        }
        add("permissions") { [model] _ in
            model.refreshPermissions()
            return .init(.confirmed, ["microphone": model.micAllowed, "accessibility": model.accessibilityAllowed, "spotifyNeedsPermission": model.spotifyVolume.permissionRequired])
        }
        add("permissions.request", "action", ["permission": .oneOf(["microphone","accessibility","spotify"])]) { [model] request in
            switch request.string("permission") {
            case "microphone": model.requestAudioPermissions()
            case "accessibility": model.requestAccessibilityPermission()
            default: model.spotifyVolume.requestPermission()
            }
            return .init(.accepted, message: "macOS handles the permission request on the receiving Mac.")
        }
        add("desktop.apps") { [model] _ in
            .init(.confirmed, await model.appSpellingChoices().map {
                ["id": $0.id, "name": $0.displayName, "spellings": model.appNameSpellings.spellings(for: $0.id),
                 "excludedNames": model.appNameSpellings.excludedNames(for: $0.id),
                 "effectiveNames": model.appNameSpellings.acceptedNames(for: $0)] as [String: Any]
            })
        }
        add("desktop.open", "action", ["bundleId": .text]) { [model] request in
            let apps = await model.appSpellingChoices()
            guard let app = apps.first(where: { $0.id == request.string("bundleId") }) else { throw HControlFailure.unavailable("App is unavailable.") }
            try request.checkExpiry()
            let result = await model.desktopCommands.openIdentified(app, valid: { request.current(at: Date().timeIntervalSince1970) })
            return .init(result.diagnostic == "frontmost" ? .confirmed : (result.diagnostic == "dispatched" ? .sent : .unavailable), message: result.message)
        }
        add("desktop.snapStatus") { _ in
            let status = await AgenticMouseSnap.check()
            return .init(.confirmed, ["ready": status == .ready, "status": status.rawValue, "message": status.message] as [String: Any])
        }
        add("desktop.snap", "action", ["bundleId": .text, "placement": .oneOf(WindowPlacement.allCases.map(\.rawValue))]) { [model] request in
            let matches = model.desktopCommands.snapCandidates.filter { $0.id == request.string("bundleId") }
            guard matches.count == 1, let app = matches.first,
                  let placement = WindowPlacement(rawValue: request.string("placement")) else {
                throw HControlFailure.unavailable("Choose one running app and a window size.")
            }
            try request.checkExpiry()
            let result = await model.desktopCommands.snap(app, to: placement, expires: request.expires)
            return .init(result == .ok ? .confirmed : (result == .uncertain || result == .constrained ? .unknown : .unavailable), message: result.message)
        }
        add("desktop.zoom", "action", ["direction": .oneOf(ZoomDirection.allCases.map(\.rawValue))]) { [model] request in
            guard let direction = ZoomDirection(rawValue: request.string("direction")) else { throw HControlFailure.invalid("Unknown zoom direction.") }
            var sent = false
            let result = model.desktopCommands.zoom(direction) { sent = true }
            return .init(sent ? .sent : .unavailable, message: result.message)
        }
        // Optional `microphone` is a named entry's ID from settings.read, the same exact-UID
        // target as “Switch input to <name>”: its chosen microphone, then its own ordered
        // fallbacks. Without it, the phrase-alone destination. — Claude Opus 5.5
        operations["input.selectConfigured"] = Operation(kind: "action", fields: [:], optionalFields: ["microphone": .uuid]) { [model] request in
            let named = request.arguments["microphone"] == nil ? nil : request.string("microphone").lowercased()
            let entry = named.flatMap { id in model.switchInputNamedMicrophones.microphones.first { $0.id.uuidString.lowercased() == id } }
            if named != nil, entry?.isComplete != true {
                throw HControlFailure.unavailable("Unknown named microphone, or no microphone is chosen for it. Read settings.read.")
            }
            try request.checkExpiry()
            let result = model.selectConfiguredInput(microphone: entry?.id.uuidString, valid: { request.current(at: Date().timeIntervalSince1970) })
            let message = result == .unavailable ? (entry.map(GateModel.namedUnavailableMessage) ?? result.message) : result.message
            return .init(result == .confirmed ? .confirmed : (result == .unconfirmed ? .unknown : .unavailable), message: message)
        }
        add("music.toggle", "action") { [model] _ in
            var sent = false
            let result = model.desktopCommands.toggleCurrentMedia { sent = true }
            return .init(sent ? .sent : .unavailable, message: result.message)
        }
        add("music.nextTrack", "action") { [model] _ in
            return model.sendNextTrack()
        }
        add("desktop.navigate", "action", ["direction": .oneOf(["back", "forward"])]) { [model] request in
            guard let direction = HistoryNavigation.Direction(rawValue: request.string("direction")),
                  let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else {
                throw HControlFailure.unavailable("No active app is available.")
            }
            try request.checkExpiry()
            return .init(model.sendHistory(direction, expectedPID: pid, valid: { (try? request.checkExpiry()) != nil }) ? .sent : .unavailable)
        }
        operations["video.control"] = Operation(kind: "action", fields: ["command": .oneOf(VideoCommand.allCases.map(\.rawValue))],
            optionalFields: ["seconds": .integer(VideoCommand.durationRange)]) { [model] request in
            guard let command = VideoCommand(rawValue: request.string("command")) else { throw HControlFailure.invalid("Unknown video command.") }
            let seconds = request.arguments["seconds"].map { _ in request.integer("seconds") }
            guard seconds == nil || command == .rewind else { throw HControlFailure.invalid("Seconds applies to Rewind video only.") }
            let result = await withCheckedContinuation { continuation in
                // The same command owner as Home and speech, including its saved
                // previous-music choice and action-time request guard. — GPT-6.1 Sol
                model.requestVideo(command, seconds: seconds, shouldSend: { request.current(at: Date().timeIntervalSince1970) },
                    completion: { continuation.resume(returning: $0) })
            }
            return .init(result.confirms(command) ? .confirmed : (result == .unconfirmed ? .unknown : .unavailable), message: result.summary(for: command))
        }
        add("video.volume", "action", ["value": .integer(0...100)]) { [model] request in
            let percent = request.integer("value")
            let result = await withCheckedContinuation { continuation in
                model.videoBridge.setYouTubeVolume(percent, shouldSend: { request.current(at: Date().timeIntervalSince1970) }) { continuation.resume(returning: $0) }
            }
            return .init(result == .volume(percent) ? .confirmed : (result == .unconfirmed ? .unknown : .unavailable), message: YouTubeVolumeReply.summary(result))
        }
        add("hue.targets") { [model] request in
            let result = await model.hueLights.inspect(expires: request.expires)
            return .init(result.confirmed ? .confirmed : .unavailable, ["lights": result.count], message: result.message)
        }
        add("hue.adjust", "action", ["control": .oneOf(["brightness", "colour"]), "value": .text]) { [model] request in
            let slot: PhraseSlot = request.string("control") == "brightness" ? .lightBrightnessPhrase : .lightColourPhrase
            guard let change = HueChange.fromReceipt(request.string("value"), slot: slot) else {
                throw HControlFailure.invalid("Use a level, a colour name, relative:10, relative:-10, undo or redo.")
            }
            guard model.commandAvailability.isEnabled(slot) else { return .init(.unavailable, message: "Command is off.") }
            try request.checkExpiry()
            let result = await model.hueLights.apply(change, slot: slot, expires: request.expires)
            return .init(result.confirmed ? .confirmed : (result.attempted ? .unknown : .unavailable),
                         ["lights": result.count], message: result.message)
        }
        add("video.refresh", "action") { [model] _ in model.refreshVideoBridge(); return .init(.accepted) }
        add("video.playback", "read") { [model] _ in
            let playing = await withCheckedContinuation { continuation in
                model.videoBridge.readPlayback { continuation.resume(returning: $0) }
            }
            return .init(playing == nil ? .unknown : .confirmed, ["confirmed": playing != nil, "playing": playing as Any? ?? NSNull()])
        }
        add("spotify.volume", "action", ["value": .integer(0...100)]) { [model] request in
            .init(.confirmed, try await model.spotifyVolume.setVolume(to: request.integer("value"), beforeWrite: request.checkExpiry))
        }
        add("output.volume.read") { _ in
            let state = try await Task.detached { try CurrentOutputVolume.control().read() }.value
            return .init(.confirmed, ["output": state.device.name, "uid": state.device.uid,
                "adjustable": state.adjustable, "percent": state.percent as Any? ?? NSNull(),
                "viaRelay": state.device.relay != nil, "sourceOutput": state.device.relay?.sourceName ?? state.device.name,
                "muted": state.muted as Any? ?? NSNull()])
        }
        add("output.volume", "action", ["value": .integer(0...100), "uid": .text]) { [model] request in
            let device = try await Task.detached { try CurrentOutputVolume.control().read().device }.value
            guard device.uid == request.string("uid") else { throw HControlFailure.unavailable("Output changed. Read the current output first.") }
            do {
                // The same request deadline still applies after native route reads, at the
                // first needed write. Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
                let state = try await model.outputVolumeCommands.set(request.integer("value"), on: device,
                    beforeWrite: request.checkExpiry, beforeFirstWrite: { try request.checkExpiry() })
                return .init(.confirmed, ["output": device.name, "uid": device.uid, "percent": state.percent as Any? ?? NSNull(),
                    "viaRelay": device.relay != nil, "sourceOutput": device.relay?.sourceName ?? device.name])
            } catch let failure as SystemOutputVolume.OperationFailure {
                if case SystemOutputVolume.Failure.unsupported(let name) = failure.underlying {
                    return .init(.unavailable, message: "\(name) has no adjustable software volume. Use its volume control.")
                }
                return .init(failure.beforeDispatch ? .unavailable : .unknown, message: "Couldn’t confirm output volume.")
            }
        }
        add("spotify.volume.preset", "action", ["preset": .oneOf(["normal", "lowered"])]) { [model] request in
            guard let preset = SpotifyVolumePreset(rawValue: request.string("preset")) else { throw HControlFailure.invalid("Unknown volume preset.") }
            return .init(.confirmed, try await model.spotifyVolume.setPreset(preset, beforeWrite: request.checkExpiry))
        }
        add("output.switch", "action", ["output": .text]) { [model] request in
            let name = request.string("output")
            try request.checkExpiry()
            let remaining = request.expires - Date().timeIntervalSince1970
            let result = await model.selectSpeakerOutputFromControl(name, dispatchBefore: ProcessInfo.processInfo.systemUptime + remaining)
            return .init(result.verified ? .confirmed : (result.phase == .submitted ? .sent : (result.phase == .failedBeforeDispatch ? .unavailable : .unknown)), message: result.message)
        }
        add("sound.preview", "action", ["cue": .oneOf(FeedbackSounds.Cue.allCases.map(\.rawValue))]) { [model] request in
            guard let cue = FeedbackSounds.Cue(rawValue: request.string("cue")) else { throw HControlFailure.invalid("Unknown sound.") }
            model.previewSound(cue); return .init(.sent)
        }
        add("history.open", "action") { [model] _ in model.openCommandHistory(); return .init(.accepted) }
        add("history.commands", "read", ["limit": .integer(1...200)]) { request in
            .init(.confirmed, try await Task.detached { try Diagnostics.shared.commandHistory(limit: request.integer("limit")) }.value)
        }
        add("transcripts.current") { [model] _ in
            .init(.confirmed, ["batch": model.transcriptBatchID.uuidString, "text": model.transcript, "saving": model.saveTranscripts])
        }
        add("archive.days", "read", ["before": .text, "limit": .integer(1...100)]) { request in
            .init(.confirmed, try await Task.detached {
                try HControlArchive.days(before: request.string("before"), limit: request.integer("limit"))
            }.value)
        }
        add("archive.list", "read", ["day": .text, "after": .text, "limit": .integer(1...100)]) { request in
            .init(.confirmed, try await Task.detached {
                try HControlArchive.documents(day: request.string("day"), after: request.string("after"), limit: request.integer("limit"))
            }.value)
        }
        add("archive.read", "read", ["day": .text, "id": .text, "offset": .integer(0...Int(Int32.max)), "limit": .integer(1...32768)]) { request in
            .init(.confirmed, try await Task.detached {
                try HControlArchive.read(day: request.string("day"), id: request.string("id"), offset: request.integer("offset"), limit: request.integer("limit"))
            }.value)
        }
        add("diagnostics.show", "action") { _ in
            NSWorkspace.shared.activateFileViewerSelecting([Diagnostics.shared.directory.appendingPathComponent("events.jsonl")])
            return .init(.sent)
        }
        add("diagnostics") { [unowned self] _ in
            let worker = await self.model.speechWorkerResources()
            let ownNeural = ResourceUsage.neuralFootprintMB()
            return .init(.confirmed, ["recent": Diagnostics.shared.tail(), "resources": self.resources.sample(worker: worker), "processMB": ResourceUsage.footprintMB(),
                "speechWorkerPID": worker?.pid as Any? ?? NSNull(), "speechWorkerMB": worker?.footprintMB as Any? ?? NSNull(),
                "neuralMB": ownNeural >= 0 && (worker?.neuralFootprintMB ?? 0) >= 0 ? ownNeural + (worker?.neuralFootprintMB ?? 0) : -1,
                "microphoneMeterTiming": self.model.meter.timing.fields])
        }
        add("window.open", "action", ["window": .oneOf(["main","settings"])]) { [unowned self] request in
            guard let open = self.openWindow else { throw HControlFailure.unavailable("Hey Mac has no window or menu ready to open another window.") }
            open(request.string("window")); return .init(.sent)
        }
        add("window.zoom", "action", ["direction": .oneOf(["increase","decrease","reset"])]) { [zoom] request in
            switch request.string("direction") { case "increase": zoom.increase(); case "decrease": zoom.decrease(); default: zoom.reset() }
            return .init(.confirmed, zoom.scale)
        }
        add("update.status") { [updater] _ in .init(.confirmed, ["configured": updater.configured, "canCheck": updater.canCheck, "waitingToInstall": updater.waitingToInstall]) }
        add("update.check", "action") { [updater] _ in
            guard updater.canCheck else { throw HControlFailure.unavailable("Update checking is unavailable.") }
            updater.checkForUpdates(); return .init(.accepted)
        }
        add("update.resume", "action") { [updater] _ in
            guard updater.waitingToInstall else { throw HControlFailure.unavailable("No update is waiting to install.") }
            return .init(.accepted, afterReceipt: { updater.restartToUpdate() })
        }
        // Local developer updates reuse the existing signed app, mailbox and
        // guarded Quit. Preparing does not occupy the ordinary action lane or
        // stop the current listener. No public updater/private Sparkle API. — Codex
        add("update.localStatus") { [model] _ in
            .init(.confirmed, try model.localUpdateSnapshot.controlResult(canHandoff: model.canHandoffLocalUpdate))
        }
        add("update.prepareLocal", "action", ["stagedAppPath": .text, "transaction": .uuid]) { [model] request in
            let path = request.string("stagedAppPath"), expires = request.expires
            guard path.hasPrefix("/"), !path.contains("\0"), let transaction = UUID(uuidString: request.string("transaction")) else {
                return .init(.invalid)
            }
            let accepted = model.prepareLocalUpdate(stagedApp: URL(fileURLWithPath: path), transaction: transaction) {
                guard Date().timeIntervalSince1970 < expires else { throw CancellationError() }
            }
            return .init(accepted ? .accepted : .unavailable, try model.localUpdateSnapshot.controlResult(canHandoff: model.canHandoffLocalUpdate))
        }
        add("update.waitLocal", "read", ["transaction": .uuid]) { [model] request in
            let result = await model.waitForLocalUpdate(transaction: UUID(uuidString: request.string("transaction"))!)
            try request.checkExpiry()
            return .init(.confirmed, try result.controlResult(canHandoff: model.canHandoffLocalUpdate))
        }
        add("update.armLocal", "action", ["transaction": .uuid]) { [model] request in
            let accepted = await model.armLocalUpdate(transaction: UUID(uuidString: request.string("transaction"))!, permit: request.checkExpiry)
            return .init(accepted ? .confirmed : .unavailable, try model.localUpdateSnapshot.controlResult(canHandoff: model.canHandoffLocalUpdate))
        }
        add("update.cancelLocal", "action", ["transaction": .uuid]) { [model] request in
            let cancelled = await model.cancelLocalUpdate(transaction: UUID(uuidString: request.string("transaction"))!)
            return .init(cancelled ? .confirmed : .unknown, try model.localUpdateSnapshot.controlResult(canHandoff: model.canHandoffLocalUpdate))
        }
        operations["app.quit"] = Operation(kind: "action", fields: [:], optionalFields: ["localUpdateTransaction": .uuid]) { [model] request in
            let transaction = (request.arguments["localUpdateTransaction"] as? String).flatMap(UUID.init(uuidString:))
            if let transaction {
                guard model.canQuitLocalUpdate(transaction: transaction) else { return .init(.unavailable) }
            }
            return .init(.accepted, afterReceipt: { model.quit(localUpdate: transaction, expiresAt: request.expires) })
        }
        addSettings(to: &operations)
        addNotificationReplies(to: &operations)
        return operations
    }
    private func describe(_ name: String, _ operation: Operation) -> [String: Any] {
        var description = operation.schema
        let availability: String, reason: String?
        if operation.kind != "read", model.quitting {
            (availability, reason) = ("unavailable", "Hey Mac is closing.")
        } else if name == "window.open", openWindow == nil {
            (availability, reason) = ("unavailable", "A desktop window or menu must first attach its window action.")
        } else if name == "update.check", !updater.canCheck {
            (availability, reason) = ("unavailable", "The updater cannot currently check for updates.")
        } else if name == "update.resume", !updater.waitingToInstall {
            (availability, reason) = ("unavailable", "No update is waiting to install.")
        } else if name.hasPrefix("settings.update."), name != "settings.update.automaticRestarts", !updater.configured {
            (availability, reason) = ("unavailable", "Sparkle is unavailable.")
        } else if name == "settings.update.automaticDownloads", !updater.automaticChecks {
            (availability, reason) = ("unavailable", "Enable automatic checks first.")
        } else if name.hasPrefix("paired."), name != "paired.configuration", VoicePeerConfiguration.installed == nil {
            (availability, reason) = ("unavailable", "Paired Voice priority is disabled on this Mac.")
        } else if name == "recognition.check", let blocked = model.speechCheckUnavailableReason {
            (availability, reason) = ("unavailable", blocked)
        } else if name == "voice.cancelStart" {
            (availability, reason) = ("conditional", "Requires the pending shortcut.start request ID before native dispatch or reuse of an existing call.")
        } else if operation.fields["call"] != nil {
            (availability, reason) = ("conditional", "Requires the exact current call identity and any native permissions.")
        } else if operation.kind == "action" {
            (availability, reason) = ("conditional", "Hey Mac checks the native destination and permissions when this action runs.")
        } else if operation.kind == "settings" {
            (availability, reason) = ("conditional", "Requires a current revision from settings.read.")
        } else {
            (availability, reason) = ("available", nil)
        }
        description["availability"] = availability
        if let reason { description["reason"] = reason }
        return description
    }

}

enum HControlField {
    case text, uuid, bool, integer(ClosedRange<Int>), number(ClosedRange<Double>), oneOf([String]), speakerSettings, namedMicrophones
    // Bounds for one complete Switch input microphone list from an agent. — Claude Opus 5.5
    static let namedMicrophoneLimit = 50, namedMicrophoneNames = 40, nameLength = 120
    var schema: [String: Any] {
        switch self {
        case .namedMicrophones:
            let entry: [String: Any] = ["type": "object", "additionalProperties": false, "required": ["names"], "properties": [
                "id": ["type": "string", "format": "uuid", "description": "Keep an existing entry's ID from settings.read; omit for a new entry."],
                "names": ["type": "array", "minItems": 1, "maxItems": Self.namedMicrophoneNames,
                          "items": ["type": "string", "maxLength": Self.nameLength]] as [String: Any],
                "uid": ["type": "string", "maxLength": 1024,
                        "description": "A microphone UID from devices, \"\" for the command microphone, or omit for not chosen yet."],
                "fallbacks": ["type": "array", "maxItems": SwitchInputMicrophone.fallbackLimit, "uniqueItems": true,
                              "items": ["type": "string", "minLength": 1, "maxLength": 1024],
                              "description": "Ordered microphone UIDs from devices, tried only when uid's microphone isn't connected. Omit to keep this entry's saved fallbacks; [] clears them."] as [String: Any]] as [String: Any]]
            return ["type": "array", "maxItems": Self.namedMicrophoneLimit, "items": entry]
        case .text: return ["type":"string", "maxLength": 32768]
        case .uuid: return ["type":"string", "format":"uuid"]
        case .bool: return ["type":"boolean"]
        case .integer(let range): return ["type":"integer", "minimum":range.lowerBound, "maximum":range.upperBound]
        case .number(let range): return ["type":"number", "minimum":range.lowerBound, "maximum":range.upperBound]
        case .oneOf(let options): return ["type":"string", "enum": options]
        case .speakerSettings:
            let command: [String: Any] = ["type": "object", "additionalProperties": false, "required": ["executable", "arguments"],
                "properties": ["executable": ["type": "string", "maxLength": 4096],
                    "arguments": ["type": "array", "maxItems": 64, "items": ["type": "string", "maxLength": 4096]] as [String: Any],
                    "workingDirectory": ["type": "string", "maxLength": 4096], "expectedState": ["type": "string", "maxLength": 128],
                    "thenSelectOutput": ["type": "boolean"], "enabled": ["type": "boolean"],
                    // Typed Headset mode binding; see SpeakerModeDeparture. — Claude Opus 5.5
                    "provider": ["type": "string", "enum": SpeakerModeProvider.allCases.map(\.rawValue)] as [String: Any]]]
            let destination: [String: Any] = ["type": "object", "additionalProperties": false, "required": ["id", "names", "output"],
                "properties": ["id": ["type": "string", "format": "uuid"], "names": ["type": "string"], "output": ["type": "string"], "command": command]]
            return ["type":"object", "additionalProperties": false, "required": ["prefixes", "destinations"], "properties": [
                "prefixes": ["type": "string"], "destinations": ["type": "array", "items": destination] as [String: Any],
                "prefixSpellings": ["type": "object", "additionalProperties": ["type": "array", "items": ["type": "string"]]] as [String: Any]] as [String: Any]]
        }
    }
    func accepts(_ value: Any) -> Bool {
        switch self {
        case .text: return (value as? String).map { $0.count <= 32768 } == true
        case .uuid: return (value as? String).flatMap(UUID.init(uuidString:)) != nil
        case .bool: return (value as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } == true
        case .integer(let range): return Self.numberValue(value).map { $0.rounded() == $0 && Double(range.lowerBound) <= $0 && $0 <= Double(range.upperBound) } == true
        case .number(let range): return Self.numberValue(value).map(range.contains) == true
        case .oneOf(let options): return (value as? String).map(options.contains) == true
        case .speakerSettings:
            guard let object = value as? [String: Any], Set(object.keys).isSubset(of: ["prefixes","destinations","prefixSpellings"]),
                  let rows = object["destinations"] as? [[String: Any]], rows.allSatisfy({ row in
                      guard Set(row.keys).isSubset(of: ["id","names","output","command"]), Set(["id","names","output"]).isSubset(of: Set(row.keys)) else { return false }
                      guard let raw = row["command"] else { return true }
                      guard let command = raw as? [String: Any], Set(command.keys).isSubset(of: ["executable","arguments","workingDirectory","expectedState","thenSelectOutput","enabled","provider"]),
                            let data = try? JSONSerialization.data(withJSONObject: command), let decoded = try? JSONDecoder().decode(SpeakerDestinationCommand.self, from: data) else { return false }
                      // Review r3 (8 December 2026): a SUPPLIED provider must be a known string even
                      // on a disabled command. JSON null would otherwise decode as "absent", and
                      // `issue` skips disabled commands. The settings reader stays tolerant, so an
                      // unknown value already saved by another build never drops the list, which
                      // stays editable. It is not ignored, though (review r3, F4): on an ENABLED
                      // command it is a settings issue, so spoken speaker commands and receipt
                      // lookup are off, and both spoken and output.switch selection refuse before
                      // any Stop or route until it is corrected. On a disabled command it is kept
                      // and unused. — Claude Opus 5.5
                      if let provider = command["provider"] {
                          guard let text = provider as? String, SpeakerModeProvider(rawValue: text) != nil else { return false }
                      }
                      return decoded.issue == nil
                  }) else { return false }
            return true
        case .namedMicrophones:
            guard let rows = value as? [[String: Any]], rows.count <= Self.namedMicrophoneLimit else { return false }
            var ids = Set<UUID>()
            return rows.allSatisfy { row in
                guard Set(row.keys).isSubset(of: ["id", "names", "uid", "fallbacks"]),
                      let names = row["names"] as? [String], (1...Self.namedMicrophoneNames).contains(names.count),
                      names.allSatisfy({ $0.count <= Self.nameLength }) else { return false }
                if let uid = row["uid"] { guard let text = uid as? String, text.count <= 1024 else { return false } }
                if let raw = row["fallbacks"] {
                    guard let uids = raw as? [String], uids.count <= SwitchInputMicrophone.fallbackLimit, Set(uids).count == uids.count,
                          uids.allSatisfy({ !$0.isEmpty && $0.count <= 1024 }) else { return false }
                }
                if let raw = row["id"] { guard let id = (raw as? String).flatMap(UUID.init(uuidString:)), ids.insert(id).inserted else { return false } }
                return true
            }
        }
    }
    static func numberValue(_ value: Any) -> Double? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
        return n.doubleValue
    }
    static func json<T: Encodable>(_ value: T) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
    }
}

extension HControlRequest {
    func checkExpiry() throws {
        guard current(at: Date().timeIntervalSince1970) else { throw HControlFailure.invalid("The request expired.") }
    }
    func string(_ key: String) -> String { arguments[key] as? String ?? "" }
    func integer(_ key: String) -> Int { (arguments[key] as? NSNumber)?.intValue ?? 0 }
}

struct HControlCall {
    let call: VoicePeerCall
    let launch: Date
    let expires: Double
    init(_ request: HControlRequest) throws {
        guard let call = VoicePeerCall(token: request.string("call")), let app = VoiceBridge.currentApplication(),
              app.processIdentifier == call.pid, let launch = app.launchDate else { throw HControlFailure.conflict("The requested call is unavailable.") }
        self.call = call; self.launch = launch; self.expires = request.expires
        try check()
    }
    func check() throws {
        guard VoicePeerControl.stillCurrent(call, since: launch, expires: expires) else { throw HControlFailure.conflict("The call changed or the request expired.") }
    }
}
