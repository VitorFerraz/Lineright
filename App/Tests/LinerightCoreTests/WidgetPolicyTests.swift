import LinerightCore
import XCTest

final class WidgetPolicyTests: XCTestCase {
    private func shows(_ text: String) -> (field: Bool, area: Bool) {
        (WidgetPolicy.showsWidget(text: text, role: "AXTextField"), WidgetPolicy.showsWidget(text: text, role: "AXTextArea"))
    }

    func testTextWithoutProseHidesTheWidgetInAnyField() {
        for text in ["/Users/ana/Downloads", "~/Meus Documentos/abc", #"C:\Users\ana"#, "https://a.com/x", "ana@ex.com.br", "123.456.789-00",
                     "Primetime.2026.1080p.AMZN.WEB-DL.DDP2.0.H.264.DUAL-Full3R.mkv",
                     "", "   \n\t", "...", "🎉🎉", "42", "__ __ __", "R$ 1.200,50", "`let x = 1`", "/Users/ana/a\n/Users/ana/b"] {
            XCTAssertFalse(shows(text).field, text)
            XCTAssertFalse(shows(text).area, text)
        }
    }

    func testFewWordsHideTheWidgetOnlyInSingleLineFields() {
        for text in ["Downloads", "filmes, dublado", "Reuniao amanha", "Oi 👋", "Relatório 2026", "don't stop", "veja https://a.com/x agora"] {
            XCTAssertFalse(shows(text).field, text)
            XCTAssertTrue(shows(text).area, text)
        }
    }

    func testThreeWordsShowTheWidget() {
        for text in ["Reuniao amanha cedo", "Ela foi embora ontem.", "Please send teh plan", "veja isto em https://a.com/x"] {
            XCTAssertTrue(shows(text).field, text)
            XCTAssertTrue(shows(text).area, text)
        }
    }

    func testUnknownRoleCountsAsMultiline() {
        XCTAssertTrue(WidgetPolicy.showsWidget(text: "Oi", role: nil))
    }
}
