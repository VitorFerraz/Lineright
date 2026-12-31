import Foundation

/// The words on the suggestion card (pure, so it is tested). The card shows the kind, the change
/// and one explanation line; anything that only repeats the kind is dropped.
public enum PopupCopy {
    public static func category(_ kind: IssueKind) -> String {
        switch kind {
        case .spelling: return L("Spelling", "Ortografia")
        case .grammar: return L("Grammar", "Gramática")
        case .style: return L("Style", "Estilo")
        }
    }

    /// LanguageTool's spelling messages that say nothing beyond "Spelling" (normalised).
    private static let genericMessages: Set<String> = [
        "possible spelling mistake found", "possible spelling mistake",
        "possível erro ortográfico", "possível erro ortográfico encontrado",
        "possível erro de ortografia", "possível erro de ortografia encontrado",
        "encontrado possível erro de ortografia",
    ]

    private static func normalised(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)).lowercased()
    }

    /// The explanation line, or nil when there is nothing to add to the kind label.
    public static func explanation(kind: IssueKind, title: String, message: String) -> String? {
        let m = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if !m.isEmpty { return genericMessages.contains(normalised(m)) ? nil : m }
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || normalised(t).contains(kind.label.lowercased())
            || normalised(t) == category(kind).lowercased() { return nil }
        return t
    }

    /// The prominent button's label: the change itself. `from` is nil when the text is unknown.
    public static func change(from: String?, to: String) -> String {
        if to.isEmpty { return from.map { L("Remove “\($0)”", "Remover “\($0)”") } ?? L("Remove", "Remover") }
        guard let from, !from.isEmpty else { return to }
        return "\(from) → \(to)"
    }
}

public extension CheckLanguage {
    /// Two-letter label for the language button on the card.
    var shortCode: String { self == .english ? "EN" : "PT" }
}
