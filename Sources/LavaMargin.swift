import SwiftUI

// Keep the title-bar drag gesture off the waveform. A normal AppKit button
// handles pointer, keyboard and accessibility activation on the same target.
struct WaveformButton: NSViewRepresentable {
    let action: () -> Void
    final class Target: NSButton {
        var onPress: (() -> Void)?
        @objc func activate() { onPress?() }
        override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric) }
    }
    func makeNSView(context: Context) -> Target {
        let button = Target(frame: .zero)
        button.title = ""
        button.isBordered = false
        button.isTransparent = true
        button.setButtonType(.momentaryChange)
        button.target = button
        button.action = #selector(Target.activate)
        button.setAccessibilityIdentifier("releaseVoiceBubbles")
        button.setAccessibilityLabel("Show blue bubbles")
        button.toolTip = "Show a burst of blue bubbles over this window."
        return button
    }
    func updateNSView(_ button: Target, context: Context) { button.onPress = action }
}

// Ethan wants the window buttons and the app name on the same centre line.
// A hidden native title bar alone puts the buttons 14 pt from the top of a
// 42 pt header. Let AppKit position and operate its own buttons in the compact
// title bar, then fit our artwork to their actual centre on this SDK and Mac.
struct WindowTitlebarAlignment: NSViewRepresentable {
    static let compactHeight: CGFloat = 38
    @Binding var height: CGFloat

    final class Attachment: NSView {
        var measured: ((CGFloat) -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window.styleMask.contains([.titled, .fullSizeContentView]) else { return }
            // SwiftUI finishes installing its window style after attaching the view.
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window else { return }
                if window.toolbar == nil {
                    window.toolbarStyle = .unifiedCompact
                    window.titlebarSeparatorStyle = .none
                    window.toolbar = NSToolbar(identifier: "HeyComputerWindowHeader")
                }
                guard !window.styleMask.contains(.fullScreen),
                      let close = window.standardWindowButton(.closeButton) else { return }
                window.contentView?.superview?.layoutSubtreeIfNeeded()
                let centre = window.frame.height - close.convert(close.bounds, to: nil).midY
                guard (16...26).contains(centre) else { return }
                self.measured?(centre * 2)
            }
        }
    }

    func makeNSView(context: Context) -> Attachment { Attachment() }
    func updateNSView(_ view: Attachment, context: Context) {
        view.measured = { if height != $0 { height = $0 } }
    }
}

// Ethan's waveform Easter egg. Only a click creates the centre bubbles.
// There is no display link, additional meter, or running animation at rest.
struct HChatHeaderBar: ViewModifier {
    let title: String
    var settings: (() -> Void)?
    @State private var burst: UUID?
    @State private var headerHeight = WindowTitlebarAlignment.compactHeight
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                HChatWindowHeader(title: title, height: headerHeight, settings: settings, releaseBubbles: {
                    burst = UUID()
                })
                .background(WindowTitlebarAlignment(height: $headerHeight).accessibilityHidden(true))
            }
            .overlay {
                if let id = burst {
                    let quiet = still || contrast == .increased
                    BubbleBurst(still: quiet)
                        .allowsHitTesting(false).accessibilityHidden(true)
                        .padding(.top, headerHeight).clipped()
                        .task(id: quiet) {
                            do { try await Task.sleep(for: .seconds(quiet ? 0.45 : BubbleBurst.duration)) }
                            catch { return }
                            if burst == id { burst = nil }
                        }
                        .id(id)
                }
            }
    }
}

// Split two circular pools along a slanted neck. Area transfers to the small
// pool as it detaches. Both subpaths keep the same point count throughout.
struct BubbleBurst: NSViewRepresentable {
    static let duration = 5.6
    let still: Bool
    func makeNSView(context: Context) -> Host { Host() }
    func updateNSView(_ view: Host, context: Context) { view.still = still }

    static func contour(_ p: Double) -> CGPath {
        let path = CGMutablePath()
        let split = min(1, max(0, (p - 0.10) / 0.58))
        let u = split * split * (3 - 2 * split)
        let small = 0.16 + 0.38 * min(1, u * 2)
        let big = sqrt(1 - small * small)
        let distance = 0.76 + 1.60 * u
        let a = -distance * small * small, b = a + distance
        let cut = (a + b + (big * big - small * small) / distance) * 0.5
        let seam = min(b + small, cut)
        let ends = [(a - big, min(a + big + 0.08, seam)), (max(b - small - 0.08, seam), b + small)]
        for (lo, hi) in ends {
            for i in 0..<80 {
                let theta = Double(i) * .pi / 40
                let x = lo + (hi-lo) * (1 - cos(theta)) * 0.5
                let lhs = big * big - (x-a)*(x-a), rhs = small * small - (x-b)*(x-b)
                let mix = max(0, 0.44 - abs(lhs-rhs))
                let y = sqrt(max(0, max(lhs, rhs) + mix * mix / 1.76)) * (i <= 40 ? 1.0 : -1.0)
                let point = CGPoint(x: x, y: y)
                if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.closeSubpath()
        }
        return path
    }

    final class Host: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        var still = false { didSet { if oldValue != still { needsLayout = true } } }
        private var drawn: Bool?
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.masksToBounds = true
        }
        required init?(coder: NSCoder) { nil }
        private static let shapes = (0...32).map { BubbleBurst.contour(Double($0) / 32) }
        override func layout() {
            super.layout()
            guard bounds.width > 0, bounds.height > 0, let layer, drawn != still else { return }
            drawn = still
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            layer.sublayers = nil
            let clock = layer.convertTime(CACurrentMediaTime(), from: nil)
            let count = still ? 3 : 6
            for i in 0..<count {
                let radius: CGFloat = (still ? 5 : [23.0, 11, 33, 14, 20, 8][i]) * min(1, bounds.width / 470)
                let drop = CAGradientLayer()
                drop.bounds = CGRect(x: -2.6, y: -2.6, width: 5.2, height: 5.2)
                drop.startPoint = CGPoint(x: 0.26, y: 0.19)
                drop.endPoint = CGPoint(x: 0.72, y: 0.81)
                drop.colors = [NSColor(srgbRed: 0.5, green: 0.82, blue: 1, alpha: 1).cgColor,
                               NSColor(srgbRed: 0.13, green: 0.33, blue: 1, alpha: 1).cgColor,
                               NSColor(srgbRed: 0.06, green: 0.09, blue: 0.72, alpha: 1).cgColor]
                drop.contentsScale = 2 * radius
                let skin = CAShapeLayer()
                skin.bounds = drop.bounds
                skin.position = .zero
                skin.contentsScale = drop.contentsScale
                skin.path = Self.shapes[0]
                drop.mask = skin
                let tilt = i % 2 == 0 ? 0.55 : 2.5
                drop.setAffineTransform(CGAffineTransform(rotationAngle: tilt).scaledBy(x: radius, y: radius))
                layer.addSublayer(drop)
                if still {
                    drop.position = CGPoint(x: bounds.midX + CGFloat(i-1)*15, y: 12)
                    drop.opacity = 0.72
                    continue
                }
                drop.opacity = 0
                let start = clock + Double(i) * 0.21
                let duration = 3.35 + 0.19 * Double((i*3)%5)
                let lane = CGFloat.random(in: -0.09...0.09)
                let path = CAKeyframeAnimation(keyPath: "position")
                path.values = (0...32).map { j -> NSValue in
                    let t = Double(j) / 32
                    let x = bounds.midX + bounds.width * (lane + 0.064 * sin(t*5 + Double(i)*1.7))
                    let y = -radius * 2 + (bounds.height + 4*radius) * t
                    return NSValue(point: CGPoint(x: x, y: y))
                }
                let divide = CAKeyframeAnimation(keyPath: "path")
                divide.values = Self.shapes
                let alpha = CAKeyframeAnimation(keyPath: "opacity")
                alpha.values = [0.0, 0.51, 0.33, 0.48, 0.0]
                alpha.keyTimes = [0, 0.09, 0.42, 0.84, 1]
                for animation in [path, divide, alpha] {
                    animation.beginTime = start
                    animation.duration = duration
                    animation.isRemovedOnCompletion = true
                }
                drop.add(path, forKey: "descend")
                skin.add(divide, forKey: "divide")
                drop.add(alpha, forKey: "fade")
            }
        }
    }
}
