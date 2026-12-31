import AXKit
import CoreGraphics
@testable import LinerightCore
import XCTest

final class LanguageToolParsingTests: XCTestCase {
    private func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    func testParsesRealResponse() throws {
        let matches = try LanguageToolAPI.parse(fixture("lt-english"))
        XCTAssertEqual(matches.map(\.ruleID), ["HE_VERB_AGR", "MORFOLOGIK_RULE_EN_US", "EN_A_VS_AN"])
        let text = "He go to the store yesterday and buyed a apple 😀 here."
        XCTAssertEqual(matches.map { $0.matchedText(in: text) }, ["go", "buyed", "a"])

        let agr = matches[0]
        XCTAssertEqual(agr.shortMessage, "Agreement error")
        XCTAssertEqual(agr.replacements, ["goes", "went"])
        XCTAssertEqual(agr.issueType, "grammar")
        XCTAssertEqual(agr.categoryID, "GRAMMAR")
        XCTAssertEqual(agr.kind, .grammar)

        let spell = matches[1]
        XCTAssertEqual(spell.kind, .spelling)
        XCTAssertEqual(spell.replacements.first, "bought")
        XCTAssertLessThanOrEqual(spell.replacements.count, LanguageToolAPI.maxReplacements)
        XCTAssertEqual(spell.title, "Spelling") // empty shortMessage
    }

    func testIssueKindMapping() {
        let spelling = Match(offset: 0, length: 1, message: "", issueType: "misspelling", categoryID: "TYPOS", categoryName: "Possible Typo")
        XCTAssertEqual(spelling.kind, .spelling)
        XCTAssertEqual(spelling.title, "Spelling")
        XCTAssertEqual(Match(offset: 0, length: 1, message: "", categoryID: "TYPOS").kind, .spelling)
        for id in ["STYLE", "TYPOGRAPHY", "REDUNDANCY", "PLAIN_ENGLISH"] {
            let m = Match(offset: 0, length: 1, message: "", issueType: "style", categoryID: id, categoryName: "Style Name")
            XCTAssertEqual(m.kind, .style, id)
        }
        XCTAssertEqual(Match(offset: 0, length: 1, message: "", categoryID: "STYLE").title, "Style")
        let grammar = Match(offset: 0, length: 1, message: "", issueType: "grammar", categoryID: "GRAMMAR")
        XCTAssertEqual(grammar.kind, .grammar)
        XCTAssertEqual(Match(offset: 0, length: 1, message: "").kind, .grammar)
    }

    func testMissingOptionalFields() throws {
        let json = #"{"matches":[{"offset":1,"length":2}]}"#
        let m = try LanguageToolAPI.parse(Data(json.utf8))
        XCTAssertEqual(m, [Match(offset: 1, length: 2, message: "")])
        XCTAssertEqual(m[0].title, "Grammar")
    }

    func testBadJSONThrows() {
        XCTAssertThrowsError(try LanguageToolAPI.parse(Data("nope".utf8)))
    }

    func testFormBodyEscapesReservedCharacters() {
        let body = String(data: LanguageToolAPI.formBody(text: "a+b & c=d ç", language: .portuguese), encoding: .utf8)
        XCTAssertEqual(body, "text=a%2Bb%20%26%20c%3Dd%20%C3%A7&language=pt-BR")
    }

    func testMatchedTextOutOfBounds() {
        XCTAssertNil(Match(offset: 5, length: 10, message: "").matchedText(in: "short"))
    }

    /// LanguageTool offsets are UTF-16 units, like NSString: an emoji counts 2.
    func testEmojiOffsetsAreUTF16() {
        let text = "😀 He buyed it."
        XCTAssertEqual(Match(offset: 6, length: 5, message: "").matchedText(in: text), "buyed")
    }
}

final class LanguageChooserTests: XCTestCase {
    func testShortTextUsesEvidence() {
        XCTAssertEqual(LanguageChooser.choose("Eu vai"), .portuguese)
        XCTAssertEqual(LanguageChooser.choose("obrigado meu amigo"), .portuguese)
        XCTAssertEqual(LanguageChooser.choose("Bom dia!"), .portuguese)
        XCTAssertEqual(LanguageChooser.choose("Good morning!"), .english)
    }

    func testPortugueseSentence() {
        XCTAssertEqual(LanguageChooser.choose("Eu vai na loja ontem e comprou uma maçãs."), .portuguese)
    }

    func testEnglishSentence() {
        XCTAssertEqual(LanguageChooser.choose("He go to the store yesterday and buyed a apple."), .english)
    }

    func testOverrideWins() {
        XCTAssertEqual(LanguageChooser.choose("He go to the store yesterday.", override: .portuguese), .portuguese)
        XCTAssertEqual(LanguageChooser.choose("ok", override: .portuguese), .portuguese)
    }

    func testWordCount() {
        XCTAssertEqual(LanguageChooser.wordCount("one two  three, four!"), 4)
        XCTAssertEqual(LanguageChooser.wordCount("   "), 0)
    }
}

final class OffsetMapTests: XCTestCase {
    /// Contenteditable with two paragraphs: AXValue has a `\n` between blocks, leaves and selection do not.
    func testParagraphBreakDrift() {
        let value = "He go home.\nEu vai na loja e comprou uma maçãs."
        let leaves = ["He go home.", "Eu vai na loja e comprou uma maçãs."]
        let map = OffsetMap(value: value, leafTexts: leaves)
        let ns = value as NSString

        let eu = ns.range(of: "Eu")
        XCTAssertEqual(map.selectionRange(forValueRange: eu), NSRange(location: eu.location - 1, length: 2))
        let macas = ns.range(of: "maçãs")
        XCTAssertEqual(map.selectionRange(forValueRange: macas), NSRange(location: macas.location - 1, length: 5))
        // Before the break: no drift.
        XCTAssertEqual(map.selectionRange(forValueRange: ns.range(of: "go")), ns.range(of: "go"))

        // Per-leaf pieces use leaf-local offsets.
        let pieces = map.pieces(of: macas)
        XCTAssertEqual(pieces.count, 1)
        XCTAssertEqual(pieces[0].leaf, 1)
        XCTAssertEqual((leaves[1] as NSString).substring(with: pieces[0].local), "maçãs")
    }

    func testDriftAccumulatesPerBlockAndSkipsBlankBlock() {
        let value = "One.\n\nTwo.\nThree bad."
        let map = OffsetMap(value: value, leafTexts: ["One.", "Two.", "Three bad."])
        let bad = (value as NSString).range(of: "bad")
        // Three gap characters before "bad".
        XCTAssertEqual(map.selectionOffset(forValueOffset: bad.location), bad.location - 3)
        // An offset inside a gap maps to the end of the previous leaf.
        XCTAssertEqual(map.selectionOffset(forValueOffset: 5), 4)
    }

    func testRangeSpanningTwoLeaves() {
        let value = "Hello world.\nSecond line"
        let map = OffsetMap(value: value, leafTexts: ["Hello world.", "Second line"])
        let r = NSRange(location: 6, length: 13) // "world.\nSecond"
        let pieces = map.pieces(of: r)
        XCTAssertEqual(pieces.map(\.leaf), [0, 1])
        XCTAssertEqual(pieces[0].local, NSRange(location: 6, length: 6))
        XCTAssertEqual(pieces[1].local, NSRange(location: 0, length: 6))
    }

    func testInlineLeavesWithoutGaps() {
        // "foo <b>bar</b> baz": three leaves in one paragraph, no drift.
        let value = "foo bar baz"
        let map = OffsetMap(value: value, leafTexts: ["foo ", "bar", " baz"])
        XCTAssertEqual(map.selectionOffset(forValueOffset: 8), 8)
        XCTAssertEqual(map.pieces(of: NSRange(location: 4, length: 3)).map(\.leaf), [1])
    }

    func testUnknownLeafIsSkipped() {
        let map = OffsetMap(value: "abc\ndef", leafTexts: ["abc", "zzz", "def"])
        XCTAssertEqual(map.segments.map(\.leaf), [0, 2])
        XCTAssertEqual(map.selectionOffset(forValueOffset: 5), 4)
    }

    func testIdentity() {
        let map = OffsetMap.identity(length: 10)
        XCTAssertEqual(map.selectionRange(forValueRange: NSRange(location: 3, length: 4)), NSRange(location: 3, length: 4))
    }
}

final class LineSplitterTests: XCTestCase {
    /// Fake field: fixed-width characters, `perLine` characters per visual line, 20 pt line height.
    private func fakeBounds(perLine: Int, charWidth: CGFloat = 10, lineHeight: CGFloat = 20) -> (NSRange) -> CGRect? {
        return { r in
            guard r.length > 0 else { return nil }
            let firstLine = r.location / perLine
            let lastLine = (r.location + r.length - 1) / perLine
            if firstLine == lastLine {
                return CGRect(x: CGFloat(r.location % perLine) * charWidth, y: CGFloat(firstLine) * lineHeight,
                              width: CGFloat(r.length) * charWidth, height: lineHeight)
            }
            // Wrapped: union box, like AXBoundsForRange.
            return CGRect(x: 0, y: CGFloat(firstLine) * lineHeight, width: CGFloat(perLine) * charWidth,
                          height: CGFloat(lastLine - firstLine + 1) * lineHeight)
        }
    }

    func testSingleLineIsUnchanged() {
        var s = LineSplitter(measure: fakeBounds(perLine: 20))
        XCTAssertEqual(s.split(NSRange(location: 2, length: 5)), [NSRange(location: 2, length: 5)])
    }

    func testSplitsAtWrap() {
        var s = LineSplitter(measure: fakeBounds(perLine: 10))
        XCTAssertEqual(s.split(NSRange(location: 6, length: 8)), [NSRange(location: 6, length: 4), NSRange(location: 10, length: 4)])
    }

    func testThreeLinesWithLogarithmicCost() {
        var s = LineSplitter(measure: fakeBounds(perLine: 40))
        let lines = s.split(NSRange(location: 30, length: 70))
        XCTAssertEqual(lines, [NSRange(location: 30, length: 10), NSRange(location: 40, length: 40), NSRange(location: 80, length: 20)])
        XCTAssertLessThan(s.measurements, 30)
    }

    func testMeasureFailureKeepsRange() {
        var s = LineSplitter { _ in nil }
        XCTAssertEqual(s.split(NSRange(location: 0, length: 5)), [NSRange(location: 0, length: 5)])
    }
}

final class CheckTrackerTests: XCTestCase {
    func testAcceptsLatestMatchingText() {
        var t = CheckTracker()
        let a = t.begin(text: "He go")
        XCTAssertTrue(t.accept(a, currentText: "He go"))
    }

    func testRejectsWhenTextChanged() {
        var t = CheckTracker()
        let a = t.begin(text: "He go")
        XCTAssertFalse(t.accept(a, currentText: "He goes"))
        XCTAssertFalse(t.accept(a, currentText: nil))
    }

    func testRejectsOlderRequest() {
        var t = CheckTracker()
        let a = t.begin(text: "same")
        let b = t.begin(text: "same")
        XCTAssertFalse(t.accept(a, currentText: "same"))
        XCTAssertTrue(t.accept(b, currentText: "same"))
    }

    func testRejectsAfterInvalidate() {
        var t = CheckTracker()
        let a = t.begin(text: "x")
        t.invalidate()
        XCTAssertFalse(t.accept(a, currentText: "x"))
    }

    func testDeduper() {
        var d = Deduper(window: 0.015)
        XCTAssertTrue(d.shouldHandle("AXValueChanged", now: 1.000))
        XCTAssertFalse(d.shouldHandle("AXValueChanged", now: 1.005))
        XCTAssertTrue(d.shouldHandle("AXSelectedTextChanged", now: 1.006))
        XCTAssertTrue(d.shouldHandle("AXValueChanged", now: 1.030))
    }

    func testIgnoreList() {
        let text = "He go and she go."
        let m1 = Match(offset: 3, length: 2, message: "", ruleID: "HE_VERB_AGR")
        let m2 = Match(offset: 7, length: 3, message: "", ruleID: "OTHER")
        var list = IgnoreList()
        list.ignore(ruleID: "HE_VERB_AGR", text: "go")
        XCTAssertEqual(list.filter([m1, m2], in: text), [m2])
        // Same rule, different text: kept.
        let m3 = Match(offset: 0, length: 2, message: "", ruleID: "HE_VERB_AGR")
        XCTAssertEqual(list.filter([m3], in: text), [m3])
    }
}

final class ExclusionTests: XCTestCase {
    func testBrowserOwnFieldsAreSkipped() {
        XCTAssertTrue(FieldPolicy.isBrowserOwnField(isBrowser: true, isWeb: false))
        XCTAssertFalse(FieldPolicy.isBrowserOwnField(isBrowser: true, isWeb: true))
        XCTAssertFalse(FieldPolicy.isBrowserOwnField(isBrowser: false, isWeb: false))
    }

    func testDefaultDisabledApps() {
        for id in ["com.apple.Terminal", "com.googlecode.iterm2", "com.apple.dt.Xcode", "com.microsoft.VSCode",
                   "com.todesktop.230313mzl4w4u92", "com.jetbrains.intellij", "com.1password.1password",
                   "com.apple.LocalAuthentication.UIAgent", "com.apple.SecurityAgent"] {
            XCTAssertFalse(AppPolicy.isEnabled(bundleID: id, overrides: [:]), id)
        }
        XCTAssertTrue(AppPolicy.isEnabled(bundleID: "com.apple.TextEdit", overrides: [:]))
        XCTAssertTrue(AppPolicy.isEnabled(bundleID: "com.google.Chrome", overrides: [:]))
    }

    func testOverridesWin() {
        XCTAssertTrue(AppPolicy.isEnabled(bundleID: "com.apple.Terminal", overrides: ["com.apple.Terminal": true]))
        XCTAssertFalse(AppPolicy.isEnabled(bundleID: "com.apple.TextEdit", overrides: ["com.apple.TextEdit": false]))
    }

    func testOwnAppAndMissingIDNeverChecked() {
        XCTAssertFalse(AppPolicy.isEnabled(bundleID: AppPolicy.ownBundleID, overrides: [AppPolicy.ownBundleID: true]))
        XCTAssertFalse(AppPolicy.isEnabled(bundleID: nil, overrides: [:]))
    }

    func testSecureAndSearchFieldsNeverChecked() {
        XCTAssertFalse(FieldPolicy.isEligible(role: "AXTextField", subrole: "AXSecureTextField"))
        XCTAssertFalse(FieldPolicy.isEligible(role: "AXTextField", subrole: "AXSearchField"))
        XCTAssertFalse(FieldPolicy.isEligible(role: "AXTextArea", subrole: "AXSecureTextField"))
    }

    func testRoles() {
        XCTAssertTrue(FieldPolicy.isEligible(role: "AXTextArea", subrole: nil))
        XCTAssertEqual(FieldPolicy.isEligible(role: "AXTextField", subrole: nil), FieldPolicy.checkSingleLineFields)
        XCTAssertFalse(FieldPolicy.isEligible(role: "AXComboBox", subrole: nil))
        XCTAssertFalse(FieldPolicy.isEligible(role: "AXButton", subrole: nil))
        XCTAssertFalse(FieldPolicy.isEligible(role: nil, subrole: nil))
    }

    /// Both roles, so that no name depends on the kind of field.
    private func isChecked(_ names: String...) -> Bool {
        let results = ["AXTextField", "AXTextArea"].map { FieldPolicy.isEligible(role: $0, subrole: nil, names: names) }
        XCTAssertEqual(results[0], results[1], "\(names) depends on the role")
        return results[0]
    }

    func testSensitiveAndUtilityNamesAreBlocked() {
        for name in [
            "Enter your password", "Password", "Senha", "Digite sua senha", "Confirmar senha", "new_password", "newPassword",
            "currentPassword", "passwordField", "PASSWORD", "password1", "senha2", "senhas", "apiKey", "API_KEY", "api-key", "API key",
            "APIKey", "PINCode", "CPFField", "CPF", "CNPJ", "Número do cartão", "Cartão de crédito", "Credit card", "Card number", "cardNumber", "cvv", "CVC",
            "Código de verificação", "Código de segurança", "codigo acesso", "Passphrase", "2FA code", "Verification code",
            "Recovery phrase", "Seed phrase", "client_secret", "access_token", "privateKey", "Chave privada", "Frase secreta",
            "one-time code", "One time code", "OTP", "PIN", "ssn", "backupCode",
            "Buscar", "Busca", "Pesquisar", "Pesquisa", "Search mail", "searchBox", "Usuário", "Seu e-mail", "Your email", "E-mail", "Email",
            "Endereço de e-mail", "E-mail address", "username", "userName", "Nome de usuário", "Log in", "log-in", "signIn", "Sign up",
            "Filter files...", "Filtrar arquivos", "Filtro", "URL", "Path", "Caminho",
            "  Senha:  ", "Senha *", "🔒 Senha", "Co\u{0301}digo de seguranc\u{0327}a",
        ] { XCTAssertFalse(isChecked(name), "\(name) should be blocked") }
    }

    func testProseNamesAreChecked() {
        for name in [
            "Write your prompt to Claude", "spinner keyboard notes", "Assunto", "Subject", "Mensagem", "Corpo do e-mail", "Email body",
            "Escreva uma mensagem", "Message #general", "messageBody", "Título", "Observações para o usuário", "Comentário",
            "Desenhar", "Resenha do filme", "Pinned note", "Describe the path you took", "Notas",
            "Research notes", "Tokenization essay", "Secretary's report", "Opinion", "Shopping list", "", "…",
        ] { XCTAssertTrue(isChecked(name), "\(name) should be checked") }
        XCTAssertTrue(isChecked())
    }

    /// Whole-name patterns would miss "Email" beside another name if the names were joined.
    func testEachNameCountsOnItsOwn() {
        XCTAssertFalse(isChecked("field-17", "Email", "ana@example.com"))
        XCTAssertFalse(isChecked("Notas", "Senha"))
        XCTAssertFalse(isChecked("Senha", "Notas"))
        XCTAssertTrue(isChecked("credit", "card"), "two names must not form a phrase")
    }

    func testNormalizedNames() {
        for (raw, expected) in [("newPassword", "new password"), ("APIKey", "api key"), ("API_KEY", "api key"), ("2FA", "2fa"),
                                ("Código de Segurança", "codigo de seguranca"), ("--e-Mail--", "e mail"), ("  ", "")] {
            XCTAssertEqual(FieldPolicy.normalized(raw), expected, raw)
        }
    }

    /// A password field stays blocked whatever it is called.
    func testInnocentNameDoesNotUnlockASecureField() {
        XCTAssertFalse(FieldPolicy.isEligible(role: "AXTextField", subrole: "AXSecureTextField", names: ["Notas"]))
    }

    func testSettingsPersistence() {
        let suite = "lineright.tests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        let s = Settings(defaults: d)
        XCTAssertTrue(s.isEnabled)
        XCTAssertFalse(s.isAppEnabled("com.apple.Terminal"))
        s.setApp("com.apple.Terminal", enabled: true)
        s.isEnabled = false
        let again = Settings(defaults: d)
        XCTAssertTrue(again.isAppEnabled("com.apple.Terminal"))
        XCTAssertFalse(again.isEnabled)
    }
}

final class TextUtilsTests: XCTestCase {
    func testTrim() {
        let t = "This \n"
        XCTAssertEqual(TextUtils.trimmed(NSRange(location: 0, length: 6), in: t), NSRange(location: 0, length: 4))
        XCTAssertEqual(TextUtils.trimmed(NSRange(location: 4, length: 2), in: t).length, 0)
        XCTAssertEqual(TextUtils.trimmed(NSRange(location: 0, length: 3), in: "😀 x"), NSRange(location: 0, length: 2))
    }

    func testChangedSpan() {
        let span = TextUtils.changedSpan(old: "He go home", new: "He goes home")
        XCTAssertEqual(span.old, NSRange(location: 5, length: 0))
        XCTAssertEqual(span.new, NSRange(location: 5, length: 2))
        let same = TextUtils.changedSpan(old: "abc", new: "abc")
        XCTAssertEqual(same.new.length, 0)
        let rep = TextUtils.changedSpan(old: "buyed a", new: "bought a")
        XCTAssertEqual(("bought a" as NSString).substring(with: rep.new), "ought")
    }

    func testReplacing() {
        XCTAssertEqual(TextUtils.replacing(NSRange(location: 3, length: 2), in: "He go.", with: "went"), "He went.")
        XCTAssertNil(TextUtils.replacing(NSRange(location: 3, length: 9), in: "He go.", with: "x"))
    }

    func testNeedsPaste() {
        XCTAssertFalse(TextUtils.needsPaste("bought"))
        XCTAssertFalse(TextUtils.needsPaste("maçã"))
        XCTAssertTrue(TextUtils.needsPaste("😀"))
        XCTAssertTrue(TextUtils.needsPaste("a\nb"))
    }
}

final class KeyboardModeTests: XCTestCase {
    // "I has a apple. Teh cat."  has = 2..5, a = 6..7, Teh = 15..18
    let ranges = [NSRange(location: 2, length: 3), NSRange(location: 6, length: 1), NSRange(location: 15, length: 3)]

    func testCaretInsideIssue() {
        XCTAssertEqual(KeyboardMode.issueIndex(atCaret: 16, ranges: ranges), 2)
        XCTAssertEqual(KeyboardMode.issueIndex(atCaret: 3, ranges: ranges), 0)
    }

    func testCaretAtEdgesCountsAsUnder() {
        XCTAssertEqual(KeyboardMode.issueIndex(atCaret: 15, ranges: ranges), 2)
        XCTAssertEqual(KeyboardMode.issueIndex(atCaret: 18, ranges: ranges), 2) // just typed "Teh"
    }

    func testNearestBefore() {
        XCTAssertEqual(KeyboardMode.issueIndex(atCaret: 12, ranges: ranges), 1)
        XCTAssertEqual(KeyboardMode.issueIndex(atCaret: 30, ranges: ranges), 2)
    }

    func testNothingBeforeCaret() {
        XCTAssertNil(KeyboardMode.issueIndex(atCaret: 0, ranges: ranges))
        XCTAssertNil(KeyboardMode.issueIndex(atCaret: 5, ranges: []))
    }

    func testOverlapPicksEarliestStart() {
        let r = [NSRange(location: 4, length: 4), NSRange(location: 2, length: 6)]
        XCTAssertEqual(KeyboardMode.issueIndex(atCaret: 5, ranges: r), 1)
    }

    func testUnsortedNearestBefore() {
        let r = [NSRange(location: 10, length: 2), NSRange(location: 0, length: 3)]
        XCTAssertEqual(KeyboardMode.issueIndex(atCaret: 20, ranges: r), 0)
    }

    func testAnnouncement() {
        XCTAssertEqual(KeyboardMode.announcement(kind: .spelling, matched: "Teh", replacements: ["The", "Ten"]),
                       L("Spelling: Teh. Suggestion: The", "Ortografia: Teh. Sugestão: The"))
        XCTAssertEqual(KeyboardMode.announcement(kind: .grammar, matched: "has", replacements: []),
                       L("Grammar: has. No suggested fix.", "Gramática: has. Nenhuma correção sugerida."))
        XCTAssertEqual(KeyboardMode.announcement(kind: .style, matched: "  ", replacements: [""]),
                       L("Style:   . Suggestion: remove it", "Estilo:   . Sugestão: remover"))
    }

    func testMoveWraps() {
        XCTAssertEqual(KeyboardMode.move(0, count: 3, forward: true), 1)
        XCTAssertEqual(KeyboardMode.move(2, count: 3, forward: true), 0)
        XCTAssertEqual(KeyboardMode.move(0, count: 3, forward: false), 2)
        XCTAssertEqual(KeyboardMode.move(0, count: 0, forward: true), 0)
    }

    func testValueOffsetForSelectionOffset() {
        // Two blocks "Hello" and "World": value "Hello\nWorld", selection space has no "\n".
        let map = OffsetMap(value: "Hello\nWorld", leafTexts: ["Hello", "World"])
        XCTAssertEqual(map.valueOffset(forSelectionOffset: 3), 3)
        XCTAssertEqual(map.valueOffset(forSelectionOffset: 5), 5)  // end of first block
        XCTAssertEqual(map.valueOffset(forSelectionOffset: 7), 8)  // "Wo|rld"
        XCTAssertEqual(map.valueOffset(forSelectionOffset: 10), 11)
        XCTAssertEqual(map.valueOffset(forSelectionOffset: 50), 11)
        XCTAssertEqual(OffsetMap.identity(length: 9).valueOffset(forSelectionOffset: 4), 4)
    }
}

final class UnderlineDiffTests: XCTestCase {
    private func k(_ loc: Int, _ len: Int, _ rule: String) -> IssueKey { IssueKey(location: loc, length: len, ruleID: rule) }

    func testFirstResultIsAllNew() {
        XCTAssertEqual(UnderlineDiff.fresh(previous: [], current: [k(0, 3, "A"), k(5, 2, "B")]), [k(0, 3, "A"), k(5, 2, "B")])
    }

    func testUnchangedIsStatic() {
        let prev: Set = [k(0, 3, "A"), k(5, 2, "B")]
        XCTAssertTrue(UnderlineDiff.fresh(previous: prev, current: [k(0, 3, "A"), k(5, 2, "B")]).isEmpty)
    }

    func testNewRangeOrRuleFades() {
        let prev: Set = [k(0, 3, "A")]
        XCTAssertEqual(UnderlineDiff.fresh(previous: prev, current: [k(0, 3, "A"), k(0, 3, "B"), k(1, 3, "A")]),
                       [k(0, 3, "B"), k(1, 3, "A")])
    }

    func testRemovedIssuesAreIgnored() {
        XCTAssertTrue(UnderlineDiff.fresh(previous: [k(0, 3, "A"), k(9, 1, "Z")], current: [k(0, 3, "A")]).isEmpty)
    }

    func testMatchKey() {
        XCTAssertEqual(Match(offset: 4, length: 2, message: "m", ruleID: "R").key, k(4, 2, "R"))
    }
}

final class PopupCopyTests: XCTestCase {
    func testGenericSpellingMessageIsDropped() {
        XCTAssertNil(PopupCopy.explanation(kind: .spelling, title: "Spelling mistake", message: "Possible spelling mistake found."))
        XCTAssertNil(PopupCopy.explanation(kind: .spelling, title: "", message: "Possível erro ortográfico."))
    }

    func testUsefulMessageIsKept() {
        let m = "Possible spelling mistake. Did you mean “bought”, the past tense form of the verb ‘buy’?"
        XCTAssertEqual(PopupCopy.explanation(kind: .spelling, title: "Spelling mistake", message: m), m)
        XCTAssertEqual(PopupCopy.explanation(kind: .grammar, title: "Word repetition", message: "Possible typo: you repeated a word."),
                       "Possible typo: you repeated a word.")
    }

    func testTitleIsTheFallbackUnlessItOnlyNamesTheKind() {
        XCTAssertEqual(PopupCopy.explanation(kind: .grammar, title: "Agreement error", message: ""), "Agreement error")
        XCTAssertNil(PopupCopy.explanation(kind: .grammar, title: "Grammar", message: ""))
        XCTAssertNil(PopupCopy.explanation(kind: .spelling, title: "Spelling mistake", message: "  "))
    }

    func testChangeLabel() {
        XCTAssertEqual(PopupCopy.change(from: "has went", to: "have gone"), "has went → have gone")
        XCTAssertEqual(PopupCopy.change(from: "the the", to: "the"), "the the → the")
        XCTAssertEqual(PopupCopy.change(from: "very", to: ""), L("Remove “very”", "Remover “very”"))
        XCTAssertEqual(PopupCopy.change(from: nil, to: "The"), "The")
    }

    func testShortLanguageCode() {
        XCTAssertEqual(CheckLanguage.english.shortCode, "EN")
        XCTAssertEqual(CheckLanguage.portuguese.shortCode, "PT")
    }
}

final class SentenceContextTests: XCTestCase {
    private func context(_ word: String, in text: String, words: Int = 6) -> SentenceContext? {
        SentenceContext(around: (text as NSString).range(of: word), in: text, words: words)
    }

    func testStaysInsideTheSentence() {
        let c = context("excessão", in: "Oi, tudo bem? Toda regra tem uma excessão nesse caso. Até logo.")
        XCTAssertEqual(c?.before, "Toda regra tem uma ")
        XCTAssertEqual(c?.after, " nesse caso.")
    }

    func testStaysInsideTheParagraph() {
        let c = context("Teh", in: "First line\nTeh fox 🦊 jumps\nLast line")
        XCTAssertEqual(c?.before, "")
        XCTAssertEqual(c?.after, " fox 🦊 jumps")
    }

    func testCutsLongSentencesAtWords() {
        let c = context("X", in: "a b c d X e f g h", words: 2)
        XCTAssertEqual(c?.before, "…c d ")
        XCTAssertEqual(c?.after, " e f…")
    }

    func testDotsInsideWordsDoNotEndTheSentence() {
        let c = context("teh", in: "Open 3.5 or example.com for teh file v1.2 now")
        XCTAssertEqual(c?.before, "Open 3.5 or example.com for ")
        XCTAssertEqual(c?.after, " file v1.2 now")
    }

    func testNothingAroundOrOutOfBounds() {
        XCTAssertNil(context("Teh", in: "Teh."))
        XCTAssertNil(SentenceContext(around: NSRange(location: 3, length: 9), in: "short"))
        XCTAssertNil(SentenceContext(around: NSRange(location: NSNotFound, length: 0), in: "short"))
    }

    func testOffsetsAreUTF16() {
        let text = "👩‍👩‍👧 likes teh park"
        XCTAssertEqual(context("teh", in: text)?.before, "👩‍👩‍👧 likes ")
    }
}

final class PaletteTests: XCTestCase {
    private func luminance(_ rgb: UInt32) -> Double {
        func channel(_ shift: UInt32) -> Double {
            let c = Double((rgb >> shift) & 255) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
    }

    private func ratio(_ a: UInt32, _ b: UInt32) -> Double {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    private func check(_ fg: Palette, on bg: Palette, normal: Double, contrast: Double, line: UInt = #line) {
        let (f, b) = (fg.values, bg.values)
        XCTAssertGreaterThanOrEqual(ratio(f.light, b.light), normal, "\(fg) on \(bg), light", line: line)
        XCTAssertGreaterThanOrEqual(ratio(f.dark, b.dark), normal, "\(fg) on \(bg), dark", line: line)
        XCTAssertGreaterThanOrEqual(ratio(f.contrastLight, b.contrastLight), contrast, "\(fg) on \(bg), contrast light", line: line)
        XCTAssertGreaterThanOrEqual(ratio(f.contrastDark, b.contrastDark), contrast, "\(fg) on \(bg), contrast dark", line: line)
    }

    func testTextIsReadable() {
        for text in [Palette.ink, .muted, .spelling, .grammar, .style, .fixedFg] {
            check(text, on: .surfaceCard, normal: 4.5, contrast: 7)
        }
        check(.fixedFg, on: .fixedBg, normal: 4.5, contrast: 7)
        check(.onAction, on: .action, normal: 4.5, contrast: 7)
        check(.onAction, on: .actionHover, normal: 4.5, contrast: 7)
        check(.onBrand, on: .brand, normal: 4.5, contrast: 7)
        for text in [Palette.ink, .muted] { check(text, on: .header, normal: 4.5, contrast: 7) }
        check(.onSelected, on: .selected, normal: 4.5, contrast: 7)
        check(.brandMark, on: .surfaceCard, normal: 4.5, contrast: 7)
        for text in [Palette.spelling, .grammar, .style] { check(text, on: .surfacePanel, normal: 4.5, contrast: 7) }
        check(.ink, on: .surfacePanel, normal: 4.5, contrast: 7)
        check(.muted, on: .surfacePanel, normal: 4.5, contrast: 7)
        check(.spelling, on: .spellingTint, normal: 4.5, contrast: 7)
        check(.grammar, on: .grammarTint, normal: 4.5, contrast: 7)
        check(.style, on: .styleTint, normal: 4.5, contrast: 7)
    }

    func testControlsAndFocusAreVisible() {
        for surface in [Palette.surfaceCard, .surfacePanel, .header] {
            check(.controlLine, on: surface, normal: 3, contrast: 4.5)
            check(.focus, on: surface, normal: 3, contrast: 4.5)
        }
    }
}

final class SetupStateTests: XCTestCase {
    func testAppsTurnedOffListsOnlyTheOwnersOffChoices() {
        let d = UserDefaults(suiteName: "SetupStateTests")!
        d.removePersistentDomain(forName: "SetupStateTests")
        let s = Settings(defaults: d)
        s.setApp("com.apple.mail", enabled: false)
        s.setApp("com.tinyspeck.slackmacgap", enabled: false)
        s.setApp("com.apple.Terminal", enabled: true)
        XCTAssertEqual(s.appsTurnedOff, ["com.apple.mail", "com.tinyspeck.slackmacgap"])
    }

    func testSetupState() {
        XCTAssertEqual(SetupState(trusted: true, checker: true), .ready)
        XCTAssertEqual(SetupState(trusted: false, checker: true), .needsSetup)
        XCTAssertEqual(SetupState(trusted: true, checker: false), .needsSetup)
        XCTAssertEqual(SetupState(trusted: true, checker: nil), .checking)
        XCTAssertEqual(SetupState(trusted: false, checker: nil), .needsSetup)
    }
}
