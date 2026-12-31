import AppKit
import AXKit
@testable import Lineright
import LinerightCore
import XCTest

/// The real engine on `Tools/testpage` in a real browser. Reading another app needs the Accessibility
/// permission, so these are skipped without it, unless LINERIGHT_BROWSER_TESTS=1 (CI) demands them.
class BrowserTestCase: XCTestCase {
    fileprivate var bundleID: String { "" }

    private var checker: StubChecker!
    private var engine: Engine!
    private var suite = ""
    private var realLog: URL!
    private var folder: URL!
    private var process: Process?
    private var browser: NSRunningApplication!
    private var root: AXElement!

    override func setUpWithError() throws {
        let required = ProcessInfo.processInfo.environment["LINERIGHT_BROWSER_TESTS"] == "1"
        guard AXKit.isTrusted else {
            if required { XCTFail("No Accessibility permission") }
            throw XCTSkip("Needs the Accessibility permission")
        }
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            if required { XCTFail("\(bundleID) is not installed") }
            throw XCTSkip("\(bundleID) is not installed")
        }
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("lineright-browser-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        realLog = Log.fileURL
        Log.fileURL = folder.appendingPathComponent("log")
        checker = try StubChecker()
        suite = "lineright.browser.\(UUID().uuidString)"
        engine = Engine(settings: Settings(defaults: UserDefaults(suiteName: suite)!))
        engine.client.baseURL = checker.url
        // A copy with its own address, so that a page left open by another test is never taken for this one.
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../Tools/testpage/index.html").standardizedFileURL
        let page = folder.appendingPathComponent("page.html")
        try FileManager.default.copyItem(at: source, to: page)
        browser = try open(page, with: app)
        root = AXKit.application(pid: browser.processIdentifier)
        try waitUntil("the page in the Accessibility tree", timeout: 60) {
            ["prose", "reveal", "toggle", "senha", "dest"].allSatisfy { self.element($0) != nil }
        }
    }

    override func tearDown() {
        engine?.focusChanged(app: .current, element: nil)
        process?.terminate()
        process?.waitUntilExit()
        process = nil
        close()
        checker?.stop()
        spin(0.1)
        if let realLog { Log.fileURL = realLog }
        if let folder { try? FileManager.default.removeItem(at: folder) }
        if !suite.isEmpty { UserDefaults.standard.removePersistentDomain(forName: suite) }
    }

    /// Overridden for Safari, which cannot run beside itself.
    fileprivate func open(_ page: URL, with app: URL) throws -> NSRunningApplication {
        let process = Process()
        process.executableURL = try XCTUnwrap(Bundle(url: app)?.executableURL)
        process.arguments = ["--user-data-dir=\(folder.path)/profile", "--no-first-run", "--no-default-browser-check",
                             "--disable-sync", "--use-mock-keychain", "--force-renderer-accessibility", page.absoluteString]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        self.process = process
        var running: NSRunningApplication?
        try waitUntil("the browser to start", timeout: 30) {
            running = NSRunningApplication(processIdentifier: process.processIdentifier)
            return running?.isFinishedLaunching == true
        }
        AppSetup.enable(AppSetup.enhanced, pid: process.processIdentifier)
        return try XCTUnwrap(running)
    }

    fileprivate func close() {}

    // MARK: helpers

    private func spin(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private struct TimedOut: Error {}

    fileprivate func waitUntil(_ what: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line,
                               _ condition: () -> Bool) throws {
        let end = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < end else { XCTFail("Timed out: \(what)", file: file, line: line); throw TimedOut() }
            spin(0.05)
        }
    }

    private func element(_ id: String) -> AXElement? {
        for window in root.elements(kAXWindowsAttribute) {
            guard let area = window.findFirst(where: {
                $0.role == "AXWebArea" && ($0.rawAttribute("AXURL").0 as? URL)?.path.contains(folder.lastPathComponent) == true
            }) else { continue }
            if let found = area.findFirst(where: { $0.string("AXDOMIdentifier") == id }) { return found }
        }
        return nil
    }

    private func find(_ id: String, file: StaticString = #filePath, line: UInt = #line) throws -> AXElement {
        // The tree can be rebuilt at any moment, so one miss means nothing.
        var found: AXElement?
        try waitUntil("an element with id \(id)", file: file, line: line) { found = element(id); return found != nil }
        return try XCTUnwrap(found, file: file, line: line)
    }

    private func focus(_ element: AXElement?) { engine.focusChanged(app: browser, element: element) }

    private func toggle(expecting secure: Bool) throws {
        let button = try find("toggle")
        XCTAssertEqual(AXUIElementPerformAction(button.raw, kAXPressAction as CFString), .success)
        try waitUntil("the field to be \(secure ? "hidden" : "shown")") {
            (self.element("reveal")?.subrole == FieldPolicy.secureSubrole) == secure
        }
    }

    private func assertSecretNotSent(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(checker.received.contains { $0.contains("hunter") }, "A password reached the checker", file: file, line: line)
    }

    // MARK: checks, run by each browser below

    /// The ordinary case: without it, the rest could pass because nothing works at all.
    fileprivate func checkProseIsChecked() throws {
        focus(try find("prose"))
        try waitUntil("a match") { self.engine.session?.matches.count == 1 }
        XCTAssertTrue(engine.review.showsWidget)
    }

    /// The main risk: a browser could hand out a new element when the input's type changes.
    fileprivate func checkShownPasswordIsNotRead() throws {
        let hidden = try find("reveal")
        XCTAssertEqual(hidden.subrole, FieldPolicy.secureSubrole)
        focus(hidden)
        XCTAssertNil(engine.session)
        focus(nil)
        try toggle(expecting: false)
        let shown = try find("reveal")
        XCTAssertTrue(shown.value?.contains("hunterteh") == true, "The password must be readable now, or this proves nothing")
        XCTAssertFalse(FieldReader.names(of: shown).contains(where: { !FieldPolicy.isEligible(role: "AXTextField", subrole: nil, names: [$0]) }),
                       "The name must not be what blocks it")
        XCTAssertEqual(shown, hidden, "The browser replaced the element, so the memory of password fields does not work here")
        focus(shown)
        spin(1.2)
        XCTAssertNil(engine.session)
        assertSecretNotSent()
    }

    fileprivate func checkSessionEndsWhenThePasswordIsHidden() throws {
        try toggle(expecting: false)
        // Never seen as a password by this engine: the documented limit, and the way to an open session.
        focus(try find("reveal"))
        let session = try XCTUnwrap(engine.session)
        try toggle(expecting: true)
        try waitUntil("the session to end", timeout: 2) { self.engine.session == nil }
        XCTAssertNil(session.snapshot)
        XCTAssertNil(session.checkedText)
        XCTAssertFalse(engine.review.showsWidget)
    }

    fileprivate func checkFieldKnownOnlyByItsDOMIdentifierIsNotRead() throws {
        let field = try find("senha")
        XCTAssertNotEqual(field.subrole, FieldPolicy.secureSubrole)
        focus(field)
        spin(1.2)
        XCTAssertNil(engine.session)
        assertSecretNotSent()
    }

    fileprivate func checkPathHidesTheWidget() throws {
        focus(try find("dest"))
        try waitUntil("the check") { self.engine.session?.checkState == .complete }
        XCTAssertFalse(engine.review.showsWidget)
        XCTAssertEqual(checker.received, [])
    }
}

final class ChromeE2ETests: BrowserTestCase {
    override fileprivate var bundleID: String { "com.google.Chrome" }

    func testProseIsChecked() throws { try checkProseIsChecked() }
    func testShownPasswordIsNotRead() throws { try checkShownPasswordIsNotRead() }
    func testSessionEndsWhenThePasswordIsHidden() throws { try checkSessionEndsWhenThePasswordIsHidden() }
    func testFieldKnownOnlyByItsDOMIdentifierIsNotRead() throws { try checkFieldKnownOnlyByItsDOMIdentifierIsNotRead() }
    func testPathHidesTheWidget() throws { try checkPathHidesTheWidget() }
}

final class SafariE2ETests: BrowserTestCase {
    override fileprivate var bundleID: String { "com.apple.Safari" }

    /// Safari has one instance and no separate profile, so it is used only where nobody works in it.
    override func setUpWithError() throws {
        guard ProcessInfo.processInfo.environment["LINERIGHT_BROWSER_TESTS"] == "1" else {
            throw XCTSkip("Set LINERIGHT_BROWSER_TESTS=1 to open the page in your own Safari")
        }
        try super.setUpWithError()
    }

    /// Set only when the test started Safari, so it never quits one that was already open.
    private var started: NSRunningApplication?

    override fileprivate func close() {
        guard let started else { return }
        started.terminate()
        try? waitUntil("Safari to quit", timeout: 20) { started.isTerminated }
        self.started = nil
    }

    override fileprivate func open(_ page: URL, with app: URL) throws -> NSRunningApplication {
        let wasOpen = !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
        var running: NSRunningApplication?
        var failure: Error?
        let configuration = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.open([page], withApplicationAt: app, configuration: configuration) { app, error in
            DispatchQueue.main.async { running = app; failure = error }
        }
        try waitUntil("Safari to start", timeout: 60) { running != nil || failure != nil }
        if let failure { throw failure }
        if !wasOpen { started = running }
        return try XCTUnwrap(running)
    }

    func testProseIsChecked() throws { try checkProseIsChecked() }
    func testShownPasswordIsNotRead() throws { try checkShownPasswordIsNotRead() }
    func testSessionEndsWhenThePasswordIsHidden() throws { try checkSessionEndsWhenThePasswordIsHidden() }
    func testFieldKnownOnlyByItsDOMIdentifierIsNotRead() throws { try checkFieldKnownOnlyByItsDOMIdentifierIsNotRead() }
    func testPathHidesTheWidget() throws { try checkPathHidesTheWidget() }
}
