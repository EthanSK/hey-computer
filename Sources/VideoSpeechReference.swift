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
            proved = false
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
    func snapshot() -> (left: [Float], right: [Float])? {
        lock.lock()
        defer { lock.unlock() }
        // A denied Core Audio tap can return silent buffers. Prove real
        // playback before arming, then allow silence while paused. — GPT-6.3 Astra
        guard proved, count >= VideoSpeechDetector.minimumHistory, ProcessInfo.processInfo.systemUptime - last < 0.15 else { return nil }
        let start = (index + left.count - count) % left.count
        func ordered(_ values: [Float]) -> [Float] {
            if start < index { return Array(values[start..<index]) }
            var output = [Float]()
            output.reserveCapacity(count)
            output.append(contentsOf: values[start...])
            output.append(contentsOf: values[..<index])
            return output
        }
        return (ordered(left), ordered(right))
    }
}

// Private, unmuted system mix. Lifetime is limited to enabled, listening
// Voice calls. Never selects a device, captures a second mic or renders audio.
// Creation and destruction run on the same serial queue. — GPT-6.3 Astra
final class VideoSpeechTap {
    private var tap = AudioObjectID(0), device = AudioObjectID(0)
    private var proc: AudioDeviceIOProcID?
    let reference = VideoSpeechReference()

    func start() -> Bool {
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        description.isPrivate = true
        description.name = "Hey Computer · Pause video during voice"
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
