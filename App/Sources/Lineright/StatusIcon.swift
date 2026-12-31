import AppKit
import LinerightCore

/// The menu-bar icon: the three lines and check of the app icon when on, the lines alone and dimmed
/// when off, plus a small badge when setup is needed. On/off changes cross-fade (not under Reduce Motion).
final class StatusIcon {
    private let button: NSStatusBarButton
    private let item: NSStatusItem
    private let imageView = NSImageView()
    private let badge = SetupBadge()
    private var state: (on: Bool, badge: Bool)?

    /// One colour: macOS paints a template image to suit the menu bar behind it.
    static func image(on: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 16), flipped: true) { _ in
            let path = NSBezierPath()
            path.lineWidth = 2
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            for (y, end) in [(2.5, 16.5), (8, 9), (13.5, 5)] {
                path.move(to: NSPoint(x: 1.5, y: y))
                path.line(to: NSPoint(x: end, y: y))
            }
            if on {
                path.move(to: NSPoint(x: 9, y: 11.7))
                path.line(to: NSPoint(x: 11.8, y: 14.4))
                path.line(to: NSPoint(x: 16.5, y: 8.2))
            }
            NSColor.black.setStroke()
            path.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }

    init(item: NSStatusItem) {
        self.item = item
        button = item.button!
        button.image = nil
        button.title = ""
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.imageScaling = .scaleNone
        button.addSubview(imageView)
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.isHidden = true
        button.addSubview(badge)
        NSLayoutConstraint.activate([
            imageView.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            badge.widthAnchor.constraint(equalToConstant: 7),
            badge.heightAnchor.constraint(equalToConstant: 7),
            badge.trailingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: 2),
            badge.topAnchor.constraint(equalTo: imageView.topAnchor, constant: -1),
        ])
    }

    func set(on: Bool, badge showBadge: Bool) {
        if let state, state.on == on, state.badge == showBadge { return }
        if let state, state.on != on, !Theme.reduceMotion {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = Theme.Motion.enter
            imageView.wantsLayer = true
            imageView.layer?.add(fade, forKey: "fade")
        }
        let image = Self.image(on: on)
        imageView.image = image
        item.length = image.size.width + 10
        imageView.alphaValue = on ? 1 : 0.75
        badge.isHidden = !showBadge
        button.setAccessibilityLabel("Lineright")
        let value = on ? L("On", "Ativado") : L("Off", "Desativado")
        button.setAccessibilityValue(showBadge ? L("Needs setup", "Configuração necessária") : value)
        state = (on, showBadge)
    }
}

/// Resolve both colours in the menu bar's appearance, which can differ from the app's.
private final class SetupBadge: NSView {
    override func draw(_ dirtyRect: NSRect) {
        Theme.indicatorHalo.setFill()
        NSBezierPath(ovalIn: bounds).fill()
        Theme.color(.grammar).setFill()
        NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).fill()
    }
}
