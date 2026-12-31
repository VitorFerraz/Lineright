import AppKit
import LinerightCore

/// The menu-bar symbol: `textformat.abc.dottedunderline` when on,
/// `textformat.abc` dimmed when off, plus a small badge when setup is needed. On/off changes play
/// the symbol Replace transition (none under Reduce Motion).
final class StatusIcon {
    private let button: NSStatusBarButton
    private let item: NSStatusItem
    private let imageView = NSImageView()
    private let badge = SetupBadge()
    private var state: (on: Bool, badge: Bool)?

    private static let config = NSImage.SymbolConfiguration(pointSize: 16, weight: .regular)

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
        let name = on ? "textformat.abc.dottedunderline" : "textformat.abc"
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: "Lineright")?
            .withSymbolConfiguration(Self.config) else { return }
        image.isTemplate = true
        if let state, state.on != on, !Theme.reduceMotion {
            imageView.setSymbolImage(image, contentTransition: .replace)
        } else {
            imageView.image = image
        }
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
