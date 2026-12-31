import Foundation

/// The words around an issue, so the card can show the fix in place ("Toda regra tem uma exceção.").
public struct SentenceContext: Equatable, Sendable {
    public let before: String
    public let after: String

    /// Stays inside the issue's paragraph and sentence, and keeps at most `words` words on each side
    /// ("…" marks a cut). nil when the range is out of bounds or nothing surrounds the issue.
    public init?(around range: NSRange, in text: String, words: Int = 6) {
        let ns = text as NSString
        guard range.location >= 0, range.length >= 0, NSMaxRange(range) <= ns.length else { return nil }
        let start = ns.paragraphRange(for: NSRange(location: range.location, length: 0)).location
        let tail = ns.substring(from: NSMaxRange(range))
        var before = ns.substring(with: NSRange(location: start, length: range.location - start))
        var after = String(tail.prefix { !$0.isNewline })

        // A sentence ends at . ! ? or … (plus closing quotes) followed by a space.
        if let end = before.matches(of: #/[.!?…]["”’»)\]]*\s+/#).last { before = String(before[end.range.upperBound...]) }
        if let end = after.firstMatch(of: #/[.!?…]["”’»)\]]*(?=\s|$)/#) { after = String(after[..<end.range.upperBound]) }

        let left = before.matches(of: #/\S+/#)
        if left.count > words { before = "…" + before[left[left.count - words].range.lowerBound...] }
        let right = after.matches(of: #/\S+/#)
        if right.count > words { after = after[..<right[words - 1].range.upperBound] + "…" }

        before = String(before.drop(while: \.isWhitespace))
        while after.last?.isWhitespace == true { after.removeLast() }
        // Punctuation alone ("exceção.") is no context worth a sentence.
        guard (before + after).contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
        self.before = before
        self.after = after
    }
}
