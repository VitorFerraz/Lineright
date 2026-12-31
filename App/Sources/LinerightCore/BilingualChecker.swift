import Foundation

/// One instance per field. Only raw block responses from the previous generation are reusable.
public actor BilingualChecker {
    public struct Report {
        public let plan: LanguagePlan
        public let matches: [Match]
        public let failures: Int
        public let successes: Int
        public let requests: Int
    }
    private struct Key: Hashable {
        let language: CheckLanguage
        let bytes: Data
    }
    private var cache: [Key: [Match]] = [:]
    private let request: (String, CheckLanguage) async throws -> [Match]

    public init(request: @escaping (String, CheckLanguage) async throws -> [Match]) {
        self.request = request
    }

    public func check(_ text: String, override: CheckLanguage? = nil, previous: CheckLanguage? = nil,
                      words: [String] = []) async throws -> Report {
        try Task.checkCancellation()
        var plan = LanguagePlan(text, override: override, previous: previous, words: words)
        let source = text as NSString
        var next = [Key: [Match]](), matches = [Match]()
        var failures = 0, successes = 0, requests = 0
        for block in plan.blocks {
            try Task.checkCancellation()
            let part = source.substring(with: block.range)
            let bytes = Data(part.utf8)
            func load(_ language: CheckLanguage) async throws -> [Match] {
                let key = Key(language: language, bytes: bytes)
                let raw: [Match]
                if let reused = next[key] ?? cache[key] {
                    raw = reused
                } else {
                    requests += 1
                    raw = try await request(part, language)
                    try Task.checkCancellation()
                }
                next[key] = raw
                return raw.compactMap { match in
                    guard match.offset >= 0, match.length >= 0, match.offset <= block.range.length,
                          match.length <= block.range.length - match.offset,
                          Range(match.range, in: part) != nil else { return nil }
                    var m = match
                    m.language = language
                    m.offset += block.range.location
                    return plan.protected.allows(m.range) ? m : nil
                }
            }
            var primary: [Match]
            do { primary = try await load(block.language); successes += 1 }
            catch {
                try Task.checkCancellation()
                failures += 1
                // Do not repeat a connection failure for every paragraph.
                if error is URLError { break }
                continue
            }
            let candidates = primary.indices.filter { i in
                let m = primary[i]
                guard plan.automatic, m.kind == .spelling, m.length >= 4, m.length <= 48,
                      let word = m.matchedText(in: text), word.allSatisfy(\.isLetter) else { return false }
                // A missing accent alone is strong evidence for a Portuguese correction.
                return block.language != .portuguese || Self.distance(m, word) != 0
            }
            if !candidates.isEmpty {
                do {
                    let alternate: CheckLanguage = block.language == .english ? .portuguese : .english
                    let other = try await load(alternate)
                    for index in candidates.reversed() {
                        let original = primary[index]
                        let overlapping = other.filter { NSIntersectionRange($0.range, original.range).length > 0 }
                        // No spelling complaint in the second locale: preserve this word, not the entire phrase.
                        if overlapping.isEmpty {
                            plan.recordAlternate(original.range, language: alternate, accepted: true)
                            primary.remove(at: index)
                        } else if let alternative = overlapping.first(where: { $0.range == original.range && $0.kind == .spelling }),
                                  let word = original.matchedText(in: text),
                                  Self.distance(alternative, word) < Self.distance(original, word) {
                            plan.recordAlternate(original.range, language: alternate)
                            primary[index] = alternative
                        }
                    }
                } catch {
                    try Task.checkCancellation()
                    failures += 1
                }
            }
            if block.language == .portuguese {
                for hit in Self.agreement.matches(in: text, range: block.range) {
                    let noun = hit.range(at: 1).location == NSNotFound ? hit.range(at: 2) : hit.range(at: 1)
                    guard plan.protected.allows(hit.range),
                          !primary.contains(where: { NSIntersectionRange($0.range, noun).length > 0 }) else { continue }
                    var match = Match(offset: noun.location, length: noun.length,
                                      message: L("Use a plural noun after the plural article.", "Use o substantivo no plural após o artigo plural."),
                                      replacements: [source.substring(with: noun) + "s"], ruleID: "MG_PT_ARTICLE_NUMBER")
                    match.language = .portuguese
                    primary.append(match)
                }
            }
            matches.append(contentsOf: primary)
        }
        try Task.checkCancellation()
        cache = next
        // Keep contextual grammar ahead of isolated spellings, and style last.
        func priority(_ m: Match) -> Int { m.kind == .grammar ? 0 : (m.kind == .spelling ? 1 : 2) }
        var accepted = [Match]()
        for m in matches.sorted(by: { priority($0) < priority($1) }) {
            if !accepted.contains(where: { $0.range == m.range || NSIntersectionRange($0.range, m.range).length > 0 }) {
                accepted.append(m)
            }
        }
        return Report(plan: plan, matches: accepted.sorted { $0.offset < $1.offset },
                      failures: failures, successes: successes, requests: requests)
    }

    // Unambiguous regular nouns only. Do not generalize to invariant nouns, names or foreign words.
    private static let agreement = try! NSRegularExpression(
        pattern: #"\b(?:[Oo]s (arquivo|documento|relatório|pedido|livro|vídeo)|[Aa]s (foto|página|tarefa|planilha))\b"#
    )

    private static func distance(_ match: Match, _ word: String) -> Int {
        let base = word.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        return match.replacements.map {
            $0.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).difference(from: base).count
        }.min() ?? Int.max
    }
}
