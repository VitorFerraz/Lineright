import Foundation
import NaturalLanguage
import XCTest
@testable import LinerightCore

final class BilingualTests: XCTestCase {
    func testPlanProtectsCoordinatesAndUsesFieldContext() {
        let text = "😀 Bom dia! Please send the file.\nAté amanhã."
        let plan = LanguagePlan(text)
        XCTAssertEqual(plan.blocks.map(\.language), [.portuguese, .english, .portuguese])
        XCTAssertEqual(plan.language(in: (text as NSString).range(of: "file")), .english)
        XCTAssertEqual(LanguagePlan("OK", previous: .portuguese).dominant, .portuguese)
        XCTAssertTrue(LanguagePlan("`hello()` 👋").blocks.isEmpty)
        XCTAssertEqual(LanguagePlan(text, override: .english).blocks.map(\.language), [.english])
    }

    func testForeignTermsAndGrammarAreIndependent() async throws {
        let checker = BilingualChecker { part, lang in
            guard lang == .portuguese else { return [] }
            let range = (part as NSString).range(of: "deploy")
            return [Match(offset: range.location, length: range.length, message: "", issueType: "misspelling")]
        }
        let text = "😀 Os arquivo do deploy chegaram."
        let result = try await checker.check(text)
        XCTAssertEqual(result.matches.map { $0.matchedText(in: text) }, ["arquivo"])
        XCTAssertEqual(result.matches.first?.replacements, ["arquivos"])
        XCTAssertEqual(result.plan.language(in: (text as NSString).range(of: "deploy")), .english)
        let cached = try await checker.check(text)
        XCTAssertEqual(cached.requests, 0)
        let fixed = try await checker.check(text, override: .portuguese)
        XCTAssertEqual(fixed.matches.count, 2)
        let protected = try await checker.check(text, words: ["arquivo"])
        XCTAssertTrue(protected.matches.isEmpty)
    }

    func testSecondaryCorrectionAndPartialFailure() async throws {
        let checker = BilingualChecker { part, lang in
            let range = (part as NSString).range(of: "relatrio")
            if lang == .portuguese && part.contains("today") { throw LanguageToolError.badResponse }
            return [Match(offset: range.location, length: range.length, message: "",
                          replacements: [lang == .portuguese ? "relatório" : "relation"], issueType: "misspelling")]
        }
        let result = try await checker.check("Please send the relatrio tomorrow.")
        XCTAssertEqual(result.matches.first?.language, .portuguese)
        XCTAssertEqual(result.matches.first?.replacements, ["relatório"])
        XCTAssertEqual(result.plan.language(in: (result.plan.protected.text as NSString).range(of: "relatrio")), .portuguese)
        let partial = try await checker.check("Please send the relatrio today.")
        XCTAssertEqual(partial.failures, 1)
        XCTAssertEqual(partial.successes, 1)
    }

    func testCancelledCheckDoesNotPublish() async {
        let checker = BilingualChecker { _, _ in try await Task.sleep(nanoseconds: 1_000_000_000); return [] }
        let task = Task { try await checker.check("Hello!") }
        task.cancel()
        do { _ = try await task.value; XCTFail("Cancelled result returned") }
        catch { XCTAssertTrue(error is CancellationError) }
    }

    func testLongFieldReusesUnchangedBlocks() async throws {
        let checker = BilingualChecker { _, _ in [] }
        let text = String(repeating: "This is a complete sentence.\n", count: 680)
        let first = try await checker.check(text)
        XCTAssertLessThanOrEqual(first.requests, 11)
        let next = try await checker.check(text + "Please reply.")
        XCTAssertEqual(next.requests, 1)
        XCTAssertTrue(next.matches.isEmpty)
    }

    func testKeyboardActionsFollowEligibility() {
        XCTAssertEqual(KeyboardMode.actions(replacements: ["the"], kind: .spelling, original: "teh", selectedLanguage: .english),
                       [.replace(0), .ignore, .learn, .language(nil), .language(.portuguese)])
        XCTAssertEqual(KeyboardMode.actions(replacements: [], kind: .grammar, original: nil, selectedLanguage: nil),
                       [.ignore, .language(.portuguese), .language(.english)])
    }

    func testExactSnapshotAndSafeRejection() throws {
        var tracker = CheckTracker()
        let old = tracker.begin(text: "😀 café")
        XCTAssertFalse(tracker.accept(old, currentText: "😀 cafe\u{301}"))
        let next = tracker.begin(text: old.text)
        XCTAssertFalse(tracker.accept(old, currentText: old.text))
        tracker.invalidate()
        XCTAssertFalse(tracker.accept(next, currentText: next.text))
        let review = try XCTUnwrap(WritingReview(field: "Hello", selection: .init(location: 0, length: 0)))
        XCTAssertEqual(review.rejection(#"{"private content":"hello"}"#), "unexpected keys")
    }

    @MainActor func testLocalCorpus() async throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "bilingual", withExtension: "tsv", subdirectory: "Fixtures"))
        let rows = try String(contentsOf: url, encoding: .utf8).split(separator: "\n").dropFirst()
        XCTAssertEqual(rows.count, 120)
        guard let mode = ProcessInfo.processInfo.environment["LT_BENCH"] else { throw XCTSkip("Set LT_BENCH=baseline or current") }
        let client = LanguageToolClient()
        var times = [Double](), mono = [Double]()
        var totals = [String: [Int]]()
        for (index, row) in rows.enumerated() {
            let fields = row.components(separatedBy: "\t") + ["", "", ""]
            let group = (index.isMultiple(of: 2) ? "calibration/" : "evaluation/") + fields[0]
            let text = fields[1], protected = ProtectedText(text)
            let start = ProcessInfo.processInfo.systemUptime
            let matches: [Match]
            if mode == "baseline" {
                let recognizer = NLLanguageRecognizer()
                recognizer.languageConstraints = [.english, .portuguese]
                recognizer.processString(protected.prose)
                let pt = LanguageChooser.wordCount(protected.prose) >= 4 && recognizer.dominantLanguage == .portuguese
                matches = try await client.check(text: text, language: pt ? .portuguese : .english)
            } else {
                let report = try await BilingualChecker(request: client.check).check(text)
                XCTAssertEqual(report.failures, 0)
                matches = report.matches
            }
            times.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
            if ["pt", "en"].contains(fields[0]) { mono.append(times.last!) }
            let found = matches.filter { protected.allows($0.range) }
            let correct = found.contains { $0.matchedText(in: text) == fields[2] && $0.replacements.contains(fields[3]) }
            let falseAlerts = found.filter { fields[2].isEmpty || $0.matchedText(in: text) != fields[2] }.count
            if !fields[4].isEmpty { XCTAssertTrue(text.contains(fields[4])) }
            let counts = [falseAlerts, correct ? 1 : 0, fields[2].isEmpty ? 0 : 1]
            totals[group] = zip(totals[group] ?? [0,0,0], counts).map(+)
        }
        times.sort()
        mono.sort()
        print(mode, "monolingual p50/p95 ms", mono[19], mono[37])
        for key in totals.keys.sorted() { print(mode, key, "false/correct/expected", totals[key]!) }
        print(mode, "p50/p95 ms", times[60], times[113])
    }
}
