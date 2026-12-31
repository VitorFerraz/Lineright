import AppKit
import AXKit
@testable import Lineright
import LinerightCore
import XCTest

/// Drives the real engine: a window with real AppKit fields, read through the Accessibility API (a
/// process may read itself without the permission), and `StubChecker` in place of LanguageTool.
/// Focus is reported by hand, because the tracker ignores its own process.
final class EngineE2ETests: XCTestCase {
    /// A plain field that can claim to be a password field, like a web input when its `type` changes.
    /// Unlike a real one it still hands out its text, so a missing guard shows up in `checker.received`.
    private final class SwitchableField: NSTextField {
        var isSecure = false
        override func accessibilitySubrole() -> NSAccessibility.Subrole? { isSecure ? .secureTextField : nil }
    }

    /// This process, with the bundle id that `xctest` lacks: the engine checks no app without one.
    private final class ThisApp: NSRunningApplication, @unchecked Sendable {
        override var bundleIdentifier: String? { "io.github.vitorferraz.lineright.e2e" }
        override var processIdentifier: pid_t { getpid() }
    }

    private static let secret = "my hunterteh secret phrase"
    private static let prose = "Please send teh plan today."

    private static var launched = false
    private var checker: StubChecker!
    private var engine: Engine!
    private var settings: Settings!
    private var window: NSWindow!
    private var suite = ""
    private var logFile: URL!
    private var realLog: URL!
    private let app: NSRunningApplication = ThisApp()

    override func setUpWithError() throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        if !Self.launched { NSApp.finishLaunching(); Self.launched = true }
        realLog = Log.fileURL
        logFile = FileManager.default.temporaryDirectory.appendingPathComponent("lineright-e2e-\(UUID().uuidString).log")
        Log.fileURL = logFile
        checker = try StubChecker()
        suite = "lineright.e2e.\(UUID().uuidString)"
        settings = Settings(defaults: UserDefaults(suiteName: suite)!)
        engine = Engine(settings: settings)
        engine.client.baseURL = checker.url
        let screen = try XCTUnwrap(NSScreen.screens.first, "These tests need a screen").visibleFrame
        window = NSWindow(contentRect: NSRect(x: screen.minX + 60, y: screen.minY + 60, width: 460, height: 220),
                          styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = suite
        window.orderFrontRegardless()
        XCTAssertTrue(settings.isAppEnabled(app.bundleIdentifier))
    }

    override func tearDown() {
        engine.focusChanged(app: app, element: nil)
        window.close()
        checker.stop()
        spin(0.05)
        Log.fileURL = realLog
        try? FileManager.default.removeItem(at: logFile)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    // MARK: helpers

    private func spin(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func waitUntil(_ what: String, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line,
                           _ condition: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !condition(), Date() < end { spin(0.02) }
        XCTAssertTrue(condition(), "Timed out: \(what)", file: file, line: line)
    }

    /// Longer than the first check (0.05 s), the debounce (0.6 s) and the anchor timer (0.25 s).
    private func waitForAnyCheck() { spin(1.2) }

    /// Puts `view` in the window and returns it as other apps see it.
    private func place(_ view: NSView, _ frame: NSRect = NSRect(x: 20, y: 150, width: 400, height: 24),
                       file: StaticString = #filePath, line: UInt = #line) throws -> AXElement {
        window.contentView?.subviews.forEach { $0.removeFromSuperview() }
        view.frame = frame
        window.contentView?.addSubview(view)
        spin(0.02)
        let root = try XCTUnwrap(AXKit.application(pid: app.processIdentifier).elements(kAXWindowsAttribute)
            .first { $0.string(kAXTitleAttribute) == suite }, "The window is not in the Accessibility tree", file: file, line: line)
        return try XCTUnwrap(root.findFirst { [kAXTextFieldRole, kAXTextAreaRole].contains($0.role) },
                             "The field is not in the Accessibility tree", file: file, line: line)
    }

    private func focus(_ element: AXElement?) { engine.focusChanged(app: app, element: element) }

    private func field(_ text: String) -> SwitchableField {
        let field = SwitchableField(string: text)
        return field
    }

    private func area(_ text: String) -> NSTextView {
        let view = NSTextView()
        view.string = text
        return view
    }

    private func log() -> String {
        spin(0.1)
        return (try? String(contentsOf: logFile, encoding: .utf8)) ?? ""
    }

    private func assertNothingSent(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(checker.received, [], "Text reached the checker", file: file, line: line)
    }

    // MARK: the ordinary case, which every other test is measured against

    func testProseIsCheckedAndShowsTheWidget() throws {
        focus(try place(area(Self.prose), NSRect(x: 20, y: 20, width: 400, height: 150)))
        waitUntil("a match") { engine.session?.matches.count == 1 }
        XCTAssertEqual(engine.session?.matches.first?.replacements, ["the"])
        XCTAssertTrue(checker.received.contains(Self.prose))
        XCTAssertTrue(engine.review.showsWidget)
    }

    func testSingleLineProseIsChecked() throws {
        focus(try place(field(Self.prose)))
        waitUntil("a match") { engine.session?.matches.count == 1 }
        XCTAssertTrue(engine.review.showsWidget)
    }

    // MARK: passwords

    func testRealPasswordFieldIsNeverRead() throws {
        let element = try place(NSSecureTextField(string: Self.secret))
        XCTAssertEqual(element.subrole, FieldPolicy.secureSubrole)
        focus(element)
        waitForAnyCheck()
        XCTAssertNil(engine.session)
        XCTAssertFalse(engine.review.showsWidget)
        assertNothingSent()
    }

    /// "Show password": the same element comes back as a plain text field.
    func testFieldSeenAsPasswordStaysBlockedAfterItIsShown() throws {
        let view = field(Self.secret)
        view.isSecure = true
        let element = try place(view)
        focus(element)
        XCTAssertNil(engine.session)
        focus(nil)
        view.isSecure = false
        XCTAssertNil(element.subrole.flatMap { $0 == FieldPolicy.secureSubrole ? $0 : nil }, "The field must look plain now")
        focus(element)
        waitForAnyCheck()
        XCTAssertNil(engine.session)
        assertNothingSent()
        XCTAssertTrue(log().contains("password field, not checked"))
    }

    /// The memory is per field: the one beside a password still works.
    func testOtherFieldsStillWorkAfterAPassword() throws {
        let password = field(Self.secret)
        password.isSecure = true
        focus(try place(password))
        focus(try place(field(Self.prose)))
        waitUntil("a match") { engine.session?.matches.count == 1 }
        XCTAssertFalse(checker.received.contains { $0.contains("hunter") })
    }

    /// No notification and no match: only the timer can notice.
    func testOpenSessionEndsWhenTheFieldBecomesAPassword() throws {
        let view = field("nothing wrong in here")
        let element = try place(view)
        focus(element)
        waitUntil("the first check") { engine.session?.checkState == .complete }
        XCTAssertEqual(engine.session?.matches, [])
        let session = try XCTUnwrap(engine.session)
        view.isSecure = true
        waitUntil("the session to end", timeout: 1) { engine.session == nil }
        XCTAssertNil(session.snapshot)
        XCTAssertNil(session.checkedText)
        XCTAssertTrue(session.matches.isEmpty)
        XCTAssertFalse(engine.review.showsWidget)
        XCTAssertEqual(engine.secureFields[app.processIdentifier]?.contains(element), true)
        view.isSecure = false
        focus(element)
        XCTAssertNil(engine.session, "It was a password field once")
    }

    func testSessionTextIsClearedWithMatches() throws {
        let view = field(Self.prose)
        focus(try place(view))
        waitUntil("a match") { engine.session?.matches.count == 1 }
        let session = try XCTUnwrap(engine.session)
        view.isSecure = true
        waitUntil("the session to end", timeout: 1) { engine.session == nil }
        XCTAssertNil(session.snapshot)
        XCTAssertNil(session.checkedText)
        XCTAssertTrue(session.matches.isEmpty)
    }

    /// Before the first check runs, 0.05 s after focus.
    func testFieldThatBecomesAPasswordBeforeTheCheckIsNotSent() throws {
        let view = field(Self.secret)
        focus(try place(view))
        XCTAssertNotNil(engine.session)
        view.isSecure = true
        waitForAnyCheck()
        XCTAssertNil(engine.session)
        assertNothingSent()
    }

    func testAnswerIsDroppedWhenTheFieldBecomesAPasswordMeanwhile() throws {
        checker.delay = 0.15
        let view = field(Self.prose)
        focus(try place(view))
        waitUntil("the request") { !checker.received.isEmpty }
        let session = try XCTUnwrap(engine.session)
        view.isSecure = true
        spin(1)
        XCTAssertNil(engine.session)
        XCTAssertTrue(session.matches.isEmpty)
        XCTAssertNil(session.checkedText)
    }

    func testPasswordTypedAfterTheSwitchIsNotSent() throws {
        let view = field(Self.prose)
        focus(try place(view))
        waitUntil("a match") { engine.session?.matches.count == 1 }
        view.isSecure = true
        view.stringValue = Self.secret
        NSAccessibility.post(element: view, notification: .valueChanged)
        waitForAnyCheck()
        XCTAssertNil(engine.session)
        XCTAssertFalse(checker.received.contains { $0.contains("hunter") })
    }

    /// Focus reported again on the same field, now a password, must not keep the old session.
    func testRepeatedFocusOnAFieldThatBecameAPassword() throws {
        let view = field(Self.prose)
        let element = try place(view)
        focus(element)
        XCTAssertNotNil(engine.session)
        view.isSecure = true
        focus(element)
        XCTAssertNil(engine.session)
    }

    func testPasswordMemoryIsDroppedWhenTheAppQuits() throws {
        let view = field(Self.secret)
        view.isSecure = true
        focus(try place(view))
        XCTAssertEqual(engine.secureFields[app.processIdentifier]?.count, 1)
        let center = NSWorkspace.shared.notificationCenter
        let other = try XCTUnwrap(NSWorkspace.shared.runningApplications.first { $0.processIdentifier != app.processIdentifier })
        center.post(name: NSWorkspace.didTerminateApplicationNotification, object: nil, userInfo: [NSWorkspace.applicationUserInfoKey: other])
        spin(0.05)
        XCTAssertEqual(engine.secureFields[app.processIdentifier]?.count, 1, "Another app quitting must not forget this one")
        center.post(name: NSWorkspace.didTerminateApplicationNotification, object: nil, userInfo: [NSWorkspace.applicationUserInfoKey: app])
        spin(0.05)
        XCTAssertNil(engine.secureFields[app.processIdentifier])
    }

    // MARK: names, one Accessibility attribute at a time

    func testEveryNameOfTheFieldIsRead() throws {
        let label = NSTextField(labelWithString: "Senha")
        let sources: [(String, (NSTextField) -> Void)] = [
            ("AXIdentifier", { $0.setAccessibilityIdentifier("newPassword") }),
            ("AXDescription", { $0.setAccessibilityLabel("Digite sua senha") }),
            ("AXPlaceholderValue", { $0.placeholderString = "Senha" }),
            ("AXTitle", { $0.setAccessibilityTitle("CPF") }),
            ("AXTitleUIElement", { $0.setAccessibilityTitleUIElement(label) }),
        ]
        for (name, apply) in sources {
            let view = field(Self.secret)
            apply(view)
            let element = try place(view)
            XCTAssertNotNil(element.rawAttribute(name).0, "\(name) is not exposed, so this case proves nothing")
            focus(element)
            spin(0.3)
            XCTAssertNil(engine.session, name)
            focus(nil)
        }
        assertNothingSent()
    }

    func testInnocentNamesAreChecked() throws {
        let view = field(Self.prose)
        view.setAccessibilityIdentifier("messageBody")
        view.setAccessibilityLabel("Assunto")
        view.placeholderString = "Escreva uma mensagem"
        view.setAccessibilityTitleUIElement(NSTextField(labelWithString: "Corpo do e-mail"))
        focus(try place(view))
        waitUntil("a match") { engine.session?.matches.count == 1 }
    }

    // MARK: widget

    /// qBittorrent's "Save at": a path in an unnamed single-line field.
    func testPathHidesTheWidget() throws {
        focus(try place(field("/Users/ana/Downloads/filmes, dublado")))
        waitUntil("the check") { engine.session?.checkState == .complete }
        XCTAssertFalse(engine.review.showsWidget)
        assertNothingSent()
    }

    func testShortSubjectKeepsItsUnderlineWithoutTheWidget() throws {
        focus(try place(field("Reuniao amanha")))
        waitUntil("a match") { engine.session?.matches.count == 1 }
        XCTAssertEqual(engine.session?.matches.first?.replacements, ["Reunião"])
        XCTAssertFalse(engine.review.showsWidget)
    }

    func testSameShortTextShowsTheWidgetInATextArea() throws {
        focus(try place(area("Reuniao amanha"), NSRect(x: 20, y: 20, width: 400, height: 150)))
        waitUntil("a match") { engine.session?.matches.count == 1 }
        XCTAssertTrue(engine.review.showsWidget)
    }

    func testWidgetFollowsTheTextAsItChanges() throws {
        let view = field("Reuniao amanha")
        focus(try place(view))
        waitUntil("a match") { engine.session?.matches.count == 1 }
        XCTAssertFalse(engine.review.showsWidget)
        view.stringValue = "Reuniao amanha cedo"
        engine.session?.recheck()
        waitUntil("the widget to appear") { engine.review.showsWidget }
        view.stringValue = "/Users/ana/Downloads"
        engine.session?.recheck()
        waitUntil("the widget to hide") { !engine.review.showsWidget }
    }

    func testReviewShortcutOpensThePanelWithTheWidgetHidden() throws {
        let view = field("Reuniao amanha")
        focus(try place(view))
        waitUntil("a match") { engine.session?.matches.count == 1 }
        engine.review.open()
        XCTAssertTrue(engine.review.showsPanel)
        XCTAssertEqual(engine.review.rows.count, 1)
        // An open panel survives text that would hide the widget, and closing it hides the widget again.
        view.stringValue = "/Users/ana"
        engine.session?.recheck()
        waitUntil("the check") { engine.session?.checkedText == "/Users/ana" }
        XCTAssertTrue(engine.review.showsPanel)
        engine.review.dismiss()
        XCTAssertFalse(engine.review.showsPanel)
        XCTAssertFalse(engine.review.showsWidget)
    }

    func testAutomaticModelReviewWaitsForProse() throws {
        UserDefaults(suiteName: suite)!.set(ModelStore.revision, forKey: "activeWritingModel")
        XCTAssertTrue(settings.reviewEnabled && settings.automaticReview)
        focus(try place(field("/Users/ana/Downloads")))
        XCTAssertNotNil(engine.session)
        XCTAssertFalse(engine.review.reviewScheduled, "A path must not reach the model")
        focus(try place(field("Reuniao amanha")))
        XCTAssertNotNil(engine.session)
        XCTAssertFalse(engine.review.reviewScheduled)
        focus(try place(field(Self.prose)))
        XCTAssertTrue(engine.review.reviewScheduled)
    }

    // MARK: log

    func testLogHoldsLengthsAndNeverText() throws {
        focus(try place(field(Self.prose)))
        waitUntil("a match") { engine.session?.matches.count == 1 }
        let view = field(Self.secret)
        view.isSecure = true
        view.setAccessibilityLabel("Labelteh")
        focus(try place(view))
        let log = log()
        XCTAssertTrue(log.contains("check len=\(Self.prose.utf16.count)"))
        for word in ["teh", "Please", "plan", "hunter", "secret"] { XCTAssertFalse(log.contains(word), word) }
    }
}
