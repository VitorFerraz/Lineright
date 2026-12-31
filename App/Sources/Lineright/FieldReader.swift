import AppKit
import AXKit
import LinerightCore

/// The three kinds of field, which are read and edited in different ways.
enum FieldKind: String {
    /// AppKit text views and fields (TextEdit, Mail...).
    case native
    /// Chromium/Electron `<textarea>` / `<input>`: no AXStaticText children.
    case webFormControl
    /// Chromium/Electron contenteditable (Claude composer, Slack...): AXStaticText leaves.
    case contentEditable
}

/// What a field holds right now.
struct FieldSnapshot {
    let kind: FieldKind
    /// AXValue (value space). Empty when a ProseMirror placeholder is showing.
    let text: String
    /// contentEditable only: the AXStaticText leaves, in document order.
    let leaves: [AXElement]
    let leafTexts: [String]
    /// value space ↔ selection/leaf space. Identity for native and form controls.
    let offsets: OffsetMap

    /// Measures which line breaks count in the field's selection offsets. Costs a few AX calls per
    /// paragraph, so only for selecting, not for every keystroke.
    func calibrated(in field: AXElement) -> FieldSnapshot {
        guard kind == .contentEditable else { return self }
        return FieldSnapshot(kind: kind, text: text, leaves: leaves, leafTexts: leafTexts,
                             offsets: offsets.calibrated(value: text) { field.string(for: $0) })
    }
}

enum FieldReader {
    /// True for elements inside a web area (Chromium, Electron).
    static func isWeb(_ el: AXElement) -> Bool {
        if el.rawAttribute("ChromeAXNodeId").1 == .success { return true }
        if el.rawAttribute("AXDOMIdentifier").1 == .success { return true }
        return el.webArea != nil
    }

    /// The element that holds the whole field. Chromium reports the focused element as its own
    /// AXHighestEditableAncestor; use the ancestor if it differs.
    static func fieldRoot(of focused: AXElement) -> AXElement {
        focused.highestEditableAncestor ?? focused
    }

    /// Everything that names the field, for the keyword block list. AXDOMIdentifier exists only on the web.
    static func names(of el: AXElement) -> [String] {
        var names = [kAXIdentifierAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute,
                     kAXTitleAttribute, "AXDOMIdentifier"].map { el.string($0) }
        if let label = el.element(kAXTitleUIElementAttribute) {
            names += [label.value, label.string(kAXTitleAttribute)]
        }
        return names.compactMap { $0 }.filter { !$0.isEmpty }
    }

    static func isSecure(_ el: AXElement) -> Bool { el.subrole == FieldPolicy.secureSubrole }

    static func read(_ el: AXElement, isWeb: Bool) -> FieldSnapshot? {
        // Subrole first: secure fields are never read.
        if let s = el.subrole, FieldPolicy.blockedSubroles.contains(s) { return nil }
        guard let value = el.value else { return nil }
        let length = (value as NSString).length
        guard isWeb else {
            return FieldSnapshot(kind: .native, text: value, leaves: [], leafTexts: [], offsets: .identity(length: length))
        }
        let scan = scanTree(el)
        if scan.editorEmpty {
            return FieldSnapshot(kind: .contentEditable, text: "", leaves: [], leafTexts: [], offsets: .identity(length: 0))
        }
        if scan.leaves.isEmpty {
            return FieldSnapshot(kind: .webFormControl, text: value, leaves: [], leafTexts: [], offsets: .identity(length: length))
        }
        let texts = scan.leaves.map { $0.1 }
        return FieldSnapshot(kind: .contentEditable, text: value, leaves: scan.leaves.map { $0.0 }, leafTexts: texts,
                             offsets: OffsetMap(value: value, leafTexts: texts))
    }

    /// One walk over a web field: collects AXStaticText leaves and detects the ProseMirror/TipTap
    /// placeholder. When empty, ProseMirror shows a CSS `::before` placeholder that Chromium reports
    /// as AXValue; the paragraph's AXDOMClassList then holds `is-editor-empty`.
    /// `is-empty` alone (TipTap marks the current empty line) only counts when the field has a single block.
    private static func scanTree(_ root: AXElement, limit: Int = 3000) -> (leaves: [(AXElement, String)], editorEmpty: Bool) {
        var leaves: [(AXElement, String)] = []
        var editorEmpty = false
        let blockCount = root.children.count
        var stack: [AXElement] = [root]
        var seen = 0
        while let e = stack.popLast(), seen < limit {
            seen += 1
            let role = e.role
            if role == kAXStaticTextRole {
                if let v = e.value, !v.isEmpty { leaves.append((e, v)) }
                continue
            }
            if let classes = (try? e.attribute("AXDOMClassList")) as? [String] {
                if classes.contains("is-editor-empty") { editorEmpty = true }
                else if classes.contains("is-empty"), blockCount <= 1 { editorEmpty = true }
            }
            stack.append(contentsOf: e.children.reversed())
        }
        return (leaves, editorEmpty)
    }
}
