// Codex Voice Clarity's audio path: a private Core Audio process tap on Codex's own audio-service
// helper, limited to the one output stream it plays on, read by a private aggregate of that same
// output device. VoiceClarity decides when; this file owns the native objects and their order.
//
// Default:   Codex audio helper ─────────────────────────────────────▶ output device
// Clarity:   Codex audio helper ─▶ tap (muted when tapped) ─▶ IOProc EQ ─▶ same output device
//
// Apple: “Capturing system audio with Core Audio taps” (macOS 14.2+) and CATapDescription.h.
// Muted-when-tapped only silences the helper while this app is reading the tap. The engine
// checks cleanup before reporting release. Taps deliver silence without system
// audio recording permission, and there is no public way to check that permission first, so
// each engagement proves capture with an unmuted tap before taking over playback.
// Architecture cross-checked against Volumist (MIT); no code was copied. — Claude Opus 5.5
import AudioToolbox
import CoreAudio
import Darwin
import Foundation
import Synchronization

/// Owns at most one tap session. Every method ending in `Now` runs on `queue`; the public
/// wrappers dispatch there, so main-actor callers never wait on HAL work. — Claude Opus 5.5
final class VoiceClarityEngine: @unchecked Sendable {
    enum Purpose { case voice, otherAudioLevel }
    struct Timing {
        var tick: TimeInterval = 0.1
        // A device can take a moment to start; once callbacks flow, a short gap is a stall.
        var firstCallback: TimeInterval = 3
        var stall: TimeInterval = 0.5
        var probeHint: TimeInterval = 20
        var retry: TimeInterval = 30
        var cleanupRetry: TimeInterval = 0.5
        var shutdownWait: Duration = .seconds(1)
    }

    let queue: DispatchQueue
    private let hardware: VoiceClarityHardware
    private let timing: Timing
    private let automaticTicks: Bool
    private let purpose: Purpose
    private let playback: @Sendable (VoiceClarityPlaybackReading?, Int) -> Void
    private let report: @Sendable (VoiceClarityEngineState, Int) -> Void
    private var session: Session?
    // Expire stale playback and routing evidence even if a later read stops responding.
    // Found and fixed by GPT-6.2 Sol.
    private var eligibleUntil: TimeInterval?
    private var failure: (route: VoiceClarityRoute, at: TimeInterval)?
    private var timer: DispatchSourceTimer?
    private var revision = 0
    private var reported: (state: VoiceClarityEngineState, revision: Int)?

    init(hardware: VoiceClarityHardware, timing: Timing = Timing(), automaticTicks: Bool = true,
         queue: DispatchQueue = DispatchQueue(label: "HelloChat.voice-clarity", qos: .userInitiated),
         purpose: Purpose = .voice,
         playback: @escaping @Sendable (VoiceClarityPlaybackReading?, Int) -> Void = { _, _ in },
         report: @escaping @Sendable (VoiceClarityEngineState, Int) -> Void) {
        self.hardware = hardware; self.timing = timing; self.automaticTicks = automaticTicks
        self.queue = queue; self.report = report
        self.purpose = purpose; self.playback = playback
    }

    /// Processes `route`, or restores native audio with nil. Same route: no change. — Claude Opus 5.5
    func apply(_ route: VoiceClarityRoute?, validUntil: TimeInterval? = nil, revision: Int = 0) {
        queue.async { self.applyNow(route, validUntil: validUntil, revision: revision) }
    }

    /// Gives HAL one final cleanup pass. Quit can still exit if an OS call stalls.
    /// — Claude Opus 5.5; GPT-6.2 Sol
    func shutdown(revision: Int = 0) async -> Bool {
        let (results, result) = AsyncStream<Bool>.makeStream(bufferingPolicy: .bufferingOldest(1))
        queue.async {
            self.applyNow(nil, revision: revision, finalCleanup: true)
            result.yield(self.session == nil)
            result.finish()
        }
        let wait = timing.shutdownWait
        let deadline = Task {
            do { try await Task.sleep(for: wait) } catch { return }
            result.yield(false)
            result.finish()
        }
        defer { deadline.cancel() }
        return await results.first(where: { _ in true }) ?? false
    }

    func applyNow(_ candidate: VoiceClarityRoute?, validUntil: TimeInterval? = nil,
                  revision: Int = 0, finalCleanup: Bool = false) {
        self.revision = revision
        let route = validUntil.map { hardware.now() >= $0 } == true ? nil : candidate
        eligibleUntil = route == nil ? nil : validUntil
        if let session {
            if session.cleanup != nil {
                guard finalCleanup && release(session) else { publish(.cleanupPending); return }
            } else if session.route == route {
                if let reported { publish(reported.state) }
                return
            } else if !teardown(session, fade: !finalCleanup, reason: route == nil ? "bypass" : "route_changed") {
                return
            }
        }
        guard let route else { publish(.idle); return }
        if let failure, failure.route == route, hardware.now() - failure.at < timing.retry {
            publish(.failed); return
        }
        // Audio access can be withdrawn between engagements. Prove this route afresh.
        // Found and fixed by GPT-6.2 Sol.
        start(route, muted: false)
    }

    /// The watchdog: callback progress, real-time faults and the unmuted check. — Claude Opus 5.5
    func tickNow() {
        guard let session else { cancelTimer(); return }
        let now = hardware.now(), renderer = session.renderer
        if let cleanup = session.cleanup {
            if now >= cleanup.retryAt, release(session) { publish(.idle) }
            return
        }
        if let eligibleUntil, now >= eligibleUntil {
            if teardown(session, fade: false, reason: "evidence_expired") { publish(.idle) }
            return
        }
        if renderer.faults > 0 { end(session, .callback, now: now); return }
        let callbacks = renderer.callbacks
        let progressed = callbacks != session.lastCallbacks
        if progressed {
            session.lastCallbacks = callbacks; session.lastProgressAt = now
        } else if now - session.lastProgressAt > (callbacks == 0 && !session.muted ? timing.firstCallback : timing.stall) {
            end(session, .stalled, now: now); return
        }
        if purpose == .otherAudioLevel {
            // Reuse the existing callback watchdog. This path never processes or
            // mutes a source, and the renderer writes only zeroes to the output. — GPT-6.1 Sol
            // Keep the callback's time; a delayed watchdog cannot renew old audio.
            // Found and fixed by GPT-6.1 Sol.
            if progressed, callbacks >= 2, let heard = renderer.audibleAt,
               heard <= now, now - heard <= VoiceClarityPlaybackReading.maximumAge {
                playback(.init(deviceID: session.route.deviceID, deviceUID: session.route.deviceUID,
                               audibleAt: heard), revision)
            } else { playback(nil, revision) }
            // Silence can mean no playback or missing capture access. Use the
            // existing conditional hint, never infer denied permission from it.
            // Found and fixed by GPT-6.1 Sol.
            if renderer.audibleAt == nil, !session.longWaitReported, now - session.startedAt > timing.probeHint {
                session.longWaitReported = true
                publish(.checking(waitingLong: true))
            }
            return
        }
        guard !session.muted else { return }
        if renderer.audible >= 2 {
            // Real Voice samples prove capture permission and this exact route. Rebuild with
            // the documented creation-time mute behavior instead of editing a live tap.
            let route = session.route
            if teardown(session, fade: false, reason: "verified") { start(route, muted: true) }
        } else if !session.longWaitReported, now - session.startedAt > timing.probeHint {
            session.longWaitReported = true
            publish(.checking(waitingLong: true))
        }
    }

    private func start(_ route: VoiceClarityRoute, muted: Bool) {
        let began = hardware.now()
        guard (purpose == .otherAudioLevel) == (route.excludedProcesses != nil),
              purpose != .otherAudioLevel || !muted else {
            fail(route, .setup, step: "tap_scope", now: began); return
        }
        guard let renderer = VoiceClarityRenderer(route: route) else { fail(route, .format, step: "renderer", now: began); return }
        renderer.setProcessing(muted)
        let owned = Session(route: route, renderer: renderer, muted: muted, startedAt: began)
        session = owned
        do {
            let tap = try hardware.createTap(route, muted)
            owned.tap = tap
            try hardware.validateTap(tap, route)
            let aggregate = try hardware.createAggregate(route, tap.uid)
            owned.aggregate = aggregate
            try hardware.validateAggregate(aggregate, route, tap.uid)
            let proc = try hardware.createIOProc(aggregate.id, renderer)
            owned.proc = proc
            // The aggregate also contains the device's own inputs. Leave only the tap on, so a
            // combined interface such as a Scarlett never opens its microphones for this.
            if route.deviceInputStreams > 0 {
                try hardware.useOnlyTapInput(aggregate.id, proc, route.deviceInputStreams + 1)
            }
            owned.needsStop = true
            try hardware.start(aggregate.id, proc)
            recordInputUsage(owned, phase: .afterStart)
        } catch {
            // Even a failed start can leave HAL ownership unconfirmed.
            _ = teardown(owned, fade: false, reason: "setup")
            let failure = error as? VoiceClarityHALError
            fail(route, failure?.failure ?? .setup, step: failure?.step ?? "unknown", status: failure?.status, now: began)
            return
        }
        hardware.record("voice_clarity.engine.started", [
            "setup_ms": (hardware.now() - began) * 1_000, "sample_rate": route.sampleRate,
            "channels": Double(route.channels), "input_streams": Double(route.deviceInputStreams)
        ], ["phase": muted ? "processing" : "checking", "transport": route.deviceTransport])
        publish(muted ? .processing(deviceName: route.deviceName) : .checking(waitingLong: false))
        scheduleTimer()
    }

    private func end(_ session: Session, _ reason: VoiceClarityFailure, now: TimeInterval) {
        if reason == .callback { recordInputUsage(session, phase: .beforeFaultRelease) }
        _ = teardown(session, fade: false, reason: reason.rawValue)
        fail(session.route, reason, step: "running", now: now)
    }

    // Ethan's failing Scarlett check needs the actual post-start stream mask,
    // not a guess from the successful pre-start setter. Read once per boundary,
    // outside the audio callback; this never enables, disables or captures audio. — Codex
    private enum InputUsagePhase: String { case afterStart = "after_start", beforeFaultRelease = "before_fault_release" }
    private func recordInputUsage(_ session: Session, phase: InputUsagePhase) {
        // Never insert diagnostic HAL work into an engaged/muted audio path or
        // its failure cleanup. The reported failure occurred in dry checking.
        guard purpose == .voice, !session.muted, session.route.deviceInputStreams > 0, let inspect = hardware.inspectInputUsage,
              let aggregate = session.aggregate, let proc = session.proc else { return }
        let count = session.route.deviceInputStreams + 1
        var numbers = ["input_streams": Double(count)]
        var info = ["phase": phase.rawValue, "engine_phase": "checking"]
        do {
            let flags = try inspect(aggregate, proc, count)
            guard flags.count == count else {
                throw VoiceClarityHALError(failure: .streams, step: "stream_usage_count", status: nil)
            }
            info["result"] = "read"
            info["enabled_flags"] = flags.prefix(64).map { $0 == 0 ? "0" : "1" }.joined(separator: ",")
            numbers["reported_streams"] = Double(flags.count)
            numbers["reported_flags"] = Double(min(flags.count, 64))
        } catch {
            let failure = error as? VoiceClarityHALError
            info["result"] = "unavailable"
            info["step"] = failure?.step ?? "unknown"
            if let status = failure?.status { numbers["status"] = Double(status) }
        }
        hardware.record("voice_clarity.engine.input_usage", numbers, info)
    }

    private func fail(_ route: VoiceClarityRoute, _ reason: VoiceClarityFailure, step: String, status: OSStatus? = nil, now: TimeInterval) {
        failure = (route, now)
        hardware.record("voice_clarity.engine.failed", ["status": Double(status ?? 0)], ["reason": reason.rawValue, "step": step])
        if session?.cleanup == nil { publish(.failed) }
    }

    /// Stop IO, then release the IOProc, aggregate and tap in that order.
    /// — Claude Opus 5.5; GPT-6.2 Sol
    private func teardown(_ session: Session, fade: Bool, reason: String) -> Bool {
        if purpose == .otherAudioLevel { playback(nil, revision) }
        session.renderer.setWetTarget(0)
        if fade && session.muted && session.renderer.callbacks > 0 {
            // Release the curve before handing back, so the change is a ramp, not a click.
            hardware.sleep(VoiceClarityProfile.speech.rampSeconds + 0.02)
        }
        session.cleanup = Cleanup(reason: reason)
        return release(session)
    }

    /// Keeps partial ownership on HAL errors. A later pass resumes at the first uncertain step.
    /// Found by GPT-6.1 Sol. Fixed by GPT-6.2 Sol. — GPT-6.2 Sol
    private func release(_ session: Session) -> Bool {
        guard let cleanup = session.cleanup else { return false }
        func pending(_ step: String, _ status: OSStatus) -> Bool {
            let issue = CleanupIssue(step: step, status: status)
            if session.cleanup?.issue != issue {
                hardware.record("voice_clarity.engine.cleanup_unconfirmed", ["status": Double(status)],
                                ["step": step, "reason": cleanup.reason])
            }
            session.cleanup?.issue = issue
            session.cleanup?.retryAt = hardware.now() + timing.cleanupRetry
            publish(.cleanupPending)
            scheduleTimer()
            return false
        }
        if let aggregate = session.aggregate, let proc = session.proc, session.needsStop {
            switch hardware.stop(aggregate, proc) {
            case .released: session.needsStop = false
            case .gone: session.aggregate = nil; session.proc = nil; session.needsStop = false
            case .unconfirmed(let status): return pending("stop", status)
            }
        }
        if let aggregate = session.aggregate, let proc = session.proc {
            switch hardware.destroyIOProc(aggregate, proc) {
            case .released: session.proc = nil
            case .gone: session.aggregate = nil; session.proc = nil
            case .unconfirmed(let status): return pending("ioproc", status)
            }
        }
        if let aggregate = session.aggregate {
            if case .unconfirmed(let status) = hardware.destroyAggregate(aggregate) {
                return pending("aggregate", status)
            }
            session.aggregate = nil
        }
        if let tap = session.tap {
            if case .unconfirmed(let status) = hardware.destroyTap(tap) { return pending("tap", status) }
            session.tap = nil
        }
        var numbers = [
            "seconds": hardware.now() - session.startedAt, "callbacks": Double(session.renderer.callbacks),
            "faults": Double(session.renderer.faults)
        ]
        if session.renderer.callbackFault == "physical_input_active", let shape = session.renderer.physicalInputFault {
            numbers["fault_input_index"] = Double(shape.index)
            numbers["fault_input_channels"] = Double(shape.channels)
            numbers["fault_input_bytes"] = Double(shape.bytes)
        }
        hardware.record("voice_clarity.engine.stopped", numbers,
            ["reason": cleanup.reason, "phase": session.muted ? "processing" : "checking",
            "callback_fault": session.renderer.callbackFault])
        if self.session === session { self.session = nil }
        if self.session == nil { cancelTimer() }
        return true
    }

    private func publish(_ state: VoiceClarityEngineState) {
        guard reported?.state != state || reported?.revision != revision else { return }
        reported = (state, revision)
        report(state, revision)
    }

    private func scheduleTimer() {
        guard automaticTicks, timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + timing.tick, repeating: timing.tick, leeway: .milliseconds(20))
        timer.setEventHandler { [weak self] in self?.tickNow() }
        self.timer = timer
        timer.resume()
    }

    private func cancelTimer() { timer?.cancel(); timer = nil }

    private struct CleanupIssue: Equatable {
        let step: String
        let status: OSStatus
    }

    private struct Cleanup {
        let reason: String
        var retryAt: TimeInterval = 0
        var issue: CleanupIssue?
    }

    private final class Session {
        let route: VoiceClarityRoute
        var tap: VoiceClarityObject?
        var aggregate: VoiceClarityObject?
        var proc: AudioDeviceIOProcID?
        var needsStop = false
        var cleanup: Cleanup?
        // Released only after its IOProc is destroyed, so the callback never sees freed memory.
        let renderer: VoiceClarityRenderer
        let muted: Bool
        let startedAt: TimeInterval
        var lastCallbacks: UInt64 = 0
        var lastProgressAt: TimeInterval
        var longWaitReported = false
        init(route: VoiceClarityRoute, renderer: VoiceClarityRenderer, muted: Bool, startedAt: TimeInterval) {
            self.route = route
            self.renderer = renderer; self.muted = muted; self.startedAt = startedAt; lastProgressAt = startedAt
        }
    }
}

/// What the engine reports to VoiceClarity. — Claude Opus 5.5
enum VoiceClarityEngineState: Equatable {
    case idle
    case checking(waitingLong: Bool)
    case processing(deviceName: String)
    case cleanupPending
    case failed
}

enum VoiceClarityFailure: String, Equatable { case setup, format, streams, stalled, callback }

/// The verified Voice audio path: Codex's audio-service helper and the single output stream it
/// is playing on. The tap, the aggregate and the callback all use exactly this format, so the
/// processed audio keeps the device's sample rate and every channel. — Claude Opus 5.5
struct VoiceClarityRoute: Equatable {
    let processObject: AudioObjectID
    let processID: pid_t
    let deviceID: AudioObjectID
    let deviceUID: String
    let deviceName: String
    let deviceTransport: String
    let sampleRate: Double
    let channels: Int
    let deviceInputStreams: Int
    // Nil is the original Codex-only processing tap. A level-only tap excludes
    // these exact process objects and is permanently unmuted. Never swap scopes. — GPT-6.1 Sol
    var excludedProcesses: [VoiceClarityExcludedProcess]? = nil
}

struct VoiceClarityExcludedProcess: Equatable {
    let object: AudioObjectID
    let pid: pid_t
}

struct VoiceClarityObject: Equatable {
    let id: AudioObjectID
    let uid: String
}

enum VoiceClarityRelease: Equatable {
    case released
    case gone
    case unconfirmed(OSStatus)
}

struct VoiceClarityHALError: Error, Equatable {
    let failure: VoiceClarityFailure
    let step: String
    let status: OSStatus?
}

/// Native operations the engine performs, injectable so every order and failure path is checked
/// without creating a tap or touching real audio. `.native` is the only production value.
/// — Claude Opus 5.5
struct VoiceClarityHardware {
    var now: () -> TimeInterval
    var createTap: (_ route: VoiceClarityRoute, _ muted: Bool) throws -> VoiceClarityObject
    var validateTap: (VoiceClarityObject, VoiceClarityRoute) throws -> Void
    var destroyTap: (VoiceClarityObject) -> VoiceClarityRelease
    var createAggregate: (_ route: VoiceClarityRoute, _ tapUID: String) throws -> VoiceClarityObject
    var validateAggregate: (VoiceClarityObject, VoiceClarityRoute, String) throws -> Void
    var destroyAggregate: (VoiceClarityObject) -> VoiceClarityRelease
    var createIOProc: (_ aggregate: AudioObjectID, _ renderer: VoiceClarityRenderer) throws -> AudioDeviceIOProcID
    var useOnlyTapInput: (_ aggregate: AudioObjectID, _ proc: AudioDeviceIOProcID, _ inputStreams: Int) throws -> Void
    var start: (AudioObjectID, AudioDeviceIOProcID) throws -> Void
    var stop: (VoiceClarityObject, AudioDeviceIOProcID) -> VoiceClarityRelease
    var destroyIOProc: (VoiceClarityObject, AudioDeviceIOProcID) -> VoiceClarityRelease
    var sleep: (TimeInterval) -> Void
    var record: (String, [String: Double], [String: String]) -> Void
    var inspectInputUsage: ((VoiceClarityObject, AudioDeviceIOProcID, Int) throws -> [UInt32])? = nil

    static func native(record: @escaping (String, [String: Double], [String: String]) -> Void) -> VoiceClarityHardware {
        VoiceClarityHardware(
            now: { ProcessInfo.processInfo.systemUptime },
            createTap: { route, muted in try VoiceClarityHAL.createTap(route, muted: muted) },
            validateTap: VoiceClarityHAL.validateTap,
            destroyTap: { object in
                VoiceClarityHAL.release(object, selector: kAudioTapPropertyUID) {
                    AudioHardwareDestroyProcessTap(object.id)
                }
            },
            createAggregate: { route, tap in try VoiceClarityHAL.createAggregate(route, tapUID: tap) },
            validateAggregate: VoiceClarityHAL.validateAggregate,
            destroyAggregate: { object in
                VoiceClarityHAL.release(object, selector: kAudioDevicePropertyDeviceUID) {
                    AudioHardwareDestroyAggregateDevice(object.id)
                }
            },
            createIOProc: { aggregate, renderer in
                var proc: AudioDeviceIOProcID?
                // HAL owns the block and its renderer until it releases the IOProc.
                // That keeps the callback safe even if native teardown returns an error.
                // Found and fixed by GPT-6.2 Sol.
                let status = AudioDeviceCreateIOProcIDWithBlock(&proc, aggregate, nil) { _, input, _, output, _ in
                    _ = renderer.render(input: input, output: output, capturedAt: VoiceClarityHAL.callbackTime())
                }
                guard status == noErr, let proc else { throw VoiceClarityHALError(failure: .setup, step: "ioproc", status: status) }
                return proc
            },
            useOnlyTapInput: { aggregate, proc, count in try VoiceClarityHAL.useOnlyLastInput(aggregate, proc: proc, streams: count) },
            start: { aggregate, proc in
                let status = AudioDeviceStart(aggregate, proc)
                guard status == noErr else { throw VoiceClarityHALError(failure: .setup, step: "start", status: status) }
            },
            stop: { object, proc in
                VoiceClarityHAL.release(object, selector: kAudioDevicePropertyDeviceUID) {
                    let status = AudioDeviceStop(object.id, proc)
                    return status == kAudioHardwareNotRunningError ? noErr : status
                }
            },
            destroyIOProc: { object, proc in
                VoiceClarityHAL.release(object, selector: kAudioDevicePropertyDeviceUID) {
                    AudioDeviceDestroyIOProcID(object.id, proc)
                }
            },
            sleep: { Thread.sleep(forTimeInterval: $0) },
            record: record, inspectInputUsage: VoiceClarityHAL.inspectInputUsage)
    }
}

/// The real-time half. The IOProc only reads and writes this object's preallocated memory and
/// atomics; the watchdog reads the counters from the engine queue. — Claude Opus 5.5
final class VoiceClarityRenderer: @unchecked Sendable {
    let channels: Int
    let inputBuffers: Int
    let equalizer: VoiceClarityEqualizer
    private let processingFlag = Atomic<Bool>(false)
    private let wetTargetBits = Atomic<UInt32>(Float(1).bitPattern)
    private let callbackCount = Atomic<UInt64>(0)
    private let audibleCount = Atomic<UInt64>(0)
    private let audibleTimeBits = Atomic<UInt64>(Double.nan.bitPattern)
    private let faultCount = Atomic<UInt64>(0)
    // Bounded numeric classification only. The audio callback never allocates,
    // logs, captures a new source or weakens a format guard. This distinguishes
    // the previously opaque “11 faults in 11 callbacks” report. — GPT-6.1 Sol
    private let faultCode = Atomic<UInt32>(0)
    // One coherent numeric shape, no buffer contents, allocation or logging on
    // the realtime thread. Read after native stop has joined the callback. — Codex
    private let physicalFaultShape = Atomic<UInt64>(UInt64.max)
    var physicalInputFault: (index: Int, channels: UInt32, bytes: UInt32)? {
        let bits = physicalFaultShape.load(ordering: .acquiring)
        guard bits != UInt64.max else { return nil }
        return (Int(bits >> 48), UInt32((bits >> 32) & 0xffff), UInt32(bits & 0xffff_ffff))
    }
    var callbackFault: String {
        switch faultCode.load(ordering: .acquiring) {
        case 1: "output_buffer_count"
        case 2: "output_channel_count"
        case 3: "output_data_missing"
        case 4: "input_buffer_count"
        case 5: "output_frame_size"
        case 6: "tap_channel_count"
        case 7: "tap_data_missing"
        case 8: "tap_output_byte_count"
        case 9: "physical_input_active"
        default: "none"
        }
    }

    init?(route: VoiceClarityRoute) {
        guard let equalizer = VoiceClarityEqualizer(sampleRate: route.sampleRate, channels: route.channels) else { return nil }
        self.equalizer = equalizer
        channels = route.channels
        inputBuffers = route.deviceInputStreams + 1
    }

    var callbacks: UInt64 { callbackCount.load(ordering: .relaxed) }
    var audible: UInt64 { audibleCount.load(ordering: .relaxed) }
    var audibleAt: TimeInterval? {
        let time = Double(bitPattern: audibleTimeBits.load(ordering: .acquiring))
        return time.isFinite ? time : nil
    }
    var faults: UInt64 { faultCount.load(ordering: .relaxed) }
    func setProcessing(_ processing: Bool) { processingFlag.store(processing, ordering: .releasing) }
    func setWetTarget(_ wet: Float) { wetTargetBits.store(wet.bitPattern, ordering: .releasing) }

    /// One IO cycle. The aggregate lists the device's inputs first and the tap last. While
    /// checking, this writes silence and only counts audible tap samples; once processing, it
    /// writes the equalized tap audio. An unexpected buffer shape writes silence and records a
    /// fault, and the watchdog then returns Voice to its native path. — Claude Opus 5.5
    func render(input: UnsafePointer<AudioBufferList>, output: UnsafeMutablePointer<AudioBufferList>,
                capturedAt: TimeInterval? = nil) -> OSStatus {
        callbackCount.wrappingAdd(1, ordering: .relaxed)
        let outputs = UnsafeMutableAudioBufferListPointer(output)
        let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let bytesPerFrame = channels * MemoryLayout<Float>.size
        guard outputs.count == 1 else { return silence(outputs, fault: 1) }
        guard Int(outputs[0].mNumberChannels) == channels else { return silence(outputs, fault: 2) }
        guard let target = outputs[0].mData else { return silence(outputs, fault: 3) }
        guard inputs.count == inputBuffers else { return silence(outputs, fault: 4) }
        let tap = inputs[inputBuffers - 1]
        let outputBytes = Int(outputs[0].mDataByteSize)
        guard outputBytes > 0, outputBytes.isMultiple(of: bytesPerFrame) else { return silence(outputs, fault: 5) }
        guard Int(tap.mNumberChannels) == channels else { return silence(outputs, fault: 6) }
        guard let source = tap.mData else { return silence(outputs, fault: 7) }
        guard Int(tap.mDataByteSize) == outputBytes else { return silence(outputs, fault: 8) }
        // Core Audio supplies nil for every disabled physical input. An unexpected
        // active input is a route fault, even when the tap looks valid.
        // Found and fixed by GPT-6.2 Sol.
        for index in 0..<(inputBuffers - 1) where inputs[index].mData != nil {
            let input = inputs[index]
            if index < Int(UInt16.max), input.mNumberChannels < UInt32(UInt16.max) {
                physicalFaultShape.store((UInt64(index) << 48) | (UInt64(input.mNumberChannels) << 32)
                    | UInt64(input.mDataByteSize), ordering: .releasing)
            } else { physicalFaultShape.store(UInt64.max, ordering: .releasing) }
            return silence(outputs, fault: 9)
        }
        let frames = outputBytes / bytesPerFrame
        let samples = source.assumingMemoryBound(to: Float.self)
        guard processingFlag.load(ordering: .acquiring) else {
            var peak: Float = 0
            for index in 0..<(frames * channels) where samples[index].isFinite { peak = max(peak, abs(samples[index])) }
            // About −80 dBFS: a denied permission or an idle helper delivers exact zeros.
            if peak > 0.0001 {
                if let capturedAt, capturedAt.isFinite {
                    audibleTimeBits.store(capturedAt.bitPattern, ordering: .releasing)
                }
                audibleCount.wrappingAdd(1, ordering: .relaxed)
            }
            return silence(outputs)
        }
        equalizer.process(samples, into: target.assumingMemoryBound(to: Float.self), frames: frames,
                          wetTarget: Float(bitPattern: wetTargetBits.load(ordering: .acquiring)))
        return noErr
    }

    private func silence(_ outputs: UnsafeMutableAudioBufferListPointer, fault: UInt32 = 0) -> OSStatus {
        for buffer in outputs { if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) } }
        if fault != 0 {
            faultCode.store(fault, ordering: .releasing)
            faultCount.wrappingAdd(1, ordering: .relaxed)
        }
        return noErr
    }
}

/// Read-only identification of the Voice audio path and of local Spotify output. The decisions
/// are pure functions of snapshots, so they are checked with recorded shapes. — Claude Opus 5.5
enum VoiceClarityDiscovery {
    /// Chromium runs all of an Electron app's audio in one utility process with this switch.
    /// Codex's GPU and other Service helpers share its bundle ID, so the ID can't identify it.
    static let audioServiceArgument = "--utility-sub-type=audio.mojom.AudioService"

    struct AudioProcess: Equatable {
        let object: AudioObjectID
        let pid: pid_t
        let parent: pid_t?
        let executable: String?
        let arguments: [String]?
        let runningOutput: Bool
        let outputDevices: [AudioObjectID]
    }

    struct OutputDevice {
        let id: AudioObjectID
        let uid: String
        let name: String
        let transport: UInt32
        let alive: Bool
        let sampleRate: Double
        let outputStreams: [AudioStreamBasicDescription]
        let inputStreams: Int
    }

    // The isolated, unmuted video pause tap and Voice Clarity must identify
    // the same Codex audio service, even before output starts. — GPT-6.3 Astra
    static func voiceHelpers(codexPID: pid_t, codexBundlePath: String, processes: [AudioProcess]) -> [AudioProcess] {
        let contents = URL(fileURLWithPath: codexBundlePath).resolvingSymlinksInPath().path + "/Contents/"
        return processes.filter { process in
            process.parent == codexPID && process.arguments?.contains(audioServiceArgument) == true
                && process.executable.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path.hasPrefix(contents) } == true
        }
    }

    /// The exact helper: a direct child of the verified Codex app, inside its bundle, running
    /// Chromium's audio service, playing to one output stream in Float32. Anything else leaves
    /// Voice on its native path. — Claude Opus 5.5
    static func voiceRoute(codexPID: pid_t, codexBundlePath: String, processes: [AudioProcess],
                           device: (AudioObjectID) -> OutputDevice?) -> VoiceClarityRouteResult {
        let helpers = voiceHelpers(codexPID: codexPID, codexBundlePath: codexBundlePath, processes: processes)
        guard !helpers.isEmpty else { return .unavailable(.voiceAudioNotFound) }
        guard helpers.count == 1, let helper = helpers.first else { return .unavailable(.voiceAudioAmbiguous) }
        guard helper.runningOutput, !helper.outputDevices.isEmpty else { return .unavailable(.voiceAudioIdle) }
        guard helper.outputDevices.count == 1, let output = device(helper.outputDevices[0]), output.alive else {
            return .unavailable(.outputUnsupported)
        }
        // An aggregate or multi-output device would add a second route; one stream keeps the tap
        // and the output buffer identical without narrowing any channels.
        guard output.transport != kAudioDeviceTransportTypeAggregate, output.outputStreams.count == 1,
              let format = output.outputStreams.first, isInterleavedFloat(format),
              Int(format.mChannelsPerFrame) <= VoiceClarityEqualizer.maximumChannels,
              format.mSampleRate == output.sampleRate else { return .unavailable(.outputUnsupported) }
        return .route(VoiceClarityRoute(processObject: helper.object, processID: helper.pid, deviceID: output.id,
            deviceUID: output.uid, deviceName: output.name, deviceTransport: transportName(output.transport),
            sampleRate: format.mSampleRate, channels: Int(format.mChannelsPerFrame), deviceInputStreams: output.inputStreams))
    }

    /// Output devices the running Spotify app is actively playing to: its own process or a
    /// direct child inside its bundle. A running stream is not proof of audible music; the
    /// player state and volume are read separately. — Claude Opus 5.5
    static func spotifyOutputs(spotifyPID: pid_t, spotifyBundlePath: String, processes: [AudioProcess],
                               device: (AudioObjectID) -> OutputDevice?) -> Set<String> {
        let contents = URL(fileURLWithPath: spotifyBundlePath).resolvingSymlinksInPath().path + "/Contents/"
        var uids = Set<String>()
        for process in processes where process.runningOutput {
            let owned = process.pid == spotifyPID || (process.parent == spotifyPID
                && process.executable.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path.hasPrefix(contents) } == true)
            guard owned else { continue }
            for id in process.outputDevices { if let uid = device(id)?.uid { uids.insert(uid) } }
        }
        return uids
    }

    /// The same destination, excluding the complete verified Codex audio helper
    /// and our own IO. Missing local identity leaves the additional check off. — GPT-6.1 Sol
    static func otherAudioRoute(_ voice: VoiceClarityRoute, observerPID: pid_t,
                                processes: [AudioProcess]) -> VoiceClarityRoute? {
        guard observerPID > 0, observerPID != voice.processID, voice.excludedProcesses == nil else { return nil }
        let own = processes.filter { $0.pid == observerPID }
        guard !own.isEmpty, Set(own.map(\.object)).count == own.count,
              own.allSatisfy({ $0.object != kAudioObjectUnknown && $0.object != voice.processObject }) else { return nil }
        var route = voice
        route.excludedProcesses = [.init(object: voice.processObject, pid: voice.processID)]
            + own.sorted { $0.object < $1.object }.map { .init(object: $0.object, pid: observerPID) }
        return route
    }

    static func isInterleavedFloat(_ format: AudioStreamBasicDescription) -> Bool {
        let unsupportedFlags = kAudioFormatFlagIsNonInterleaved | kAudioFormatFlagIsBigEndian
        return format.mFormatID == kAudioFormatLinearPCM && format.mFormatFlags & kAudioFormatFlagIsFloat != 0
            && format.mFormatFlags & unsupportedFlags == 0 && format.mBitsPerChannel == 32
            && format.mChannelsPerFrame > 0 && format.mSampleRate.isFinite && format.mSampleRate > 0
            && Int(format.mBytesPerFrame) == Int(format.mChannelsPerFrame) * MemoryLayout<Float>.size
            && format.mFramesPerPacket == 1 && format.mBytesPerPacket == format.mBytesPerFrame
    }

    static func transportName(_ transport: UInt32) -> String {
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn: "built_in"
        case kAudioDeviceTransportTypeUSB: "usb"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: "bluetooth"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: "display"
        case kAudioDeviceTransportTypeAirPlay: "airplay"
        case kAudioDeviceTransportTypeVirtual: "virtual"
        default: "other"
        }
    }
}

enum VoiceClarityRouteResult: Equatable {
    case route(VoiceClarityRoute)
    case unavailable(VoiceClarityUnavailable)
}

enum VoiceClarityUnavailable: String, Equatable {
    case codexNotIdentified, voiceAudioNotFound, voiceAudioAmbiguous, voiceAudioIdle, outputUnsupported
}

extension VoiceClarityReader {
    /// Production snapshots: HAL process objects, process ancestry and arguments, device stream
    /// formats and, when asked, Spotify's player state. Reads only; never prompts. — Claude Opus 5.5
    static func native(codex: @escaping () -> (pid: pid_t, bundlePath: String)?,
                       spotify: @escaping () -> (pid: pid_t, bundlePath: String, playback: SpotifyPlaybackRead)?) -> VoiceClarityReader {
        VoiceClarityReader { includeMusic in
            let began = ProcessInfo.processInfo.systemUptime
            let codex = codex(), spotify = includeMusic ? spotify() : nil
            let ownPID = getpid()
            let processes = VoiceClarityHAL.processes(codexPID: codex?.pid, spotifyPID: spotify?.pid,
                                                     observerPID: includeMusic ? ownPID : nil)
            let route: VoiceClarityRouteResult
            if let codex {
                route = VoiceClarityDiscovery.voiceRoute(codexPID: codex.pid, codexBundlePath: codex.bundlePath,
                                                         processes: processes, device: VoiceClarityHAL.outputDevice)
            } else { route = .unavailable(.codexNotIdentified) }
            var music: VoiceClarityMusicRead?
            // Spotify is asked only when there is a Voice route its music could share.
            if includeMusic, case .route = route {
                if let spotify {
                    music = VoiceClarityMusicRead(playback: spotify.playback, outputDeviceUIDs:
                        VoiceClarityDiscovery.spotifyOutputs(spotifyPID: spotify.pid, spotifyBundlePath: spotify.bundlePath,
                                                             processes: processes, device: VoiceClarityHAL.outputDevice))
                } else { music = VoiceClarityMusicRead(playback: .closed, outputDeviceUIDs: []) }
            }
            var reading = VoiceClarityReading(route: route, music: music, readAt: began)
            if includeMusic, case .route(let voice) = route {
                reading.otherAudioRoute = VoiceClarityDiscovery.otherAudioRoute(voice, observerPID: ownPID, processes: processes)
            }
            return reading
        }
    }
}

/// Thin native wrappers. Each one checks its OSStatus and the format it depends on. — Claude Opus 5.5
enum VoiceClarityHAL {
    // Bounded Core Audio C clock only: the realtime callback never calls
    // Foundation or a dispatch queue to date its samples. — GPT-6.1 Sol
    static func callbackTime() -> TimeInterval {
        Double(AudioConvertHostTimeToNanos(AudioGetCurrentHostTime())) / 1_000_000_000
    }

    static func createTap(_ route: VoiceClarityRoute, muted: Bool) throws -> VoiceClarityObject {
        // HAL IDs may be recycled between discovery and setup. Recheck the exact owner and route.
        // Found and fixed by GPT-6.2 Sol.
        let pid: pid_t? = value(route.processObject, kAudioProcessPropertyPID)
        guard pid == route.processID,
              objects(route.processObject, kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeOutput) == [route.deviceID],
              string(route.deviceID, kAudioDevicePropertyDeviceUID) == route.deviceUID else {
            throw VoiceClarityHALError(failure: .setup, step: "route_changed", status: nil)
        }
        // Both private taps use this verified output stream's format. Processing
        // includes the helper; the level check excludes it and H Chat. — GPT-6.1 Sol
        let description: CATapDescription
        if let excluded = route.excludedProcesses {
            let ownPID = getpid()
            let currentOwn = objects(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList).filter {
                let pid: pid_t? = value($0, kAudioProcessPropertyPID)
                return pid == ownPID
            }
            guard !muted, excluded.count >= 2,
                  excluded.contains(.init(object: route.processObject, pid: route.processID)),
                  excluded.contains(where: { $0.pid == getpid() }),
                  Set(excluded.map(\.object)).count == excluded.count,
                  Set(currentOwn) == Set(excluded.filter { $0.pid == ownPID }.map(\.object)),
                  excluded.allSatisfy({ process in
                      process.pid == route.processID || process.pid == getpid()
                  }), excluded.allSatisfy({ process in
                      let current: pid_t? = value(process.object, kAudioProcessPropertyPID)
                      return current == process.pid
                  }) else { throw VoiceClarityHALError(failure: .setup, step: "level_scope_changed", status: nil) }
            description = CATapDescription(excludingProcesses: excluded.map(\.object), deviceUID: route.deviceUID, stream: 0)
        } else {
            description = CATapDescription(processes: [route.processObject], deviceUID: route.deviceUID, stream: 0)
        }
        description.name = "Hey Computer Voice Clarity"
        description.uuid = UUID()
        description.isPrivate = true
        description.muteBehavior = muted ? .mutedWhenTapped : .unmuted
        var id = AudioObjectID(kAudioObjectUnknown)
        let status = AudioHardwareCreateProcessTap(description, &id)
        guard status == noErr, id != kAudioObjectUnknown else { throw VoiceClarityHALError(failure: .setup, step: "tap", status: status) }
        let uid = string(id, kAudioTapPropertyUID)
        let ownedUID = uid.flatMap { UUID(uuidString: $0) == description.uuid ? $0 : nil }
        return VoiceClarityObject(id: id, uid: ownedUID ?? description.uuid.uuidString)
    }

    static func validateTap(_ tap: VoiceClarityObject, _ route: VoiceClarityRoute) throws {
        guard string(tap.id, kAudioTapPropertyUID) == tap.uid,
              let format: AudioStreamBasicDescription = value(tap.id, kAudioTapPropertyFormat),
              VoiceClarityDiscovery.isInterleavedFloat(format), Int(format.mChannelsPerFrame) == route.channels,
              format.mSampleRate == route.sampleRate else {
            throw VoiceClarityHALError(failure: .format, step: "tap_format", status: nil)
        }
    }

    static func createAggregate(_ route: VoiceClarityRoute, tapUID: String) throws -> VoiceClarityObject {
        // Private to this process and gone when it exits: not a visible Loopback-style device.
        let uid = "com.ethansk.HeyChat.voice-clarity." + UUID().uuidString
        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Hey Computer Voice Clarity",
            kAudioAggregateDeviceUIDKey: uid,
            kAudioAggregateDeviceMainSubDeviceKey: route.deviceUID,
            kAudioAggregateDeviceIsPrivateKey: 1,
            kAudioAggregateDeviceIsStackedKey: 0,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: route.deviceUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: tapUID, kAudioSubTapDriftCompensationKey: 1]]
        ]
        var id = AudioObjectID(kAudioObjectUnknown)
        let status = AudioHardwareCreateAggregateDevice(description as CFDictionary, &id)
        guard status == noErr, id != kAudioObjectUnknown else { throw VoiceClarityHALError(failure: .setup, step: "aggregate", status: status) }
        return VoiceClarityObject(id: id, uid: uid)
    }

    static func validateAggregate(_ aggregate: VoiceClarityObject, _ route: VoiceClarityRoute, _ tapUID: String) throws {
        // Same destination, same rate, one output stream with every channel, and exactly the
        // device's inputs plus the tap. Anything else is refused before IO starts.
        let id = aggregate.id
        let outputs = streams(id, scope: kAudioObjectPropertyScopeOutput)
        let inputs = streams(id, scope: kAudioObjectPropertyScopeInput)
        let rate: Double? = value(id, kAudioDevicePropertyNominalSampleRate)
        func matchesRoute(_ format: AudioStreamBasicDescription) -> Bool {
            VoiceClarityDiscovery.isInterleavedFloat(format)
                && Int(format.mChannelsPerFrame) == route.channels && format.mSampleRate == route.sampleRate
        }
        let members = strings(id, kAudioAggregateDevicePropertyFullSubDeviceList) ?? []
        guard string(id, kAudioDevicePropertyDeviceUID) == aggregate.uid,
              members.contains(route.deviceUID), members.allSatisfy({ $0 == route.deviceUID || $0 == tapUID }),
              rate == route.sampleRate, outputs.count == 1, outputs.first.map(matchesRoute) == true,
              inputs.count == route.deviceInputStreams + 1, inputs.last.map(matchesRoute) == true else {
            throw VoiceClarityHALError(failure: .streams, step: "aggregate_shape", status: nil)
        }
    }

    /// Check the generated UID immediately before touching a private object. An invalid or
    /// recycled ID retires the old handle. A failed read leaves it uncertain. — GPT-6.2 Sol
    static func release(_ object: VoiceClarityObject, selector: AudioObjectPropertySelector,
                        operation: () -> OSStatus) -> VoiceClarityRelease {
        var lookup = stringResult(object.id, selector)
        if selector == kAudioTapPropertyUID, let uuid = UUID(uuidString: object.uid) {
            // Use the UUID value for ownership even if HAL used a different string case.
            lookup.value = lookup.value.flatMap { UUID(uuidString: $0)?.uuidString }
            return release(expectedUID: uuid.uuidString, lookup: lookup, operation: operation)
        }
        return release(expectedUID: object.uid, lookup: lookup, operation: operation)
    }

    static func release(expectedUID: String, lookup: (status: OSStatus, value: String?),
                        operation: () -> OSStatus) -> VoiceClarityRelease {
        switch lookup.status {
        case kAudioHardwareBadObjectError, kAudioHardwareBadDeviceError: return .gone
        case noErr:
            guard let uid = lookup.value, !uid.isEmpty else { return .unconfirmed(kAudioHardwareBadPropertySizeError) }
            guard uid == expectedUID else { return .gone }
            let status = operation()
            return status == noErr ? .released : .unconfirmed(status)
        default: return .unconfirmed(lookup.status)
        }
    }

    /// Marks every aggregate input stream except the last (the tap) unused by this IOProc, then
    /// reads the setting back. — Claude Opus 5.5
    static func useOnlyLastInput(_ aggregate: AudioObjectID, proc: AudioDeviceIOProcID, streams count: Int) throws {
        let flags = try inputUsage(aggregate, proc: proc, streams: count, operation: .configureTap)
        guard flags.enumerated().allSatisfy({ ($0.element != 0) == ($0.offset == count - 1) }) else {
            throw VoiceClarityHALError(failure: .streams, step: "stream_usage_readback", status: noErr)
        }
    }

    static func inspectInputUsage(_ aggregate: VoiceClarityObject, proc: AudioDeviceIOProcID, streams count: Int) throws -> [UInt32] {
        guard string(aggregate.id, kAudioDevicePropertyDeviceUID) == aggregate.uid else {
            throw VoiceClarityHALError(failure: .streams, step: "stream_usage_owner", status: nil)
        }
        return try inputUsage(aggregate.id, proc: proc, streams: count, operation: .read)
    }

    private enum InputUsageOperation { case configureTap, read }

    /// Extraction of existing useOnlyLastInput allocation, setter and readback.
    /// The new read operation shares its exact C layout and never calls the setter. — Codex
    private static func inputUsage(_ aggregate: AudioObjectID, proc: AudioDeviceIOProcID, streams count: Int,
                                   operation: InputUsageOperation) throws -> [UInt32] {
        guard let flagsOffset = MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \AudioHardwareIOProcStreamUsage.mStreamIsOn) else {
            throw VoiceClarityHALError(failure: .streams, step: "stream_usage_layout", status: nil)
        }
        let size = flagsOffset + count * MemoryLayout<UInt32>.size
        let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: MemoryLayout<AudioHardwareIOProcStreamUsage>.alignment)
        defer { raw.deallocate() }
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyIOProcStreamUsage,
                                                 mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        func prepare(on: Bool) -> UnsafeMutablePointer<UInt32> {
            raw.storeBytes(of: unsafeBitCast(proc, to: UnsafeMutableRawPointer.self), toByteOffset: 0, as: UnsafeMutableRawPointer.self)
            raw.storeBytes(of: UInt32(count), toByteOffset: MemoryLayout<UnsafeMutableRawPointer>.size, as: UInt32.self)
            let flags = (raw + flagsOffset).bindMemory(to: UInt32.self, capacity: count)
            for index in 0..<count { flags[index] = on && index == count - 1 ? 1 : 0 }
            return flags
        }
        if case .configureTap = operation {
            _ = prepare(on: true)
            let status = AudioObjectSetPropertyData(aggregate, &address, 0, nil, UInt32(size), raw)
            guard status == noErr else { throw VoiceClarityHALError(failure: .streams, step: "stream_usage", status: status) }
        }
        let flags = prepare(on: false)
        var readSize = UInt32(size)
        let status = AudioObjectGetPropertyData(aggregate, &address, 0, nil, &readSize, raw)
        let reportedCount = raw.load(fromByteOffset: MemoryLayout<UnsafeMutableRawPointer>.size, as: UInt32.self)
        guard status == noErr, readSize == UInt32(size), reportedCount == UInt32(count) else {
            throw VoiceClarityHALError(failure: .streams, step: "stream_usage_readback", status: status)
        }
        return Array(UnsafeBufferPointer(start: flags, count: count))
    }

    /// Matching HAL process objects with its ancestry, arguments, output state and output devices.
    /// — Claude Opus 5.5
    static func processes(codexPID: pid_t?, spotifyPID: pid_t?, observerPID: pid_t? = nil) -> [VoiceClarityDiscovery.AudioProcess] {
        objects(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList).compactMap { object in
            guard let raw: pid_t = value(object, kAudioProcessPropertyPID), raw > 0 else { return nil }
            let parentPID = parent(of: raw)
            let isCodexChild = codexPID != nil && parentPID == codexPID
            let isSpotify = spotifyPID != nil && (raw == spotifyPID || parentPID == spotifyPID)
            guard isCodexChild || isSpotify || raw == observerPID else { return nil }
            let running: UInt32 = value(object, kAudioProcessPropertyIsRunningOutput) ?? 0
            let devices = running == 0 ? [] : objects(object, kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeOutput)
            return VoiceClarityDiscovery.AudioProcess(object: object, pid: raw, parent: parentPID, executable: executable(of: raw),
                arguments: isCodexChild ? arguments(of: raw) : nil, runningOutput: running != 0, outputDevices: devices)
        }
    }

    static func outputDevice(_ id: AudioObjectID) -> VoiceClarityDiscovery.OutputDevice? {
        guard let uid = string(id, kAudioDevicePropertyDeviceUID) else { return nil }
        let alive: UInt32 = value(id, kAudioDevicePropertyDeviceIsAlive) ?? 0
        return VoiceClarityDiscovery.OutputDevice(id: id, uid: uid, name: string(id, kAudioObjectPropertyName) ?? uid,
            transport: value(id, kAudioDevicePropertyTransportType) ?? 0, alive: alive != 0,
            sampleRate: value(id, kAudioDevicePropertyNominalSampleRate) ?? 0,
            outputStreams: streams(id, scope: kAudioObjectPropertyScopeOutput),
            inputStreams: objects(id, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput).count)
    }

    private static func streams(_ device: AudioObjectID, scope: AudioObjectPropertyScope) -> [AudioStreamBasicDescription] {
        let ids = objects(device, kAudioDevicePropertyStreams, scope: scope)
        let formats: [AudioStreamBasicDescription] = ids.compactMap { value($0, kAudioStreamPropertyVirtualFormat) }
        return formats.count == ids.count ? formats : []
    }

    private static func objects(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var result = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &result) == noErr else { return [] }
        return Array(result.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func value<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                 scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> T? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<T>.size)
        let storage = UnsafeMutableRawPointer.allocate(byteCount: MemoryLayout<T>.size, alignment: MemoryLayout<T>.alignment)
        defer { storage.deallocate() }
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, storage) == noErr,
              size == UInt32(MemoryLayout<T>.size) else { return nil }
        return storage.load(as: T.self)
    }

    private static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        stringResult(object, selector).value
    }

    private static func stringResult(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> (status: OSStatus, value: String?) {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<CFString?>.size)
        var text: Unmanaged<CFString>?
        let status = AudioObjectGetPropertyData(object, &address, 0, nil, &size, &text)
        guard status == noErr, let text else { return (status, nil) }
        let resolved = text.takeRetainedValue() as String
        guard size == UInt32(MemoryLayout<CFString?>.size) else { return (kAudioHardwareBadPropertySizeError, nil) }
        return (noErr, resolved)
    }

    private static func strings(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> [String]? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<CFArray?>.size)
        var array: Unmanaged<CFArray>?
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &array) == noErr, let array else { return nil }
        return array.takeRetainedValue() as? [String]
    }

    private static func parent(of pid: pid_t) -> pid_t? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return pid_t(info.pbi_ppid)
    }

    private static func executable(of pid: pid_t) -> String? {
        var bytes = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &bytes, UInt32(bytes.count)) > 0 else { return nil }
        return String(cString: bytes)
    }

    /// The process's own argument vector (KERN_PROCARGS2), read only for processes that are
    /// playing audio. Same-user processes only; anything unreadable is nil. — Claude Opus 5.5
    private static func arguments(of pid: pid_t) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size, size <= 1 << 20 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        let count = buffer.withUnsafeBytes { $0.load(as: Int32.self) }
        var index = MemoryLayout<Int32>.size
        while index < size, buffer[index] != 0 { index += 1 } // executable path
        while index < size, buffer[index] == 0 { index += 1 } // padding
        var result: [String] = []
        while result.count < Int(count), index < size {
            let start = index
            while index < size, buffer[index] != 0 { index += 1 }
            result.append(String(decoding: buffer[start..<index], as: UTF8.self))
            index += 1
        }
        return result.count == Int(count) ? result : nil
    }
}
