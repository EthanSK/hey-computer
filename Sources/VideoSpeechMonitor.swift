import SwiftUI

// A single trace for the detector already using the command mic. Opening this
// window never starts capture. Only the most recent level pairs and events
// stay in memory. — GPT-6.3 Astra
@MainActor final class VideoSpeechMonitor: ObservableObject {
    static let windowID = "videoSpeechLevels"
    static let title = "Speech and Mac audio"
    struct Point: Equatable {
        let time: Double
        let levels: VideoSpeechLevels
        let reason: VideoSpeechDecision.Reason
    }
    enum State: Equatable {
        case inactive, waiting, live(VideoSpeechDecision.Reason)
    }
    @Published private(set) var reply: VideoReplyObservation?
    func setReply(_ value: VideoReplyObservation?) {
        if reply != value { reply = value }
    }
    @Published private(set) var state = State.inactive
    @Published private(set) var points = [Point]()
    @Published private(set) var paused = [Double]()
    @Published private(set) var result = NotificationReplyCoordinator.MediaHold.none
    private(set) var reducing = true

    private(set) var inactiveReason: String?
    var paired: Bool { reducing && state != .live(.micOnly) }

    func reset(running: Bool, reducing: Bool, inactiveReason: String? = nil) {
        self.inactiveReason = inactiveReason
        self.reducing = reducing
        points.removeAll()
        paused.removeAll()
        result = .none
        state = running ? .waiting : .inactive
    }
    func unavailable() {
        guard state != .inactive else { return }
        if state != .waiting { state = .waiting }
        if !points.isEmpty { points.removeAll() }
        if !paused.isEmpty { paused.removeAll() }
        result = .none
    }
    func manualControl() {
        state = .live(.manual)
        result = .none
    }
    func bridgeResult(_ value: NotificationReplyCoordinator.MediaHold) {
        if value == .paused, result != .paused, let time = points.last?.time {
            paused = Array((paused + [time]).suffix(24))
        }
        result = value
    }
    func observe(levels: VideoSpeechLevels, reason: VideoSpeechDecision.Reason, at time: Double) {
        guard state != .inactive, time.isFinite, time > (points.last?.time ?? -.infinity) else { return }
        // Never plot a microphone-only sample as a filtered result.
        if let previous = points.last, time - previous.time > 0.35 ||
            (previous.reason == .micOnly) != (reason == .micOnly) { unavailable() }
        let change = state != .live(reason)
        if change {
            state = .live(reason)
            if reason != .nearby { result = .none }
        }
        guard change || time - (points.last?.time ?? -.infinity) >= 0.09 else { return }
        points.removeAll { $0.time < time - 10 }
        if points.count >= 250 { points.removeFirst() }
        if let first = paused.first, first < time - 10 { paused.removeAll { $0 < time - 10 } }
        points.append(Point(time: time, levels: levels, reason: reason))
    }

    // Compare paired RMS amplitudes over a recent second. No percentage
    // for silence, a missing reference or a disabled filter.
    var reduction: Int? {
        guard paired, case .live = state, let last = points.last else { return nil }
        let recent = points.filter { last.time - $0.time <= 1 }
        var before = 0.0, after = 0.0
        for p in recent {
            before += Double(p.levels.before)
            after += Double(p.levels.after)
        }
        guard before.isFinite, after.isFinite, before > Double(recent.count) * 1e-7, after >= 0 else { return nil }
        return Int((100 * (1 - sqrt(min(1, after / before)))).rounded())
    }

    // Same paired samples as View audio graph. The read-only status
    // never opens a tap or retains microphone samples or words.
    func diagnostics(now: Double) -> [String: Any] {
        var fields: [String: Any] = ["reducing": reducing, "state": status]
        guard case .live = state, let last = points.last, (0...0.35).contains(now - last.time) else {
            if case .live = state { fields["state"] = "Waiting for audio" }
            return fields
        }
        func decibels(_ power: Float) -> Int {
            Int((10 * log10(max(power.isFinite ? power : 0, 1e-12))).rounded())
        }
        fields["beforeDbFS"] = decibels(last.levels.before)
        if last.reason == .micOnly { return fields }
        if reducing {
            fields["afterDbFS"] = decibels(last.levels.after)
            if let reduction { fields["reductionPercent"] = reduction }
        }
        fields["nearbySpeech"] = last.reason == .nearby
        return fields
    }

    var status: String {
        switch state {
        case .inactive: return inactiveReason ?? "Waiting for the command microphone"
        case .live(.micOnly): return "Microphone detected · waiting for Mac audio"
        case .waiting: return "Waiting for microphone input"
        case .live(.manual): return "Manual playback control"
        case .live(.quiet): return "Listening"
        case .live(.playback): return "Mac audio reduced"
        case .live(.checking): return "Checking for speech"
        case .live(.nearby):
            switch result {
            case .paused: return "Speech detected · video paused"
            case .unconfirmed: return "Speech detected · pause unconfirmed"
            case .none: return "Speech detected"
            }
        }
    }
}

struct VideoReductionSetting: View {
    @ObservedObject var model: GateModel
    var body: some View {
        Toggle("Ignore Mac audio when listening for speech", isOn: $model.reduceMacAudioDuringVoice)
            .toggleStyle(.checkbox)
            .accessibilityIdentifier("reduceMacAudioDuringVoice")
            .help("Filter sound from your Mac out of the microphone check for automatic video pauses.")
        Text(model.reduceMacAudioDuringVoice
             ? "Filters matching Mac playback out of the microphone check. Other nearby voices can still pause a video."
             : "Video dialogue can trigger a pause. Turn this on to compare the mic with Mac audio.")
            .foregroundStyle(.secondary).font(.caption).fixedSize(horizontal: false, vertical: true)
    }
}

struct VideoSpeechChart: View {
    @ObservedObject var model: GateModel
    @ObservedObject var monitor: VideoSpeechMonitor
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(VideoSpeechMonitor.title, systemImage: "waveform").font(.title2.bold())
                Spacer()
                if let amount = monitor.reduction {
                    Text("\(amount)% lower").monospacedDigit().font(.headline)
                        .help("Estimated drop in the microphone level over the last second.")
                }
            }
            Text(monitor.points.isEmpty ? "Last 10 seconds" : monitor.status)
                .font(.headline).accessibilityIdentifier("videoSpeechStatus")
            VideoLevelPlot(monitor: monitor)
                .overlay {
                    if monitor.points.isEmpty {
                        Text(monitor.status)
                            .font(.callout).padding(8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            Text((monitor.paired
                ? "The blue line is what’s left after filtering."
                : "The line shows the microphone without filtering.")
                + " Shading marks detected speech. A pause mark means the browser confirmed the pause.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            VideoReductionSetting(model: model)
            if monitor.state == .live(.micOnly) {
                Text("Automatic pauses need Mac audio first. If you’re playing sound, check System Audio Recording access in System Settings.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
        .frame(minWidth: 470, minHeight: 394)
        .background(Color(nsColor: .windowBackgroundColor))
        .task {
            // Never leave an old graph labelled “Now” after capture stalls.
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                if let time = monitor.points.last?.time, ProcessInfo.processInfo.systemUptime - time > 0.6 {
                    monitor.unavailable()
                }
            }
        }
    }
}

struct VideoLevelPlot: View {
    @ObservedObject var monitor: VideoSpeechMonitor
    var body: some View {
        VStack(spacing: 8) {
            HStack {
                if monitor.paired {
                    HStack(spacing: 4) {
                        ForEach(0..<3, id: \.self) { _ in Capsule().fill(.secondary).frame(width: 4, height: 2) }
                        Text("Mic before")
                    }
                }
                HStack(spacing: 4) {
                    Capsule().fill(Color.accentColor).frame(width: 16, height: 3)
                    Text(monitor.paired ? "After filtering" : "Microphone")
                }
                Label("Video paused", systemImage: "pause.fill").foregroundStyle(.primary)
                Spacer()
            }.font(.caption.weight(.medium))
            Canvas { context, size in
                let points = monitor.points
                let end = points.last?.time ?? 0
                func x(_ time: Double) -> CGFloat { size.width * CGFloat(1 - (end - time) / 10) }
                func y(_ power: Float) -> CGFloat {
                    // The same logarithmic scale for both traces, -72 to 0 dBFS.
                    let level = min(1, max(0, 1 + 10 * log10(max(1e-8, power)) / 72))
                    return (size.height - 10) * CGFloat(1 - level) + 5
                }
                for row in 0...4 {
                    let value = CGFloat(row) / 4 * (size.height - 10) + 5
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: value))
                    line.addLine(to: CGPoint(x: size.width, y: value))
                    context.stroke(line, with: .color(.secondary.opacity(0.2)), lineWidth: 1)
                }
                for (p, next) in zip(points, points.dropFirst()) where p.reason == .nearby && next.time - p.time < 0.35 {
                    let span = CGRect(x: x(p.time), y: 0, width: x(next.time) - x(p.time), height: size.height)
                    context.fill(Path(span), with: .color(.accentColor.opacity(0.14)))
                }
                for before in [true, false] where !before || monitor.paired {
                    var trace = Path()
                    var previous: Double?
                    for p in points {
                        let v = CGPoint(x: x(p.time), y: y(before ? p.levels.before : p.levels.after))
                        if let previous, p.time - previous < 0.35 { trace.addLine(to: v) }
                        else { trace.move(to: v) }
                        previous = p.time
                    }
                    context.stroke(trace, with: .color(before ? .secondary : .accentColor),
                                   style: StrokeStyle(lineWidth: before ? 2 : 2.5, lineJoin: .round,
                                                      dash: before ? [4, 3] : []))
                }
                for event in monitor.paused where event >= end - 10 {
                    for offset in [-3.0, 1.0] {
                        context.fill(Path(CGRect(x: max(0, min(size.width - 7, x(event))) + offset + 3, y: 3,
                                                 width: 2, height: 12)), with: .color(.primary))
                    }
                }
            }
            .frame(minHeight: 100)
            .padding(.horizontal, 8)
            .background(.tint.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
            HStack { Text("10 seconds ago"); Spacer(); Text("Now") }.font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(monitor.paired ? "Microphone before and after filtering Mac playback" : "Microphone without filtering")
        .accessibilityValue(monitor.status + (monitor.reduction.map { ". Level reduced by \($0) percent." } ?? ""))
    }
}
