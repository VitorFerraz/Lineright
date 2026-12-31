import AppKit
import AXKit
import LinerightCore

/// Everything about the one focused, eligible field: observers, debounced checks, matches,
/// underline rects and the overlay panel. Created on focus, ended on focus change.
final class FieldSession {
    let app: NSRunningApplication
    let field: AXElement
    let role: String?
    let isWeb: Bool

    /// Called when the text changes (the engine closes the popup) and when the field goes away.
    var onTextChanged: (() -> Void)?
    var onSelectionChanged: (() -> Void)?
    var onGeometryChanged: (() -> Void)?
    var onDestroyed: (() -> Void)?
    /// Called when the field turns into a password field. The engine remembers it and ends the session.
    var onBecameSecure: (() -> Void)?
    /// Called after each check with the LanguageTool result (for the menu status).
    var onCheckResult: ((Bool) -> Void)?
    enum CheckState { case checking, partial, unavailable, complete }
    private(set) var checkState: CheckState = .checking
    var overrideLanguage: CheckLanguage? { languageOverride() }

    var onResults: (() -> Void)?
    var personalWords: () -> [String] = { [] }
    private let checker: BilingualChecker
    private var checking: Task<Void, Never>?
    private var plan: LanguagePlan?
    private var context: CheckLanguage?
    private let languageOverride: () -> CheckLanguage?
    private let filter: ([Match], String) -> [Match]

    private(set) var snapshot: FieldSnapshot?
    /// Text the current matches belong to.
    private(set) var checkedText: String?
    private(set) var matches: [Match] = []
    private(set) var language: CheckLanguage = .english
    /// Underline rects (AX coordinates) and the match each belongs to, for click hit-testing.
    private var hits: [(match: Int, rect: CGRect)] = []
    /// Keys of the last check result; underlines not in it fade in on the next draw.
    private var previousKeys: Set<IssueKey> = []
    private var freshKeys: Set<IssueKey> = []

    private var observer: AXNotificationObserver?
    private var deduper = Deduper()
    private var tracker = CheckTracker()
    private var checkTimer: Timer?
    private var readScheduled = false
    private var geometryTimer: Timer?
    /// Watches for scrolling that sends no wheel event (see `FieldGeometry.anchor`).
    private var anchorTimer: Timer?
    private var drawnAnchor: CGRect?
    private let overlay = UnderlinePanel()

    static let checkDelay: TimeInterval = 0.6
    static let geometryDelay: TimeInterval = 0.2
    static let anchorInterval: TimeInterval = 0.25
    static let maxTextLength = 20_000

    init(app: NSRunningApplication, field: AXElement, role: String?, isWeb: Bool, client: LanguageToolClient,
         languageOverride: @escaping () -> CheckLanguage?, filter: @escaping ([Match], String) -> [Match]) {
        self.app = app
        self.field = field
        self.role = role
        self.isWeb = isWeb
        checker = BilingualChecker(request: client.check)
        self.languageOverride = languageOverride
        self.filter = filter
        // Hot path: a hung app must not stall us for the global 1 s.
        AXUIElementSetMessagingTimeout(field.raw, 0.25)
        observe()
        snapshot = FieldReader.read(field, isWeb: isWeb)
        scheduleCheck(after: 0.05)
        anchorTimer = Timer.scheduledTimer(withTimeInterval: Self.anchorInterval, repeats: true) { [weak self] _ in self?.checkAnchor() }
    }

    func end() {
        readScheduled = false
        checking?.cancel()
        observer = nil
        checkTimer?.invalidate()
        geometryTimer?.invalidate()
        anchorTimer?.invalidate()
        tracker.invalidate()
        overlay.hide()
        snapshot = nil
        checkedText = nil
        matches = []
        hits = []
        plan = nil
    }

    /// True when the field is now a password field; the session is over by then. A "hide password"
    /// button can switch it without any notification.
    private func endIfSecure() -> Bool {
        guard FieldReader.isSecure(field) else { return false }
        end()
        onBecameSecure?()
        return true
    }

    // MARK: observing

    private func observe() {
        observer = AXNotificationObserver(pid: app.processIdentifier) { [weak self] name, _, _ in
            self?.handle(name)
        }
        guard let observer else { return }
        for n in [kAXValueChangedNotification, kAXSelectedTextChangedNotification, kAXUIElementDestroyedNotification,
                  kAXMovedNotification, kAXResizedNotification] {
            observer.add(n, on: field)
        }
        if let window = field.element(kAXWindowAttribute) {
            for n in [kAXMovedNotification, kAXResizedNotification, kAXWindowMovedNotification, kAXWindowResizedNotification] {
                observer.add(n, on: window)
            }
        }
    }

    private func handle(_ name: String) {
        // The same notification arrives for the field, the app and the web area within a few ms.
        guard deduper.shouldHandle(name) else { return }
        switch name {
        case kAXValueChangedNotification, kAXSelectedTextChangedNotification:
            // Chromium frequently sends both AX updates for a single keypress.
            guard !readScheduled else { return }
            readScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self, self.readScheduled else { return }
                self.readScheduled = false
                self.textMaybeChanged()
            }
        case kAXUIElementDestroyedNotification:
            onDestroyed?()
        default:
            geometryChanged()
        }
    }

    // MARK: checking

    private func textMaybeChanged() {
        guard !endIfSecure(), let snap = FieldReader.read(field, isWeb: isWeb) else { return }
        let changed = snapshot?.text.utf8.elementsEqual(snap.text.utf8) != true
        snapshot = snap
        guard changed else { onSelectionChanged?(); return }
        // Typing: hide underlines now, draw again after the next check.
        invalidate()
        onTextChanged?()
        scheduleCheck(after: Self.checkDelay)
    }

    func scheduleCheck(after delay: TimeInterval) {
        checkTimer?.invalidate()
        checkTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in self?.runCheck() }
    }

    private func runCheck() {
        guard !endIfSecure() else { return }
        guard let snap = FieldReader.read(field, isWeb: isWeb) else {
            checkState = .unavailable
            onResults?()
            return
        }
        snapshot = snap
        let text = snap.text
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, (text as NSString).length <= Self.maxTextLength else {
            checkedText = text; matches = []; hits = []; overlay.hide()
            checkState = .complete
            context = nil
            onResults?()
            return
        }
        let forced = languageOverride(), words = personalWords()
        let ticket = tracker.begin(text: text)
        let t0 = Date()
        checking = Task { @MainActor [weak self, checker, context] in
            guard let report = try? await checker.check(text, override: forced, previous: context, words: words),
                  !Task.isCancelled, let self, !self.endIfSecure() else { return }
            self.checking = nil
            let current = FieldReader.read(self.field, isWeb: self.isWeb)
            guard self.tracker.accept(ticket, currentText: current?.text) else {
                if current != nil { self.textMaybeChanged() }
                else { self.checkState = .unavailable; self.onResults?() }
                return
            }
            self.plan = report.plan
            self.language = report.plan.dominant
            if forced == nil { self.context = report.plan.blocks.last?.language }
            self.checkState = report.failures == 0 ? .complete : (report.successes > 0 ? .partial : .unavailable)
            if report.requests > 0 { self.onCheckResult?(self.checkState != .unavailable) }
            self.checkedText = text
            self.matches = self.filter(report.matches, text)
            let keys = self.matches.map(\.key)
            self.freshKeys = UnderlineDiff.fresh(previous: self.previousKeys, current: keys)
            self.previousKeys = Set(keys)
            Log.info("check len=\(text.utf16.count) requests=\(report.requests) failures=\(report.failures) matches=\(keys.count) ms=\(Int(Date().timeIntervalSince(t0) * 1000))")
            self.redraw(using: current)
            self.onResults?()
        }
    }

    private func invalidate() {
        if let checking { checking.cancel(); Log.info("check cancelled") }
        checking = nil
        tracker.invalidate()
        plan = nil
        checkState = .checking
        checkedText = nil
        matches = []
        hits = []
        overlay.highlightedMatch = nil
        overlay.hide()
    }

    /// Re-check now (language switch, after applying a fix).
    func recheck(after delay: TimeInterval = 0) {
        invalidate()
        onResults?()
        scheduleCheck(after: delay)
    }

    /// Drops matches the user chose to ignore and redraws.
    func refilter() {
        guard let text = checkedText else { return }
        matches = filter(matches, text)
        redraw()
        onResults?()
    }

    // MARK: geometry

    /// Window moved/resized or content scrolled: hide now, re-measure when it settles.
    func geometryChanged() {
        onGeometryChanged?()
        guard !matches.isEmpty else { return }
        overlay.hide()
        geometryTimer?.invalidate()
        geometryTimer = Timer.scheduledTimer(withTimeInterval: Self.geometryDelay, repeats: false) { [weak self] _ in self?.redraw() }
    }

    /// Re-measures when the first match is no longer where it was drawn.
    private func checkAnchor() {
        guard !endIfSecure() else { return }
        guard let drawn = drawnAnchor, let m = matches.first, let snap = snapshot, snap.text == checkedText,
              geometryTimer?.isValid != true,
              let now = FieldGeometry.anchor(for: m.range, in: snap, field: field), now != drawn else { return }
        geometryChanged()
    }

    func redraw(using current: FieldSnapshot? = nil) {
        hits = []
        drawnAnchor = nil
        guard !matches.isEmpty, let snap = current ?? FieldReader.read(field, isWeb: isWeb), checkedText?.utf8.elementsEqual(snap.text.utf8) == true,
              let clip = FieldGeometry.visibleFrame(of: field) else {
            overlay.hide()
            return
        }
        snapshot = snap
        if let m = matches.first { drawnAnchor = FieldGeometry.anchor(for: m.range, in: snap, field: field) }
        var underlines: [UnderlinePanel.Underline] = []
        for (i, m) in matches.enumerated() {
            for r in FieldGeometry.rects(for: m.range, in: snap, field: field, clip: clip) {
                hits.append((i, r))
                underlines.append(.init(axRect: r, kind: m.kind, match: i, isNew: freshKeys.contains(m.key)))
            }
        }
        freshKeys = [] // the fade plays once; geometry and highlight redraws stay static
        overlay.show(underlines, fieldFrame: clip, targetPid: app.processIdentifier)
    }

    /// The match under a click (AX coordinates), with the rect that was hit.
    func hitTest(_ p: CGPoint) -> (Match, CGRect)? {
        guard overlay.isVisible else { return nil }
        for h in hits where h.rect.insetBy(dx: -1, dy: -2).contains(p) && h.match < matches.count {
            return (matches[h.match], h.rect)
        }
        return nil
    }

    /// Fills the word of `match` (the open popup's issue); nil clears it.
    func highlight(_ match: Match?) {
        overlay.highlightedMatch = match.flatMap { m in matches.firstIndex(of: m) }
    }

    /// The issue at the caret (under it, else the nearest before it) with its first line rect,
    /// for the keyboard popup. nil when there is none or it is not on screen.
    func issueAtCaret() -> (Match, CGRect)? {
        guard !matches.isEmpty, let snap = FieldReader.read(field, isWeb: isWeb)?.calibrated(in: field),
              checkedText?.utf8.elementsEqual(snap.text.utf8) == true, let sel = field.range(kAXSelectedTextRangeAttribute) else { return nil }
        let caret = snap.offsets.valueOffset(forSelectionOffset: sel.location + sel.length)
        guard let i = KeyboardMode.issueIndex(atCaret: caret, ranges: matches.map(\.range)) else { return nil }
        if let h = hits.first(where: { $0.match == i }) { return (matches[i], h.rect) }
        guard let clip = FieldGeometry.visibleFrame(of: field),
              let r = FieldGeometry.rects(for: matches[i].range, in: snap, field: field, clip: clip).first else { return nil }
        return (matches[i], r)
    }

    /// Visible field frame grown by the overlay margin (AX coordinates), for scroll filtering.
    var overlayArea: CGRect? {
        FieldGeometry.visibleFrame(of: field)?.insetBy(dx: -UnderlinePanel.margin, dy: -UnderlinePanel.margin)
    }

    // MARK: fixing

    func target(words: [String]) -> WritingReview? {
        guard let snap = currentSnapshot(), let sel = field.range(kAXSelectedTextRangeAttribute),
              sel.location >= 0, sel.length >= 0, NSMaxRange(sel) <= snap.text.utf16.count else { return nil }
        let start = snap.offsets.valueOffset(forSelectionOffset: sel.location)
        let end = snap.offsets.valueOffset(forSelectionOffset: NSMaxRange(sel))
        let range = NSRange(location: start, length: max(0, end - start))
        let shared = checkedText?.utf8.elementsEqual(snap.text.utf8) == true ? plan : nil
        return WritingReview(field: snap.text, selection: range, language: languageOverride(), words: words, plan: shared)
    }

    /// Set by the engine: true while our own panel has key focus.
    var focusSuspended: () -> Bool = { false }

    func currentSnapshot() -> FieldSnapshot? {
        // While our review panel holds the keyboard the app is not active and reports no focused
        // field, but the field itself is still readable.
        if !focusSuspended() {
            guard app.isActive, let focused = AXKit.application(pid: app.processIdentifier).focusedElement,
                  FieldReader.fieldRoot(of: focused) == field else { return nil }
        }
        return FieldReader.read(field, isWeb: isWeb)?.calibrated(in: field)
    }

    func canReplace(_ review: WritingReview, output: String, in snap: FieldSnapshot) -> Bool {
        guard snap.text.utf8.elementsEqual(review.field.utf8), !review.original.contains("\u{fffc}") else { return false }
        if snap.kind == .webFormControl { return true }
        if snap.kind == .contentEditable { return Replacer.edits(for: review, output: output, in: snap) != nil }
        guard let attributed = (try? field.parameterized(kAXAttributedStringForRangeParameterizedAttribute,
            AXConv.value(review.range))) as? NSAttributedString else {
            return field.role == kAXTextFieldRole
        }
        guard attributed.string.utf8.elementsEqual(review.original.utf8) else { return false }
        var first: NSDictionary?
        var plain = true
        attributed.enumerateAttributes(in: NSRange(location: 0, length: attributed.length)) { attrs, _, _ in
            let style = attrs.filter { !$0.key.rawValue.lowercased().contains("misspell") } as NSDictionary
            if attrs.keys.contains(where: { $0.rawValue.contains("Link") || $0.rawValue.contains("Attachment") })
                || (first != nil && first != style) { plain = false }
            first = style
        }
        return plain
    }

    /// Replaces `match` with `replacement` if the field still holds the matched text.
    func apply(_ match: Match, replacement: String) {
        guard !focusSuspended(), let snap = currentSnapshot(), let checked = checkedText, matches.contains(match),
              snap.text.utf8.elementsEqual(checked.utf8), match.matchedText(in: checked) != nil,
              let candidate = TextUtils.replacing(match.range, in: checked, with: replacement),
              ProtectedText(checked).preserves(candidate) else {
            Log.info("apply: text changed since the check, re-checking")
            recheck()
            return
        }
        overlay.hide()
        let flashRects = matches.firstIndex(of: match).map { i in hits.filter { $0.match == i }.map(\.rect) } ?? []
        let ok = Replacer.apply(.init(field: field, pid: app.processIdentifier, snapshot: snap, range: match.range,
                                      replacement: replacement), isWeb: isWeb)
        Log.info("apply \(match.ruleID): \(ok ? "ok" : "failed")")
        if ok { FixFlash.play(axRects: flashRects, targetPid: app.processIdentifier) }
        snapshot = FieldReader.read(field, isWeb: isWeb)
        recheck(after: 0.3)
    }
}
