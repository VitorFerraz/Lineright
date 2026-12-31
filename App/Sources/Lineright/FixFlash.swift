import AppKit
import AXKit

/// A green confirmation line and optional tint over the word that was just replaced, fading
/// out over 0.4 s. Visual only. Under Reduce Motion the fill shows for the same 0.4 s and then goes
/// without a fade.
/// Borderless, click-through, never key, same level and collection behaviour as the underline panel.
final class FixFlash {
    private static var live: [FixFlash] = []
    private let panel: NSPanel

    /// `axRects`: the replaced word's line rects (AX coordinates).
    static func play(axRects: [CGRect], targetPid: pid_t) {
        // A rapid second correction replaces the previous feedback, not its timer.
        live.forEach { $0.finish() }
        for r in axRects where !r.isEmpty {
            let f = FixFlash(axRect: r, targetPid: targetPid)
            live.append(f)
            f.run()
        }
    }

    private init(axRect: CGRect, targetPid: pid_t) {
        let word = AXConv.appKitRect(fromAX: axRect).insetBy(dx: -1, dy: 0)
        let height = Theme.Underline.width + 2 * Theme.Underline.halo
        let box = CGRect(x: word.minX, y: word.minY - height, width: word.width, height: word.height + height)
        panel = NSPanel(contentRect: box, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.canHide = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.level = UnderlinePanel.level(above: targetPid)
        let view = NSView(frame: CGRect(origin: .zero, size: box.size))
        view.wantsLayer = true
        panel.contentView = view
    }

    private func run() {
        guard let view = panel.contentView, let layer = view.layer else { return finish() }
        layer.cornerRadius = min(Theme.Radius.inner, view.bounds.height / 2, view.bounds.width / 2)
        // Resolve in the panel's appearance (layer colours are CGColor snapshots).
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            if !Theme.reduceTransparency && !Theme.increaseContrast {
                layer.backgroundColor = Theme.success.withAlphaComponent(Theme.fillAlpha).cgColor
            }
            let mark = CALayer()
            let height = Theme.Underline.width + 2 * Theme.Underline.halo
            mark.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: height)
            mark.cornerRadius = height / 2
            mark.borderWidth = Theme.Underline.halo
            mark.borderColor = Theme.indicatorHalo.cgColor
            mark.backgroundColor = Theme.success.cgColor
            layer.addSublayer(mark)
        }
        panel.orderFrontRegardless()
        if Theme.reduceMotion {
            DispatchQueue.main.asyncAfter(deadline: .now() + Theme.Motion.flash) { [weak self] in self?.finish() }
            return
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in self?.finish() }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = Theme.Motion.flash
        fade.timingFunction = Theme.Motion.flashCurve
        layer.opacity = 0
        layer.add(fade, forKey: "flash")
        CATransaction.commit()
    }

    private func finish() {
        panel.orderOut(nil)
        Self.live.removeAll { $0 === self }
    }
}
