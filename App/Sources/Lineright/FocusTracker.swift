import AppKit
import AXKit

/// Follows the focused UI element of the frontmost app.
///
/// The system-wide `AXFocusedUIElement` can fail (-25204), so focus always starts from
/// `NSWorkspace.frontmostApplication` → app element → `AXFocusedUIElement`. An
/// `AXFocusedUIElementChanged` observer drives it, with a 250 ms poll as a safety net (Electron
/// only builds its tree ~2 s after `AXManualAccessibility`, and some apps skip the notification).
final class FocusTracker {
    /// Called on the main thread whenever the focused element changes (nil = nothing focused).
    var onFocusChange: ((NSRunningApplication, AXElement?) -> Void)?
    /// Asked before touching an app (AX setup, observers). Disabled apps are left alone.
    var shouldTrack: ((NSRunningApplication) -> Bool)?

    private(set) var app: NSRunningApplication?
    private var appElement: AXElement?
    private var observer: AXNotificationObserver?
    private var lastFocused: AXElement?
    private var pollTimer: Timer?
    private var activationToken: NSObjectProtocol?

    static let chromiumBrowserPrefixes = [
        "com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser.Browser",
        "com.vivaldi.Vivaldi", "com.operasoftware.Opera", "org.chromium.Chromium",
    ]

    static func isChromiumBrowser(_ bundleID: String?) -> Bool {
        guard let id = bundleID else { return false }
        return chromiumBrowserPrefixes.contains { id == $0 || id.hasPrefix($0 + ".") }
    }

    func start() {
        activationToken = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.attach(app)
        }
        if let front = NSWorkspace.shared.frontmostApplication { attach(front) }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.poll() }
    }

    /// Re-attach to the current frontmost app (after a settings change).
    func refresh() {
        lastFocused = nil
        if let front = NSWorkspace.shared.frontmostApplication { attach(front) }
    }

    private func attach(_ newApp: NSRunningApplication) {
        if newApp.bundleIdentifier == Bundle.main.bundleIdentifier { return } // our own menu or popup
        observer = nil
        appElement = nil
        app = newApp
        guard shouldTrack?(newApp) ?? true else {
            report(nil)
            return
        }
        let pid = newApp.processIdentifier
        let el = AXKit.application(pid: pid)
        appElement = el
        enableAccessibility(for: newApp)

        observer = AXNotificationObserver(pid: pid) { [weak self] name, _, _ in
            if name == kAXFocusedUIElementChangedNotification || name == kAXFocusedWindowChangedNotification { self?.poll() }
        }
        observer?.add(kAXFocusedUIElementChangedNotification, on: el)
        observer?.add(kAXFocusedWindowChangedNotification, on: el)
        poll()
    }

    /// Electron: AXManualAccessibility. Chromium browsers: AXEnhancedUserInterface (returns -25208 but works).
    /// Re-applied on every activation, because an app can restart; never reverted.
    private func enableAccessibility(for app: NSRunningApplication) {
        let pid = app.processIdentifier
        if AppSetup.isElectron(app) {
            let e = AppSetup.enable(AppSetup.manual, pid: pid)
            Log.info("AX setup \(app.bundleIdentifier ?? "?"): AXManualAccessibility -> \(AXKit.name(of: e))")
        } else if Self.isChromiumBrowser(app.bundleIdentifier) {
            let e = AppSetup.enable(AppSetup.enhanced, pid: pid)
            Log.info("AX setup \(app.bundleIdentifier ?? "?"): AXEnhancedUserInterface -> \(AXKit.name(of: e))")
        }
    }

    private func poll() {
        guard let appElement else { return }
        let focused = appElement.focusedElement
        if focused != lastFocused { report(focused) }
    }

    private func report(_ el: AXElement?) {
        lastFocused = el
        guard let app else { return }
        onFocusChange?(app, el)
    }
}
