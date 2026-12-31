import AppKit
import AXKit
import LinerightCore

/// Wires focus tracking, the current field session, event taps and the suggestion popup.
final class Engine {
    let settings: Settings
    let client = LanguageToolClient(baseURL: nil)
    let store = EngineStore()
    private(set) lazy var checker = LanguageToolService(client: client, store: store)
    private let focus = FocusTracker()
    private let taps = EventTaps()
    private let popup = SuggestionPopup()

    private(set) var session: FieldSession?
    private var ignoreList = IgnoreList()
    /// Per-field language chosen in the popup.
    private var languageOverrides: [AXElement: CheckLanguage] = [:]
    /// Fields seen as password fields, by process. "Show password" turns them into plain text
    /// fields, but they are still never read.
    private(set) var secureFields: [pid_t: Set<AXElement>] = [:]
    private var terminationObserver: NSObjectProtocol?
    /// The match the popup is showing.
    private var popupMatch: Match?
    /// True while the popup's language menu is tracking: clicks on the menu (outside the popup
    /// frame) are not outside clicks. Cleared shortly after tracking ends and on dismiss.
    private var isMenuOpen = false
    private var menuGeneration = 0
    private var menuObservers: [NSObjectProtocol] = []
    private var activationObserver: NSObjectProtocol?
    private var hotKey: HotKey?
    private var reviewKey: HotKey?
    private(set) lazy var review = ReviewPanel(settings: settings)
    private var modelObserver: NSObjectProtocol?

    /// nil while the checker is being looked for or is starting.
    private(set) var checkerReachable: Bool?
    var onStatusChange: (() -> Void)?

    init(settings: Settings) {
        self.settings = settings
        terminationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.secureFields[app.processIdentifier] = nil
        }
    }

    var frontmostApp: NSRunningApplication? { focus.app }

    func start() {
        focus.shouldTrack = { [weak self] app in
            guard let self else { return false }
            return self.settings.isEnabled && self.settings.isAppEnabled(app.bundleIdentifier)
        }
        focus.onFocusChange = { [weak self] app, el in self?.focusChanged(app: app, element: el) }
        focus.start()

        taps.onMouseDown = { [weak self] p in self?.mouseDown(at: p) }
        taps.onScroll = { [weak self] p in
            if self?.review.contains(p) == true { return }
            guard let s = self?.session, let area = s.overlayArea, area.contains(p) else { return }
            self?.popup.dismiss()
            s.geometryChanged()
        }
        taps.onEscape = { [weak self] in
            self?.popup.dismiss(reason: .escape)
            self?.review.dismiss()
        }
        taps.start()

        popup.onReplace = { [weak self] r in self?.replace(with: r) }
        popup.onIgnore = { [weak self] in self?.ignoreCurrent() }
        popup.onLearn = { [weak self] in
            guard let self, let match = self.popupMatch else { return }
            self.popup.dismiss()
            self.perform(match, replacement: nil, learn: true)
        }
        popup.onLanguage = { [weak self] l in self?.switchLanguage(l) }
        review.onLanguage = popup.onLanguage
        review.onAction = { [weak self] match, replacement, learn in
            self?.perform(match, replacement: replacement, learn: learn)
        }
        popup.onDismiss = { [weak self] reason, wasKeyboard in self?.popupDismissed(reason: reason, wasKeyboard: wasKeyboard) }
        observeMenus()
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let self, self.popup.isVisible,
                  let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier != Bundle.main.bundleIdentifier,
                  app.processIdentifier != self.session?.app.processIdentifier else { return }
            Log.info("popup: closed, app changed")
            self.popup.dismiss()
        }
        hotKey = HotKey.showAtCaret { [weak self] in self?.showAtCaret() }
        modelObserver = NotificationCenter.default.addObserver(forName: .writingModelChanged, object: nil, queue: .main) {
            [weak self] _ in self?.configureReview()
        }
        configureReview()

    }

    func configureReview() {
        if reviewKey == nil {
            reviewKey = HotKey.review { [weak self] in self?.showReview() }
        }
        review.attach(session)
    }

    func showReview() {
        Log.info("hotkey: review (session \(session == nil ? "none" : "active"))")
        popup.dismiss()
        review.open(keyboard: true)
    }

    /// After the on/off switch or a per-app toggle.
    func settingsChanged() {
        endSession()
        focus.refresh()
    }

    /// Finds or starts the checker. Runs even before Accessibility is allowed, so setup shows its state.
    func startChecker() {
        checker.onLog = { Log.info($0) }
        checker.onChange = { [weak self] state in
            Log.info("checker: \(state)")
            self?.setReachable(state == .running || state == .external)
        }
        checker.ensure()
    }

    func pingChecker() {
        client.ping { [weak self] ok in self?.setReachable(ok) }
    }

    /// For callers that pinged on their own (the menu).
    func noteReachable(_ ok: Bool) { setReachable(ok) }

    private func setReachable(_ ok: Bool) {
        if !ok { checker.ensure() }
        let waiting = !ok && (checker.state == .looking || checker.state == .starting)
        let now: Bool? = waiting ? nil : ok
        if now == true, checkerReachable != true, session?.checkState == .unavailable { session?.recheck() }
        checkerReachable = now
        onStatusChange?()
    }

    // MARK: focus

    func focusChanged(app: NSRunningApplication, element: AXElement?) {
        let pid = app.processIdentifier
        let field = element.map(FieldReader.fieldRoot)
        if let field, FieldReader.isSecure(field) { secureFields[pid, default: []].insert(field) }
        let wasSecure = field.map { secureFields[pid]?.contains($0) == true } ?? false
        if review.holdsKeyboard, session != nil { return }
        popup.dismiss()
        if let s = session, field == s.field, !wasSecure { return }
        endSession()
        guard let field, settings.isEnabled, settings.isAppEnabled(app.bundleIdentifier) else { return }
        let role = field.role, subrole = field.subrole
        guard !wasSecure else {
            Log.info("focus \(app.bundleIdentifier ?? "?"): \(role ?? "nil")/\(subrole ?? "-") password field, not checked")
            return
        }
        guard FieldPolicy.isEligible(role: role, subrole: subrole, names: FieldReader.names(of: field)) else {
            Log.info("focus \(app.bundleIdentifier ?? "?"): \(role ?? "nil")/\(subrole ?? "-") not checked")
            return
        }
        let isWeb = FieldReader.isWeb(field)
        if FieldPolicy.isBrowserOwnField(isBrowser: FocusTracker.isChromiumBrowser(app.bundleIdentifier), isWeb: isWeb) {
            Log.info("focus \(app.bundleIdentifier ?? "?"): \(role ?? "nil")/\(subrole ?? "-") browser field, not checked")
            return
        }
        Log.info("focus \(app.bundleIdentifier ?? "?"): \(role ?? "nil")/\(subrole ?? "-") web=\(isWeb) -> session")
        let s = FieldSession(
            app: app, field: field, role: role, isWeb: isWeb, client: client,
            languageOverride: { [weak self] in self?.languageOverrides[field] },
            filter: { [weak self] m, text in
                guard let self else { return [] }
                let words = Set(self.settings.dictionary.map { $0.lowercased() })
                return self.ignoreList.filter(m, in: text).filter {
                    !words.contains($0.matchedText(in: text)?.lowercased() ?? "")
                }
            })
        s.focusSuspended = { [weak self] in self?.review.holdsKeyboard ?? false }
        s.personalWords = { [weak self] in self?.settings.dictionary ?? [] }
        s.onResults = { [weak self] in self?.review.refresh() }
        s.onTextChanged = { [weak self] in self?.popup.dismiss(); self?.review.changed() }
        s.onSelectionChanged = { [weak self] in self?.review.selectionChanged() }
        s.onGeometryChanged = { [weak self] in self?.review.position() }
        s.onDestroyed = { [weak self] in self?.endSession() }
        s.onBecameSecure = { [weak self] in
            guard let self else { return }
            Log.info("focus \(app.bundleIdentifier ?? "?"): became a password field, session ended")
            self.secureFields[pid, default: []].insert(field)
            self.endSession()
            self.popupMatch = nil
        }
        s.onCheckResult = { [weak self] ok in self?.setReachable(ok) }
        session = s
        review.attach(s)
    }

    private func endSession() {
        review.attach(nil)
        popup.dismiss()
        session?.end()
        session = nil
    }

    // MARK: clicks and the popup

    private func mouseDown(at p: CGPoint) {
        if review.contains(p) { popup.dismiss(); return }
        review.dismiss()
        if popup.isVisible, popup.axFrame.contains(p) { return } // a click inside the popup
        if popup.isVisible, isMenuOpen { return } // a click on (or dismissing) the language menu
        if popup.isKeyboardMode { popup.dismiss(); return } // keyboard popup: any outside click just closes it
        guard let s = session, let (match, rect) = s.hitTest(p) else {
            popup.dismiss()
            return
        }
        show(match, at: rect, in: s, keyboard: false)
    }

    private func show(_ match: Match, at rect: CGRect, in s: FieldSession, keyboard: Bool) {
        popup.dismiss() // clears the old highlight and menu state first
        popupMatch = match
        let original = s.checkedText.flatMap { match.matchedText(in: $0) }
        let context = s.checkedText.flatMap { SentenceContext(around: match.range, in: $0) }
        popup.show(.init(original: original, context: context, title: match.title, message: match.message, replacements: match.replacements,
                         language: match.language ?? s.language, kind: match.kind, automatic: s.overrideLanguage == nil),
                   below: rect, keyboard: keyboard)
        s.highlight(match)
    }

    /// Ctrl+Option+G (or the menu item): popup for the issue at the caret, in keyboard mode.
    func showAtCaret() {
        guard let s = session, let (match, rect) = s.issueAtCaret() else {
            Log.info("hotkey: no issue at the caret\(session == nil ? " (no checked field)" : "")")
            return
        }
        Log.info("hotkey: popup for \(match.ruleID) (keyboard mode)")
        show(match, at: rect, in: s, keyboard: true)
        let matched = s.checkedText.flatMap { match.matchedText(in: $0) }
        let text = KeyboardMode.announcement(kind: match.kind, matched: matched, replacements: match.replacements)
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// Every popup close: drop the highlight and menu state; a keyboard popup gives focus back.
    private func popupDismissed(reason: SuggestionPopup.DismissReason, wasKeyboard: Bool) {
        isMenuOpen = false
        menuGeneration += 1
        session?.highlight(nil)
        guard wasKeyboard else { return }
        Log.info("popup keyboard: closed (\(reason.rawValue))")
        // The panel never activated us, but give keyboard focus back explicitly. Not after an
        // outside click: that click already chose where focus goes.
        if reason != .other, let app = session?.app ?? focus.app {
            app.activate()
        }
    }

    private func observeMenus() {
        let nc = NotificationCenter.default
        menuObservers.append(nc.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.popup.isVisible else { return }
            self.menuGeneration += 1
            self.isMenuOpen = true
            Log.info("popup: language menu open")
        })
        menuObservers.append(nc.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.isMenuOpen else { return }
            // Clear a moment later: the click that closed the menu may reach the tap after this.
            let gen = self.menuGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                guard let self, self.menuGeneration == gen else { return }
                self.isMenuOpen = false
                Log.info("popup: language menu closed")
            }
        })
    }

    private func replace(with replacement: String) {
        let keyboard = popup.isKeyboardMode
        popup.dismiss(reason: .done)
        guard let s = session, let m = popupMatch else { return }
        popupMatch = nil
        if keyboard {
            // Let the target app take keyboard focus back before the Replacer selects and types.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self, weak s] in
                guard let self, let s, self.session === s else { return }
                s.apply(m, replacement: replacement)
            }
        } else {
            s.apply(m, replacement: replacement)
        }
    }

    private func ignoreCurrent() {
        popup.dismiss(reason: .done)
        guard let m = popupMatch else { return }
        popupMatch = nil
        perform(m, replacement: nil, learn: false)
    }

    private func perform(_ match: Match, replacement: String?, learn: Bool) {
        guard let s = session, s.matches.contains(match), let text = s.checkedText,
              let word = match.matchedText(in: text) else { return }
        if let replacement {
            s.apply(match, replacement: replacement)
        } else if learn {
            guard match.kind == .spelling, (1...64).contains(word.count),
                  word.allSatisfy({ $0.isLetter || $0.isNumber }) else { return }
            settings.dictionary.append(word)
            s.recheck()
            review.changed()
        } else {
            ignoreList.ignore(ruleID: match.ruleID, text: word)
            s.refilter()
        }
    }

    private func switchLanguage(_ l: CheckLanguage?) {
        popup.dismiss()
        guard let s = session else { return }
        languageOverrides[s.field] = l
        s.recheck()
        review.changed()
        Log.info("language override: \(l?.rawValue ?? "auto")")
    }
}
