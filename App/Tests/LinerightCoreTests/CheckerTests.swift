import CryptoKit
@testable import LinerightCore
import Network
import XCTest

/// The checker package and the service that runs it, with a stand-in for Java and LanguageTool.
final class CheckerTests: XCTestCase {
    private var root: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
    }
    override func tearDown() { try? fm.removeItem(at: root) }

    /// Answers /v2/languages like LanguageTool on the port in the last argument.
    private static let server = """
    #!/usr/bin/python3 -I
    import http.server, json, os, sys
    open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "pids"), "a").write(f"{os.getpid()}\\n")
    class H(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            body = json.dumps([{"longCode": "en-US"}, {"longCode": "pt-BR"}]).encode()
            self.send_response(200); self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
        def log_message(self, *a): pass
    http.server.HTTPServer(("127.0.0.1", int(sys.argv[-1])), H).serve_forever()
    """

    private func write(_ text: String, _ path: String, in folder: URL, executable: Bool = false) throws {
        let url = folder.appending(path: path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        if executable { try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path) }
    }

    private func makeEngine(at folder: URL, java: String = CheckerTests.server) throws {
        try write(java, "java/bin/java", in: folder, executable: true)
        try write("jar", "languagetool/languagetool-server.jar", in: folder)
    }

    private func makePackage() throws -> (url: URL, asset: Asset) {
        try makeEngine(at: root.appending(path: "source/engine"))
        let archive = root.appending(path: "engine.tar.xz")
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-cJf", archive.path, "-C", root.appending(path: "source").path, "engine"]
        try tar.run(); tar.waitUntilExit()
        let data = try Data(contentsOf: archive)
        return (archive, Asset("engine.tar.xz", Int64(data.count), SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()))
    }

    /// Serves one file over HTTP. `stall` sends the first bytes and then nothing.
    private func serve(_ data: Data, stall: Bool = false) throws -> (NWListener, URL) {
        let listener = try NWListener(using: .tcp)
        listener.newConnectionHandler = { c in
            c.start(queue: .global())
            c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { _, _, _, _ in
                let head = Data("HTTP/1.1 200 OK\r\nContent-Length: \(stall ? data.count + 1_000_000 : data.count)\r\nConnection: close\r\n\r\n".utf8)
                c.send(content: head + data, isComplete: !stall, completion: .contentProcessed { _ in })
            }
        }
        let ready = expectation(description: "listening")
        listener.stateUpdateHandler = { if $0 == .ready { ready.fulfill() } }
        listener.start(queue: .global())
        wait(for: [ready], timeout: 5)
        return (listener, URL(string: "http://localhost:\(listener.port!.rawValue)/engine.tar.xz")!)
    }

    private var target: URL { root.appending(path: "Engine/2") }
    private func folder() -> [String] { ((try? fm.contentsOfDirectory(atPath: root.appending(path: "Engine").path)) ?? []).sorted() }

    // MARK: package

    func testInstallsVerifiedPackageAndRemovesOlderOne() async throws {
        let package = try makePackage()
        try makeEngine(at: root.appending(path: "Engine/1"))
        let (listener, url) = try serve(try Data(contentsOf: package.url))
        defer { listener.cancel() }
        let store = EngineStore(directory: target, asset: package.asset, url: url)
        XCTAssertFalse(store.installed)
        try await store.install { _ in }
        XCTAssertTrue(store.installed)
        XCTAssertEqual(folder(), ["2"])
    }

    func testCorruptPackageIsNotInstalled() async throws {
        let package = try makePackage()
        var data = try Data(contentsOf: package.url)
        data[data.count / 2] ^= 0xff
        let (listener, url) = try serve(data)
        defer { listener.cancel() }
        let store = EngineStore(directory: target, asset: package.asset, url: url)
        do { try await store.install { _ in }; XCTFail("Installed a corrupt package") }
        catch CocoaError.fileReadCorruptFile {}
        XCTAssertFalse(store.installed)
        XCTAssertEqual(folder(), [])
    }

    func testCancelLeavesNothingBehind() async throws {
        let package = try makePackage()
        let (listener, url) = try serve(Data(repeating: 1, count: 300_000), stall: true)
        defer { listener.cancel() }
        let store = EngineStore(directory: target, asset: package.asset, url: url)
        let started = expectation(description: "bytes arrived")
        started.assertForOverFulfill = false
        let job = Task { try await store.install { if case .transferring(let n) = $0, n > 0 { started.fulfill() } } }
        await fulfillment(of: [started], timeout: 10)
        job.cancel()
        do { try await job.value; XCTFail("Cancelled install finished") } catch {}
        XCTAssertEqual(folder(), [])
    }

    func testNoConnectionSaysSo() async throws {
        let package = try makePackage()
        let (listener, url) = try serve(Data())
        listener.cancel()
        try await Task.sleep(for: .milliseconds(200))
        let store = EngineStore(directory: target, asset: package.asset, url: url)
        do { try await store.install { _ in }; XCTFail("Installed without a server") }
        catch { XCTAssertEqual(downloadProblem(error), downloadProblem(URLError(.notConnectedToInternet))) }
        XCTAssertEqual(folder(), [])
    }

    func testPinnedPackageIsComplete() {
        XCTAssertEqual(EngineStore.package.digest.count, 64)
        XCTAssertGreaterThan(EngineStore.package.bytes, 50_000_000)
        XCTAssertTrue(EngineStore.package.name.contains(EngineStore.version))
        XCTAssertEqual(EngineStore.source.host(), "github.com")
    }

    // MARK: service

    @MainActor private func wait(_ service: LanguageToolService, for state: LanguageToolService.State, timeout: TimeInterval = 15) async throws {
        let end = Date() + timeout
        while service.state != state {
            guard Date() < end else { return XCTFail("Still \(service.state), expected \(state)") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
    private func pids() -> [pid_t] {
        ((try? String(contentsOf: target.appending(path: "java/bin/pids"), encoding: .utf8)) ?? "").split(separator: "\n").compactMap { pid_t($0) }
    }
    private func store() -> EngineStore { EngineStore(directory: target, asset: Asset("x", 0, ""), url: URL(string: "http://localhost")!) }
    private let nobody = URL(string: "http://localhost:9")!

    @MainActor func testStartsRestartsAfterCrashAndStops() async throws {
        try makeEngine(at: target)
        let client = LanguageToolClient(baseURL: nil)
        let service = LanguageToolService(client: client, store: store(), shared: nobody, retryDelay: 0.05)
        service.ensure()
        try await wait(service, for: .running)
        XCTAssertNotEqual(client.baseURL, nobody)
        let first = try XCTUnwrap(pids().last)

        kill(first, SIGKILL)
        try await wait(service, for: .starting)
        XCTAssertNil(client.baseURL)
        try await wait(service, for: .running)
        let second = try XCTUnwrap(pids().last)
        XCTAssertNotEqual(first, second)

        service.stop()
        XCTAssertNil(client.baseURL)
        let end = Date() + 5
        while kill(second, 0) == 0, Date() < end { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNotEqual(kill(second, 0), 0, "The checker outlived the app")
    }

    @MainActor func testMissingThenInstalled() async throws {
        let service = LanguageToolService(client: LanguageToolClient(baseURL: nil), store: store(), shared: nobody, retryDelay: 0.05)
        service.ensure()
        try await wait(service, for: .missing)
        try makeEngine(at: target)
        service.ensure()
        try await wait(service, for: .running)
        service.stop()
    }

    @MainActor func testBrokenCheckerReportsFailure() async throws {
        try makeEngine(at: target, java: "#!/bin/sh\nexit 3\n")
        let service = LanguageToolService(client: LanguageToolClient(baseURL: nil), store: store(), shared: nobody, retryDelay: 0.05)
        service.ensure()
        try await wait(service, for: .failed)
        service.stop()
    }

    /// Port 8081 is popular with developers. Another program there must never receive the user's text.
    @MainActor func testAnotherProgramOnThePortIsNotUsed() async throws {
        let (listener, url) = try serve(Data("<html>hello</html>".utf8))
        defer { listener.cancel() }
        try makeEngine(at: target)
        let client = LanguageToolClient(baseURL: nil)
        let other = URL(string: "http://localhost:\(url.port!)")!
        let service = LanguageToolService(client: client, store: store(), shared: other, retryDelay: 0.05)
        service.ensure()
        try await wait(service, for: .running)
        XCTAssertNotEqual(client.baseURL, other)
        service.stop()
    }

    @MainActor func testUsesLanguageToolThatIsAlreadyRunning() async throws {
        let (listener, url) = try serve(Data(#"[{"longCode":"en-US"},{"longCode":"pt-BR"},{"longCode":"de-DE"}]"#.utf8))
        defer { listener.cancel() }
        try makeEngine(at: target)
        let client = LanguageToolClient(baseURL: nil)
        let other = URL(string: "http://localhost:\(url.port!)")!
        let service = LanguageToolService(client: client, store: store(), shared: other, retryDelay: 0.05)
        service.ensure()
        try await wait(service, for: .external)
        XCTAssertEqual(client.baseURL, other)
        XCTAssertEqual(pids(), [])
        service.stop()
    }

    func testNothingIsSentBeforeACheckerIsFound() async {
        do { _ = try await LanguageToolClient(baseURL: nil).check(text: "secret", language: .english); XCTFail("Sent") }
        catch { XCTAssertEqual(error as? LanguageToolError, .notReady) }
    }

    /// The real package, as setup installs it: download, SHA-256, start, one mistake in each language.
    @MainActor func testRealPackage() async throws {
        guard ProcessInfo.processInfo.environment["LINERIGHT_ENGINE_TEST"] == "1" else {
            throw XCTSkip("Set LINERIGHT_ENGINE_TEST=1 to download the pinned package (LINERIGHT_ENGINE_URL for a local copy)")
        }
        let real = EngineStore(), store = EngineStore(directory: target, asset: real.asset, url: real.url)
        try await store.install { _ in }
        let client = LanguageToolClient(baseURL: nil)
        let service = LanguageToolService(client: client, store: store, shared: nobody, retryDelay: 0.05)
        service.ensure()
        try await wait(service, for: .running, timeout: 60)
        let english = try await client.check(text: "I will send teh plan on Friday.", language: .english)
        XCTAssertEqual(english.first?.replacements.first, "the")
        let portuguese = try await client.check(text: "Só falta uma excessão para revisar.", language: .portuguese)
        XCTAssertEqual(portuguese.first?.replacements.first, "exceção")
        service.stop()
    }

    // MARK: updates

    func testVersionComparison() {
        XCTAssertTrue(UpdateCheck.isNewer("v1.0.1", than: "1.0.0"))
        XCTAssertTrue(UpdateCheck.isNewer("1.10.0", than: "1.9.9"))
        XCTAssertTrue(UpdateCheck.isNewer("2", than: "1.9.9"))
        XCTAssertFalse(UpdateCheck.isNewer("1.0", than: "1.0.0"))
        XCTAssertFalse(UpdateCheck.isNewer("0.9.9", than: "1.0.0"))
        XCTAssertFalse(UpdateCheck.isNewer("engine-6.8-1", than: "1.0.0"))
        XCTAssertFalse(UpdateCheck.isNewer("", than: "1.0.0"))
        XCTAssertEqual(UpdateCheck.version(from: Data(#"{"tag_name":"v1.2.0","html_url":"https://x"}"#.utf8)), "1.2.0")
        XCTAssertNil(UpdateCheck.version(from: Data(#"{"tag_name":"engine-6.8-1"}"#.utf8)))
        XCTAssertNil(UpdateCheck.version(from: Data("not json".utf8)))
    }
}
