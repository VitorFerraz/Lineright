import Foundation
@testable import LinerightCore
import XCTest

final class ProtectedTextTests: XCTestCase {
    func testFilePathAndShellPromptAreOpaque() {
        let path = #"**~** **➜** **/Users/ana/Downloads/Cursos/Oficina\\ de\\ Redação\\ 2D/Aula\\ 05\\ -\\ Exercícios\\ de\\ Revisão\\ e\\ Pontuação.mp4**"#
        let source = "Eu quero que você transcreva esse vídeo Aula 05 - Exercícios de Revisão e Pontuação\nlocalizado aqui: " + path
        let locked = ProtectedText(source)
        XCTAssertFalse(locked.masked.contains("Users"))
        XCTAssertFalse(locked.allows((source as NSString).range(of: "Pontuação.mp4")))
        let edited = locked.masked.replacingOccurrences(of: "esse vídeo", with: "este vídeo")
        XCTAssertEqual(locked.restore(edited), source.replacingOccurrences(of: "esse vídeo", with: "este vídeo"))
        XCTAssertFalse(locked.preserves(source.replacingOccurrences(of: "Aula", with: "Áula")))
        XCTAssertNil(locked.restore(edited + ".mp4"))
    }

    func testMissingDuplicatedChangedOrReorderedLiteralsFailClosed() {
        let original = "Confira https://ex.org/A?q=7&x=2 e `foo()`"
        let locked = ProtectedText(original)
        XCTAssertEqual(locked.restore(locked.masked), original)
        for invalid in ["Confira", "[[MG1]] [[MG0]]", "[[MG0]] [[MG0]] [[MG1]]",
                        "[[MG0]]X [[MG1]]", "[[MG0]] [[MG1]] https://new.org"] {
            XCTAssertNil(locked.restore(invalid))
        }
    }

    func testLiteralBytesAreNotUnicodeNormalized() {
        let locked = ProtectedText("📁 veja /Users/João/Minhas fotos/ação.png")
        XCTAssertFalse(locked.preserves(locked.text.decomposedStringWithCanonicalMapping))
        XCTAssertTrue(locked.allows((locked.text as NSString).range(of: "veja")))
        XCTAssertFalse(locked.allows((locked.text as NSString).range(of: "fotos")))
    }
}
