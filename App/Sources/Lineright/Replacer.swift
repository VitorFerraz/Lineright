import AppKit
import AXKit
import LinerightCore

/// Applies a replacement in another app.
///
/// - Native Cocoa: set AXSelectedTextRange, then AXSelectedText. Undoable.
/// - Chromium/Electron: select the range (selection space), then type the replacement as synthetic
///   unicode key events posted to the pid (undoable, the page's editor sees real input). Emoji,
///   newlines, long text, or typing that was ignored → pasteboard paste.
///   Never AXValue in web fields (no input event, broken undo).
///
/// `FieldEditor` reads the selected text back before every write and never writes twice over a field
/// that changed into something else.
enum Replacer {
    struct Request {
        let field: AXElement
        let pid: pid_t
        let snapshot: FieldSnapshot   // taken just before applying
        let range: NSRange            // value space
        let replacement: String
    }

    /// Typing costs 8 ms per character on the main thread.
    private static let maxTyped = 40

    private struct Target: EditableField {
        let field: AXElement
        var text: String? { field.value }
        var selection: NSRange? { field.range(kAXSelectedTextRangeAttribute) }
        var selectedText: String? { field.string(kAXSelectedTextAttribute) }
        func select(_ range: NSRange) { field.setSelectedRange(range) }
        func settle() { usleep(25_000) }
    }

    /// The writes that turn the passage into `output`, last one first, or nil if one of them would
    /// cross differently formatted text. Rich web editors get only the changed words of each line, so
    /// paragraphs, bold and links around them survive.
    static func edits(for review: WritingReview, output: String, in snap: FieldSnapshot) -> [TextEdit]? {
        guard snap.kind == .contentEditable else { return [TextEdit(range: review.range, replacement: output)] }
        guard let edits = TextEdit.lines(from: review.original, to: output)?.map({
            TextEdit(range: NSRange(location: $0.range.location + review.range.location, length: $0.range.length),
                     replacement: $0.replacement)
        }), edits.allSatisfy({ edit in
            edit.range.length > 0 && snap.offsets.segments.contains { NSIntersectionRange($0.valueRange, edit.range) == edit.range }
        }) else { return nil }
        return edits
    }

    /// Stops at the first edit that cannot be verified. Never retries over newer text.
    static func applyReview(_ review: WritingReview, output: String, in session: FieldSession) -> Bool {
        guard let snap = session.currentSnapshot(), session.canReplace(review, output: output, in: snap),
              let expected = TextUtils.replacing(review.range, in: snap.text, with: output),
              ProtectedText(snap.text).preserves(expected),
              let edits = edits(for: review, output: output, in: snap) else { return false }
        var text = snap.text
        for (i, edit) in edits.enumerated() {
            // Read again: the editor may rebuild its leaves after each edit.
            guard let now = session.currentSnapshot(), now.text.utf8.elementsEqual(text.utf8),
                  let next = TextUtils.replacing(edit.range, in: text, with: edit.replacement),
                  apply(.init(field: session.field, pid: session.app.processIdentifier, snapshot: now,
                              range: edit.range, replacement: edit.replacement), isWeb: session.isWeb) else {
                Log.info("apply review: stopped at edit \(i + 1) of \(edits.count)")
                return false
            }
            text = next
        }
        return text.utf8.elementsEqual(expected.utf8)
    }

    /// Returns true when the field's text verifiably became the expected text.
    static func apply(_ req: Request, isWeb: Bool) -> Bool {
        let paste = { Self.paste(req.replacement, pid: req.pid) }
        let type = {
            if req.replacement.isEmpty { pressDelete(pid: req.pid) }
            else { SyntheticKeys.type(req.replacement, toPid: req.pid) }
        }
        let pasteFirst = TextUtils.needsPaste(req.replacement) || req.replacement.utf16.count > maxTyped
        var writes: [(String, () -> Void)] = pasteFirst ? [("paste", paste)] : [("keys", type)]
        if !pasteFirst, !req.replacement.isEmpty { writes.append(("paste", paste)) }
        if !isWeb {
            writes.insert(("native", { _ = req.field.set(kAXSelectedTextAttribute, req.replacement as CFString) }), at: 0)
        }
        let drift = req.range.location - req.snapshot.offsets.selectionOffset(forValueOffset: req.range.location)
        for (label, write) in writes {
            let outcome = FieldEditor.replace(req.range, with: req.replacement, text: req.snapshot.text,
                                              offsets: req.snapshot.offsets, in: Target(field: req.field), insert: write)
            Log.info("apply \(label): \(outcome.rawValue) (len=\(req.snapshot.text.utf16.count) drift=\(drift))")
            // Only a write that changed nothing may be tried another way.
            guard outcome == .ignored else { return outcome == .verified }
        }
        return false
    }

    /// Backspace over the selection (for an empty replacement).
    private static func pressDelete(pid: pid_t) {
        let src = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            guard let ev = CGEvent(keyboardEventSource: src, virtualKey: 51, keyDown: down) else { continue } // 51 = Delete
            ev.setIntegerValueField(.eventSourceUserData, value: SyntheticKeys.userDataTag)
            ev.postToPid(pid)
        }
    }

    /// The user's clipboard while one of our pastes is on the pasteboard.
    private static var borrowed: (change: Int, items: [NSPasteboardItem])?

    /// True until the user's clipboard is back.
    static var isPasting: Bool { borrowed != nil }

    /// Saves the pasteboard, pastes `s` with Cmd+V posted to the pid, restores the pasteboard.
    static func paste(_ s: String, pid: pid_t) {
        let pb = NSPasteboard.general
        let saved: [NSPasteboardItem]
        if let borrowed, borrowed.change == pb.changeCount {
            saved = borrowed.items // a second paste before the restore: do not save our own text
        } else {
            saved = (pb.pasteboardItems ?? []).map { item in
                let copy = NSPasteboardItem()
                for t in item.types { if let d = item.data(forType: t) { copy.setData(d, forType: t) } }
                return copy
            }
        }
        pb.clearContents()
        pb.setString(s, forType: .string)
        let change = pb.changeCount
        borrowed = (change, saved)
        let src = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            guard let ev = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: down) else { continue } // 9 = V
            ev.flags = .maskCommand
            ev.setIntegerValueField(.eventSourceUserData, value: SyntheticKeys.userDataTag)
            ev.postToPid(pid)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            guard borrowed?.change == change else { return }
            borrowed = nil
            guard pb.changeCount == change else { return }
            pb.clearContents()
            if !saved.isEmpty { pb.writeObjects(saved) }
        }
    }
}
