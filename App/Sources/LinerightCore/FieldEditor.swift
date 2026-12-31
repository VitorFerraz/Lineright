import Foundation

/// The parts of another app's text field an edit needs. A protocol so tests can simulate Chromium.
public protocol EditableField {
    /// The whole text, in value space.
    var text: String? { get }
    /// The selection, in the field's own selection space (see `OffsetMap`).
    var selection: NSRange? { get }
    var selectedText: String? { get }
    func select(_ range: NSRange)
    /// Waits briefly for the app to publish its new state.
    func settle()
}

/// Replaces a range in a field without ever writing over text it has not identified.
///
/// Underlines are drawn per leaf, so they look right even when the selection offset is wrong. An edit
/// has to read back the selected text first: typing on trust overwrites the neighbouring words.
public enum FieldEditor {
    public enum Outcome: String {
        case verified
        /// The range could not be selected. Nothing was written.
        case notSelected = "not selected"
        /// Written, but the field did not change.
        case ignored
        /// The field changed into something unexpected. Never write again over this.
        case unexpected = "unexpected text"
    }

    static let maxShift = 40
    static let context = 24

    /// `insert` replaces the current selection with `replacement`.
    public static func replace(_ range: NSRange, with replacement: String, text: String, offsets: OffsetMap,
                               in field: EditableField, insert: () -> Void) -> Outcome {
        let source = text as NSString
        guard range.location >= 0, range.length > 0, NSMaxRange(range) <= source.length,
              let expected = TextUtils.replacing(range, in: text, with: replacement),
              select(range, source: source, offsets: offsets, in: field),
              same(field.text, text) else { return .notSelected }
        insert()
        // A field that is publishing the edit piece by piece gets longer than one that ignored it.
        var changed = false
        for attempt in 0..<50 {
            field.settle()
            let now = field.text
            if same(now, expected) { return .verified }
            if now != nil, !same(now, text) { changed = true }
            if !changed, attempt >= 19 { return .ignored }
        }
        return .unexpected
    }

    private static func select(_ range: NSRange, source: NSString, offsets: OffsetMap, in field: EditableField) -> Bool {
        let target = offsets.selectionRange(forValueRange: range)
        let word = source.substring(with: range)
        // Breaks missing from the map can only push the real position further along.
        guard range.location > target.location,
              let segment = offsets.segments.first(where: { NSIntersectionRange($0.valueRange, range) == range }) else {
            return selects(target, word, in: field, tries: 16)
        }
        // Identify the place by the word with its surroundings: a short word can also match a neighbour.
        let start = max(segment.valueStart, range.location - context)
        let end = min(NSMaxRange(segment.valueRange), NSMaxRange(range) + context)
        let around = source.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: end - start))
        let base = offsets.selectionRange(forValueRange: around)
        for shift in 0...min(maxShift, range.location - target.location) {
            let moved = NSRange(location: base.location + shift, length: base.length)
            if selects(moved, source.substring(with: around), in: field, tries: shift == 0 ? 16 : 4) {
                return selects(NSRange(location: target.location + shift, length: target.length), word, in: field, tries: 16)
            }
        }
        return false
    }

    /// Chromium applies selection changes asynchronously: read back until it matches.
    private static func selects(_ range: NSRange, _ expected: String, in field: EditableField, tries: Int) -> Bool {
        field.select(range)
        for attempt in 0..<tries {
            if field.selection == range { return same(field.selectedText, expected) }
            if attempt < tries - 1 { field.settle() }
        }
        return false
    }

    private static func same(_ a: String?, _ b: String) -> Bool { a?.utf8.elementsEqual(b.utf8) == true }
}

/// One small replacement inside a longer rewrite, relative to the original passage.
public struct TextEdit: Equatable {
    public let range: NSRange
    public let replacement: String

    public init(range: NSRange, replacement: String) { self.range = range; self.replacement = replacement }

    /// The changed words of each line, last line first so earlier ranges stay valid while applying.
    /// nil when the two texts do not have the same line breaks.
    public static func lines(from original: String, to output: String) -> [TextEdit]? {
        guard original.filter(\.isNewline) == output.filter(\.isNewline) else { return nil }
        let old = original.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let new = output.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        return zip(old, new).compactMap { a, b in
            guard !a.utf8.elementsEqual(b.utf8) else { return nil }
            let line = NSRange(a.startIndex..<a.endIndex, in: original)
            let edit = words(from: String(a), to: String(b))
            return TextEdit(range: NSRange(location: line.location + edit.range.location, length: edit.range.length),
                            replacement: edit.replacement)
        }.reversed()
    }

    /// The changed span grown to whole words, so neither side is empty or starts or ends with a space
    /// (editors may trim those when pasting) unless the line itself does.
    static func words(from old: String, to new: String) -> TextEdit {
        let a = Array(old.utf16), b = Array(new.utf16)
        func space(_ unit: UInt16) -> Bool {
            Unicode.Scalar(unit).map { CharacterSet.whitespaces.contains($0) } ?? false
        }
        let span = TextUtils.changedSpan(old: old, new: new)
        var start = span.old.location, tail = a.count - NSMaxRange(span.old)
        func empty() -> Bool { start >= a.count - tail || start >= b.count - tail }
        while start > 0 {
            if !empty(), space(a[start - 1]), !space(a[start]), !space(b[start]) { break }
            start -= 1
        }
        while tail > 0 {
            if !empty(), space(a[a.count - tail]), !space(a[a.count - tail - 1]), !space(b[b.count - tail - 1]) { break }
            tail -= 1
        }
        return TextEdit(range: NSRange(location: start, length: a.count - tail - start),
                        replacement: (new as NSString).substring(with: NSRange(location: start, length: b.count - tail - start)))
    }
}
