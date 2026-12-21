import AVFoundation
import CoreAudio
import Foundation

// A rolling stereo playback history. The output callback never waits on the
// detector, allocates sample arrays or writes to a playback device. A lost
// callback invalidates the history for the next comparison. — GPT-6.3 Astra
final class VideoSpeechReference: @unchecked Sendable {
    private let lock: NSLock
    init(lock: NSLock = NSLock()) { self.lock = lock }
    private var left = [Float](repeating: 0, count: VideoSpeechDetector.history)
    private var right = [Float](repeating: 0, count: VideoSpeechDetector.history)
    private var index = 0, count = 0
    private var last = 0.0
    private var proved = false
    private var discontinuous = false
    private var generation: UInt64 = 0
    // Written and read only on the serial HAL callback. Ethan's video dialogue
    // must not look like “additional nearby speech”. A callback that met the
    // lock during a comparison used to count as lost and erased all three
    // seconds, so delayed dialogue had nothing left to match. Filter here
    // first and hand these samples over once the lock is free. Only missing
    // audio restarts the history. Found and fixed by Claude Opus 5.6.
    private var l = VideoSpeechBand(), r = VideoSpeechBand()
    private var heldLeft = [Float](repeating: 0, count: VideoSpeechDetector.rate)
    private var heldRight = [Float](repeating: 0, count: VideoSpeechDetector.rate)
    private var held = 0
    private var arrived = 0.0
    private var dropped = false, restarting = false
    func receive(_ input: UnsafePointer<AudioBufferList>, rate: Double) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard buffers.count == 1, buffers[0].mNumberChannels == 2,
              let samples = buffers[0].mData?.assumingMemoryBound(to: Float.self) else { dropped = true; return }
        let now = ProcessInfo.processInfo.systemUptime
        if dropped || now - arrived > 0.15 {
            l = VideoSpeechBand()
            r = VideoSpeechBand()
            held = 0
            dropped = false
            restarting = true
        }
        arrived = now
        for i in 0..<(Int(buffers[0].mDataByteSize) / 8) {
            let a = l.append(samples[2*i], rate: rate)
            let b = r.append(samples[2*i+1], rate: rate)
            guard let a, let b else { continue }
            // A whole second without a handover is a real dropout.
            guard held < heldLeft.count else { dropped = true; return }
            heldLeft[held] = a
            heldRight[held] = b
            held += 1
        }
        guard lock.try() else { return }
        defer { lock.unlock() }
        if restarting {
            count = 0
            proved = false
            discontinuous = true
            generation &+= 1
            restarting = false
        }
        last = now
        for i in 0..<held {
            if abs(heldLeft[i]) + abs(heldRight[i]) > 0.0001 { proved = true }
            left[index] = heldLeft[i]
            right[index] = heldRight[i]
            index = (index + 1) % left.count
            count = min(left.count, count + 1)
        }
        held = 0
    }
    // Zero until this tap's first callback.
    var heardAt: Double {
        lock.lock()
        defer { lock.unlock() }
        return last
    }
    // Only a process-specific tap has a consumer for this stream. Consume
    // complete, new blocks once so stale history cannot renew a pause. — GPT-6.3 Astra
    func takeReply() -> (left: [Float], right: [Float], gap: Bool)? {
        lock.lock()
        defer { lock.unlock() }
        guard count > 0, ProcessInfo.processInfo.systemUptime - last < 0.15 else { return nil }
        let size = min(count, VideoSpeechDetector.rate / 4)
        let start = (index + left.count - size) % left.count
        func slice(_ channel: [Float]) -> [Float] {
            if start < index { return Array(channel[start..<index]) }
            return Array(channel[start...]) + channel[..<index]
        }
        defer { count = 0; discontinuous = false }
        return (slice(left), slice(right), discontinuous || count > size)
    }

    func snapshot(finishingTurn: Bool = false, covering capture: Double? = nil)
        -> (left: [Float], right: [Float], generation: UInt64, end: Double)? {
        lock.lock()
        defer { lock.unlock() }
        // A denied tap can return silent buffers. Require actual playback
        // to start. After a lost callback the paused video may stay silent
        // until we release it. Fresh silence can finish an existing turn.
        // A recently delivered tap can still predate this entire syllable.
        // Allow for timestamp rounding only. Found and fixed by GPT-6.3 Astra.
        if let capture, last + 0.002 < capture { return nil }
        guard proved || finishingTurn, count >= VideoSpeechDetector.minimumHistory,
              ProcessInfo.processInfo.systemUptime - last < 0.15 else { return nil }
        let start = (index + left.count - count) % left.count
        func ordered(_ values: [Float]) -> [Float] {
            if start < index { return Array(values[start..<index]) }
            var output = [Float]()
            output.reserveCapacity(count)
            output.append(contentsOf: values[start...])
            output.append(contentsOf: values[..<index])
            return output
        }
        return (ordered(left), ordered(right), generation, last)
    }
}

// Ethan can move “computer audio” to another speaker while he keeps listening.
// The tap's rate and delay were read once when it opened, and a failed open or
// a stopped tap was never tried again until listening restarted. Decide here
// when to open it again. Silence keeps the current tap.
// Found by Claude Opus 5.6 and GPT-6.3 Astra. Fixed by Claude Opus 5.6.
struct VideoReferenceUpkeep {
    struct Route: Equatable {
        let device: AudioObjectID
        let rate: Double
    }
    private var route: Route?
    private var working = false
    private var next = -Double.infinity

    // Each check reads two device properties, so once a second is enough.
    mutating func due(at now: Double) -> Bool {
        guard now >= next else { return false }
        next = now + 1
        return true
    }

    // `heardAt` is this tap's last callback, or zero before its first one. A tap
    // that never ran is left alone, so a quiet Mac cannot cause repeated opens.
    func needsTap(route current: Route?, heardAt: Double, at now: Double) -> Bool {
        guard working else { return true }
        if let current, current != route { return true }
        return heardAt > 0 && now - heardAt > 1
    }

    mutating func opened(_ success: Bool, route: Route?, at now: Double) {
        working = success
        self.route = route
        next = now + (success ? 1 : 2)
    }
}

// Private, unmuted tap of either the reference mix or one verified Codex service.
// Never selects a device, captures a second mic or renders audio.
// Creation and destruction run on the same serial queue. — GPT-6.3 Astra
final class VideoSpeechTap {
    private var tap = AudioObjectID(0), device = AudioObjectID(0)
    private var proc: AudioDeviceIOProcID?
    let reference = VideoSpeechReference()

    static func outputRoute() -> VideoReferenceUpkeep.Route? {
        guard let device = try? AudioHardwareSystem.shared.defaultOutputDevice,
              let rate = try? device.nominalSampleRate else { return nil }
        return .init(device: device.id, rate: rate)
    }

    // Use the output's reported device and stream latency as an initial
    // search hint only. The tap and the mic have their own timing, and the
    // selected device can change. Read by the worker as each tap opens,
    // never in the tap.
    static func outputDelay() -> Int {
        guard let device = try? AudioHardwareSystem.shared.defaultOutputDevice,
              let rate = try? device.nominalSampleRate, (8000...384000).contains(rate) else { return 0 }
        let stream = try? device.streams.first { try $0.direction == .output }
        let frames = Double((try? device.outputLatency) ?? 0) + Double((try? stream?.latency) ?? 0)
        let samples = frames / rate * Double(VideoSpeechDetector.rate)
        guard samples >= 0, samples < Double(VideoSpeechDetector.history) else { return 0 }
        return Int(samples.rounded())
    }

    enum Source { case mac, codex(AudioObjectID) }

    func start(_ source: Source) -> Bool {
        let description: CATapDescription
        switch source {
        case .mac:
            description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
            description.name = "Hey Mac · Pause video while speaking"
        case .codex(let id):
            guard id != kAudioObjectUnknown else { return false }
            description = CATapDescription(stereoMixdownOfProcesses: [id])
            description.name = "Hey Mac · Pause video while Codex speaks"
        }
        description.isPrivate = true
        description.uuid = UUID()
        description.muteBehavior = .unmuted
        guard AudioHardwareCreateProcessTap(description, &tap) == noErr else { return false }
        var key = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var format = AudioStreamBasicDescription()
        var bytes = UInt32(MemoryLayout.size(ofValue: format))
        guard AudioObjectGetPropertyData(tap, &key, 0, nil, &bytes, &format) == noErr,
              format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32, format.mChannelsPerFrame == 2, format.mBytesPerFrame == 8,
              (8000...384000).contains(format.mSampleRate) else { return false }
        let settings: [String: Any] = [
            kAudioAggregateDeviceNameKey: description.name, kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString]]
        ]
        let rate = format.mSampleRate
        guard AudioHardwareCreateAggregateDevice(settings as CFDictionary, &device) == noErr,
              AudioDeviceCreateIOProcIDWithBlock(&proc, device, nil, { [reference] _, input, _, _, _ in
                  reference.receive(input, rate: rate)
              }) == noErr, let proc else { return false }
        return AudioDeviceStart(device, proc) == noErr
    }
    deinit {
        if let proc {
            AudioDeviceStop(device, proc)
            AudioDeviceDestroyIOProcID(device, proc)
        }
        if device != 0 { AudioHardwareDestroyAggregateDevice(device) }
        if tap != 0 { AudioHardwareDestroyProcessTap(tap) }
    }
}
