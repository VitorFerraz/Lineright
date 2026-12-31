import AppKit
import AXKit

/// Listen-only event taps: left mouse down (click on an underline) and scroll wheel (hide and
/// re-measure underlines). Events we post ourselves carry `SyntheticKeys.userDataTag` and are skipped.
/// The Escape key comes from an NSEvent global monitor (needs only Accessibility).
final class EventTaps {
    /// Points are CG global coordinates, which equal AX coordinates (top-left origin).
    var onMouseDown: ((CGPoint) -> Void)?
    var onScroll: ((CGPoint) -> Void)?
    var onEscape: (() -> Void)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var fallbackMonitor: Any?
    private var keyMonitor: Any?

    /// Returns false when the OS refused the CGEventTap (then an NSEvent monitor is used instead).
    @discardableResult
    func start() -> Bool {
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] e in
            if e.cgEvent?.getIntegerValueField(.eventSourceUserData) == SyntheticKeys.userDataTag { return }
            if e.keyCode == 53 { self?.onEscape?() }
        }

        let types: [CGEventType] = [.leftMouseDown, .scrollWheel]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }
        let refcon = Unmanaged.passUnretained(self).toOpaque() // EventTaps lives as long as the app
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                eventsOfInterest: mask, callback: { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let me = Unmanaged<EventTaps>.fromOpaque(refcon).takeUnretainedValue()
            me.handle(type, event)
            return Unmanaged.passUnretained(event)
        }, userInfo: refcon)

        if let tap {
            source = CFMachPortCreateRunLoopSource(nil, tap, 0)
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            Log.info("event tap: created (listen-only, mouse down + scroll)")
            return true
        }
        Log.info("event tap: refused by the OS, falling back to NSEvent global monitor (Input Monitoring may be needed)")
        fallbackMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .scrollWheel]) { [weak self] e in
            guard let cg = e.cgEvent else { return }
            self?.handle(cg.type, cg)
        }
        return false
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        if event.getIntegerValueField(.eventSourceUserData) == SyntheticKeys.userDataTag { return }
        let p = event.location
        switch type {
        case .leftMouseDown: onMouseDown?(p)
        case .scrollWheel: onScroll?(p)
        default: break
        }
    }
}
