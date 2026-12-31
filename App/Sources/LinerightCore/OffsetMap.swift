import Foundation

/// Maps between the two index spaces of a Chromium contenteditable field:
///
/// - **value space**: `AXValue` of the field, with a `\n` between blocks. The checker works here.
/// - **selection space**: what `AXSelectedTextRange` and the `AXStaticText` leaves use. Block breaks are
///   missing, so offsets drift by one per break.
///
/// The map is built by finding each leaf's text in `AXValue` from a running cursor. Characters of
/// `AXValue` not covered by any leaf (the block `\n`s) do not exist in selection space.
/// Some breaks do count, though (a `<br>` from Shift+Enter or in a blank line), and the leaves do not
/// say which: `calibrated` measures that before the map is used to select anything.
/// All offsets are UTF-16.
public struct OffsetMap: Equatable {
    public struct Segment: Equatable {
        /// Index of the leaf in the array passed to `init`.
        public let leaf: Int
        public let valueStart: Int
        public let selectionStart: Int
        public let length: Int
        public var valueRange: NSRange { NSRange(location: valueStart, length: length) }
    }

    public let segments: [Segment]

    public init(value: String, leafTexts: [String]) {
        let ns = value as NSString
        var cursor = 0
        var selection = 0
        var out: [Segment] = []
        for (i, leaf) in leafTexts.enumerated() {
            let len = (leaf as NSString).length
            guard len > 0, cursor <= ns.length else { continue }
            let found = ns.range(of: leaf, options: [.literal], range: NSRange(location: cursor, length: ns.length - cursor))
            guard found.location != NSNotFound else { continue }
            out.append(Segment(leaf: i, valueStart: found.location, selectionStart: selection, length: len))
            selection += len
            cursor = found.location + len
        }
        segments = out
    }

    /// The map with each segment moved to where the field really has it. `read` returns the field's text
    /// for a selection-space range. A segment that cannot be found keeps the shift of the one before.
    public func calibrated(value: String, read: (NSRange) -> String?) -> OffsetMap {
        let ns = value as NSString
        var shift = 0
        return OffsetMap(segments: segments.map { s in
            let head = ns.rangeOfComposedCharacterSequences(for: NSRange(location: s.valueStart, length: min(s.length, 24)))
            let expected = ns.substring(with: head)
            // Shifts only grow, by at most the characters no leaf covers.
            let most = min(s.valueStart - s.selectionStart, shift + 40)
            if most > shift, let found = (shift...most).first(where: {
                read(NSRange(location: s.selectionStart + $0, length: head.length))?.utf8.elementsEqual(expected.utf8) == true
            }) { shift = found }
            return Segment(leaf: s.leaf, valueStart: s.valueStart, selectionStart: s.selectionStart + shift, length: s.length)
        })
    }

    /// Identity map for fields without the drift (native, `<textarea>`, `<input>`).
    public static func identity(length: Int) -> OffsetMap { OffsetMap(segments: [Segment(leaf: 0, valueStart: 0, selectionStart: 0, length: length)]) }

    private init(segments: [Segment]) { self.segments = segments }

    /// Selection-space offset for a value-space offset. An offset inside a gap (a block `\n`)
    /// maps to the end of the previous segment.
    public func selectionOffset(forValueOffset v: Int) -> Int {
        var result = 0
        for s in segments {
            if v < s.valueStart { break }
            result = s.selectionStart + min(v - s.valueStart, s.length)
        }
        return result
    }

    /// Value-space offset for a selection-space offset (the caret). At a block boundary the end of
    /// the earlier segment wins. Past the last segment: its end.
    public func valueOffset(forSelectionOffset sel: Int) -> Int {
        for s in segments where sel <= s.selectionStart + s.length {
            return s.valueStart + max(0, sel - s.selectionStart)
        }
        return segments.last.map { $0.valueStart + $0.length } ?? sel
    }

    public func selectionRange(forValueRange r: NSRange) -> NSRange {
        let a = selectionOffset(forValueOffset: r.location)
        let b = selectionOffset(forValueOffset: r.location + r.length)
        return NSRange(location: a, length: max(0, b - a))
    }

    /// Pieces of a value range, one per leaf it touches, with the range local to that leaf.
    public func pieces(of r: NSRange) -> [(leaf: Int, local: NSRange)] {
        segments.compactMap { s in
            let inter = NSIntersectionRange(s.valueRange, r)
            guard inter.length > 0 else { return nil }
            return (s.leaf, NSRange(location: inter.location - s.valueStart, length: inter.length))
        }
    }
}
