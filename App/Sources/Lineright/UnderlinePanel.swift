import AppKit
import AXKit
import LinerightCore

/// One clear, borderless, non-activating, click-through panel over the focused field.
/// Draws straight rounded bars, patterned by kind.
final class UnderlinePanel {
    struct Underline {
        let axRect: CGRect      // AX global coordinates
        let kind: IssueKind
        /// Index of the match this line belongs to (a match can span several lines).
        let match: Int
        /// Not in the previous result for this field: fades in once (0.15 s). Unchanged lines are static.
        var isNew = false
    }

    static let margin: CGFloat = 64
    private let panel: NSPanel
    private let host = HostView()
    private var current: (underlines: [Underline], frame: CGRect)?
    private var a11yObserver: NSObjectProtocol?

    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.canHide = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        host.wantsLayer = true
        panel.contentView = host
        host.onAppearanceChange = { [weak self] in self?.redraw() }
        a11yObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.redraw() }
    }

    deinit { if let a11yObserver { NSWorkspace.shared.notificationCenter.removeObserver(a11yObserver) } }

    var isVisible: Bool { panel.isVisible }

    /// The active word gets a thicker patterned bar and an optional tint.
    var highlightedMatch: Int? {
        didSet {
            guard highlightedMatch != oldValue else { return }
            if highlightedMatch == nil { fadeOutHighlight() } else { redraw(fadeInHighlight: true) }
        }
    }

    private static let highlightName = "highlight"

    /// Resume from the visible opacity if dismissal interrupts entry.
    private func fadeOutHighlight() {
        let layers = host.layer?.sublayers?.filter { $0.name == Self.highlightName } ?? []
        let opacity = layers.first?.presentation()?.opacity ?? 1
        redraw()
        guard !Theme.reduceMotion, !layers.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { layers.forEach { $0.removeFromSuperlayer() } }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = opacity
        fade.toValue = 0
        fade.duration = Theme.Motion.exit
        fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
        for layer in layers {
            layer.removeAnimation(forKey: "fadeIn")
            layer.opacity = 0
            host.layer?.insertSublayer(layer, at: 0)
            layer.add(fade, forKey: "fadeOut")
        }
        CATransaction.commit()
    }

    /// Opacity 0 → 1. Skipped under Reduce Motion.
    private static func fade(_ layer: CALayer, duration: TimeInterval) {
        guard !Theme.reduceMotion else { return }
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = 0
        a.toValue = 1
        a.duration = duration
        a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(a, forKey: "fadeIn")
    }

    func hide() { panel.orderOut(nil) }

    /// Shows `underlines` over a field whose visible frame is `fieldFrame` (AX coordinates).
    func show(_ underlines: [Underline], fieldFrame: CGRect, targetPid: pid_t) {
        guard !underlines.isEmpty else { hide(); return }
        let frame = AXConv.appKitRect(fromAX: fieldFrame).insetBy(dx: -Self.margin, dy: -Self.margin)
        panel.setFrame(frame, display: false)
        panel.level = Self.level(above: targetPid)

        current = (underlines, frame)
        redraw()
        panel.orderFrontRegardless()
    }

    /// Rebuilds the layers from the last `show`. Colours are resolved in the host's current appearance.
    private func redraw(fadeInHighlight: Bool = false) {
        guard let (underlines, frame) = current else { return }
        let baseWidth = Theme.Underline.width
        let useTint = !Theme.increaseContrast && !Theme.reduceTransparency
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        host.layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
        host.effectiveAppearance.performAsCurrentDrawingAppearance {
            let halo = Theme.indicatorHalo.cgColor
            for u in underlines {
                let r = AXConv.appKitRect(fromAX: u.axRect)
                let local = CGRect(x: r.minX - frame.minX, y: r.minY - frame.minY, width: r.width, height: r.height)
                let active = u.match == highlightedMatch
                let color = Theme.color(u.kind)
                let width = baseWidth + (active ? 1 : 0)
                if active && useTint {
                    // Under the bar: tells which word the open card is about.
                    let fill = CAShapeLayer()
                    let box = local.insetBy(dx: -1, dy: 0)
                    let radius = min(Theme.Radius.inner, box.height / 2, box.width / 2)
                    fill.path = CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)
                    fill.fillColor = color.withAlphaComponent(Theme.Underline.activeFillAlpha).cgColor
                    fill.strokeColor = nil
                    fill.name = Self.highlightName
                    if fadeInHighlight { Self.fade(fill, duration: Theme.Motion.enter) }
                    host.layer?.addSublayer(fill)
                }
                let path = Self.barPath(from: local.minX, to: local.maxX, baseline: local.minY - Theme.Underline.offset, width: width)
                let dash = Theme.Underline.dashPattern(u.kind, width: width)
                let haloLayer = Self.bar(path, color: halo, width: width + 2 * Theme.Underline.halo, dash: dash)
                let layer = Self.bar(path, color: color.cgColor, width: width, dash: dash)
                host.layer?.addSublayer(haloLayer)
                host.layer?.addSublayer(layer)
                if u.isNew {
                    Self.fade(haloLayer, duration: Theme.Motion.underlineIn)
                    Self.fade(layer, duration: Theme.Motion.underlineIn)
                }
            }
        }
        CATransaction.commit()
        // The fade plays once: later redraws (highlight, appearance) draw these lines static.
        if underlines.contains(where: \.isNew) {
            current?.underlines = underlines.map { var u = $0; u.isNew = false; return u }
        }
    }

    private static func bar(_ path: CGPath, color: CGColor, width: CGFloat, dash: [NSNumber]?) -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.path = path
        layer.strokeColor = color
        layer.fillColor = nil
        layer.lineWidth = width
        layer.lineCap = .round
        layer.lineDashPattern = dash
        return layer
    }

    /// A straight line along the word at `baseline`, inset by half the width so the round caps
    /// end flush with the word. A word narrower than the bar gets a single dot.
    static func barPath(from x0: CGFloat, to x1: CGFloat, baseline y: CGFloat, width: CGFloat) -> CGPath {
        let p = CGMutablePath()
        let a = x0 + width / 2
        let b = max(a, x1 - width / 2)
        p.move(to: CGPoint(x: a, y: y))
        p.addLine(to: CGPoint(x: b, y: y))
        return p
    }

    /// Just above the target app's frontmost on-screen window (CGWindowList), or .floating.
    static func level(above pid: pid_t) -> NSWindow.Level {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let w = list.first(where: { ($0[kCGWindowOwnerPID as String] as? Int32) == pid }),
              let layer = w[kCGWindowLayer as String] as? Int
        else { return .floating }
        return NSWindow.Level(rawValue: layer + 1)
    }
}

/// Layer-backed host that reports appearance changes so the cached stroke colours get redrawn.
private final class HostView: NSView {
    var onAppearanceChange: (() -> Void)?
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?()
    }
}
