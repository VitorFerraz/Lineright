import LinerightCore
import SwiftUI

// Pieces shared by the correction card and the review panel (../DESIGN.md, "Components").

/// The sentence with the fix in place. Without surrounding words: "old → new".
struct ChangeText: View {
    let original: String?
    let fix: String
    let context: SentenceContext?
    /// Plays the arrow's nudge whenever it changes.
    var nudge = 0
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if let context {
            marked(Text("\(Text(verbatim: context.before))\(change)\(Text(verbatim: context.after))"))
                .accessibilityLabel(fix.isEmpty ? PopupCopy.change(from: original, to: "") : context.before + fix + context.after)
        } else if let original, !original.isEmpty {
            FlowLayout(spacing: Theme.Space.medium) {
                Text(verbatim: original).strikethrough().foregroundStyle(Color(.muted)).font(.title3)
                IconView(.arrowRight, trigger: nudge).foregroundStyle(Color(.action)).frame(height: 20)
                if fix.isEmpty {
                    Text(L("Remove", "Remover")).font(.title3.weight(.semibold))
                } else {
                    Text(marking: fix, contrast: contrast == .increased).markedPhrase(contrast: contrast == .increased)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(PopupCopy.change(from: original, to: fix))
        } else {
            marked(change)
        }
    }

    /// The corrected words, or the words to delete struck out.
    private var change: Text {
        guard !fix.isEmpty else {
            return Text(verbatim: original ?? PopupCopy.change(from: nil, to: "")).strikethrough().foregroundStyle(Color(.muted))
        }
        return Text(marking: fix, contrast: contrast == .increased)
    }

    private func marked(_ text: Text) -> some View { text.markedPhrase(contrast: contrast == .increased) }
}

extension Text {
    /// Corrected words: emerald on a highlight, or underlined under Increase Contrast.
    /// Show it through `markedPhrase`, which draws the highlight.
    init(marking words: String, contrast: Bool) {
        var styled = AttributedString(words)
        styled.foregroundColor = Color(.fixedFg)
        if contrast {
            styled.underlineStyle = .single
        } else if #unavailable(macOS 15) {
            styled.backgroundColor = Color(.fixedBg)
        }
        let text = Text(styled).fontWeight(.semibold)
        if #available(macOS 15, *) { self = text.customAttribute(FixMark()) } else { self = text }
    }

    @ViewBuilder func markedPhrase(contrast: Bool) -> some View {
        let phrase = font(.title3).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
        if #available(macOS 15, *), !contrast {
            phrase.textRenderer(FixRenderer())
        } else {
            phrase
        }
    }
}

@available(macOS 15, *)
struct FixMark: TextAttribute {}

/// Draws the rounded highlight behind corrected words: one shape per stretch and line.
@available(macOS 15, *)
struct FixRenderer: TextRenderer {
    /// Room for the highlight at the edges of the text.
    var displayPadding: EdgeInsets { EdgeInsets(top: 2, leading: 3, bottom: 2, trailing: 3) }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            var box: CGRect?
            func fill() {
                guard let area = box?.insetBy(dx: -2, dy: -1) else { return }
                context.fill(Path(roundedRect: area, cornerRadius: Theme.Radius.mark), with: .color(Color(.fixedBg)))
                box = nil
            }
            for run in line {
                guard run[FixMark.self] != nil else { fill(); continue }
                let rect = run.typographicBounds.rect
                box = box?.union(rect) ?? rect
            }
            fill()
            context.draw(line)
        }
    }
}

/// The app's buttons on `surfaceCard`: one `action`, outlined alternatives, quiet text for the rest.
/// `actionSoft` is the same action where another row has the filled one.
struct CardButtonStyle: ButtonStyle {
    enum Role { case action, actionSoft, secondary, danger, quiet }
    static let quietPadding: CGFloat = 8
    let role: Role
    /// The chosen one of several `secondary` buttons.
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
        Face(role: role, selected: selected, label: configuration.label, pressed: configuration.isPressed)
    }

    private struct Face<L: View>: View {
        let role: Role
        let selected: Bool
        let label: L
        let pressed: Bool
        @State private var hovering = false
        @Environment(\.colorSchemeContrast) private var contrast
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        private var active: Bool { hovering || pressed }

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
            label
                .font(role == .quiet ? .body : .headline)
                .foregroundStyle(foreground)
                .padding(.horizontal, role == .quiet ? CardButtonStyle.quietPadding : 14)
                .frame(minHeight: Theme.controlHeight)
                .background(fill, in: shape)
                .overlay { if let outline { shape.strokeBorder(Color(outline), lineWidth: selected ? 2 : 1) } }
                .animation(reduceMotion ? nil : .easeInOut(duration: Theme.Motion.select), value: role)
                .contentShape(shape)
                .contentShape(.focusEffect, shape)
                .onHover { hovering = $0 }
        }

        private var foreground: Color {
            switch role {
            case .action: return Color(.onAction)
            case .actionSoft: return Color(.fixedFg)
            case .secondary: return Color(.ink)
            case .danger: return Color(.spelling)
            case .quiet: return Color(active ? .ink : .muted)
            }
        }

        private var outline: Palette? {
            switch role {
            case .secondary, .danger: return selected ? .brandMark : active ? .ink : .controlLine
            // The soft fill is gone under Increase Contrast.
            case .actionSoft: return active || contrast == .increased ? .action : nil
            case .action, .quiet: return nil
            }
        }

        private var fill: Color {
            switch role {
            case .action: return Color(active ? .actionHover : .action)
            case .actionSoft: return Color(.fixedBg)
            case .secondary, .danger: return Color(.surfaceCard)
            case .quiet: return active ? Color(.line).opacity(0.5) : .clear
            }
        }
    }
}

/// A button whose icon plays once on click, or also on hover.
struct IconButton: View {
    let title: String
    let icon: Icon
    var playsOnHover = false
    let action: () -> Void
    @State private var plays = 0

    var body: some View {
        Button {
            plays += 1
            action()
        } label: {
            HStack(spacing: 5) {
                IconView(icon, trigger: plays)
                Text(title)
            }
        }
        .onHover { if $0 && playsOnHover { plays += 1 } }
    }
}

/// Emerald bar on a neutral track. Outlined under Increase Contrast.
struct BarProgressStyle: ProgressViewStyle {
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        let outlined = contrast == .increased
        Capsule(style: .circular)
            .fill(outlined ? .clear : Color(.line))
            .overlay {
                GeometryReader { area in
                    Rectangle().fill(Color(.action))
                        .frame(width: area.size.width * min(max(configuration.fractionCompleted ?? 0, 0), 1))
                }
                .clipShape(Capsule(style: .circular))
            }
            .overlay { if outlined { Capsule(style: .circular).strokeBorder(Color(.controlLine), lineWidth: 1) } }
            .frame(height: outlined ? 8 : 6)
    }
}

/// A row or block on `surfaceCard`, for the panel and the windows.
struct RowSurface: ViewModifier {
    var outline: Palette?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.outer, style: .continuous)
        content
            .padding(Theme.Space.large).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.surfaceCard), in: shape)
            .overlay(shape.strokeBorder(Color(outline ?? .line), lineWidth: outline == nil ? 1 : 2))
    }
}

/// Small neutral choice. The selected language is bold and outlined, so it doesn't rest on colour alone.
struct LanguageButtonStyle: ButtonStyle {
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.inner, style: .continuous)
        configuration.label
            .font(selected ? .subheadline.weight(.semibold) : .subheadline)
            .foregroundStyle(Color(selected ? .onSelected : .ink))
            .padding(.horizontal, 10)
            .frame(minHeight: Theme.minHitHeight)
            .background(selected ? Color(.selected) : Color(.ink).opacity(configuration.isPressed ? 0.12 : 0), in: shape)
            .overlay { shape.strokeBorder(Color(selected ? .brandMark : .controlLine), lineWidth: selected ? 1.5 : 1) }
            .contentShape(shape)
    }
}

/// Tabs and Close on the header.
struct HeaderButtonStyle: ButtonStyle {
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        Face(selected: selected, label: configuration.label, pressed: configuration.isPressed)
    }

    private struct Face<L: View>: View {
        let selected: Bool
        let label: L
        let pressed: Bool
        @State private var hovering = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
            label
                .font(selected ? .headline : .body)
                .foregroundStyle(Color(selected ? .onSelected : .ink))
                .frame(minHeight: Theme.controlHeight)
                .background(selected ? Color(.selected) : Color(.ink).opacity(hovering || pressed ? 0.08 : 0), in: shape)
                .contentShape(shape)
                .onHover { hovering = $0 }
        }
    }
}

/// Filter by kind (nil: all). The selected one is outlined; under Increase Contrast, where all are outlined, filled.
struct ChipStyle: ButtonStyle {
    let kind: IssueKind?
    let selected: Bool
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let shape = Capsule(style: .circular)
        let color = Color(kind?.token ?? .brandMark)
        let filled = selected && contrast == .increased
        configuration.label
            .font(.headline)
            .foregroundStyle(filled ? Color(.surfaceCard) : color)
            .padding(.horizontal, 11)
            .frame(minHeight: Theme.controlHeight)
            .background(filled ? color : Color(kind?.tintToken ?? .surfaceCard), in: shape)
            .overlay { shape.strokeBorder(color, lineWidth: 1.5).opacity(selected || contrast == .increased ? 1 : 0) }
            .animation(reduceMotion ? nil : .easeInOut(duration: Theme.Motion.select), value: selected)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(shape)
    }
}

/// Solid 2 pt ring, 2 pt away from the control.
struct FocusRing: View {
    let visible: Bool
    var radius: CGFloat = Theme.Radius.control

    var body: some View {
        if visible {
            RoundedRectangle(cornerRadius: radius + 4, style: .continuous)
                .strokeBorder(Color(.focus), lineWidth: 2)
                .padding(-4)
                .allowsHitTesting(false)
        }
    }
}

/// The kind's name with the same colour and pattern as its underline.
struct KindLabel: View {
    let kind: IssueKind

    var body: some View {
        HStack(spacing: Theme.Space.small + 2) {
            MiniBar(kind: kind)
                .frame(width: 16, height: 8)
                .accessibilityHidden(true)
            Text(PopupCopy.category(kind))
                .font(.headline)
                .foregroundStyle(Color(kind.token))
        }
    }
}

/// A short bar in the kind's colour and pattern (solid, dashed, dotted), like the underline.
private struct MiniBar: View {
    let kind: IssueKind
    var body: some View {
        Canvas { ctx, size in
            let w = Theme.Underline.width
            let y = size.height / 2
            var p = Path()
            p.move(to: CGPoint(x: w / 2, y: y))
            p.addLine(to: CGPoint(x: size.width - w / 2, y: y))
            let dash = Theme.Underline.dashPattern(kind, width: w)?.map { CGFloat($0.doubleValue) } ?? []
            ctx.stroke(p, with: .color(Theme.swiftColor(kind)), style: StrokeStyle(lineWidth: w, lineCap: .round, dash: dash))
        }
    }
}

/// Wraps children left to right by available width. A child wider than the row takes its own row
/// (re-measured at the full width so text wraps).
struct FlowLayout: Layout {
    var spacing: CGFloat

    private func sizes(_ subviews: Subviews, width: CGFloat) -> [CGSize] {
        subviews.map { sv in
            var size = sv.sizeThatFits(.unspecified)
            if size.width > width { size = sv.sizeThatFits(ProposedViewSize(width: width, height: nil)); size.width = min(size.width, width) }
            return size
        }
    }

    private func place(_ subviews: Subviews, width: CGFloat) -> (frames: [CGRect], size: CGSize) {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxX: CGFloat = 0
        for size in sizes(subviews, width: width) {
            if x > 0, x + size.width > width { x = 0; y += rowH + spacing; rowH = 0 }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            rowH = max(rowH, size.height)
            maxX = max(maxX, x - spacing)
        }
        return (frames, CGSize(width: maxX, height: y + rowH))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        place(subviews, width: proposal.width ?? 10_000).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (frames, _) = place(subviews, width: bounds.width)
        for (sv, f) in zip(subviews, frames) {
            sv.place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY), proposal: ProposedViewSize(f.size))
        }
    }
}

// MARK: - Downloads

func fileSize(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

/// A download with its bar and Cancel, or (`bytes` nil) a step that can't be measured.
struct DownloadProgress: View {
    let operation: String
    let bytes: Int64?
    let total: Int64
    let cancel: () -> Void

    var body: some View {
        if let bytes {
            VStack(alignment: .leading, spacing: Theme.Space.medium) {
                ProgressView(value: Double(bytes), total: Double(max(total, bytes)))
                    .progressViewStyle(BarProgressStyle())
                    .accessibilityLabel(operation)
                HStack {
                    Text("\(operation) · \(fileSize(bytes)) \(L("of", "de")) \(fileSize(total))")
                        .font(.callout).monospacedDigit().foregroundStyle(Color(.muted))
                    Spacer()
                    Button(L("Cancel", "Cancelar"), action: cancel).buttonStyle(CardButtonStyle(role: .secondary))
                }
            }
        } else {
            HStack(spacing: Theme.Space.medium) {
                IconView(.scanText, size: 24, accent: .brandMark, waiting: true)
                Text(operation)
            }
        }
    }
}

struct DownloadProblem: View {
    let text: String
    let retry: (() -> Void)?

    var body: some View {
        HStack(spacing: Theme.Space.large) {
            HStack(alignment: .top, spacing: Theme.Space.small + 2) {
                IconView(.triangleExclamationPoint, playsOnAppear: true)
                Text(text).fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Color(.spelling))
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if let retry {
                Button(L("Retry", "Tentar novamente"), action: retry).buttonStyle(CardButtonStyle(role: .secondary)).fixedSize()
            }
        }
    }
}
