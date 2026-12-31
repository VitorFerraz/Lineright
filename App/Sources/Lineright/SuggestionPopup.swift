import AppKit
import Carbon.HIToolbox
import AXKit
import LinerightCore
import SwiftUI

/// The card shown under a clicked underline. A non-activating panel that takes clicks but never
/// becomes key, so the target app keeps keyboard focus and stays the active app.
///
/// Keyboard mode (Ctrl+Option+G): the same panel becomes key (still non-activating, so the target
/// app stays active and keeps its selection). Tab/Shift-Tab and the arrows move the focus ring over
/// all enabled actions, Return takes the focused one (suggestion 1 first), Esc closes, any
/// other key closes (typing).
final class SuggestionPopup {
    /// Why it closed. A keyboard popup gives focus back to the target app after escape, typing and
    /// done (a fix or Ignore taken), not after `other` (outside click, app change, focus change).
    enum DismissReason: String { case escape, typing, done, other }

    struct Content {
        /// The flagged text as it is in the field (nil when it can't be read back).
        let original: String?
        /// The words around it, to show the fix in place (nil: show "old → new").
        let context: SentenceContext?
        let title: String
        let message: String
        let replacements: [String]
        let language: CheckLanguage
        let kind: IssueKind
        let automatic: Bool

        var selection: CheckLanguage? { automatic ? nil : language }
        var actions: [KeyboardMode.Action] {
            KeyboardMode.actions(replacements: replacements, kind: kind, original: original, selectedLanguage: selection)
        }

        func label(_ action: KeyboardMode.Action) -> String {
            switch action {
            case .replace(let i):
                let from = original.map { " \($0)" } ?? ""
                let replacement = replacements[i]
                if replacement.isEmpty { return PopupCopy.change(from: original, to: "") }
                return L("Replace\(from) with \(replacement)", "Substituir\(from) por \(replacement)")
            case .ignore: return L("Ignore", "Ignorar")
            case .learn: return L("Add to Dictionary", "Adicionar ao dicionário")
            case .language(nil): return L("Detect language automatically", "Detectar idioma automaticamente")
            case .language(.english): return L("English (US)", "Inglês (EUA)")
            case .language(.portuguese): return L("Portuguese (Brazil)", "Português (Brasil)")
            }
        }
    }

    var onReplace: ((String) -> Void)?
    var onIgnore: (() -> Void)?
    var onLearn: (() -> Void)?
    var onLanguage: ((CheckLanguage?) -> Void)?
    /// After every dismiss of a visible popup. `wasKeyboard` is true for a keyboard-mode popup.
    var onDismiss: ((_ reason: DismissReason, _ wasKeyboard: Bool) -> Void)?

    private let panel: PopupPanel
    private let focus = FocusModel()
    private let presence = PresenceModel()
    private var content: Content?
    /// Logical visibility: false from the moment dismiss starts, while the panel still fades out.
    private var isShown = false
    /// Bumped by show and dismiss so a stale fade-out completion never hides a newer popup.
    private var fadeToken = 0

    init() {
        panel = PopupPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.level = .popUpMenu
        panel.onKeyDown = { [weak self] e in self?.keyDown(e) ?? false }
    }

    var isVisible: Bool { isShown }
    var isKeyboardMode: Bool { panel.keyboardMode }

    /// Panel frame in AX coordinates, for hit-testing clicks from the event tap.
    var axFrame: CGRect {
        let f = panel.frame
        let primary = NSScreen.screens.first?.frame ?? .zero
        return CGRect(x: f.minX, y: primary.maxY - f.maxY, width: f.width, height: f.height)
    }

    /// Shows the card below `wordRect` (AX coordinates). `keyboard` makes the panel key (hotkey mode).
    func show(_ content: Content, below wordRect: CGRect, keyboard: Bool = false) {
        fadeToken += 1 // cancels a pending fade-out hide
        isShown = true
        panel.ignoresMouseEvents = false
        self.content = content
        focus.action = keyboard ? content.actions.first : nil
        panel.keyboardMode = keyboard
        let word = AXConv.appKitRect(fromAX: wordRect)
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(word) }) ?? NSScreen.main

        // Width fits the content (popupMinWidth...popupWidth): measure the one-row ideal, then lay out at that width.
        let ideal = NSHostingView(rootView: view(content, keyboard: keyboard, width: nil, flipped: false)).fittingSize
        let width = min(max(ideal.width.rounded(.up), Theme.popupMinWidth), Theme.popupWidth)
        var size = NSHostingView(rootView: view(content, keyboard: keyboard, width: width, flipped: false)).fittingSize
        var origin = CGPoint(x: word.minX - Theme.frameWidth - Theme.Space.card, y: word.minY - 6 - size.height)
        if let vis = screen?.visibleFrame {
            origin.x = min(max(origin.x, vis.minX + 4), vis.maxX - size.width - 4)
            if origin.y < vis.minY + 4 { origin.y = word.maxY + 6 } // no room below: show above
        }
        let flipped = origin.y > word.midY
        let hosting = FirstMouseHostingView(rootView: view(content, keyboard: keyboard, width: width, flipped: flipped))
        size = hosting.fittingSize
        panel.contentView = hosting
        let final = CGRect(origin: origin, size: size)
        panel.setFrame(final, display: true)
        panel.invalidateShadow()
        animateIn(final: final, flipped: flipped)
        if keyboard { panel.makeKey() }
    }

    private func view(_ content: Content, keyboard: Bool, width: CGFloat?, flipped: Bool) -> SuggestionView {
        SuggestionView(
            content: content,
            keyboard: keyboard,
            width: width,
            flipped: flipped,
            focus: focus,
            presence: presence,
            onReplace: { [weak self] s in self?.onReplace?(s) },
            onIgnore: { [weak self] in self?.onIgnore?() },
            onLearn: { [weak self] in self?.learn() },
            onLanguage: { [weak self] l in self?.choose(l) })
    }

    private func learn() {
        dismiss(reason: .done)
        onLearn?()
    }

    private func choose(_ language: CheckLanguage?) {
        dismiss(reason: .done)
        onLanguage?(language)
    }

    /// Keyboard mode only. Returns true when the key was handled.
    private func keyDown(_ e: NSEvent) -> Bool {
        guard panel.keyboardMode, let content else { return false }
        let actions = content.actions
        guard let action = focus.action, let index = actions.firstIndex(of: action) else { return true }
        let forward: Bool
        switch Int(e.keyCode) {
        case kVK_Tab: forward = !e.modifierFlags.contains(.shift)
        case kVK_RightArrow, kVK_DownArrow: forward = true
        case kVK_LeftArrow, kVK_UpArrow: forward = false
        case kVK_Return, kVK_ANSI_KeypadEnter, kVK_Space:
            guard !e.isARepeat else { return true }
            switch action {
            case .replace(let i): onReplace?(content.replacements[i])
            case .ignore: onIgnore?()
            case .learn: learn()
            case .language(let language): choose(language)
            }
            return true
        case kVK_Escape:
            dismiss(reason: .escape)
            return true
        default:
            dismiss(reason: .typing)
            return true
        }
        let next = actions[KeyboardMode.move(index, count: actions.count, forward: forward)]
        focus.action = next
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: content.label(next), .priority: NSAccessibilityPriorityLevel.high.rawValue])
        return true
    }

    /// Opens in 0.18 s: the panel fades in and moves 4 pt toward the word while the card springs from 97 %.
    /// Reduce Motion: it is simply there.
    private func animateIn(final: CGRect, flipped: Bool) {
        if Theme.reduceMotion {
            presence.shown = true
            panel.alphaValue = 1
            panel.setFrame(final, display: true)
            panel.orderFrontRegardless()
            return
        }
        var start = final
        start.origin.y += flipped ? -4 : 4
        presence.shown = false
        panel.alphaValue = 0
        panel.setFrame(start, display: false)
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Theme.Motion.enter
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            panel.animator().alphaValue = 1
            panel.animator().setFrame(final, display: true)
        }
        DispatchQueue.main.async { [presence] in
            withAnimation(.spring(duration: Theme.Motion.enter, bounce: 0.25)) { presence.shown = true }
        }
    }

    func dismiss(reason: DismissReason = .other) {
        guard isShown else { return }
        isShown = false
        fadeToken += 1
        let token = fadeToken
        let wasKeyboard = panel.keyboardMode
        if panel.isKeyWindow { panel.resignKey() }
        panel.keyboardMode = false
        panel.ignoresMouseEvents = true // a fading card takes no clicks
        focus.action = nil
        if Theme.reduceMotion {
            panel.orderOut(nil)
        } else {
            // Exit is quicker than entrance: fade out 0.1 s, then orderOut. Starting here also replaces a running fade-in.
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = Theme.Motion.exit
                ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
                panel.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                guard let self, self.fadeToken == token else { return } // show() or another dismiss took over
                self.panel.orderOut(nil)
            })
        }
        onDismiss?(reason, wasKeyboard)
    }
}

/// Never main. Key only in keyboard mode: mouse popups take clicks without stealing keyboard focus.
final class PopupPanel: NSPanel {
    var keyboardMode = false
    var onKeyDown: ((NSEvent) -> Bool)?
    override var canBecomeKey: Bool { keyboardMode }
    override var canBecomeMain: Bool { false }

    /// Keys are handled here, before SwiftUI sees them (its own Tab focus would fight ours).
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, keyboardMode, onKeyDown?(event) == true { return }
        super.sendEvent(event)
    }
}

/// Which item has the keyboard focus ring (nil in mouse mode).
private final class FocusModel: ObservableObject {
    @Published var action: KeyboardMode.Action?
}

/// Drives the card's entrance spring (scale 0.97 → 1).
private final class PresenceModel: ObservableObject {
    @Published var shown = true
}

/// Buttons react on the first click even though our app is never active.
final class FirstMouseHostingView<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The correction card (../DESIGN.md): a frame in the kind's colour around an opaque surface with the
/// kind, the sentence with the fix in place, one explanation line and the actions.
private struct SuggestionView: View {
    let content: SuggestionPopup.Content
    let keyboard: Bool
    /// nil while measuring the natural width.
    let width: CGFloat?
    /// Shown above the word: the spring grows from the bottom edge.
    let flipped: Bool
    @ObservedObject var focus: FocusModel
    @ObservedObject var presence: PresenceModel
    let onReplace: (String) -> Void
    let onIgnore: () -> Void
    let onLearn: () -> Void
    let onLanguage: (CheckLanguage?) -> Void

    private var explanation: String? { PopupCopy.explanation(kind: content.kind, title: content.title, message: content.message) }
    /// With a single suggestion, Ignore sits beside Accept. Reading order always matches `Content.actions`.
    private var ignoreBesideAccept: Bool { content.replacements.count == 1 }
    private var canLearn: Bool { content.actions.contains(.learn) }

    var body: some View {
        card
            .scaleEffect(presence.shown ? 1 : 0.97, anchor: flipped ? .bottom : .top)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: Theme.Space.large) {
            header
            if let fix = content.replacements.first {
                ChangeText(original: content.original, fix: fix, context: content.context)
            }
            if let explanation { note(explanation) }
            if content.replacements.isEmpty { note(L("No suggested fix.", "Nenhuma correção sugerida.")) }
            actions
            Rectangle().fill(Color(.line)).frame(height: 1)
            footer
        }
        .padding(.horizontal, Theme.Space.card)
        .padding(.vertical, 14)
        .foregroundStyle(Color(.ink))
        .frame(width: width.map { $0 - 2 * Theme.frameWidth }, alignment: .leading)
        .fixedSize(horizontal: width == nil, vertical: false)
        .background(Color(.surfaceCard), in: RoundedRectangle(cornerRadius: Theme.Radius.outer, style: .continuous))
        .padding(Theme.frameWidth)
        .background(Color(content.kind.frameToken), in: RoundedRectangle(cornerRadius: Theme.Radius.frame, style: .continuous))
    }

    private var header: some View {
        HStack(spacing: Theme.Space.small + 2) {
            KindLabel(kind: content.kind)
            Spacer(minLength: Theme.Space.large)
            Text(content.language.shortCode)
                .font(.subheadline)
                .foregroundStyle(Color(.muted))
                .accessibilityLabel(content.label(.language(content.language)))
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(Color(.muted))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: Theme.Space.medium) {
            if !content.replacements.isEmpty {
                FlowLayout(spacing: Theme.Space.medium) {
                    ForEach(Array(content.replacements.enumerated()), id: \.offset) { i, r in
                        if i == 0 { accept(r) } else { alternative(r, index: i) }
                    }
                    if ignoreBesideAccept { ignore }
                }
            }
            if !ignoreBesideAccept || canLearn {
                HStack(spacing: 0) {
                    if !ignoreBesideAccept { ignore }
                    if canLearn {
                        Button(action: onLearn) {
                            HStack(spacing: 5) {
                                IconView(.bookPlus)
                                Text(content.label(.learn))
                            }
                        }
                        .buttonStyle(CardButtonStyle(role: .quiet))
                        .overlay(focusRing(.learn))
                    }
                }
                .padding(.leading, -CardButtonStyle.quietPadding) // the text lines up with the sentence
            }
        }
    }

    /// Takes the fix shown in the sentence. VoiceOver hears the change itself.
    private func accept(_ r: String) -> some View {
        Button(L("Accept", "Aceitar")) { onReplace(r) }
            .buttonStyle(CardButtonStyle(role: .action))
            .accessibilityLabel(content.label(.replace(0)))
            .accessibilityInputLabels([L("Accept", "Aceitar"), content.label(.replace(0))])
            .overlay(focusRing(.replace(0)))
    }

    private func alternative(_ r: String, index i: Int) -> some View {
        Button(r.isEmpty ? L("Remove", "Remover") : r) { onReplace(r) }
            .buttonStyle(CardButtonStyle(role: .secondary))
            .lineLimit(1)
            .truncationMode(.middle)
            .help(content.label(.replace(i)))
            .accessibilityLabel(content.label(.replace(i)))
            .overlay(focusRing(.replace(i)))
    }

    private var ignore: some View {
        Button(content.label(.ignore), action: onIgnore)
            .buttonStyle(CardButtonStyle(role: .quiet))
            .help(L("Ignore everywhere until Lineright restarts", "Ignorar em todos os apps até reiniciar o Lineright"))
            .overlay(focusRing(.ignore))
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: Theme.Space.large) {
            languageButtons
            if keyboard {
                HStack(spacing: Theme.Space.medium) {
                    KeyHint(key: "Tab", label: L("Next", "Avançar"))
                    KeyHint(key: "↩", label: L("Choose", "Escolher"))
                    KeyHint(key: "esc", label: L("Close", "Fechar"))
                }
            }
        }
    }

    private var languageButtons: some View {
        HStack(spacing: Theme.Space.medium) {
            ForEach(KeyboardMode.languages, id: \.self) { lang in
                let selected = content.selection == lang
                Button(lang?.shortCode ?? "Auto") { onLanguage(lang) }
                    .buttonStyle(LanguageButtonStyle(selected: selected))
                    .disabled(selected)
                    .accessibilityLabel(content.label(.language(lang)))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .help(content.label(.language(lang)))
                    .overlay(focusRing(.language(lang), radius: Theme.Radius.inner))
            }
        }
        .fixedSize()
    }

    private func focusRing(_ action: KeyboardMode.Action, radius: CGFloat = Theme.Radius.control) -> some View {
        FocusRing(visible: focus.action == action, radius: radius)
    }
}

/// "↩ Accept" hint shown in keyboard mode (review M5).
private struct KeyHint: View {
    let key: String
    let label: String
    var body: some View {
        HStack(spacing: 3) {
            Text(key)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 4)
                .background(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color(.controlLine), lineWidth: 0.5))
            Text(label).font(.caption)
        }
        .foregroundStyle(Color(.muted))
    }
}
