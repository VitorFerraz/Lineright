import AppKit
import AXKit
import LinerightCore
import SwiftUI

final class ReviewPanel: ObservableObject {
    private let settings: LinerightCore.Settings
    private let worker = WritingWorker()
    private let panel = PopupPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered, defer: true)
    private weak var session: FieldSession?
    private var timer: Timer?
    private var plan: WritingReview?
    private(set) var applying = false
    var onLanguage: ((CheckLanguage?) -> Void)?
    var onAction: ((Match, String?, Bool) -> Void)?
    @Published private(set) var mode = WritingMode.grammar
    @Published private(set) var result: String?
    @Published private(set) var comparison: ReviewDiff?
    @Published private(set) var original = ""
    @Published private(set) var suffix = ""
    @Published private(set) var message = ""
    @Published private(set) var busy = false
    @Published private(set) var canReplace = false
    @Published private(set) var focus: ReviewControl?
    @Published private(set) var language: CheckLanguage?
    @Published private(set) var overrideLanguage: CheckLanguage?
    @Published private(set) var status = ReviewStatus.checking
    @Published private(set) var rows: [ReviewRow] = []
    @Published private(set) var filter: IssueKind?
    @Published private(set) var rewriting = false
    @Published private(set) var detail: UUID?
    @Published private(set) var activeRow: UUID?
    var modelEnabled: Bool { settings.reviewEnabled }
    var visibleRows: [ReviewRow] { rows.filter { filter == nil || $0.match.kind == filter } }
    private var reviewedText: String?
    private var advanceFrom: Int?
    private(set) var expanded = false
    /// `WidgetPolicy` found too little prose. Also holds back the automatic model review.
    private var tooLittleProse = false

    init(settings: LinerightCore.Settings) {
        self.settings = settings
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.level = .popUpMenu
        panel.onKeyDown = { [weak self] in self?.key($0) ?? false }
    }

    func attach(_ new: FieldSession?) {
        reset()
        session = new
        if !modelEnabled { worker.stop() }
        guard new != nil else { return }
        changed()
    }

    private func reset() {
        applying = false
        session?.highlight(nil)
        panel.orderOut(nil)
        panel.contentView = nil
        panel.keyboardMode = false
        expanded = false
        rewriting = false
        focus = nil
        filter = nil
        rows = []
        reviewedText = nil
        advanceFrom = nil
        activeRow = nil
        detail = nil
        resetRewrite()
    }

    private func resetRewrite() {
        timer?.invalidate()
        worker.discard()
        plan = nil
        original = ""
        suffix = ""
        language = nil
        result = nil
        comparison = nil
        canReplace = false
        message = ""
        busy = false
        mode = .grammar
    }

    func changed() {
        guard !applying else { return }
        resetRewrite()
        refresh()
        let viewingRewrite = expanded && rewriting
        guard modelEnabled, (settings.automaticReview && automaticReviewFits) || viewingRewrite else { return }
        guard let text = session?.snapshot?.text, !text.isEmpty, text.utf16.count <= FieldSession.maxTextLength else {
            if viewingRewrite { startRewrite() }
            return
        }
        if viewingRewrite { message = L("Waiting for typing to pause…", "Aguardando uma pausa na digitação…") }
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in
            guard let self else { return }
            if self.expanded && self.rewriting { self.startRewrite(); return }
            guard self.settings.automaticReview, self.automaticReviewFits, self.prepare() else { return }
            self.run(.grammar)
        }
    }

    /// The collapsed widget, even while its app is in the background and the panel is off screen.
    var showsWidget: Bool { panel.contentView != nil && !expanded }
    /// The open panel, with the same caveat.
    var showsPanel: Bool { panel.contentView != nil && expanded }
    var reviewScheduled: Bool { timer?.isValid == true }

    /// Not for a path or a file name, unless the user has the panel open.
    private var automaticReviewFits: Bool { expanded || !tooLittleProse }

    /// Rule results are independent of the optional rewrite and only valid for these exact bytes.
    func refresh() {
        guard !applying, let session else { return }
        let text = session.snapshot?.text ?? ""
        if let plan, !plan.field.utf8.elementsEqual(text.utf8) { resetRewrite() }
        overrideLanguage = session.overrideLanguage
        switch session.checkState {
        case .checking: status = .checking
        case .partial: status = .partial
        case .unavailable: status = .unavailable
        case .complete: status = .complete
        }
        if text.utf16.count > FieldSession.maxTextLength { status = .tooLong }
        if status == .complete || status == .partial,
           session.checkedText?.utf8.elementsEqual(text.utf8) != true { status = .checking }
        let valid = status == .complete || status == .partial
        let matches = valid ? session.matches.sorted { $0.offset < $1.offset } : []
        if reviewedText?.utf8.elementsEqual(text.utf8) != true || matches != rows.map(\.match) {
            reviewedText = text
            rows = matches.compactMap { ReviewRow(match: $0, text: text) }
            detail = nil
            if expanded && !rewriting { select(nil) }
        }
        // Longer text is never checked; the widget says so without scanning it.
        tooLittleProse = !expanded && text.utf16.count <= FieldSession.maxTextLength
            && !WidgetPolicy.showsWidget(text: text, role: session.role)
        if expanded {
            if !rewriting && valid, let offset = advanceFrom {
                advanceFrom = nil
                let next = visibleRows.first { $0.match.offset >= offset } ?? visibleRows.first
                select(next?.id)
                if panel.keyboardMode {
                    focus = next?.controls.first ?? .close
                    announceFocus()
                }
            }
            if let focus, !controls.contains(focus) { self.focus = .close }
            if !panel.isVisible { present(expand: true) }
        } else if tooLittleProse || settings.widgetHidden(in: session.app.bundleIdentifier) {
            panel.orderOut(nil)
            panel.contentView = nil
        } else if panel.contentView == nil || !panel.isVisible {
            present(expand: false)
        }
    }

    /// True while our own panel has keyboard focus. Taking key status makes the target app report
    /// its field as unfocused for a moment; that must not end the session and close the panel.
    var holdsKeyboard: Bool { panel.isVisible && panel.isKeyWindow }

    func selectionChanged() {
        if !applying, plan != nil, !current { changed() }
        else if !applying, expanded, rewriting, plan == nil, timer?.isValid != true { startRewrite() }
        if !applying, panel.contentView != nil { position() }
    }

    private var current: Bool {
        guard settings.reviewEnabled, let plan, let now = session?.target(words: settings.dictionary) else { return false }
        return now.field.utf8.elementsEqual(plan.field.utf8) && now.range == plan.range && now.language == plan.language
    }

    private func prepare() -> Bool {
        guard settings.reviewEnabled, let next = session?.target(words: settings.dictionary) else { return false }
        plan = next
        language = next.language
        original = next.original
        suffix = next.suffix
        return true
    }

    func open(keyboard: Bool = false) {
        guard let session, !applying else { if keyboard { NSSound.beep() }; return }
        refresh()
        rewriting = keyboard && modelEnabled && (session.field.range(kAXSelectedTextRangeAttribute)?.length ?? 0) > 0
        if rewriting { startRewrite() }
        let first = rewriting ? nil : visibleRows.first
        let initial: ReviewControl = rewriting ? (bodyControls.first ?? .rewrite) : .review
        focus = keyboard ? (first?.controls.first ?? initial) : nil
        present(expand: true)
        select(first?.id)
        if keyboard { announceFocus() }
    }

    private func startRewrite() {
        timer?.invalidate()
        guard modelEnabled else { return }
        if !current {
            resetRewrite()
            guard prepare() else {
                Log.info("review: no passage to rewrite (len=\(session?.snapshot?.text.utf16.count ?? 0))")
                message = L("Select a shorter passage of editable text.", "Selecione um trecho editável mais curto.")
                return
            }
        }
        if !busy, result == nil, message.isEmpty { run(.grammar) }
    }

    private func run(_ selected: WritingMode) {
        guard current, let plan, let session else { resetRewrite(); return }
        mode = selected
        result = nil
        comparison = nil
        message = ""
        busy = true
        let hints = session.checkedText?.utf8.elementsEqual(plan.field.utf8) == true ? session.matches : []
        guard let request = try? plan.request(mode: mode, matches: hints) else {
            busy = false
            message = L("Could not prepare this review.", "Não foi possível preparar esta revisão.")
            return
        }
        let started = Date()
        let label = "review mode=\(selected.rawValue) lang=\(plan.language) len=\(plan.original.utf16.count) available=\(hints.count)"
        worker.review(request) { [weak self] answer in
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            guard let self, self.current else {
                Log.info("\(label) discarded: field changed during review (\(ms) ms)")
                self?.changed(); return
            }
            self.busy = false
            guard let answer, let edit = plan.validated(answer) else {
                if let answer { Log.info("\(label) rejected: \(plan.rejection(answer) ?? "unknown") (answer \(answer.utf16.count) units, \(ms) ms)") }
                else { Log.info("\(label) no answer: \(self.worker.lastFailure) (\(ms) ms)") }
                self.message = L("No safe suggestion. Try again or choose another style.", "Nenhuma sugestão segura. Tente novamente ou escolha outro estilo.")
                return
            }
            Log.info("\(label) ok (\(ms) ms)")
            if edit.utf8.elementsEqual(plan.original.utf8) {
                self.message = L("No changes suggested.", "Nenhuma alteração sugerida.")
            } else {
                self.canReplace = session.currentSnapshot().map { session.canReplace(plan, output: edit, in: $0) } ?? false
                self.comparison = ReviewDiff(original: plan.original, suggestion: edit)
                self.result = edit
                if self.rewriting { self.announce(L("Suggestion ready.", "Sugestão pronta.")) }
            }
        }
    }

    func dismiss() {
        guard expanded else { return }
        applying = false
        panel.orderOut(nil)
        panel.contentView = nil
        expanded = false
        panel.keyboardMode = false
        select(nil)
        advanceFrom = nil
        focus = nil
        refresh()
    }

    func contains(_ point: CGPoint) -> Bool {
        guard panel.isVisible, let screen = NSScreen.screens.first else { return false }
        return panel.frame.contains(CGPoint(x: point.x, y: screen.frame.maxY - point.y))
    }

    private func present(expand: Bool) {
        expanded = expand
        panel.keyboardMode = expand && focus != nil
        // Let the monitor's visible frame constrain the hosting view, not the list's ideal size.
        let content = expand ? AnyView(ReviewList(model: self)) : AnyView(ReviewBadge(model: self))
        let host = FirstMouseHostingView(rootView: content)
        host.sizingOptions = []
        panel.contentView = host
        position()
        if panel.keyboardMode { panel.makeKey() }
    }

    func position() {
        guard !applying, panel.contentView != nil, let session, session.app.isActive || holdsKeyboard,
              let frame = FieldGeometry.visibleFrame(of: session.field) else { panel.orderOut(nil); return }
        let field = AXConv.appKitRect(fromAX: frame)
        let selection = session.field.range(kAXSelectedTextRangeAttribute)
            .flatMap { try? session.field.bounds(for: $0).get() }.map { AXConv.appKitRect(fromAX: $0) }
        let avoid = (selection ?? .null).insetBy(dx: -12, dy: -12)
        guard let screen = NSScreen.screens.first(where: { $0.frame.intersects(avoid) && field.intersects(avoid) })
                ?? NSScreen.screens.first(where: { $0.frame.intersects(field) }) else { panel.orderOut(nil); return }
        let visible = screen.visibleFrame.insetBy(dx: 6, dy: 6)
        let size = expanded ? CGSize(width: min(480, visible.width), height: min(560, visible.height))
                            : CGSize(width: 76, height: 34)
        let right = field.maxX - size.width
        let top = field.maxY - size.height
        let options = [
            CGPoint(x: field.maxX + 6, y: top),
            CGPoint(x: right, y: field.minY - size.height - 6),
            CGPoint(x: right, y: field.maxY + 6),
            CGPoint(x: field.minX - size.width - 6, y: top),
            CGPoint(x: right - 48, y: top - 36),
            CGPoint(x: right - 48, y: field.minY + 36),
            CGPoint(x: field.minX + 16, y: top - 36),
            CGPoint(x: field.minX + 16, y: field.minY + 36)
        ].map {
            CGRect(x: min(max($0.x, visible.minX), visible.maxX - size.width),
                   y: min(max($0.y, visible.minY), visible.maxY - size.height),
                   width: size.width, height: size.height)
        }
        let clear = options.filter { !$0.intersects(avoid) }
        guard let placement = clear.first(where: { !$0.intersects(field) }) ?? clear.first
                ?? (expanded ? options.first : nil) else { panel.orderOut(nil); return }
        panel.setFrame(placement, display: true)
        panel.orderFrontRegardless()
        panel.invalidateShadow()
    }

    private func copy() {
        guard current, let result else { changed(); return }
        let restore = holdsKeyboard
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(result + suffix, forType: .string)
        dismiss()
        if restore { session?.app.activate() }
    }

    private func apply() {
        guard current, let session, let plan, let result, canReplace else { changed(); return }
        applying = true
        let restore = holdsKeyboard
        panel.orderOut(nil)
        if restore { session.app.activate() }
        attemptApply(plan, result, session, tries: 0)
    }

    /// The target app needs a moment to take focus back after our panel closes: retry for ~1 s.
    private func attemptApply(_ plan: WritingReview, _ result: String, _ session: FieldSession, tries: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self, weak session] in
            guard let self, self.applying, let session, self.session === session else { return }
            if tries < 10, session.currentSnapshot() == nil {
                self.attemptApply(plan, result, session, tries: tries + 1)
                return
            }
            guard self.current, self.plan?.range == plan.range,
                  self.plan?.field.utf8.elementsEqual(plan.field.utf8) == true else {
                Log.info("replace: field changed or lost focus before applying (after \(tries) retries)")
                self.reset(); return
            }
            if Replacer.applyReview(plan, output: result, in: session) {
                Log.info("replace: applied (after \(tries) retries)")
                self.reset()
                session.recheck(after: 0.3)
            } else {
                Log.info("replace: could not verify the edit (after \(tries) retries)")
                self.applying = false
                self.canReplace = false
                if self.focus == .replace { self.focus = .copy }
                self.message = L("Could not verify the edit. Check the field before copying.", "Não foi possível verificar a edição. Confira o texto antes de copiar.")
                self.present(expand: true)
            }
        }
    }

    var bodyControls: [ReviewControl] {
        if !rewriting { return [.filter(nil)] + IssueKind.allCases.map(ReviewControl.filter) }
        return original.isEmpty ? [] : WritingMode.allCases.map(ReviewControl.mode)
    }

    var resultControls: [ReviewControl] {
        guard rewriting, result != nil else { return [] }
        return canReplace ? [.replace, .copy] : [.copy]
    }

    let languageControls: [ReviewControl] = [.language(nil), .language(.portuguese), .language(.english)]

    private var controls: [ReviewControl] {
        let header: [ReviewControl] = [.review, .rewrite, .close]
        return header + languageControls + bodyControls + (rewriting ? resultControls : visibleRows.flatMap(\.controls))
    }

    func select(_ id: UUID?) {
        activeRow = id
        session?.highlight(rows.first { $0.id == id }?.match)
    }

    func perform(_ control: ReviewControl) {
        guard expanded, !applying, controls.contains(control) else { return }
        if panel.keyboardMode { focus = control }
        switch control {
        case .close:
            let restore = holdsKeyboard
            dismiss()
            if restore { session?.app.activate() }
        case .review, .rewrite:
            rewriting = control == .rewrite
            select(nil)
            if rewriting { startRewrite() }
        case .language(let value):
            guard value != overrideLanguage else { return }
            resetRewrite()
            onLanguage?(value)
            if rewriting && plan == nil { startRewrite() }
        case .filter(let kind):
            filter = kind
            select(visibleRows.first?.id)
        case .mode(let value): run(value)
        case .copy: copy()
        case .replace: apply()
        case .row(let id, let action):
            guard let row = rows.first(where: { $0.id == id }) else { return }
            select(id)
            if action == .reason {
                detail = detail == id ? nil : id
                if detail == id { announce(row.match.message) }
            } else { act(row, action) }
        }
    }

    private func act(_ row: ReviewRow, _ action: ReviewRow.Action) {
        guard let session, let text = reviewedText else { return }
        let replacement = action == .accept ? row.match.replacements.first : nil
        let restoreFocus = replacement != nil && holdsKeyboard
        if restoreFocus {
            applying = true
            panel.orderOut(nil)
            session.app.activate()
        }
        let submit = { [weak self, weak session] in
            guard let self, let session, self.session === session, self.expanded,
                  self.rows.contains(where: { $0.id == row.id }) else { return }
            self.applying = false
            guard session.matches.contains(row.match), session.checkedText?.utf8.elementsEqual(text.utf8) == true,
                  session.currentSnapshot()?.text.utf8.elementsEqual(text.utf8) == true else {
                session.recheck()
                return
            }
            self.advanceFrom = row.match.offset
            self.onAction?(row.match, replacement, action == .learn)
        }
        if restoreFocus { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: submit) }
        else { submit() }
    }

    private func announce(_ text: String) {
        guard holdsKeyboard else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    private func announceFocus() {
        guard let focus else { return }
        if case .row(let id, _) = focus, let row = rows.first(where: { $0.id == id }) {
            announce("\(row.summary). \(focus.title)")
        } else { announce(focus.title) }
    }

    private func key(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 53: perform(.close)
        case 48, 123...126:
            let items = controls
            let forward = event.keyCode == 48 ? !event.modifierFlags.contains(.shift) : [124, 125].contains(event.keyCode)
            let index = focus.flatMap { items.firstIndex(of: $0) } ?? 0
            let next = items[KeyboardMode.move(index, count: items.count, forward: forward)]
            focus = next
            if case .row(let id, _) = next { select(id) } else { select(nil) }
            announceFocus()
        case 36, 49, 76:
            if !event.isARepeat, let focus { perform(focus) }
        default: return false
        }
        return true
    }
}
