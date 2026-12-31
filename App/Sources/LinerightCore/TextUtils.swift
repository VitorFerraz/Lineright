import Foundation

public enum TextUtils {
    /// Shrinks a UTF-16 range so it does not start or end with whitespace or newlines.
    /// Trailing whitespace inflates AX rects, so every range is trimmed before measuring.
    public static func trimmed(_ r: NSRange, in text: String) -> NSRange {
        let ns = text as NSString
        guard r.location >= 0, r.location + r.length <= ns.length else { return r }
        let ws = CharacterSet.whitespacesAndNewlines
        func isWS(_ i: Int) -> Bool {
            guard let u = Unicode.Scalar(ns.character(at: i)) else { return false } // surrogate halves are not whitespace
            return ws.contains(u)
        }
        var a = r.location, b = r.location + r.length
        while a < b, isWS(a) { a += 1 }
        while b > a, isWS(b - 1) { b -= 1 }
        return NSRange(location: a, length: b - a)
    }

    /// The span that changed between two strings, found by common prefix and suffix (UTF-16).
    /// `old` is the replaced range in the old string, `new` the range of what replaced it.
    public static func changedSpan(old: String, new: String) -> (old: NSRange, new: NSRange) {
        let a = Array(old.utf16), b = Array(new.utf16)
        var p = 0
        while p < a.count, p < b.count, a[p] == b[p] { p += 1 }
        var s = 0
        while s < a.count - p, s < b.count - p, a[a.count - 1 - s] == b[b.count - 1 - s] { s += 1 }
        return (NSRange(location: p, length: a.count - p - s), NSRange(location: p, length: b.count - p - s))
    }

    /// `text` with `range` replaced, or nil if the range is out of bounds.
    public static func replacing(_ range: NSRange, in text: String, with s: String) -> String? {
        let ns = text as NSString
        guard range.location >= 0, range.location + range.length <= ns.length else { return nil }
        return ns.replacingCharacters(in: range, with: s)
    }

    /// Emoji and other characters that synthetic unicode key events drop in Chrome,
    /// plus newlines, which must never be typed. These go through the pasteboard instead.
    public static func needsPaste(_ s: String) -> Bool {
        if s.contains("\n") || s.contains("\r") { return true }
        return s.unicodeScalars.contains { $0.value > 0xFFFF || $0.properties.isEmojiPresentation }
    }
}
