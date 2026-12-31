import Foundation

/// AX and LanguageTool both use UTF-16. Keep literal bytes from the original, not the model.
public struct ProtectedText {
    private static let literals = try! NSRegularExpression(pattern: [
        #"```[\s\S]*?(?:```|\z)|`[^`\r\n]+`"#,
        #"(?i)(?:[a-z][a-z0-9+.-]*://|www\.)[^\s<>]+"#,
        // Spaces in a filesystem path may be raw, shell-escaped or Markdown-escaped.
        // When the end is ambiguous, protecting the rest of the line beats renaming a file.
        #"(?<![\p{L}\p{N}])(?:\*{0,2}~\*{0,2}\h+\*{0,2}[➜→$>]\*{0,2}\h+)?\*{0,2}(?:[~.]{0,2}/|[a-zA-Z]:\\|\\\\)(?=\S)[^\r\n]*"#,
        #"(?i)(?:[\p{L}\p{N}._%+-]+@)?(?:[\p{L}\p{N}_-]+\.)+[\p{L}]{2,}(?:[/?#][^\s<>]*)?"#,
        #"\b\d{1,4}/\d{1,2}(?:/\d{1,4})?(?=[.,;:!?]?(?:\s|\z))"#,
        #"(?<!\w)(?:[\w.-]+/)+[^\s<>]+"#,
        #"[@#][\w.-]+|\b\w+_\w+\b|\b\w*[a-z][A-Z]\w*\b"#,
        #"(?:R?\$\h*)?\d+(?:[.,:/-]\d+)*%?"#,
    ].map { "(?:\($0))" }.joined(separator: "|"))

    public let text: String
    public let ranges: [NSRange]
    private let words: [String]
    public init(_ text: String, words: [String] = []) {
        self.text = text
        self.words = words
        let all = NSRange(location: 0, length: text.utf16.count)
        var found = Self.literals.matches(in: text, range: all).map(\.range)
        if !words.isEmpty {
            let set = Set(words.map { $0.lowercased() })
            text.enumerateSubstrings(in: text.startIndex..., options: .byWords) { word, range, _, _ in
                if let word, set.contains(word.lowercased()) { found.append(NSRange(range, in: text)) }
            }
        }
        for index in text.indices where text[index].unicodeScalars.contains(where: { $0.properties.isEmojiPresentation || $0.value == 0xfe0f }) {
            found.append(NSRange(index...index, in: text))
        }
        var merged = [NSRange]()
        for range in found.sorted(by: { $0.location < $1.location }) {
            if let last = merged.last, NSMaxRange(last) >= range.location {
                merged[merged.count - 1] = NSUnionRange(last, range)
            } else { merged.append(range) }
        }
        ranges = merged
    }

    public func allows(_ range: NSRange) -> Bool {
        !ranges.contains { NSIntersectionRange($0, range).length > 0 ||
            (range.length == 0 && NSLocationInRange(range.location, $0)) }
    }

    private func replacing(_ substitution: (Int) -> String) -> String {
        let result = NSMutableString(string: text)
        for i in ranges.indices.reversed() { result.replaceCharacters(in: ranges[i], with: substitution(i)) }
        return result as String
    }

    public var prose: String { replacing { _ in " " } }
    public var masked: String { replacing { "[[MG\($0)]]" } }

    public func preserves(_ candidate: String) -> Bool {
        let other = ProtectedText(candidate, words: words)
        guard ranges.count == other.ranges.count else { return false }
        return zip(ranges, other.ranges).allSatisfy {
            (text as NSString).substring(with: $0).utf8.elementsEqual(
                (candidate as NSString).substring(with: $1).utf8)
        }
    }

    public func restore(_ output: String) -> String? {
        guard !text.contains("[[MG") else { return nil }
        var remaining = output[...]
        var result = ""
        for (i, range) in ranges.enumerated() {
            guard let token = remaining.range(of: "[[MG\(i)]]"),
                  !remaining[..<token.lowerBound].contains("[[MG") else { return nil }
            result += remaining[..<token.lowerBound] + (text as NSString).substring(with: range)
            remaining = remaining[token.upperBound...]
        }
        guard !remaining.contains("[[MG") else { return nil }
        result += remaining
        return preserves(result) ? result : nil
    }
}
