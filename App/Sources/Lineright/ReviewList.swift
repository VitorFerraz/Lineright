import LinerightCore
import SwiftUI

enum ReviewStatus {
    case checking, partial, unavailable, complete, tooLong

    var title: String {
        switch self {
        case .checking: return L("Checking…", "Verificando…")
        case .partial: return L("Only part of the text was checked.", "Apenas parte do texto foi verificada.")
        case .unavailable: return L("The checker isn’t running. Open Set Up Lineright in the menu bar.", "O corretor não está em execução. Abra Configurar Lineright na barra de menus.")
        case .complete: return L("Check complete", "Verificação concluída")
        case .tooLong: return L("Text exceeds the 20,000-unit limit.", "O texto excede o limite de 20.000 unidades.")
        }
    }

    var icon: Icon {
        switch self {
        case .checking: return .scanText
        case .partial: return .triangleExclamationPoint
        case .unavailable: return .unplug
        case .complete: return .listChecks
        case .tooLong: return .ruler
        }
    }
}

private extension IssueKind {
    var reviewTitle: String { PopupCopy.category(self) }

    var icon: Icon {
        switch self {
        case .spelling: return .spellCheck
        case .grammar: return .wholeWord
        case .style: return .feather
        }
    }
}

struct ReviewRow: Identifiable {
    enum Action { case accept, ignore, learn, reason }
    let id = UUID()
    let match: Match
    let word: String
    let suggestion: String?

    init?(match: Match, text: String) {
        guard let word = match.matchedText(in: text) else { return nil }
        self.match = match
        self.word = word
        suggestion = match.replacements.first.map { $0.isEmpty ? L("Remove", "Remover") : $0 }
    }

    var summary: String {
        [match.kind.reviewTitle, word, suggestion].compactMap { $0 }.joined(separator: " · ")
    }

    var controls: [ReviewControl] {
        var actions: [Action] = suggestion == nil ? [] : [.accept]
        actions.append(.ignore)
        if match.kind == .spelling, !word.isEmpty, word.count <= 64,
           word.allSatisfy({ $0.isLetter || $0.isNumber }) { actions.append(.learn) }
        if !match.message.isEmpty { actions.append(.reason) }
        return actions.map { .row(id, $0) }
    }
}

enum ReviewControl: Hashable {
    case review, rewrite, close, copy, replace
    case language(CheckLanguage?), filter(IssueKind?), mode(WritingMode), row(UUID, ReviewRow.Action)

    /// nil: the button shows its title only.
    func icon(selected: Bool) -> Icon? {
        switch self {
        case .review: return .listChecks
        case .rewrite: return .penLine
        case .close: return .x
        case .copy: return .copy
        case .replace: return .textCursorInput
        case .language: return nil
        case .filter(let kind): return kind?.icon ?? (selected ? .check : nil)
        case .mode: return selected ? .check : nil
        case .row(_, .learn): return .bookPlus
        case .row(_, .reason): return .circleQuestionMark
        case .row: return nil
        }
    }

    /// The rest play when they become selected or are clicked.
    var playsOnHover: Bool {
        switch self {
        case .close, .row(_, .reason): return true
        default: return false
        }
    }

    var title: String {
        switch self {
        case .review: return L("Suggestions", "Sugestões")
        case .rewrite: return L("Rewrite", "Reescrever")
        case .close: return L("Close", "Fechar")
        case .copy: return L("Copy", "Copiar")
        case .replace: return L("Replace text", "Substituir texto")
        case .language(let language): return language?.rawValue.uppercased() ?? "Auto"
        case .filter(let kind): return kind?.reviewTitle ?? L("All", "Todas")
        case .mode(let mode):
            switch mode {
            case .grammar: return L("Fix grammar", "Corrigir gramática")
            case .natural: return L("Natural", "Natural")
            case .professional: return L("Professional", "Profissional")
            case .concise: return L("Concise", "Conciso")
            case .friendly: return L("Friendly", "Amigável")
            }
        case .row(_, let action):
            switch action {
            case .accept: return L("Accept", "Aceitar")
            case .ignore: return L("Ignore", "Ignorar")
            case .learn: return L("Add to Dictionary", "Adicionar ao dicionário")
            case .reason: return L("Why?", "Por quê?")
            }
        }
    }
}

struct ReviewBadge: View {
    @ObservedObject var model: ReviewPanel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let count = model.rows.count
        let counted = model.status == .complete || model.status == .partial
        let label = L("Suggestions", "Sugestões") + (counted ? ": \(count)" : "") + ". " + model.status.title
        Button { model.open() } label: {
            HStack(spacing: 6) {
                IconView(model.status.icon, waiting: model.status == .checking, playsOnAppear: true)
                    .id(model.status)
                if counted {
                    Text(verbatim: String(count)).monospacedDigit()
                        .contentTransition(.numericText())
                        .animation(reduceMotion ? nil : .easeOut(duration: Theme.Motion.enter), value: count)
                }
            }
            .font(.headline).minimumScaleFactor(0.7)
            .foregroundStyle(Color(.onBrand))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.brand), in: Capsule(style: .circular))
            .overlay {
                // Sapphire on a dark page needs an edge. In light mode the window shadow gives it.
                if contrast == .increased { Capsule(style: .circular).strokeBorder(Color(.onBrand), lineWidth: 1) }
                else if scheme == .dark { Capsule(style: .circular).strokeBorder(Color(.controlLine), lineWidth: 1) }
            }
            .contentShape(Capsule(style: .circular))
        }
        .buttonStyle(.plain).accessibilityLabel(label).help("\(label) (Control-Option-R)")
    }
}

struct ReviewList: View {
    @ObservedObject var model: ReviewPanel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    private var counted: Bool { model.status == .partial || model.status == .complete }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.glass, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            header
            if model.rewriting { rewriting } else { reviewing }
        }
        .foregroundStyle(Color(.ink))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(.surfacePanel))
        .clipShape(shape)
        .overlay {
            if contrast == .increased { shape.strokeBorder(Color(.controlLine), lineWidth: 1) }
            else if scheme == .dark { shape.strokeBorder(Color(.line), lineWidth: 1) }
        }
    }

    // MARK: header

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: Theme.Space.small) {
                button(.review, selected: !model.rewriting)
                button(.rewrite, selected: model.rewriting)
                Spacer()
                button(.close)
            }
            HStack(spacing: Theme.Space.large) {
                Group { if model.rewriting { place } else { summary } }
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                HStack(spacing: Theme.Space.medium) {
                    ForEach(model.languageControls, id: \.self) { button($0, selected: selected($0)) }
                }.fixedSize()
            }
        }
        .padding(EdgeInsets(top: 12, leading: 16, bottom: 14, trailing: 16))
        .background(Color(.header))
        .overlay(alignment: .bottom) { Rectangle().fill(Color(.line)).frame(height: 1) }
    }

    @ViewBuilder private var summary: some View {
        let count = model.rows.count
        if counted {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.medium) {
                Text(verbatim: String(count)).font(.system(size: 28, weight: .bold)).monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : .easeOut(duration: Theme.Motion.enter), value: count)
                Text(count == 1 ? L("suggestion in this text", "sugestão neste texto")
                                : L("suggestions in this text", "sugestões neste texto"))
                    .foregroundStyle(Color(.muted))
            }
            .accessibilityElement(children: .combine)
        } else {
            HStack(spacing: Theme.Space.medium) {
                IconView(model.status.icon, size: 24, waiting: model.status == .checking, playsOnAppear: true)
                    .id(model.status)
                Text(model.status.title).font(.headline)
            }
        }
    }

    private var place: some View {
        let language = model.language.map { ($0 == .english ? L("English", "Inglês") : L("Portuguese", "Português")) + " · " }
        return Text(model.modelEnabled ? (language ?? "") + L("On this Mac", "Neste Mac") : L("Optional local AI", "IA local opcional"))
            .foregroundStyle(Color(.muted))
    }

    // MARK: suggestions

    @ViewBuilder private var reviewing: some View {
        VStack(alignment: .leading, spacing: Theme.Space.large) {
            buttons(model.bodyControls)
            if model.status == .partial { notice(model.status.title, icon: .triangleExclamationPoint, accent: .grammar) }
        }
        .padding(EdgeInsets(top: 12, leading: 16, bottom: 0, trailing: 16))
        suggestions
    }

    private var suggestions: some View {
        let rows = model.visibleRows
        return ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.Space.large) {
                    if rows.isEmpty && model.status == .complete {
                        notice(L("No suggestions here.", "Nenhuma sugestão aqui."), icon: .circleCheck, accent: .action)
                    }
                    ForEach(rows) { row in
                        SuggestionRow(row: row, active: model.activeRow == row.id, explained: model.detail == row.id) {
                            buttons(row.controls, spacing: Theme.Space.small)
                        }
                        .id(row.id).onHover { inside in
                            if inside { model.select(row.id) }
                            else if model.activeRow == row.id { model.select(nil) }
                        }
                    }
                }.padding(EdgeInsets(top: 12, leading: 16, bottom: 16, trailing: 16))
            }
            .onChange(of: model.focus) { _, control in
                if case .row(let id, _) = control { reader.scrollTo(id) }
            }
            .onChange(of: model.rows.first?.id) { _, _ in
                if let id = model.activeRow { reader.scrollTo(id) }
            }
        }
    }

    // MARK: rewrite

    @ViewBuilder private var rewriting: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.large) {
                    if !model.bodyControls.isEmpty { buttons(model.bodyControls) }
                    rewrite
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(EdgeInsets(top: 12, leading: 16, bottom: 16, trailing: 16))
            }
            .onChange(of: model.focus) { _, value in
                if let value, case .mode = value { reader.scrollTo(value, anchor: .top) }
            }
        }
        if !model.resultControls.isEmpty {
            Rectangle().fill(Color(.line)).frame(height: 1)
            buttons(model.resultControls).padding(EdgeInsets(top: 12, leading: 16, bottom: 16, trailing: 16))
        }
    }

    @ViewBuilder private var rewrite: some View {
        if !model.modelEnabled {
            notice(L("Install a model from Lineright → AI Models to rewrite on this Mac. Suggestions work without it.",
                     "Instale um modelo em Lineright → Modelos de IA para reescrever neste Mac. As sugestões funcionam sem ele."),
                   icon: .penLine, accent: .brandMark)
        } else {
            if !model.original.isEmpty {
                passage("Original", color: .muted) {
                    Text(model.comparison?.before ?? AttributedString(model.original)).font(.title3).lineSpacing(4)
                }
            }
            if let comparison = model.comparison {
                passage(L("Suggestion", "Sugestão"), color: .ink) {
                    comparison.after(contrast: contrast == .increased).markedPhrase(contrast: contrast == .increased)
                }
                if !model.canReplace && model.message.isEmpty {
                    Text(L("Copy only: replacing could change formatting.", "Apenas copiar: substituir pode alterar a formatação."))
                        .font(.callout).foregroundStyle(Color(.muted))
                }
            }
            if !model.suffix.isEmpty {
                HStack(spacing: Theme.Space.small + 2) {
                    IconView(.lock, playsOnAppear: true)
                    Text(model.suffix.trimmingCharacters(in: .whitespacesAndNewlines)).font(.callout.monospaced())
                }
                .foregroundStyle(Color(.muted))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L("Unchanged: ", "Sem alteração: ") + model.suffix)
            }
            if model.busy { notice(L("Reviewing…", "Revisando…"), icon: .scanText, accent: .brandMark, waiting: true) }
            if !model.message.isEmpty { Text(model.message).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private func passage(_ title: String, color: Palette, @ViewBuilder text: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.medium) {
            Text(title).font(.headline).foregroundStyle(Color(color))
            text().fixedSize(horizontal: false, vertical: true)
        }
        .modifier(RowSurface())
    }

    private func notice(_ text: String, icon: Icon, accent: Palette, waiting: Bool = false) -> some View {
        HStack(alignment: .top, spacing: Theme.Space.medium) {
            IconView(icon, size: 24, accent: accent, waiting: waiting, playsOnAppear: true)
            Text(text).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: buttons

    private func buttons(_ controls: [ReviewControl], spacing: CGFloat = 6) -> some View {
        FlowLayout(spacing: spacing) {
            ForEach(controls, id: \.self) { control in
                button(control, selected: selected(control)).id(control)
            }
        }
    }

    private func selected(_ control: ReviewControl) -> Bool {
        switch control {
        case .filter(let kind): return model.filter == kind
        case .mode(let mode): return model.mode == mode
        case .language(let value): return model.overrideLanguage == value
        case .row(let id, .reason): return model.detail == id
        default: return false
        }
    }

    @ViewBuilder private func button(_ control: ReviewControl, selected: Bool = false) -> some View {
        let face = ControlButton(control: control, selected: selected) { model.perform(control) }
        let focused = model.focus == control
        switch control {
        case .review, .rewrite, .close:
            face.buttonStyle(HeaderButtonStyle(selected: selected))
                .overlay(FocusRing(visible: focused))
        case .language:
            face.buttonStyle(LanguageButtonStyle(selected: selected))
                .overlay(FocusRing(visible: focused, radius: Theme.Radius.inner))
        case .filter(let kind):
            face.buttonStyle(ChipStyle(kind: kind, selected: selected))
                .overlay(FocusRing(visible: focused, radius: Theme.controlHeight / 2))
        case .row(let id, .accept):
            face.buttonStyle(CardButtonStyle(role: model.activeRow == id ? .action : .actionSoft)).overlay(FocusRing(visible: focused))
        case .replace:
            face.buttonStyle(CardButtonStyle(role: .action)).overlay(FocusRing(visible: focused))
        case .copy, .mode:
            face.buttonStyle(CardButtonStyle(role: .secondary, selected: selected)).overlay(FocusRing(visible: focused))
        case .row:
            face.buttonStyle(CardButtonStyle(role: .quiet)).overlay(FocusRing(visible: focused))
        }
    }
}

/// A control's button with its icon, which plays once when the control is clicked, selected or, for a few, hovered.
private struct ControlButton: View {
    let control: ReviewControl
    let selected: Bool
    let action: () -> Void
    @State private var plays = 0

    var body: some View {
        Button {
            plays += 1
            action()
        } label: {
            HStack(spacing: 5) {
                if let icon = control.icon(selected: selected) { IconView(icon, trigger: plays) }
                if control != .close { Text(visibleTitle) }
            }
            .padding(.horizontal, headerPadding)
        }
        .accessibilityLabel(control.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(control == .close ? control.title : "")
        .onHover { if $0 && control.playsOnHover { plays += 1 } }
    }

    /// Languages are short on screen, as on the card. VoiceOver keeps the full title.
    private var visibleTitle: String {
        if case .language(let language?) = control { return language.shortCode }
        return control.title
    }

    /// The header style leaves the padding to its content: Close is square.
    private var headerPadding: CGFloat {
        switch control {
        case .review, .rewrite: return 12
        case .close: return 6
        default: return 0
        }
    }
}

/// One suggestion. The active one has a soft outline in its kind's colour and the filled Accept.
private struct SuggestionRow<Buttons: View>: View {
    let row: ReviewRow
    let active: Bool
    let explained: Bool
    @ViewBuilder let buttons: () -> Buttons
    @State private var nudges = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                KindLabel(kind: row.match.kind)
                Spacer()
                if let language = row.match.language {
                    Text(language.shortCode).font(.subheadline).foregroundStyle(Color(.muted))
                }
            }
            if let fix = row.match.replacements.first {
                ChangeText(original: row.word, fix: fix, context: nil, nudge: nudges)
            } else {
                Text(row.word.isEmpty ? row.match.message : row.word).font(.title3).fixedSize(horizontal: false, vertical: true)
            }
            if explained {
                Text(row.match.message).font(.callout).foregroundStyle(Color(.muted)).fixedSize(horizontal: false, vertical: true)
            }
            // Without a filled button first, the quiet text lines up with the row.
            buttons().padding(.leading, row.suggestion == nil ? -CardButtonStyle.quietPadding : 0)
        }
        .modifier(RowSurface(outline: active ? row.match.kind.frameToken : nil))
        .accessibilityElement(children: .contain)
        .onChange(of: active) { _, now in if now { nudges += 1 } }
    }
}

/// Compute once per validated result. Keep spaces and punctuation so joining is lossless.
struct ReviewDiff {
    /// Removed words are struck out.
    let before: AttributedString
    private var parts: [(text: String, isNew: Bool)] = []

    /// New words are marked as corrected.
    func after(contrast: Bool) -> Text {
        parts.reduce(Text(verbatim: "")) { text, part in
            let next = part.isNew ? Text(marking: part.text, contrast: contrast) : Text(verbatim: part.text)
            return Text("\(text)\(next)")
        }
    }

    init(original: String, suggestion: String) {
        func tokens(_ text: String) -> [String] {
            text.matches(of: #/\w+|\s+|./#).map { String($0.output) }
        }
        let old = tokens(original), new = tokens(suggestion)
        let changes = new.difference(from: old) { $0.utf8.elementsEqual($1.utf8) }
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in changes {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        before = old.enumerated().reduce(into: AttributedString()) { result, item in
            var token = AttributedString(item.element)
            if removed.contains(item.offset) {
                token.strikethroughStyle = .single
                token.foregroundColor = Color(.muted)
            }
            result.append(token)
        }
        for (offset, word) in new.enumerated() {
            // A kept space between two new words belongs to the same highlight.
            let bridges = word.allSatisfy(\.isWhitespace) && inserted.contains(offset - 1) && inserted.contains(offset + 1)
            let isNew = inserted.contains(offset) || bridges
            if parts.last?.isNew == isNew { parts[parts.count - 1].text += word } else { parts.append((word, isNew)) }
        }
    }
}
