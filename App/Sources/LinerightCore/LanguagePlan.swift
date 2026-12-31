import Foundation
import NaturalLanguage

public struct LanguagePlan {
    public struct Block {
        public let range: NSRange
        public let language: CheckLanguage
    }
    public let blocks: [Block]
    public let automatic: Bool
    public let protected: ProtectedText
    public let dominant: CheckLanguage
    private(set) var alternateSpans = [Block]()
    private(set) var acceptedTerms = [NSRange]()

    mutating func recordAlternate(_ range: NSRange, language: CheckLanguage, accepted: Bool = false) {
        alternateSpans.append(Block(range: range, language: language))
        if accepted { acceptedTerms.append(range) }
    }

    public init(_ text: String, override: CheckLanguage? = nil, previous: CheckLanguage? = nil, words: [String] = []) {
        let locked = ProtectedText(text, words: words)
        protected = locked
        automatic = override == nil
        // Keep coordinates in the original UTF-16 space, even for emoji and multi-line literals.
        let masked = NSMutableString(string: text)
        for span in locked.ranges.reversed() {
            masked.replaceCharacters(in: span, with: String(repeating: " ", count: span.length))
        }
        let source = masked as String
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = source
        var parts = [(NSRange, CheckLanguage?)]()
        source.enumerateSubstrings(in: source.startIndex..., options: [.byParagraphs, .substringNotRequired]) { _, paragraph, _, _ in
            tokenizer.enumerateTokens(in: paragraph) { range, _ in
                let clipped = range.clamped(to: paragraph)
                let span = TextUtils.trimmed(NSRange(clipped, in: source), in: source)
                if span.length > 0 {
                    parts.append((span, override ?? LanguageChooser.evidence(masked.substring(with: span))))
                }
                return true
            }
        }
        var result = [Block]()
        var context = override ?? previous ?? parts.compactMap(\.1).first ?? .english
        for (range, detected) in parts {
            context = detected ?? context
            if let last = result.last, last.language == context,
               NSMaxRange(range) - last.range.location <= 2000 {
                result[result.count - 1] = Block(range: NSUnionRange(last.range, range), language: context)
            } else {
                result.append(Block(range: range, language: context))
            }
        }
        blocks = result
        dominant = result.max(by: { $0.range.length < $1.range.length })?.language ?? context
    }

    public func language(in range: NSRange) -> CheckLanguage {
        if let alternate = alternateSpans.first(where: { NSIntersectionRange($0.range, range) == range }) {
            return alternate.language
        }
        return blocks.compactMap { block -> (Int, CheckLanguage)? in
            let overlap = NSIntersectionRange(block.range, range).length
            return overlap > 0 ? (overlap, block.language) : nil
        }.max(by: { $0.0 < $1.0 })?.1 ?? dominant
    }
}
