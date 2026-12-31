import Foundation
@testable import LinerightCore
import XCTest

/// A Chromium contenteditable: AXValue has every line break, selection offsets only some of them, and
/// selections and edits show up a moment after they are made.
private final class FakeField: EditableField {
    private var units: [(unit: UInt16, selectable: Bool)] = []
    private var pending: [() -> Void] = []
    private var selected = NSRange(location: 0, length: 0)
    private(set) var inserts = 0
    let leaves: [String]
    /// Settles needed before an insertion is visible.
    var delay = 1

    /// `|` is a break that selection offsets skip, `¶` one that they count.
    init(_ pattern: String) {
        for c in pattern {
            if c == "|" || c == "¶" { units.append((10, c == "¶")) }
            else { units += String(c).utf16.map { ($0, true) } }
        }
        leaves = pattern.split { $0 == "|" || $0 == "¶" }.map(String.init)
    }

    var value: String { String(decoding: units.map(\.unit), as: UTF16.self) }
    private var selectable: [Int] { units.indices.filter { units[$0].selectable } }
    var text: String? { value }
    var selection: NSRange? { selected }
    var selectedText: String? { string(selected) }
    var map: OffsetMap { OffsetMap(value: value, leafTexts: leaves) }
    var calibrated: OffsetMap { map.calibrated(value: value, read: string) }

    func string(_ range: NSRange) -> String? {
        let positions = selectable
        guard range.location >= 0, NSMaxRange(range) <= positions.count else { return nil }
        return String(decoding: positions[range.location..<NSMaxRange(range)].map { units[$0].unit }, as: UTF16.self)
    }

    func select(_ range: NSRange) { pending.append { self.selected = range } }

    func settle() { if !pending.isEmpty { pending.removeFirst()() } }

    func insert(_ replacement: String) {
        inserts += 1
        pending += Array(repeating: {}, count: delay)
        pending.append {
            let positions = self.selectable[self.selected.location..<NSMaxRange(self.selected)]
            let at = positions.first!
            for i in positions.reversed() { self.units.remove(at: i) }
            self.units.insert(contentsOf: replacement.utf16.map { ($0, true) }, at: at)
        }
    }

    func replace(_ word: String, with replacement: String, offsets: OffsetMap? = nil) -> FieldEditor.Outcome {
        FieldEditor.replace((value as NSString).range(of: word), with: replacement, text: value, offsets: offsets ?? calibrated,
                            in: self) { self.insert(replacement) }
    }
}

final class FieldEditorTests: XCTestCase {
    private let long = "Primeira linha sem erro.¶¶Aqui voce escreve mais.|Depois a frase nao acaba.¶E o fim tambem muda."

    /// The reported bug: past a counted break, the map without calibration selects the neighbours.
    func testCountedBreaksShiftTheUncalibratedMap() {
        let field = FakeField(long)
        let word = (field.value as NSString).range(of: "tambem")
        XCTAssertNotEqual(field.string(field.map.selectionRange(forValueRange: word)), "tambem")
        XCTAssertEqual(field.string(field.calibrated.selectionRange(forValueRange: word)), "tambem")
    }

    func testFixesInEveryParagraph() {
        for (word, fix) in [("voce", "você"), ("nao", "não"), ("tambem", "também"), ("muda", "")] {
            let field = FakeField(long)
            let expected = field.value.replacingOccurrences(of: word, with: fix)
            XCTAssertEqual(field.replace(word, with: fix), .verified)
            XCTAssertEqual(field.value, expected)
        }
    }

    /// No AXStringForRange: the editor finds the place through the selection itself.
    func testFindsShiftWithoutCalibration() {
        let field = FakeField(long)
        XCTAssertEqual(field.replace("tambem", with: "também", offsets: field.map), .verified)
        XCTAssertEqual(field.value, FakeField(long).value.replacingOccurrences(of: "tambem", with: "também"))
    }

    func testRepeatedShortWordIsNotMistakenForItsNeighbour() {
        let field = FakeField("x¶¶a a a b a c")
        let ns = field.value as NSString
        let range = NSRange(location: ns.range(of: "a c").location, length: 1)
        XCTAssertEqual(FieldEditor.replace(range, with: "e", text: field.value, offsets: field.map, in: field) { field.insert("e") }, .verified)
        XCTAssertEqual(field.value, "x\n\na a a b e c")
    }

    func testWrongMapWritesNothing() {
        let field = FakeField(long)
        let before = field.value
        XCTAssertEqual(field.replace("tambem", with: "também", offsets: .identity(length: before.utf16.count)), .notSelected)
        XCTAssertEqual(field.inserts, 0)
        XCTAssertEqual(field.value, before)
    }

    func testSlowFieldAndUnexpectedChange() {
        let slow = FakeField(long)
        slow.delay = 15
        XCTAssertEqual(slow.replace("voce", with: "você"), .verified)
        XCTAssertEqual(slow.inserts, 1)
        let other = FakeField(long)
        let range = (other.value as NSString).range(of: "voce")
        XCTAssertEqual(FieldEditor.replace(range, with: "você", text: other.value, offsets: other.calibrated, in: other) { other.insert("outro") }, .unexpected)
        XCTAssertEqual(FieldEditor.replace(range, with: "você", text: FakeField(long).value, offsets: FakeField(long).calibrated, in: FakeField(long)) {}, .ignored)
    }

    func testRewriteOfSeveralParagraphs() throws {
        let field = FakeField(long)
        let before = field.value
        let output = "Primeira linha sem erro.\n\nAqui você escreve muito mais.\nDepois a frase não acaba.\nE o fim também muda."
        let edits = try XCTUnwrap(TextEdit.lines(from: before, to: output))
        XCTAssertEqual(edits.count, 3)
        // Last edit first: the ranges and offsets before it do not move.
        let offsets = field.calibrated
        for edit in edits {
            XCTAssertEqual(FieldEditor.replace(edit.range, with: edit.replacement, text: field.value, offsets: offsets, in: field) {
                field.insert(edit.replacement)
            }, .verified)
        }
        XCTAssertEqual(field.value, output)
    }

    func testLineEditsRebuildTheOutput() throws {
        let cases = [("a b", "a x b"), ("a b c", "a c"), ("foi  bom", "foi bom"), ("voce vai", "você vai"), ("oi", "Oi!"),
                     ("um\r\ndois tres", "um\r\ndois três"), ("fim 😀 ok", "fim 😃 ok"), ("igual\nigual", "igual\nigual"), ("a a a", "a a")]
        for (old, new) in cases {
            var text = old
            for edit in try XCTUnwrap(TextEdit.lines(from: old, to: new)) {
                XCTAssertGreaterThan(edit.range.length, 0)
                XCTAssertFalse(edit.replacement.isEmpty)
                text = try XCTUnwrap(TextUtils.replacing(edit.range, in: text, with: edit.replacement))
            }
            XCTAssertEqual(text, new)
        }
        XCTAssertNil(TextEdit.lines(from: "a\nb", to: "a b"))
        // Bold or linked words outside the change keep their own leaf untouched.
        XCTAssertEqual(TextEdit.lines(from: "Um texto em negrito, voce viu", to: "Um texto em negrito, você viu"),
                       [TextEdit(range: NSRange(location: 21, length: 4), replacement: "você")])
    }
}
