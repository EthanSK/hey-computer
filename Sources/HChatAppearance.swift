import SwiftUI
import Combine

// Ethan's “whoosh” comes from AppIcon.svg: cobalt ink, two offset edges and
// the round turn into the speech tail. Keep transcript and meter colours semantic.
enum HChatInk {
    // The four accent variants are also checked at normal text contrast in native tests.
    static let sky = Color(red: 90/255, green: 120/255, blue: 1)
    static let cobalt = Color(red: 46/255, green: 70/255, blue: 238/255)
    static let deep = Color(red: 26/255, green: 39/255, blue: 181/255)
    static let gradient = Gradient(stops: [.init(color: sky, location: 0),
                                           .init(color: cobalt, location: 0.55),
                                           .init(color: deep, location: 1)])
    static let paper = Color(red: 1, green: 253/255, blue: 247/255)
    static let midnight = Color(red: 14/255, green: 23/255, blue: 77/255)
    static let slate = Color(red: 72/255, green: 83/255, blue: 120/255)
    static let night = Color(red: 0.055, green: 0.067, blue: 0.14)
    static func accent(_ scheme: ColorScheme, _ contrast: ColorSchemeContrast) -> Color {
        if scheme == .light { return contrast == .increased ? deep : cobalt }
        return contrast == .increased ? Color(red: 0.79, green: 0.84, blue: 1) : Color(red: 0.62, green: 0.71, blue: 1)
    }
}

// This window-only signal carries no words, samples, capture controls or timers.
// A level changes the two drawings, never the transcript or command list. — GPT-6.3 Astra
@MainActor @Observable final class HChatMotion {
    let flashes = PassthroughSubject<Color, Never>()
    private(set) var current = VoicePowers.zero

    func read(_ incoming: VoicePowers?) {
        guard let power = incoming else { rest(); return }
        // A cymbal must not move the bass. Each bar gets its own energy,
        // noise floor and attack/release, never the whole signal's maximum.
        var next = current
        for i in 0..<23 {
            let db = power[i].isFinite && power[i] > 0 ? 10 * log10(power[i]) : -100
            // Ethan's “highest” speech should reach the top without raising
            // mic gain. Keep the floor fixed. Softer upper harmonics get
            // a little lift, with room for louder consonants (-27…-32 dB).
            let span = 30 - 5 * Double(i) / 22
            let target = min(1, max(0, (db + 57) / span))
            let value = current[i] + (target - current[i]) * (target > current[i] ? 0.90 : 0.32)
            next[i] = value < 0.025 ? 0 : value
        }
        guard next != current else { return }
        current = next
    }

    func rest() {
        if current != .zero { current = .zero }
    }
}

private struct MotionKey: EnvironmentKey {
    static let defaultValue: HChatMotion? = nil
}

extension EnvironmentValues {
    var hchatMotion: HChatMotion? {
        get { self[MotionKey.self] }
        set { self[MotionKey.self] = newValue }
    }
}

struct HChatFrame {
    var bands = VoicePowers.zero
    var tint: Color = HChatInk.cobalt
    var pulse = 0.0
    var amplitude: Double { bands.max() }
    func mix(_ base: Color) -> Color {
        pulse == 0 ? base : base.mix(with: tint, by: pulse)
    }
    var ink: Gradient {
        pulse == 0 ? HChatInk.gradient : Gradient(colors: [mix(HChatInk.sky), mix(HChatInk.cobalt), mix(HChatInk.deep)])
    }
    func height(_ original: CGFloat, position t: CGFloat) -> CGFloat {
        // Preserve the uneven silhouette, leaving headroom even at its
        // tallest crest. Each full-width bar reads one distinct FFT band.
        let index = Int((min(1, max(0, Double(t))) * 22).rounded())
        let base = 2.5 + original * 0.62
        return base + (94 - base) * bands[index]
    }
}

// Install observers only for an exposed window. A new command replaces a
// running tint immediately. No history, delayed command or dispatch lives here. — GPT-6.3 Astra
struct HChatArtwork<Art: View>: View {
    @Environment(\.hchatMotion) private var motion
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.accessibilityDimFlashingLights) private var dim
    var sound = false
    @ViewBuilder var art: (HChatFrame) -> Art
    @State private var tint = HChatInk.cobalt
    @State private var count = 0
    var body: some View {
        if let motion {
            KeyframeAnimator(initialValue: 0.0, trigger: count) { amount in
                if sound && !still {
                    SoundArtwork(motion: motion, tint: tint, pulse: amount, art: art)
                } else {
                    art(HChatFrame(tint: tint, pulse: amount))
                }
            } keyframes: { _ in
                // Show the recognised colour in the first few frames. Keep
                // the gentler onset for both accessibility preferences.
                CubicKeyframe(dim ? 0.22 : 0.78, duration: still || dim ? 0.14 : 0.055)
                CubicKeyframe(0, duration: still ? 0.22 : 0.48)
            }
            .onReceive(motion.flashes) { color in tint = color; count &+= 1 }
        } else {
            art(HChatFrame())
        }
    }
}

// Band changes are frequent. Keep them below the command animation so speech
// cannot rebuild the animator and its subscriptions on every sample. — GPT-6.3 Astra
private struct SoundArtwork<Art: View>: View {
    let motion: HChatMotion
    let tint: Color
    let pulse: Double
    let art: (HChatFrame) -> Art
    var body: some View {
        art(HChatFrame(bands: motion.current, tint: tint, pulse: pulse))
    }
}

// The website renders the same drawing at rest. — GPT-6.3 Astra
struct VoiceWave: View {
    enum Shape { case voice, echo, tail }
    var shape: Shape = .voice
    var monochrome = false
    var response = HChatFrame()

    // Ethan’s “two bumps by default” are the resting outline. Speech can
    // lift any of the 23 bars independently. — GPT-6.3 Astra
    static let restingLevels: [CGFloat] = [
        5, 9, 17, 30, 47, 61, 56, 38, 26, 33, 58, 84,
        92, 79, 60, 46, 36, 28, 21, 15, 10, 7, 4
    ]

    var body: some View {
        Canvas { context, size in
            let levels: [CGFloat]
            switch shape {
            case .voice: levels = Self.restingLevels
            case .echo:  levels = [8, 17, 31, 62, 85, 69, 39, 22, 30, 45, 34, 19, 9]
            case .tail:  levels = [14, 32, 66, 95, 74, 38, 24, 29, 21, 10]
            }
            let pitch = size.width / CGFloat(levels.count)
            let w = min(size.height * 0.19, pitch * 0.69)
            let ink = response.ink
            for (i, level) in levels.enumerated() {
                let t = CGFloat(i) / CGFloat(levels.count - 1)
                let height = response.height(level, position: t)
                let h = max(w * 0.88, size.height * height / 100)
                let x = (CGFloat(i) + 0.5) * pitch - w / 2
                let mid = size.height * (0.51 + 0.075 * sin(2 * .pi * (t + 0.08)))
                // Keep the uneven silhouette at rest. As a band peaks,
                // move its centre only enough to keep both curved ends.
                let y = max(0, min(size.height - h, mid - h / 2))
                let r = min(w * 0.5, h * 0.38)
                var path = Path()
                path.move(to: CGPoint(x: x, y: y + h))
                path.addLine(to: CGPoint(x: x, y: y + r))
                path.addCurve(to: CGPoint(x: x + w, y: y + r),
                              control1: CGPoint(x: x, y: y - r * 0.33),
                              control2: CGPoint(x: x + w, y: y - r * 0.33))
                path.addLine(to: CGPoint(x: x + w, y: y + h - r * 1.45))
                path.addQuadCurve(to: CGPoint(x: x, y: y + h),
                                  control: CGPoint(x: x + w, y: y + h - r * 0.10))
                path.closeSubpath()
                var stroke = context
                stroke.opacity = min(1, 0.15 + height / 67)
                if monochrome {
                    stroke.fill(path, with: .color(.white))
                } else {
                    stroke.translateBy(x: 0, y: min(h * 0.048, w * 0.32))
                    stroke.fill(path, with: .color(HChatInk.deep.opacity(0.16)))
                    stroke.translateBy(x: 0, y: -min(h * 0.048, w * 0.32))
                    stroke.fill(path, with: .linearGradient(ink,
                        startPoint: CGPoint(x: x, y: y), endPoint: CGPoint(x: x + w, y: y + h)))
                }
            }
        }
        .clipped().allowsHitTesting(false).accessibilityHidden(true)
    }
}

// Ethan’s “chef’s knife edge” has a short heel and a long swept tip. Both
// curves follow the length, not a corner radius tied to the width. Their
// shared tangent is parallel to the window, with no straight join. — GPT-6.3 Astra
struct HChatPillar: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }
        var path = Path()
        path.move(to: point(0, 0))
        path.addCurve(to: point(1, 0.36), control1: point(0.83, 0.115), control2: point(1, 0.21))
        path.addCurve(to: point(0, 1), control1: point(1, 0.59), control2: point(0.60, 0.855))
        path.closeSubpath()
        return path
    }
}

struct VoiceMargin: View {
    let trailing: Bool
    var frame = HChatFrame()
    var offset = CGSize.zero
    var scroll: Scroll?
    var animated = false
    var active = false
    static let period: CGFloat = 878
    static let breadth: CGFloat = 24
    @Environment(\.colorScheme) private var scheme

    // Keep the page’s real travel until each edge applies its parallax rate.
    @Observable final class Scroll {
        var distance: CGFloat = 0

        static func distance(for geometry: ScrollGeometry, enabled: Bool) -> CGFloat {
            guard enabled else { return 0 }
            let insets = geometry.contentInsets
            let end = geometry.contentSize.height + insets.top + insets.bottom - geometry.containerSize.height
            return max(0, min(geometry.contentOffset.y + insets.top, end))
        }
    }

    struct Piece {
        let y, height, width, travel: CGFloat
        let band: Int
        let near: Bool
        let surge, cycle: CGFloat
        var opacity: Double { near ? 1 : 0.74 }
        var sway: CGFloat { near ? 1 : 0.45 }
    }

    // Ethan’s “queue up”: both shapes on an edge travel together. Independent
    // drift speeds or unbounded scroll rates eventually let one pass the other.
    // Keep the extra depth within 24 points, including across the repeat seam.
    struct Stream {
        let depth, rise: CGFloat
        let pieces: [Piece]

        func shift(_ distance: CGFloat, for piece: Piece) -> CGFloat {
            let phase = (distance * depth).truncatingRemainder(dividingBy: VoiceMargin.period)
            return piece.near ? phase : phase - 24 * sin(2 * .pi * phase / VoiceMargin.period)
        }
    }

    static let left = Stream(depth: 0.46, rise: 4.4, pieces: [
        Piece(y: 491, height: 238, width: 10, travel: -5, band: 7, near: false, surge: 8, cycle: 29),
        Piece(y: 24, height: 302, width: 14, travel: 5, band: 0, near: true, surge: 9, cycle: 17)
    ])
    static let right = Stream(depth: 0.52, rise: 5, pieces: [
        Piece(y: 633, height: 205, width: 9, travel: 5, band: 4, near: false, surge: 5, cycle: 19),
        Piece(y: 142, height: 349, width: 16, travel: -5, band: 7, near: true, surge: 12, cycle: 23)
    ])

    var body: some View {
        let stream = trailing ? Self.right : Self.left
        let distance = scroll?.distance ?? 0
        Group {
            if animated {
                RisingMargin(stream: stream, distance: distance, trailing: trailing, active: active,
                             signal: frame, pointer: offset, dark: scheme == .dark)
            } else {
                let ink = Self.gradient(dark: scheme == .dark, frame: frame)
                Canvas { context, size in
                    for piece in stream.pieces {
                        context.opacity = piece.opacity
                        var y = piece.y - stream.shift(distance, for: piece)
                        while y < size.height {
                            let rect = CGRect(x: 0, y: y, width: piece.width, height: piece.height)
                            context.fill(HChatPillar().path(in: rect), with: .linearGradient(ink,
                                startPoint: rect.origin, endPoint: CGPoint(x: 0, y: rect.maxY)))
                            y += Self.period
                        }
                    }
                }
            }
        }
        .scaleEffect(x: trailing ? -1 : 1, y: 1)
        .clipped().allowsHitTesting(false).accessibilityHidden(true)
    }

    static func gradient(dark: Bool, frame: HChatFrame) -> Gradient {
        let ice = dark ? Color(red: 0.56, green: 0.72, blue: 1) : Color(red: 0.50, green: 0.66, blue: 1)
        return Gradient(colors: [frame.mix(dark ? HChatInk.cobalt : HChatInk.deep),
                                 frame.mix(dark ? HChatInk.sky : HChatInk.cobalt),
                                 frame.mix(ice)])
    }
}

// Ethan's “lava lamp” refers to the motion. Scale about the shoulder
// to preserve the icon's angles and keep the edge attached to the wall.
// Scrolling, speech and the compositor each own a separate transform.
// No animation tick needs to update SwiftUI or read the microphone.
struct RisingMargin: NSViewRepresentable {
    let stream: VoiceMargin.Stream
    let distance: CGFloat
    let trailing, active: Bool
    let signal: HChatFrame
    let pointer: CGSize
    let dark: Bool
    func makeNSView(context: Context) -> Host { Host(stream: stream, trailing: trailing) }
    func updateNSView(_ view: Host, context: Context) { view.update(self) }

    final class Host: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        let flow = CALayer()
        let lanes: [CAReplicatorLayer]
        private var paint: (dark: Bool, tint: Color, pulse: Double)?
        private var length: CGFloat?
        private var distance: CGFloat?

        init(stream: VoiceMargin.Stream, trailing: Bool) {
            lanes = stream.pieces.map { _ in CAReplicatorLayer() }
            super.init(frame: .zero)
            wantsLayer = true
            setAccessibilityElement(false)
            flow.anchorPoint = .zero
            flow.beginTime = CACurrentMediaTime()
            layer?.addSublayer(flow)
            let rise = CABasicAnimation(keyPath: "position.y")
            rise.fromValue = 0
            rise.toValue = -VoiceMargin.period
            rise.isAdditive = true
            rise.duration = VoiceMargin.period / stream.rise
            rise.repeatCount = .infinity
            rise.timingFunction = CAMediaTimingFunction(name: .linear)
            flow.add(rise, forKey: "rise")

            for (lane, piece) in zip(lanes, stream.pieces) {
                lane.anchorPoint = .zero
                lane.instanceTransform = CATransform3DMakeTranslation(0, VoiceMargin.period, 0)
                flow.addSublayer(lane)

                let blade = CAGradientLayer()
                blade.anchorPoint = CGPoint(x: 0, y: 0.36)
                blade.bounds.size = CGSize(width: piece.width, height: piece.height)
                blade.opacity = Float(piece.opacity)
                let mask = CAShapeLayer()
                mask.frame = blade.bounds
                mask.path = HChatPillar().path(in: blade.bounds).cgPath
                blade.mask = mask
                lane.addSublayer(blade)
                let slot = (piece.near ? 0 : 2) + (trailing ? 1 : 0)
                blade.addSublayer(MarginGleam.stream(height: piece.height, slot: slot))

                // The surge's peak speed stays below the upward drift. Size
                // leads by a quarter turn so the shape swells as it rises.
                let phase = Double(slot) * Double.pi / 2.0
                let angles: [Double] = (0...32).map { index in
                    let angle = Double(index) * Double.pi / 16.0
                    return angle + phase
                }
                let surge = CAKeyframeAnimation(keyPath: "position.y")
                surge.values = angles.map { -piece.surge * sin($0) }
                surge.duration = piece.cycle
                surge.repeatCount = .infinity
                surge.isAdditive = true
                blade.add(surge, forKey: "surge")
                let swell = CAKeyframeAnimation(keyPath: "transform.scale")
                let amplitude = piece.near ? 0.11 : 0.15
                swell.values = angles.map { 1.01 + amplitude * cos($0) }
                swell.duration = piece.cycle
                swell.repeatCount = .infinity
                blade.add(swell, forKey: "swell")
            }
        }
        required init?(coder: NSCoder) { nil }

        override func layout() {
            super.layout()
            guard length != bounds.height else { return }
            length = bounds.height
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            flow.bounds.size = bounds.size
            for lane in lanes {
                // Scroll and rise each consume up to one full period.
                lane.instanceCount = 2 + Int(ceil(bounds.height / VoiceMargin.period))
                lane.bounds.size = CGSize(width: VoiceMargin.breadth, height: VoiceMargin.period)
            }
            CATransaction.commit()
        }

        func update(_ value: RisingMargin) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            if value.active != (flow.speed != 0) {
                let now = layer?.convertTime(CACurrentMediaTime(), from: nil) ?? CACurrentMediaTime()
                if value.active {
                    flow.beginTime = now - flow.timeOffset
                    flow.timeOffset = 0
                    flow.speed = 1
                } else {
                    flow.timeOffset = now - flow.beginTime
                    flow.speed = 0
                }
            }
            let signal = value.signal
            var ink: [CGColor]?
            if paint?.dark != value.dark || paint?.pulse != signal.pulse || paint?.tint != signal.tint {
                ink = VoiceMargin.gradient(dark: value.dark, frame: signal).stops.map { NSColor($0.color).cgColor }
                paint = (value.dark, signal.tint, signal.pulse)
            }
            for (lane, piece) in zip(lanes, value.stream.pieces) {
                if distance != value.distance { lane.position.y = -value.stream.shift(value.distance, for: piece) }
                guard let blade = lane.sublayers?.first as? CAGradientLayer else { continue }
                if let ink { blade.colors = ink }
                let sound = (signal.bands[piece.band] * 0.75 + signal.amplitude * 0.25) * piece.travel
                let y = piece.y + piece.height * 0.36 + value.pointer.height * piece.sway + sound
                if blade.position.y != y { blade.position.y = y }
                let width = value.pointer.width * piece.sway * (value.trailing ? -1 : 1)
                let scale = 1 + width / VoiceMargin.breadth
                if lane.sublayerTransform.m11 != scale {
                    lane.sublayerTransform = CATransform3DMakeScale(scale, 1, 1)
                }
            }
            distance = value.distance
        }
    }
}

// Ethan's slow, downward “gel” highlight. Only a narrow layer moves under
// each blade's mask. Repeated sections share the same time origin, so a
// parallax wrap doesn't restart the highlight or change its phase. — GPT-6.3 Astra
enum MarginGleam {
    static func stream(height: CGFloat, slot: Int) -> CAGradientLayer {
        let shimmer = CAGradientLayer()
        let tint = NSColor(srgbRed: 0.77, green: 0.87, blue: 1, alpha: 1)
        shimmer.colors = [0, 0.035, 0.19, 0.33, 0.18, 0].map { tint.withAlphaComponent($0).cgColor }
        shimmer.locations = [0, 0.21, 0.55, 0.74, 0.84, 1]
        shimmer.frame = CGRect(x: 0, y: -height, width: VoiceMargin.breadth, height: height * 0.86)
        let wave = CAKeyframeAnimation(keyPath: "transform.translation.y")
        wave.values = [0, height * 0.77, height * 2.04, height * 2.04]
        wave.keyTimes = [0, 0.28, 0.73, 1]
        wave.calculationMode = .cubic
        wave.duration = 9.5 + Double(slot) * 0.55
        wave.beginTime = 1
        wave.timeOffset = Double(slot) * 2.5
        wave.repeatCount = .infinity
        shimmer.add(wave, forKey: "stream")
        return shimmer
    }
}

// A few points of depth in the gaps around the cards. Use compositor
// transforms, never a timer or scroll-position update in the form. — GPT-6.3 Astra
struct HallDepth: NSViewRepresentable {
    static func parallax(_ point: CGPoint?, size: CGSize) -> CGSize {
        guard let point, size.width > 0, size.height > 0 else { return .zero }
        let x = min(1,max(0,point.x/size.width))
        let y = min(1,max(0,point.y/size.height))
        return CGSize(width: (x - 0.5) * 3, height: (y - 0.5) * 5)
    }

    let color: Color
    var offset: CGSize
    var drift: Bool
    private static let places: [(CGFloat, CGFloat, CGFloat)] = [
        (0.08,0.021,9), (0.81,0.044,5), (0.972,0.105,8), (0.022,0.23,6),
        (0.25,0.37,13), (0.963,0.43,12), (0.035,0.51,11), (0.69,0.61,8),
        (0.97,0.75,6), (0.11,0.84,7), (0.51,0.96,10), (0.025,0.91,5)
    ]
    func makeNSView(context: Context) -> Host { Host() }
    func updateNSView(_ host: Host, context: Context) {
        host.update(color: NSColor(color).cgColor, offset: offset, drift: drift)
    }

    // Repeat only the opacity and translation of these twelve little layers.
    // SwiftUI's repeatForever kept laying out the active window between meter
    // updates, even in silence. Found and fixed by GPT-6.3 Astra.
    final class Host: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        private var offset = CGSize.zero
        private var moving = false
        private let dots = HallDepth.places.map { _ in CALayer() }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            setAccessibilityElement(false)
            for (i, dot) in dots.enumerated() {
                let (x, _, edge) = HallDepth.places[i]
                dot.bounds = CGRect(x: 0, y: 0, width: edge, height: edge)
                dot.cornerRadius = edge * 0.21
                dot.opacity = Self.opacity(i, x, raised: false)
                dot.setAffineTransform(CGAffineTransform(rotationAngle: (i.isMultiple(of: 2) ? 11 : -7) * .pi / 180))
                layer?.addSublayer(dot)
            }
        }
        required init?(coder: NSCoder) { nil }

        func update(color: CGColor, offset: CGSize, drift: Bool) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            if dots.first?.backgroundColor != color {
                for dot in dots { dot.backgroundColor = color }
            }
            if self.offset != offset {
                self.offset = offset
                positionDots()
            }
            guard drift != moving else { return }
            moving = drift
            for (i, dot) in dots.enumerated() {
                guard drift else { dot.removeAnimation(forKey: "drift"); continue }
                let (x, _, edge) = HallDepth.places[i]
                let duration = 3.6 + Double(i % 5)
                let rise = CABasicAnimation(keyPath: "transform.translation.y")
                rise.fromValue = 0
                rise.toValue = -edge * 0.72
                rise.duration = duration
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = dot.opacity
                fade.toValue = Self.opacity(i, x, raised: true)
                fade.duration = duration
                let group = CAAnimationGroup()
                group.animations = [rise, fade]
                group.duration = duration
                group.autoreverses = true
                group.repeatCount = .infinity
                group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                dot.add(group, forKey: "drift")
            }
        }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            positionDots()
            CATransaction.commit()
        }

        private func positionDots() {
            for (i, dot) in dots.enumerated() {
                let (x, y, edge) = HallDepth.places[i]
                dot.position = CGPoint(x: x * bounds.width + offset.width * edge / 5,
                                       y: y * bounds.height + offset.height * edge / 5)
            }
        }

        private static func opacity(_ i: Int, _ x: CGFloat, raised: Bool) -> Float {
            (raised == i.isMultiple(of: 2) ? 0.13 : 0.036) * ((0.045...0.955).contains(x) ? 0.50 : 1)
        }
    }
}

private struct HallWalls: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.appearsActive) private var active
    @Environment(\.hchatMotion) private var motion
    @State private var offset = CGSize.zero
    let pointer: PassthroughSubject<CGPoint?, Never>
    let scroll: VoiceMargin.Scroll
    var squares: Bool

    var body: some View {
        GeometryReader { proxy in
            // Only the edges follow sound. The floating squares follow the
            // pointer and command colour, never the 20 Hz meter. — GPT-6.3 Astra
            ZStack {
                if squares {
                    HChatArtwork { frame in
                        HallDepth(color: frame.mix(HChatInk.sky), offset: still ? .zero : offset,
                                  drift: !still && active && motion != nil)
                    }
                }
                // Drift while Home is visible, including when another app has focus.
                // Visibility already removes motion when hidden. — GPT-6.3 Astra
                HChatArtwork(sound: true) { frame in
                    HStack(spacing: 0) {
                        VoiceMargin(trailing: false, frame: frame, offset: still ? .zero : offset,
                                    scroll: still ? nil : scroll, animated: !still && motion != nil, active: motion != nil)
                            .frame(width: VoiceMargin.breadth)
                        Spacer(minLength: 0)
                        VoiceMargin(trailing: true, frame: frame, offset: still ? .zero : offset,
                                    scroll: still ? nil : scroll, animated: !still && motion != nil, active: motion != nil)
                            .frame(width: VoiceMargin.breadth)
                    }
                }
            }
            .onReceive(pointer) { point in
                guard !still && active && motion != nil else { return }
                let next = HallDepth.parallax(point, size: proxy.size)
                guard next == .zero || abs(offset.width-next.width) + abs(offset.height-next.height) > 0.14 else { return }
                withAnimation(.easeOut(duration: 0.16)) { offset = next }
            }
            .onChange(of: active) { if !active { offset = .zero } }
        }
    }
}

// A very soft pool of light just above centre. The corners share one cool
// ink colour. Nothing here follows the scroll or sits on top of the text.
struct HChatBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        EllipticalGradient(colors: dark
            ? [Color(red: 0.105, green: 0.137, blue: 0.256), Color(red: 0.073, green: 0.09, blue: 0.175), HChatInk.night]
            : [.white, Color(red: 0.978, green: 0.986, blue: 1), Color(red: 0.91, green: 0.933, blue: 1)],
            center: UnitPoint(x: 0.50, y: 0.31), startRadiusFraction: 0.07, endRadiusFraction: 0.72)
            .overlay {
                // Cool side walls fade into the white centre. No scroll listeners or timers.
                if !dark {
                    LinearGradient(colors: [HChatInk.sky.opacity(0.055), .clear, .clear, HChatInk.sky.opacity(0.055)],
                                   startPoint: .leading, endPoint: .trailing)
                }
            }
    }
}

private struct VoiceBand: View {
    @Environment(\.colorSchemeContrast) var contrast
    var body: some View {
        ZStack {
            LinearGradient(colors: [HChatInk.deep, HChatInk.cobalt, HChatInk.deep],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            if contrast != .increased {
                VoiceWave(monochrome: true)
                    .frame(width: 184, height: 70)
                    .offset(x: 27, y: 9).opacity(0.115)
            }
        }.clipped().allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct HChatSectionTitle: View {
    @Environment(\.colorScheme) private var scheme
    let title: String
    let symbol: String
    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 23, height: 23)
                .background(LinearGradient(colors: [HChatInk.cobalt, HChatInk.deep],
                                           startPoint: .top, endPoint: .bottom),
                            in: UnevenRoundedRectangle(topLeadingRadius: 8, bottomLeadingRadius: 2,
                                                       bottomTrailingRadius: 8, topTrailingRadius: 8))
                .accessibilityHidden(true)
            Text(title).font(.system(.headline, design: .rounded, weight: .bold)).foregroundStyle(scheme == .dark ? Color.white : HChatInk.midnight)
        }
        .padding(.vertical, 2)
        .textCase(nil).accessibilityAddTraits(.isHeader)
    }
}

// SwiftUI before Xcode 27 needs the explicit content constraint.
extension Section where Parent == HChatSectionTitle, Content: View, Footer == EmptyView {
    init(_ name: String, symbol: String, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { HChatSectionTitle(title: name, symbol: symbol) })
    }
}

// The command list, settings and popovers share the same surface. Keep native
// Form sections for focus, keyboard access and scroll restoration. The edge
// artwork has its own lifetime, so a spectrum frame never rebuilds these rows.
private struct HChatPorcelain: View {
    @Environment(\.colorScheme) var scheme
    @Environment(\.colorSchemeContrast) var contrast
    @Environment(\.accessibilityReduceTransparency) var opaque
    var body: some View {
        let dark = scheme == .dark
        if contrast == .increased {
            dark ? Color.black : Color.white
        } else {
            LinearGradient(colors: dark
                ? [Color(red: 0.104, green: 0.144, blue: 0.28), Color(red: 0.083, green: 0.105, blue: 0.218)]
                : [.white, Color(red: 0.972, green: 0.983, blue: 1)],
                startPoint: .leading, endPoint: .trailing)
                .opacity(opaque ? 1 : 0.96)
        }
    }
}

// Keep the original section and row IDs. Text is always composited last.
// The translucent paper limits the amount of blue under small type.
extension EnvironmentValues {
    @Entry var inSettingsDialog = false
}

private struct HChatFormStyle: FormStyle {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.inSettingsDialog) private var inDialog
    func makeBody(configuration: Configuration) -> some View {
        let sections = VStack(alignment: .leading, spacing: 0) {
            // Deep links and the transcript need offscreen section positions
            // on first layout, before a user has scrolled to those sections.
            VStack(alignment: .leading, spacing: 17) {
                ForEach(sections: configuration.content) { section in
                    VStack(alignment: .leading, spacing: 8) {
                        if !section.header.isEmpty {
                            section.header
                                .font(.headline)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if !section.content.isEmpty {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(section.content) { row in
                                    if row.id != section.content.first?.id {
                                        Rectangle().fill(HChatInk.accent(scheme, contrast)
                                            .opacity(contrast == .increased ? 0.6 : 0.13))
                                            .frame(height: 1).padding(.horizontal, 12)
                                            .accessibilityHidden(true)
                                    }
                                    row
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(10)
                                }
                            }
                            .hchatWell()
                        }
                        section.footer.font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 21).padding(.vertical, 16)
        }
        Group {
            if inDialog { sections }
            else { ScrollView { sections } }
        }
        .labeledContentStyle(HChatValueStyle())
        .toggleStyle(HChatSwitchStyle())
    }
}
private struct HChatWell: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        let edge = HChatInk.accent(scheme, contrast)
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        content
            .background { HChatPorcelain().clipShape(shape) }
            .overlay { shape.strokeBorder(edge.opacity(contrast == .increased ? 0.8 : 0.19))
                .allowsHitTesting(false).accessibilityHidden(true) }
    }
}

extension View {
    func hchatWell() -> some View { modifier(HChatWell()) }
}

// Ethan's two blue blobs travel clockwise while the notification waits for
// an answer. Both use the same animation, half a turn apart. The compositor
// runs the loop without a SwiftUI clock, even while the draft changes.
struct ReplyOrbit: NSViewRepresentable {
    static let radius: CGFloat = 16
    let dark: Bool
    func makeNSView(context: Context) -> Host { Host() }
    func updateNSView(_ view: Host, context: Context) { view.setPalette(dark: dark) }

    // Distance along the rim in flipped view coordinates, starting just
    // after the top-left bend. The other half is its exact point reflection.
    struct Rim {
        let size: CGSize
        private var straight: CGFloat { size.width - 2 * radius }
        private var side: CGFloat { size.height - 2 * radius }
        private var bend: CGFloat { radius * .pi / 2 }
        var half: CGFloat { straight + side + 2 * bend }

        func point(_ distance: CGFloat, inset: CGFloat = 0) -> CGPoint {
            var d = distance.truncatingRemainder(dividingBy: 2 * half)
            if d < 0 { d += 2 * half }
            if d >= half {
                let p = point(d - half, inset: inset)
                return CGPoint(x: size.width - p.x, y: size.height - p.y)
            }
            if d < straight { return CGPoint(x: radius + d, y: inset) }
            d -= straight
            if d >= bend, d < bend + side {
                return CGPoint(x: size.width - inset, y: radius + d - bend)
            }
            let top = d < bend
            let angle = (d - bend - (top ? 0 : side)) / radius
            return CGPoint(x: size.width - radius + (radius - inset) * cos(angle),
                           y: (top ? radius : size.height - radius) + (radius - inset) * sin(angle))
        }

        // Keep the same vertices as the tapered shoulder rolls around each
        // corner. The crest stays inside the outer six points of the padding.
        var length: CGFloat { min(150, half * 0.22) }
        func blob(at head: CGFloat) -> CGPath {
            let path = CGMutablePath()
            path.move(to: point(head))
            for i in 1...48 {
                path.addLine(to: point(head - length * CGFloat(i) / 48))
            }
            for i in 1...47 {
                let t = CGFloat(i) / 48
                let depth = 6 * sin(.pi * t * t)
                path.addLine(to: point(head - length * (1 - t), inset: depth))
            }
            path.closeSubpath()
            return path
        }

        func unit(_ d: CGFloat) -> NSValue {
            let p = point(d)
            return NSValue(point: CGPoint(x: p.x / size.width, y: p.y / size.height))
        }
    }

    final class Host: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        private let start = CACurrentMediaTime()
        private let pair = [CAGradientLayer(), CAGradientLayer()]
        private var night: Bool?
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            setAccessibilityElement(false)
            for blob in pair {
                blob.mask = CAShapeLayer()
                layer?.addSublayer(blob)
            }
            pair[1].setAffineTransform(CGAffineTransform(rotationAngle: .pi))
        }
        required init?(coder: NSCoder) { nil }

        func setPalette(dark: Bool) {
            guard night != dark else { return }
            night = dark
            let colors = VoiceMargin.gradient(dark: dark, frame: HChatFrame()).stops.map { NSColor($0.color).cgColor }
            for blob in pair { blob.colors = colors }
        }

        override func layout() {
            super.layout()
            let size = bounds.size
            guard size != pair[0].bounds.size, min(size.width, size.height) > 2 * radius else { return }
            let rim = Rim(size: size)
            // The first frame straddles two corners. Reuse the start time on
            // resize so opening the editor doesn't restart the animation.
            let count = 180
            let startDistance: CGFloat = rim.length * 0.34
            let lap: CGFloat = 2 * rim.half
            let heads: [CGFloat] = (0...count).map { index in
                let distance = lap * CGFloat(index % count) / CGFloat(count)
                return startDistance + distance
            }
            func cycle(_ key: String, _ values: [Any]) -> CAKeyframeAnimation {
                let animation = CAKeyframeAnimation(keyPath: key)
                animation.values = values
                animation.duration = 4.8
                animation.beginTime = start
                animation.repeatCount = .infinity
                return animation
            }
            let shapes = cycle("path", heads.map { rim.blob(at: $0) })
            let fronts = cycle("startPoint", heads.map { rim.unit($0) })
            let tails = cycle("endPoint", heads.map { rim.unit($0 - rim.length) })
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            for blob in pair {
                blob.bounds = bounds
                blob.position = CGPoint(x: bounds.midX, y: bounds.midY)
                blob.mask?.frame = bounds
                (blob.mask as? CAShapeLayer)?.path = rim.blob(at: heads[0])
                blob.startPoint = rim.unit(heads[0]).pointValue
                blob.endPoint = rim.unit(heads[0] - rim.length).pointValue
                blob.mask?.add(shapes, forKey: "orbit")
                blob.add(fronts, forKey: "front")
                blob.add(tails, forKey: "tail")
            }
        }
    }
}

private struct NotificationEdges: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        GeometryReader { proxy in
            ForEach([false, true], id: \.self) { right in
                let h = min(178, proxy.size.height * (right ? 0.65 : 0.78))
                let w: CGFloat = right ? 5 : 6
                HChatPillar().fill(LinearGradient(
                    gradient: VoiceMargin.gradient(dark: scheme == .dark, frame: HChatFrame()),
                    startPoint: .top, endPoint: .bottom))
                    .frame(width: w, height: h)
                    .scaleEffect(x: right ? -1 : 1, y: 1)
                    .position(x: right ? proxy.size.width - w/2 : w/2,
                              y: h/2 + (proxy.size.height - h) * (right ? 0.78 : 0.24))
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct HChatSurface: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    enum Kind { case canvas, sheet, panel }
    let kind: Kind
    var pending = false
    @State private var pointer = PassthroughSubject<CGPoint?, Never>()
    @State private var scroll = VoiceMargin.Scroll()
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.hchatMotion) private var motion
    @Environment(\.colorSchemeContrast) var contrast
    @Environment(\.accessibilityReduceTransparency) var solid

    @ViewBuilder private func page(_ content: Content) -> some View {
        if kind == .canvas {
            let enabled = !still && contrast != .increased
            content.onScrollGeometryChange(for: CGFloat.self) { geometry in
                VoiceMargin.Scroll.distance(for: geometry, enabled: enabled)
            } action: { _, distance in
                scroll.distance = distance
            }
        } else {
            content
        }
    }

    func body(content: Content) -> some View {
        let accent = HChatInk.accent(scheme, contrast)
        let strong = contrast == .increased
        page(content)
            .tint(accent)
            .fontDesign(.rounded)
            .buttonStyle(HChatButtonStyle())
            .onContinuousHover { phase in
                guard motion != nil, kind == .canvas, !still, !strong else { return }
                switch phase {
                case .active(let point): pointer.send(point)
                case .ended: pointer.send(nil)
                }
            }
            .background {
                ZStack {
                    if strong || solid {
                        scheme == .dark ? (strong ? Color.black : HChatInk.night) : Color.white
                    } else {
                        HChatBackdrop()
                    }
                    if !strong {
                        if kind == .canvas {
                            HallWalls(pointer: pointer, scroll: scroll, squares: !solid)
                        } else if kind == .panel {
                            if pending && !still {
                                ReplyOrbit(dark: scheme == .dark)
                                    .allowsHitTesting(false).accessibilityHidden(true)
                            } else {
                                NotificationEdges()
                            }
                        } else {
                            HChatPillar().fill(LinearGradient(
                                gradient: VoiceMargin.gradient(dark: scheme == .dark, frame: HChatFrame()),
                                startPoint: .top, endPoint: .bottom))
                                .frame(width: 5, height: 126)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        }
                    }
                }.clipped().accessibilityHidden(true).allowsHitTesting(false)
            }
            .overlay {
                if kind == .panel {
                    RoundedRectangle(cornerRadius: ReplyOrbit.radius, style: .continuous)
                        .strokeBorder(strong ? accent : accent.opacity(0.28), lineWidth: strong ? 2 : 1)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
    }
}

extension View {
    func hchatForm() -> some View {
        formStyle(HChatFormStyle()).modifier(HChatSurface(kind: .canvas))
    }
    func hchatSheet() -> some View { modifier(HChatSurface(kind: .sheet)) }
    func hchatPanel(pending: Bool) -> some View {
        modifier(HChatSurface(kind: .panel, pending: pending)).clipShape(RoundedRectangle(cornerRadius: ReplyOrbit.radius, style: .continuous))
    }
    func hchatRibbon() -> some View {
        self.font(.system(.body, design: .rounded).weight(.medium))
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(.white).tint(.white)
            .background(VoiceBand()).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// Buttons in a macOS Form can align a symbol's baseline to the surrounding
// font, pushing the cog through its bezel at large H Chat zoom settings.
// Size both pieces here, independent of the row's font and caption count.
struct HChatGearStyle: ButtonStyle {
    var inTitle = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlSize) private var size
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hover = false

    func makeBody(configuration: Configuration) -> some View {
        let large = size == .large || size == .extraLarge
        let ink = inTitle && scheme == .light ? HChatInk.deep : HChatInk.accent(scheme, contrast)
        let side: CGFloat = inTitle || large ? 18 : 16
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return configuration.label
            .frame(width: side, height: side)
            .foregroundStyle(ink)
            .frame(width: inTitle ? 32 : 38, height: large || inTitle ? 32 : 28)
            .background {
                shape.fill(ink.opacity(configuration.isPressed ? 0.22 : hover ? 0.14 : 0.055))
                shape.strokeBorder(ink.opacity(contrast == .increased ? 0.85 : 0.19))
            }
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.5)
            .onHover { hover = $0 }
    }
}

struct HChatGear: View {
    var body: some View {
        Image(systemName: "gearshape").resizable().scaledToFit()
    }
}

// **MOVED FROM — MOVE HISTORY**
// 19 Dec 2026, NotificationReplyView.swift, NotificationReplyDragArea.
// The same native window drag works behind a settings card. Keep interactive
// controls on top and notification-only diagnostics scoped to their panel. — GPT-6.3 Astra
struct HChatWindowDragArea: NSViewRepresentable {
    var reply = false
    final class Area: NSView {
        var reply = false
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            if reply, Bundle.main.object(forInfoDictionaryKey: "HChatNotificationReplySmoke") as? Bool == true {
                UserDefaults.standard.set(true, forKey: "HChatSmokeHeaderReceivedMouseDown")
            }
            window?.performDrag(with: event)
        }
    }
    func makeNSView(context: Context) -> Area { Area() }
    func updateNSView(_ view: Area, context: Context) { view.reply = reply }
}

struct HChatWindowHeader: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    let title: String
    var height = WindowTitlebarAlignment.compactHeight
    var settings: (() -> Void)?
    var releaseBubbles: () -> Void = {}
    var body: some View {
        let parts = title.components(separatedBy: " · ")
        HStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(parts[0]).font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(scheme == .dark ? Color.white : HChatInk.midnight)
                if parts.count > 1 {
                    Text(parts.dropFirst().joined(separator: " · "))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(scheme == .dark
                            ? (contrast == .increased ? Color.white : Color(white: 0.82))
                            : (contrast == .increased ? HChatInk.midnight : HChatInk.slate))
                }
            }
            .lineLimit(1).minimumScaleFactor(0.88).layoutPriority(1)
            .accessibilityElement(children: .ignore).accessibilityLabel(Text(title))
            .accessibilityAddTraits(.isHeader)
            .allowsHitTesting(false)
            GeometryReader { proxy in
                HChatArtwork(sound: true) { frame in
                    VoiceWave(shape: .voice, response: frame)
                }
                .brightness(scheme == .dark ? 0.24 : 0)
                .frame(width: min(proxy.size.width, 162), height: 30)
                .overlay { WaveformButton(action: releaseBubbles) }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            }
            .frame(minWidth: 30)
        }
        .padding(.leading, 82).padding(.trailing, settings == nil ? 16 : 60)
        .frame(height: height)
        .background {
            LinearGradient(colors: scheme == .dark
                ? [HChatInk.night, Color(red: 0.09, green: 0.13, blue: 0.27)]
                : [.white, Color(red: 0.937, green: 0.955, blue: 1)],
                startPoint: .leading, endPoint: .trailing)
                .contentShape(Rectangle())
                .overlay { HChatWindowDragArea().accessibilityHidden(true) }
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(HChatInk.accent(scheme, contrast).opacity(0.15)).frame(height: 1).allowsHitTesting(false)
        }
        .overlay(alignment: .trailing) {
            if let settings {
                Button(action: settings) { HChatGear() }
                    .buttonStyle(HChatGearStyle(inTitle: true))
                    .accessibilityLabel("Settings").help("Open Settings")
                    .padding(.trailing, 12)
            }
        }
    }
}

// Leave the switch itself to macOS. A common trailing column lets a long
// label or a larger interface zoom wrap without pushing controls offscreen.
private struct HChatSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: 10) {
            configuration.label
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Toggle(configuration).labelsHidden().toggleStyle(.switch).fixedSize()
        }
    }
}

private struct HChatValueStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                configuration.label.fixedSize()
                Spacer(minLength: 0)
                configuration.content.fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                configuration.label
                configuration.content
            }
        }
    }
}

struct HChatButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.controlSize) private var size
    @State private var hovering = false
    var primary = false
    func makeBody(configuration: Configuration) -> some View {
        let ink = configuration.role == .destructive ? Color.red : HChatInk.accent(scheme, contrast)
        let compact = size == .mini || size == .small
        let shape = RoundedRectangle(cornerRadius: compact ? 6 : 9, style: .continuous)
        let tint = configuration.isPressed ? 0.22 : (enabled && hovering ? 0.14 : 0.075)
        return configuration.label
            .fontWeight(.medium)
            .padding(.horizontal, compact ? 7 : 10)
            .padding(.vertical, compact ? 3 : 5)
            .foregroundStyle(primary ? Color.white : ink)
            .background {
                if primary {
                    shape.fill(LinearGradient(colors: [HChatInk.cobalt, HChatInk.deep],
                                              startPoint: .topLeading, endPoint: .bottomTrailing))
                        .brightness(configuration.isPressed ? -0.09 : (hovering ? 0.05 : 0))
                } else {
                    shape.fill(ink.opacity(tint))
                }
                shape.strokeBorder(ink.opacity(contrast == .increased ? 0.9 : 0.21))
            }
            .contentShape(shape)
            .opacity(enabled ? 1 : 0.55)
            .onHover { hovering = $0 }
    }
}
