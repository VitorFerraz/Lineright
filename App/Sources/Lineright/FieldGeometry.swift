import AppKit
import AXKit
import LinerightCore

/// Screen rects for character ranges. All rects are AX global
/// coordinates (top-left origin of the primary screen).
enum FieldGeometry {
    /// The visible part of the field: its frame, cut by the nearest enclosing AXScrollArea
    /// (NSTextView frames cover the whole document) and by the window.
    static func visibleFrame(of field: AXElement) -> CGRect? {
        guard var frame = field.frame, frame.width > 0, frame.height > 0 else { return nil }
        var cur = field.parent
        var depth = 0
        while let c = cur, depth < 8 {
            if c.role == kAXScrollAreaRole, let f = c.frame { frame = frame.intersection(f); break }
            cur = c.parent
            depth += 1
        }
        if let w = field.element(kAXWindowAttribute), let wf = w.frame { frame = frame.intersection(wf) }
        return frame.isNull || frame.isEmpty ? nil : frame
    }

    /// One rect per visual line of `range` (value space), clipped to `clip`.
    static func rects(for range: NSRange, in snap: FieldSnapshot, field: AXElement, clip: CGRect) -> [CGRect] {
        var out: [CGRect] = []
        switch snap.kind {
        case .native, .webFormControl:
            // Single-line fields never wrap.
            let split = field.role != kAXTextFieldRole
            out = measure(range, text: snap.text, element: field, split: split)
        case .contentEditable:
            // Root AXBoundsForRange returns a zero rect here: measure inside each AXStaticText leaf.
            for piece in snap.offsets.pieces(of: range) where piece.leaf < snap.leaves.count {
                out += measure(piece.local, text: snap.leafTexts[piece.leaf], element: snap.leaves[piece.leaf], split: true)
            }
        }
        return out.compactMap { r in
            guard AXConv.isUsable(r) else { return nil }
            let c = r.intersection(clip)
            return c.isNull || c.width < 1 || c.height < 1 ? nil : c
        }
    }

    /// Unclipped rect of the first character of `range`: one AX call. When it moves, everything moved
    /// (scroll bar drag, keyboard or programmatic scrolling send no wheel event and no AX notification).
    static func anchor(for range: NSRange, in snap: FieldSnapshot, field: AXElement) -> CGRect? {
        guard snap.kind == .contentEditable else {
            return try? field.bounds(for: NSRange(location: range.location, length: 1)).get()
        }
        guard let piece = snap.offsets.pieces(of: range).first, piece.leaf < snap.leaves.count else { return nil }
        return try? snap.leaves[piece.leaf].bounds(for: NSRange(location: piece.local.location, length: 1)).get()
    }

    /// AXBoundsForRange on `element`, split into lines by the height binary search, each line trimmed.
    private static func measure(_ range: NSRange, text: String, element: AXElement, split: Bool) -> [CGRect] {
        let r = TextUtils.trimmed(range, in: text)
        guard r.length > 0 else { return [] }
        var lines = [r]
        if split {
            var splitter = LineSplitter { try? element.bounds(for: $0).get() }
            lines = splitter.split(r)
        }
        return lines.compactMap { line in
            let t = TextUtils.trimmed(line, in: text)
            guard t.length > 0 else { return nil }
            return try? element.bounds(for: t).get()
        }
    }
}
