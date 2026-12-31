import Foundation
import NaturalLanguage

/// Picks en-US or pt-BR for a field's text.
public enum LanguageChooser {
    private static let pt: Set<String> = [
        "eu", "você", "ele", "ela", "os", "o", "uma", "um", "de", "da", "do", "das", "dos", "em",
        "que", "para", "com", "por", "ao", "foi", "na", "não", "é", "está", "são", "preciso", "envie",
        "enviei", "vamos", "obrigado", "obrigada", "bom", "boa", "dia", "tudo", "bem", "oi", "olá",
        "sim", "até", "amanhã", "hoje", "ontem", "meu", "muito", "favor", "quero", "gosto", "quando",
        "estou", "valeu", "abraços", "tchau", "desculpa", "parabéns", "beleza"
    ]
    private static let en: Set<String> = [
        "the", "an", "and", "at", "by", "on", "to", "from", "for", "we", "i", "he", "it", "she", "you",
        "they", "your", "this", "that", "are", "is", "was", "will", "have", "please", "thanks", "thank",
        "can", "today", "tomorrow", "yesterday", "now", "good", "hello", "yes", "send", "call", "need",
        "check", "not", "with", "hi", "bye", "great", "welcome", "sorry"
    ]

    public static func wordCount(_ text: String) -> Int {
        var n = 0
        text.enumerateSubstrings(in: text.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in n += 1 }
        return n
    }

    public static func choose(_ text: String, override: CheckLanguage? = nil) -> CheckLanguage {
        override ?? evidence(text) ?? .english
    }

    static func evidence(_ text: String) -> CheckLanguage? {
        let words = text.lowercased().split { !$0.isLetter }.map(String.init)
        guard !words.isEmpty else { return nil }
        let score = words.reduce(0) { $0 + (pt.contains($1) ? 1 : 0) - (en.contains($1) ? 1 : 0) }
        if score != 0 { return score > 0 ? .portuguese : .english }
        if text.rangeOfCharacter(from: CharacterSet(charactersIn: "ãõçáêíóúâô")) != nil { return .portuguese }
        guard words.count > 1 else { return nil }
        let r = NLLanguageRecognizer()
        r.languageConstraints = [.english, .portuguese]
        r.processString(text)
        let scores = r.languageHypotheses(withMaximum: 2)
        let delta = (scores[.portuguese] ?? 0) - (scores[.english] ?? 0)
        guard abs(delta) > 0.25 else { return nil }
        return delta > 0 ? .portuguese : .english
    }
}
