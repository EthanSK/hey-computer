import AVFoundation
import CoreAudio
import Foundation

// A rolling stereo playback history. The output callback never waits on the
// detector, allocates sample arrays or writes to a playback device. A lost
// callback invalidates the history for the next comparison. — GPT-6.3 Astra
final class VideoSpeechReference: @unchecked Sendable {
    private let lock = NSLock()
    private var left = [Float](repeating: 0, count: VideoSpeechDetector.history)
    private var right = [Float](repeating: 0, count: VideoSpeechDetector.history)
    private var index = 0, count = 0
    private var l = VideoSpeechBand(), r = VideoSpeechBand()
    private var last = 0.0
    private var proved = false
    private var discontinuous = false
    private var generation: UInt64 = 0
    private var dropped = false // Written and read only on the serial HAL callback.
    func receive(_ input: UnsafePointer<AudioBufferList>, rate: Double) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard buffers.count == 1, buffers[0].mNumberChannels == 2,
              let samples = buffers[0].mData?.assumingMemoryBound(to: Float.self),
              lock.try() else { dropped = true; return }
        defer { lock.unlock() }
        let now = ProcessInfo.processInfo.systemUptime
        if dropped || now - last > 0.15 {
            count = 0
            l = VideoSpeechBand()
            r = VideoSpeechBand()
            proved = false
            discontinuous = true
            generation &+= 1
            dropped = false
        }
        last = now
        for i in 0..<(Int(buffers[0].mDataByteSize) / 8) {
            let a = l.append(samples[2*i], rate: rate)
            let b = r.append(samples[2*i+1], rate: rate)
            guard let a, let b else { continue }
            if abs(a) + abs(b) > 0.0001 { proved = true }
            left[index] = a
            right[index] = b
            index = (index + 1) % left.count
            count = min(left.count, count + 1)
        }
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
        -> (left: [Float], right: [Float], generation: UInt64)? {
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
        return (ordered(left), ordered(right), generation)
    }
}

// Private, unmuted tap of either the reference mix or one verified Codex service.
// Never selects a device, captures a second mic or renders audio.
// Creation and destruction run on the same serial queue. — GPT-6.3 Astra
final class VideoSpeechTap {
    private var tap = AudioObjectID(0), device = AudioObjectID(0)
    private var proc: AudioDeviceIOProcID?
    let reference = VideoSpeechReference()

    // Use the output's reported device and stream latency as an initial
    // search hint only. The tap and the mic have their own timing, and the
    // selected device can change. Read once on the worker, never in the tap.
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
