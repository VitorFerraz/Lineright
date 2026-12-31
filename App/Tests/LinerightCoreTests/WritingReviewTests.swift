import Foundation
@testable import LinerightCore
import XCTest

final class WritingReviewTests: XCTestCase {
    func testMeaningGuardrails() throws {
        func check(_ text: String, _ output: String) throws -> String? {
            let plan = try XCTUnwrap(WritingReview(field: text, selection: .init(location: 0, length: 0)))
            let data = try JSONEncoder().encode(["edit": output])
            return plan.validated(String(decoding: data, as: UTF8.self))
        }
        XCTAssertNil(try check("Don't ship before Friday.", "Ship before Friday."))
        XCTAssertNil(try check("Send it before Friday.", "Send it by Friday."))
        XCTAssertNil(try check("Não envie até amanhã.", "Envie até amanhã."))
        XCTAssertNil(try check("Please send the report now.", "Envie o relatório agora."))
        XCTAssertEqual(try check("I can't send it.", "I cannot send it."), "I cannot send it.")
    }

    func testCurlyClosingQuote() throws {
        let plan = try XCTUnwrap(WritingReview(field: "The delivery are late.", selection: .init(location: 0, length: 0)))
        XCTAssertEqual(plan.validated("{\"edit\":\"The delivery is late.”}"), "The delivery is late.")
        XCTAssertNil(plan.rejection("{\"edit\":\"The delivery is late.”}"))
        XCTAssertNil(plan.validated("{\"edit\":\"The delivery is late."))
        XCTAssertNil(plan.validated("{\"edit\":\"The delivery is late.\",\"x\":\"y”}"))
    }

    func testTrailingDateIsNotAFileSuffix() throws {
        let text = "I haven't agreed to pay $90 on 04/05"
        let plan = try XCTUnwrap(WritingReview(field: text, selection: .init(location: 0, length: 0)))
        XCTAssertEqual(plan.suffix, "")
        XCTAssertEqual(plan.validated(#"{"edit":"I haven't agreed to pay [[MG0]] on [[MG1]]."}"#), text + ".")
    }

    func testOnlyEnglishHintsInMixedPrompt() throws {
        let text = "Bom dia! We needs help."
        let plan = try XCTUnwrap(WritingReview(field: text, selection: .init(location: 0, length: 0), plan: LanguagePlan(text)))
        var pt = Match(offset: 0, length: 3, message: "", replacements: ["wrongHint"])
        pt.language = .portuguese
        var en = Match(offset: 12, length: 5, message: "", replacements: ["correctHint"])
        en.language = .english
        let prompt = try JSONDecoder().decode([String].self, from: plan.request(mode: .grammar, matches: [pt, en]))
        XCTAssertEqual(prompt.count, 4)
        XCTAssertTrue(prompt[0].contains("bilingual"))
        XCTAssertTrue(prompt[0].contains("correctHint"))
        XCTAssertFalse(prompt[0].contains("wrongHint"))
    }

    private let path = #"/Users/ana/Downloads/Cursos/Oficina\ de\ Redação\ 2D/Aula\ 05\ -\ Exercícios\ de\ Revisão\ e\ Pontuação.mp4"#

    func testTrailingPathNeverEntersRequestOrReplacement() throws {
        let text = "os video estão aqui: " + path
        let plan = try XCTUnwrap(WritingReview(field: text, selection: NSRange(location: 0, length: 0)))
        let hint = Match(offset: 0, length: text.utf16.count, message: "", replacements: ["broken"])
        let data = try plan.request(mode: .grammar, matches: [hint])
        let request = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(request.contains("Downloads"))
        XCTAssertFalse(request.contains("broken"))
        let result = try XCTUnwrap(plan.validated(#"{"edit":"Os vídeos estão aqui:"}"#))
        XCTAssertEqual(TextUtils.replacing(plan.range, in: text, with: result), "Os vídeos estão aqui: " + path)
        XCTAssertEqual(result + plan.suffix, "Os vídeos estão aqui: " + path)
        XCTAssertNil(WritingReview(field: text, selection: (text as NSString).range(of: "Aula")))
    }

    func testHintsOnlyForEnglish() throws {
        func request(_ text: String) throws -> String {
            let plan = try XCTUnwrap(WritingReview(field: text, selection: NSRange(location: 0, length: 0)))
            let hint = Match(offset: 0, length: 5, message: "", replacements: ["jogar"])
            return String(decoding: try plan.request(mode: .grammar, matches: [hint]), as: UTF8.self)
        }
        XCTAssertFalse(try request("eu gotar de comer banana no cafe da manha").contains("jogar"))
        XCTAssertTrue(try request("i has eaten bananas at breakfast today").contains("jogar"))
    }

    func testInlineURLDictionaryAndChangedNumber() throws {
        let text = "Veja https://example.org/Doc?q=A%20B&id=4 com Ana amanhã."
        let plan = try XCTUnwrap(WritingReview(field: text, selection: .init(location: 0, length: 0), words: ["Ana"]))
        XCTAssertEqual(plan.protected.masked, "Veja [[MG0]] com [[MG1]] amanhã.")
        XCTAssertEqual(plan.validated(#"{"edit":"Confira [[MG0]] com [[MG1]] amanhã."}"#),
                       text.replacingOccurrences(of: "Veja", with: "Confira"))
        XCTAssertNil(plan.validated(#"{"edit":"Veja [[MG0]] com Anna amanhã."}"#))
        XCTAssertNil(plan.validated(#"{"edit":"Veja [[MG0]] com [[MG1]] às 9."}"#))
    }

    func testSelectionAndFallbackParagraph() throws {
        let prefix = String(repeating: "Hello! ", count: 200) + "\n"
        let text = prefix + "She are happy.\nNext line."
        let range = (text as NSString).range(of: "She are happy.")
        let plan = try XCTUnwrap(WritingReview(field: text, selection: .init(location: range.location + 1, length: 0)))
        XCTAssertEqual(plan.range, range)
        XCTAssertNil(plan.validated("OK"))
        XCTAssertNil(plan.validated(#"{"edit":"OK"}"#))
        XCTAssertNil(plan.validated(#"{"edit":"She is happy.\nMore"}"#))
        XCTAssertEqual(plan.validated(#"{"edit":"She is happy."}"#), "She is happy.")
    }

    func testSyntheticWritingBench() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let directory = env["WRITING_BENCH"], let model = env["GEMMA_IMPORT"],
              let helper = env["GEMMA_HELPER"] else { throw XCTSkip("Optional synthetic writing benchmark") }
        let process = Process(), input = Pipe(), output = Pipe()
        let client = LanguageToolClient()
        process.executableURL = URL(fileURLWithPath: helper)
        process.arguments = [model, "--review"]
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        defer { try? input.fileHandleForWriting.close(); process.waitUntilExit() }
        for file in ["cases", "heldout", "meaning", "mixed"] {
            let rows = try String(contentsOfFile: "\(directory)/\(file).tsv", encoding: .utf8).split(separator: "\n").dropFirst()
            var exact = 0, references = 0, abstained = 0
            for (index, row) in rows.enumerated() {
                let fields = row.components(separatedBy: "\t") + [""]
                let text = fields[2]
                let mode = WritingMode.allCases.first { $0.rawValue.lowercased() == fields[1] } ?? .grammar
                let languagePlan: LanguagePlan
                if file == "mixed" {
                    let report = try await BilingualChecker(request: client.check).check(text)
                    XCTAssertEqual(report.failures, 0)
                    languagePlan = report.plan
                } else { languagePlan = LanguagePlan(text) }
                let plan = try XCTUnwrap(WritingReview(field: text, selection: .init(location: 0, length: 0), plan: languagePlan))
                try input.fileHandleForWriting.write(contentsOf: plan.request(mode: mode, matches: []))
                var data = Data()
                while data.last != 10 {
                    let chunk = output.fileHandleForReading.availableData
                    guard !chunk.isEmpty else { throw CocoaError(.fileReadUnknown) }
                    data.append(chunk)
                }
                let answer = try JSONDecoder().decode(String.self, from: data)
                let edit = plan.validated(answer).map { $0 + plan.suffix }
                if edit == nil { abstained += 1 }
                if !fields[3].isEmpty {
                    references += 1
                    if edit == fields[3] { exact += 1 }
                }
                if file == "meaning" || file == "mixed" {
                    print("Synthetic", file, index + 1, edit ?? "abstained")
                }
            }
            print("Synthetic", file, "exact", exact, "references", references, "abstained", abstained, "total", rows.count)
        }
    }

    func testNativeReview() throws {
        guard let model = ProcessInfo.processInfo.environment["GEMMA_IMPORT"],
              let helper = ProcessInfo.processInfo.environment["GEMMA_HELPER"] else {
            throw XCTSkip("Set GEMMA_IMPORT and GEMMA_HELPER to test native MLX")
        }
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: helper)
        process.arguments = [model, "--review"]
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        let plans = try ["She are happy.", "Os custos caiu ontem.", "Esses arquivo estão aqui: " + path].map {
            try XCTUnwrap(WritingReview(field: $0, selection: NSRange(location: 0, length: 0)))
        }
        for plan in plans { try input.fileHandleForWriting.write(contentsOf: plan.request(mode: .grammar, matches: [])) }
        try input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        let lines = data.split(separator: 10)
        XCTAssertEqual(lines.count, plans.count)
        for (plan, line) in zip(plans, lines) {
            let answer = try JSONDecoder().decode(String.self, from: line)
            let edit = try XCTUnwrap(plan.validated(answer), answer)
            XCTAssertNotEqual(plan.original, edit, answer)
            if plan.field.hasSuffix(path) {
                XCTAssertTrue(try XCTUnwrap(TextUtils.replacing(plan.range, in: plan.field, with: edit)).hasSuffix(path))
            }
        }
    }
}
