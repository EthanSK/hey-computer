// ================================================================
// **MOVED FROM — MOVE HISTORY**
// 2 December 2026: NativeMeter moved from HelloChatApp.swift. The former
// ProgressView percentage is replaced by the requested conventional dBFS bar,
// actual RMS value and brief sample-peak/clip indication. — GPT-6.1 Sol
// 3 December 2026: NativeMeter observation and its existing readout separated in this
// file so hidden Home windows can stop observing without changing capture. — GPT-6.1 Sol
// ================================================================
import SwiftUI
import AppKit

// Home can stop observing the meter while its window is unseen. AudioMeter keeps the
// latest real reading, so showing Home subscribes again without changing capture. — GPT-6.1 Sol
struct NativeMeter: View, Equatable {
    let meter: AudioMeter
    let active: Bool
    var starting = false
    var renderingAllowed = true

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.meter === rhs.meter && lhs.active == rhs.active && lhs.starting == rhs.starting && lhs.renderingAllowed == rhs.renderingAllowed
    }
    var body: some View {
        if renderingAllowed {
            ObservedMicrophoneMeter(meter: meter, active: active, starting: starting)
        } else {
            MicrophoneMeterReadout(display: meter.display, listening: active, starting: starting, publication: nil, timing: nil)
        }
    }
}

// Extraction of NativeMeter's observation into the visible leaf. Hidden readouts have no
// ObservableObject subscription or recurring SwiftUI invalidation. — GPT-6.1 Sol
private struct ObservedMicrophoneMeter: View {
    @ObservedObject var meter: AudioMeter
    let active: Bool
    let starting: Bool
    var body: some View {
        MicrophoneMeterReadout(display: meter.display, listening: active, starting: starting, publication: meter.publication, timing: meter.timing)
    }
}

// Extraction of existing NativeMeter.body/value/spokenValue; layout, dBFS, peak/clip and
// accessibility wording are unchanged. The only new behavior is that the hidden branch
// receives a value snapshot rather than subscribing to live meter changes. — GPT-6.1 Sol
private struct MicrophoneMeterReadout: View {
    let display: AudioMeter.Display
    let listening: Bool
    let starting: Bool
    let publication: AudioMeter.Publication?
    let timing: AudioMeter.Timing?
    private var active: Bool { listening || (starting && display.duringStartup) }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("Microphone level")
                Spacer()
                Text(value).monospacedDigit()
                Text(active && display.clipping ? "Clip" : "")
                    .foregroundStyle(.red).frame(width: 26, alignment: .trailing)
            }.font(.caption).foregroundStyle(.secondary)
            MicrophoneLevelIndicator(level: active ? display.shownDBFS : MicrophoneMeterScale.minimumDBFS,
                                     active: active && (display.rmsDBFS?.isFinite == true),
                                     publication: publication, timing: timing)
                .overlay {
                    // The native capacity bar owns its local fall animation; the
                    // sample peak remains exact. No extra capture/UI publisher. — GPT-6.1 Sol
                    if active, let peak = display.peakDBFS {
                        GeometryReader { geometry in
                            Rectangle().fill(.white).frame(width: 1.5)
                                .background(Color.black.opacity(0.75).padding(.horizontal, -0.75))
                                .offset(x: min(geometry.size.width - 2.25,
                                    max(0.75, MicrophoneMeterScale.fraction(peak) * geometry.size.width)))
                        }.allowsHitTesting(false)
                    }
                }.frame(height: 12)
            GeometryReader { geometry in
                Text("−60").frame(maxWidth: .infinity, alignment: .leading)
                Text("−40").position(x: geometry.size.width / 3, y: 6)
                Text("−20").position(x: geometry.size.width * 2 / 3, y: 6)
                Text("0 dBFS").frame(maxWidth: .infinity, alignment: .trailing)
            }.font(.caption2).foregroundStyle(.secondary).frame(height: 14)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Microphone level")
        .accessibilityValue(spokenValue)
        .accessibilityIdentifier("microphoneLevelMeter")
        .help("Command microphone level. Values near 0 dBFS can clip; lower values are quieter.")
    }

    private var value: String {
        guard active else { return starting ? "Starting…" : "Off" }
        guard let db = display.rmsDBFS else { return "Unavailable" }
        return db.isFinite ? String(format: "%.0f dBFS", db) : "Silence"
    }
    private var spokenValue: String {
        guard active, let db = display.rmsDBFS else { return value }
        let level = db.isFinite ? String(format: "%.0f decibels below full scale", max(0, -db)) : "Silence"
        return level + (display.clipping ? ", input reached full scale" : "")
    }
}

// Ethan’s “microphone level slider” displays level only. Keep the native
// capacity control, thresholds and fall animation. Paint with the same ink
// as Home, brightening towards the live edge. — GPT-6.3 Astra
private final class MicrophoneLevelCell: NSLevelIndicatorCell {
    private static let ink: NSGradient? = {
        let stops = HChatInk.gradient.stops
        return NSGradient(colors: stops.map { NSColor($0.color) }, atLocations: stops.map(\.location), colorSpace: .sRGB)
    }()

    override func draw(withFrame frame: NSRect, in view: NSView) {
        guard let ink = Self.ink, !frame.isEmpty else {
            super.draw(withFrame: frame, in: view)
            return
        }
        let track = frame.insetBy(dx: 0, dy: max(0, (frame.height - 10) / 2))
        let radius = track.height / 2
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(roundedRect: track, xRadius: radius, yRadius: radius).addClip()
        NSColor.labelColor.withAlphaComponent(0.11).setFill()
        track.fill()
        let width = track.width * MicrophoneMeterScale.fraction(doubleValue)
        guard width > 0 else { return }
        var fill = track
        fill.size.width = width
        let tip = min(radius, width / 2)
        NSBezierPath(roundedRect: fill, xRadius: tip, yRadius: radius).addClip()
        ink.draw(in: fill, angle: 180)
        for (threshold, color) in [(warningValue, NSColor.systemOrange), (criticalValue, NSColor.systemRed)]
            where doubleValue > threshold {
            let start = track.width * MicrophoneMeterScale.fraction(threshold)
            color.setFill()
            NSRect(x: track.minX + start, y: track.minY, width: width - start, height: track.height).fill()
        }
    }
}

// NSLevelIndicator is macOS's native read-only capacity/level bar. Keep the
// actual dBFS range and thresholds, rather than passing a scaled percentage. — GPT-6.1 Sol
struct MicrophoneLevelIndicator: NSViewRepresentable {
    let level: Double
    let active: Bool
    var publication: AudioMeter.Publication? = nil
    var timing: AudioMeter.Timing? = nil
    final class Coordinator {
        var target: Double?
        var animationAllowed = false
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> MicrophoneLevelView {
        let indicator = MicrophoneLevelView()
        indicator.cell = MicrophoneLevelCell()
        indicator.levelIndicatorStyle = .continuousCapacity
        indicator.isEditable = false
        indicator.minValue = MicrophoneMeterScale.minimumDBFS
        indicator.maxValue = 0
        indicator.warningValue = -12
        indicator.criticalValue = -3
        indicator.drawsTieredCapacityLevels = true
        indicator.setAccessibilityElement(false)
        return indicator
    }
    func updateNSView(_ indicator: MicrophoneLevelView, context: Context) {
        let visible = indicator.window?.occlusionState.contains(.visible) == true
            && !indicator.isHiddenOrHasHiddenAncestor && !indicator.visibleRect.isEmpty
        let animate = active && visible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !visible { indicator.measure(nil, timing: nil) }
        guard context.coordinator.target != level || context.coordinator.animationAllowed != animate else { return }
        let initialized = context.coordinator.target != nil
        context.coordinator.target = level; context.coordinator.animationAllowed = animate
        indicator.measure(initialized && active && visible ? publication : nil, timing: timing)
        Self.apply(level, to: indicator, animate: initialized && animate)
    }
    @MainActor static func apply(_ value: Double, to indicator: MicrophoneLevelView, animate: Bool) {
        indicator.show(value, animate: animate)
    }
}

// Ethan's “move a little smoothly” stays local to the native control. NSAnimation
// runs only during one meter interval’s fall; a new peak, reset or hidden update stops it.
// The first animator-proxy fixture exposed deferred attack even at zero duration,
// so attacks use the direct value setter and falls have explicit cancellation.
// Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
final class MicrophoneLevelView: NSLevelIndicator {
    private var fall: Fall?
    private weak var timing: AudioMeter.Timing?
    private var pendingDraw: AudioMeter.Publication?
    func measure(_ sample: AudioMeter.Publication?, timing: AudioMeter.Timing?) {
        pendingDraw = sample; self.timing = timing
    }
    // Observe AppKit’s normal display pass without replacing its layer-backed
    // drawing path. This is not a physical-screen presentation timestamp. — GPT-6.1 Sol
    override func viewWillDraw() {
        super.viewWillDraw()
        guard let sample = pendingDraw else { return }
        pendingDraw = nil
        guard window?.occlusionState.contains(.visible) == true,
              !isHiddenOrHasHiddenAncestor, !visibleRect.isEmpty else { return }
        timing?.drawn(sample, at: ProcessInfo.processInfo.systemUptime, foreground: NSApp.isActive)
    }
    func show(_ value: Double, animate: Bool) {
        fall?.stop(); fall = nil
        guard animate, value < doubleValue else { doubleValue = value; return }
        let animation = Fall(indicator: self, target: value)
        fall = animation
        animation.start()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { fall?.stop(); fall = nil; pendingDraw = nil }
    }
    private final class Fall: NSAnimation {
        weak var indicator: NSLevelIndicator?
        let from: Double
        let target: Double
        init(indicator: NSLevelIndicator, target: Double) {
            self.indicator = indicator; from = indicator.doubleValue; self.target = target
            super.init(duration: MicrophoneMeterScale.publicationInterval, animationCurve: .linear)
            animationBlockingMode = .nonblocking
            frameRate = 30
        }
        required init?(coder: NSCoder) { fatalError("Not archived") }
        override var currentProgress: NSAnimation.Progress {
            didSet { indicator?.doubleValue = from + (target - from) * Double(currentProgress) }
        }
    }
}
