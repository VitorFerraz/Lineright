import Foundation

/// Pure logic for the keyboard popup (Ctrl+Option+G): which issue the caret is on, the
/// VoiceOver announcement, and moving the focused suggestion.
public enum KeyboardMode {
    public enum Action: Equatable {
        case replace(Int), ignore, learn, language(CheckLanguage?)
    }

    public static let languages: [CheckLanguage?] = [nil, .portuguese, .english]

    /// Same reading order as the card. The selected language is informational only.
    public static func actions(replacements: [String], kind: IssueKind, original: String?,
                               selectedLanguage: CheckLanguage?) -> [Action] {
        var actions = replacements.indices.map(Action.replace)
        actions.append(.ignore)
        if kind == .spelling, let word = original, (1...64).contains(word.count),
           word.allSatisfy({ $0.isLetter || $0.isNumber }) {
            actions.append(.learn)
        }
        actions += languages.filter { $0 != selectedLanguage }.map(Action.language)
        return actions
    }

    /// Index of the issue under the caret, else the nearest one that ends before it, else nil.
    /// "Under" includes the caret right after the last character (the word just typed). When
    /// several issues hold the caret, the one that starts first wins. Offsets are value space.
    public static func issueIndex(atCaret caret: Int, ranges: [NSRange]) -> Int? {
        var under: Int?
        var before: Int?
        for (i, r) in ranges.enumerated() {
            let end = r.location + r.length
            if r.location <= caret, caret <= end {
                if under.map({ r.location < ranges[$0].location }) ?? true { under = i }
            } else if end <= caret {
                if before.map({ end > ranges[$0].location + ranges[$0].length }) ?? true { before = i }
            }
        }
        return under ?? before
    }

    /// e.g. "Spelling: Teh. Suggestion: The" or "Grammar: has. No suggested fix."
    public static func announcement(kind: IssueKind, matched: String?, replacements: [String]) -> String {
        var s = PopupCopy.category(kind)
        if let matched, !matched.isEmpty { s += ": \(matched)." } else { s += "." }
        if let first = replacements.first {
            s += first.isEmpty ? L(" Suggestion: remove it", " Sugestão: remover")
                               : L(" Suggestion: \(first)", " Sugestão: \(first)")
        } else {
            s += L(" No suggested fix.", " Nenhuma correção sugerida.")
        }
        return s
    }

    /// Next focus index among `count` items, wrapping. `forward` false moves back.
    public static func move(_ index: Int, count: Int, forward: Bool) -> Int {
        guard count > 0 else { return 0 }
        return ((index + (forward ? 1 : -1)) % count + count) % count
    }
}
