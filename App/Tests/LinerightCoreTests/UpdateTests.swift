import CryptoKit
@testable import LinerightCore
import Network
import os
import XCTest

/// Updating the app: what GitHub answers, what we refuse to install, and the way back.
/// Small apps signed ad-hoc stand in for Lineright; CI has no certificate of ours.
final class UpdateTests: XCTestCase {
    private var root: URL!
    private var defaults: UserDefaults!
    private let fm = FileManager.default
    private var app: URL { root.appending(path: "Apps/Lineright.app") }
    private var backup: URL { root.appending(path: "Apps/Lineright-previous.app") }
    private let ours = #"identifier "test.lineright""#
    private let digest = String(repeating: "a", count: 64)

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defaults = UserDefaults(suiteName: root.lastPathComponent)
    }
    override func tearDown() {
        defaults.removePersistentDomain(forName: root.lastPathComponent)
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.appending(path: "Apps").path)
        try? fm.removeItem(at: root)
    }

    // MARK: helpers

    @discardableResult
    private func run(_ tool: String, _ arguments: [String]) throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = arguments
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        return p.terminationStatus
    }

    private func makeApp(_ version: String, at url: URL, id: String = "test.lineright") throws {
        let bin = url.appending(path: "Contents/MacOS")
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        try fm.copyItem(atPath: "/usr/bin/true", toPath: bin.appending(path: "Lineright").path)
        let info = ["CFBundleIdentifier": id, "CFBundleExecutable": "Lineright", "CFBundlePackageType": "APPL", "CFBundleShortVersionString": version]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: url.appending(path: "Contents/Info.plist"))
        XCTAssertEqual(try run("/usr/bin/codesign", ["--force", "--sign", "-", "--identifier", id, url.path]), 0)
    }

    private func version(_ url: URL) -> String? {
        (NSDictionary(contentsOf: url.appending(path: "Contents/Info.plist")))?["CFBundleShortVersionString"] as? String
    }

    private func installed(_ current: String = "1.1.0", requirement: String? = nil) throws -> AppUpdate {
        try makeApp(current, at: app)
        return AppUpdate(app: app, current: current, requirement: requirement ?? ours)
    }

    private func candidate(_ version: String, id: String = "test.lineright") throws -> AppUpdate.Prepared {
        let folder = root.appending(path: "New-\(UUID().uuidString)")
        let url = folder.appending(path: "Lineright.app")
        try makeApp(version, at: url, id: id)
        return .init(app: url, folder: folder, version: version)
    }

    private func refused(_ expected: UpdateError, _ body: () throws -> Void, line: UInt = #line) {
        XCTAssertThrowsError(try body(), line: line) { error in
            XCTAssertEqual("\(error)", "\(expected)", line: line)
        }
    }

    private func wait(_ what: String, _ seconds: Double = 15, until done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !done() {
            guard Date() < end else { return XCTFail("timed out: \(what)") }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    // MARK: GitHub's answer

    private func answer(name: String = "Lineright.dmg", digest: String?, tag: String = "v1.2.0",
                        url: String = "https://github.com/VitorFerraz/Lineright/releases/download/v1.2.0/Lineright.dmg") throws -> Data {
        var file: [String: Any] = ["name": name, "size": 10, "browser_download_url": url]
        file["digest"] = digest
        return try JSONSerialization.data(withJSONObject: ["tag_name": tag, "assets": [file]])
    }

    func testReleaseHoldsWhatTheDownloadMustMatch() throws {
        let release = try XCTUnwrap(UpdateCheck.release(from: answer(digest: "sha256:\(digest)")))
        XCTAssertEqual(release.version, "1.2.0")
        XCTAssertEqual(release.file?.asset.bytes, 10)
        XCTAssertEqual(release.file?.asset.digest, digest)
        XCTAssertNil(UpdateCheck.release(from: try answer(digest: "sha256:\(digest)", tag: "engine-6.8-1")))
    }

    func testReleaseWithoutDigestOrImageHasNoFile() throws {
        for data in [try answer(digest: nil), try answer(digest: "sha256:123"), try answer(digest: "md5:\(digest)"),
                     try answer(name: "Other.dmg", digest: "sha256:\(digest)")] {
            let release = try XCTUnwrap(UpdateCheck.release(from: data))
            XCTAssertEqual(release.version, "1.2.0")
            XCTAssertNil(release.file)
        }
    }

    func testDownloadsOnlyFromOurReleases() throws {
        for url in ["https://example.com/Lineright.dmg", "http://github.com/VitorFerraz/Lineright/releases/download/v1.2.0/Lineright.dmg",
                    "https://github.com/Other/Lineright/releases/download/v1.2.0/Lineright.dmg",
                    "https://github.com/VitorFerraz/Lineright/releases/download/../../../Other/x/Lineright.dmg"] {
            XCTAssertNil(UpdateCheck.release(from: try answer(digest: "sha256:\(digest)", url: url))?.file, url)
        }
    }

    // MARK: what we refuse

    func testAcceptsOurNewerVersion() throws {
        let update = try installed()
        try update.verify(candidate("1.1.1").app, is: "1.1.1")
    }

    func testRefusesAnotherIdentifier() throws {
        let update = try installed(), new = try candidate("1.1.1", id: "test.other")
        refused(.untrusted) { try update.verify(new.app, is: "1.1.1") }
    }

    func testRefusesAnotherCertificate() throws {
        let update = try installed(requirement: ours + #" and certificate leaf = H"636cefe3b4578ea554c08f3900116fc14ebfd9fa""#)
        let new = try candidate("1.1.1")
        refused(.untrusted) { try update.verify(new.app, is: "1.1.1") }
    }

    func testRefusesATamperedApp() throws {
        let update = try installed(), new = try candidate("1.1.1")
        try Data("x".utf8).write(to: new.app.appending(path: "Contents/MacOS/extra"))
        refused(.untrusted) { try update.verify(new.app, is: "1.1.1") }
    }

    func testRefusesALinkToAnApp() throws {
        let update = try installed(), new = try candidate("1.1.1"), link = root.appending(path: "Link.app")
        try fm.createSymbolicLink(at: link, withDestinationURL: new.app)
        refused(.untrusted) { try update.verify(link, is: "1.1.1") }
    }

    func testRefusesSameOlderOrUnexpectedVersion() throws {
        let update = try installed()
        for (has, says) in [("1.1.0", "1.1.0"), ("1.0.2", "1.0.2"), ("1.1.1", "1.2.0")] {
            let new = try candidate(has)
            refused(.wrongVersion) { try update.verify(new.app, is: says) }
        }
    }

    func testOnlyACertificateGivesARequirement() throws {
        try makeApp("1.1.0", at: app)
        XCTAssertNil(AppUpdate.requirement(of: app), "ad-hoc")
        XCTAssertNil(AppUpdate(app: app, current: "1.1.0"))
        let system = URL(fileURLWithPath: "/System/Applications/Calculator.app")
        let rule = try XCTUnwrap(AppUpdate.requirement(of: system))
        XCTAssertTrue(rule.contains("com.apple.calculator"), rule)
        let update = AppUpdate(app: app, current: "1.1.0", requirement: rule)
        XCTAssertNoThrow(try update.verifySignature(system))
        refused(.untrusted) { try update.verifySignature(app) }
    }

    func testAppThatCannotBeReplaced() throws {
        try makeApp("1.1.0", at: app)
        XCTAssertTrue(AppUpdate.replaceable(app))
        let moved = root.appending(path: "AppTranslocation/Lineright.app")
        try makeApp("1.1.0", at: moved)
        XCTAssertFalse(AppUpdate.replaceable(moved))
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: app.deletingLastPathComponent().path)
        XCTAssertFalse(AppUpdate.replaceable(app))
    }

    // MARK: swap

    func testSwapKeepsTheOldAppBesideTheNewOne() throws {
        let update = try installed()
        try update.swap(candidate("1.1.1"))
        XCTAssertEqual(version(app), "1.1.1")
        XCTAssertEqual(version(backup), "1.1.0")
        XCTAssertEqual(try run("/usr/bin/codesign", ["--verify", "--strict", app.path]), 0)
    }

    func testFailedSwapLeavesTheOldApp() throws {
        let update = try installed(), new = try candidate("1.1.1")
        try fm.removeItem(at: new.app)
        refused(.swapFailed) { try update.swap(new) }
        XCTAssertEqual(version(app), "1.1.0")
    }

    func testSwapChecksTheAppInItsPlace() throws {
        let update = try installed(), new = try candidate("1.1.1", id: "test.other")
        refused(.untrusted) { try update.swap(new) }
        XCTAssertEqual(version(app), "1.1.0")
        XCTAssertFalse(fm.fileExists(atPath: backup.path))
    }

    // MARK: reopening

    /// Stands in for /usr/bin/open: notes which version it was asked to open, and if `pid` still ran by then.
    private func opener(signs sign: URL?, after pid: Int32) throws -> String {
        let tool = root.appending(path: "open.sh")
        try Data("""
        #!/bin/sh
        kill -0 \(pid) 2>/dev/null && echo early >> "\(root.path)/opened.txt"
        /usr/bin/plutil -extract CFBundleShortVersionString raw "$1/Contents/Info.plist" >> "\(root.path)/opened.txt"
        \(sign.map { "touch \"\($0.path)\"" } ?? ":")
        """.utf8).write(to: tool)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        return tool.path
    }
    private var opened: [String] {
        ((try? String(contentsOf: root.appending(path: "opened.txt"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }
    private func quitting() throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sleep")
        p.arguments = ["1"]
        try p.run()
        return p.processIdentifier
    }

    func testReopensTheNewVersionAfterTheOldOneQuits() async throws {
        let update = try installed(), new = try candidate("1.1.1"), sign = root.appending(path: "Update/opened")
        try update.swap(new)
        let pid = try quitting()
        try update.reopen(new, sign: sign, pid: pid, wait: 5, opener: opener(signs: sign, after: pid))
        try await wait("clean-up") { !self.fm.fileExists(atPath: new.folder.path) }
        XCTAssertEqual(opened, ["1.1.1"], "only once the old app is gone")
        XCTAssertEqual(version(app), "1.1.1")
    }

    func testOldVersionReturnsWhenTheNewOneDoesNotOpen() async throws {
        let update = try installed(), new = try candidate("1.1.1"), sign = root.appending(path: "Update/opened")
        try fm.createDirectory(at: sign.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: sign) // left by an earlier update: it must not count
        try update.swap(new)
        let pid = try quitting()
        try update.reopen(new, sign: sign, pid: pid, wait: 1, opener: opener(signs: nil, after: pid))
        try await wait("the old app") { self.opened.count == 2 }
        XCTAssertEqual(opened, ["1.1.1", "1.1.0"])
        XCTAssertEqual(version(app), "1.1.0")
        XCTAssertFalse(fm.fileExists(atPath: backup.path))
    }

    func testFinishSignsOnlyForTheVersionThatWasInstalled() throws {
        let settings = Settings(defaults: defaults), sign = root.appending(path: "Update/opened")
        try makeApp("1.1.1", at: app)
        try AppUpdate.finish(app: app, current: "1.1.1", settings: settings, sign: sign)
        XCTAssertFalse(fm.fileExists(atPath: sign.path), "a normal launch")

        settings.pendingUpdate = "1.1.1"
        refused(.didNotOpen("1.1.1")) { try AppUpdate.finish(app: app, current: "1.1.0", settings: settings, sign: sign) }
        XCTAssertFalse(fm.fileExists(atPath: sign.path), "the old version is back")
        XCTAssertNil(settings.pendingUpdate)

        settings.pendingUpdate = "1.1.1"
        try AppUpdate.finish(app: app, current: "1.1.1", settings: settings, sign: sign)
        XCTAssertTrue(fm.fileExists(atPath: sign.path))
        XCTAssertNil(settings.pendingUpdate)
    }

    // MARK: the whole way

    /// Serves one file over HTTP on this Mac.
    private func serve(_ data: Data) async throws -> (NWListener, URL) {
        let listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { _, _, _, _ in
                let head = "HTTP/1.1 200 OK\r\nContent-Length: \(data.count)\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(head.utf8) + data, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        let ready = expectation(description: "listening")
        listener.stateUpdateHandler = { if $0 == .ready { ready.fulfill() } }
        listener.start(queue: .global())
        await fulfillment(of: [ready], timeout: 5)
        return (listener, URL(string: "http://127.0.0.1:\(listener.port!.rawValue)/Lineright.dmg")!)
    }

    /// Making an image takes seconds, so the tests share them.
    nonisolated(unsafe) private static var images: [String: Data] = [:]
    private func image(_ version: String, id: String = "test.lineright") throws -> Data {
        if let made = Self.images[version + id] { return made }
        let source = root.appending(path: "image-\(UUID().uuidString)"), file = root.appending(path: "\(UUID().uuidString).dmg")
        try makeApp(version, at: source.appending(path: "Lineright.app"), id: id)
        XCTAssertEqual(try run("/usr/bin/hdiutil", ["create", "-quiet", "-fs", "HFS+", "-volname", "Lineright", "-srcfolder", source.path, file.path]), 0)
        let data = try Data(contentsOf: file)
        Self.images[version + id] = data
        return data
    }

    private func release(_ version: String, _ data: Data, at url: URL, digest: String? = nil) -> Release {
        let real = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return Release(version: version, file: .init(asset: Asset("Lineright.dmg", Int64(data.count), digest ?? real), url: url))
    }

    @MainActor private final class Seen {
        var phases: [Updater.Phase] = [], failures: [String] = [], manual = 0, quits = 0, reopened = 0
        func watch(_ updater: Updater) {
            updater.onChange = { [unowned self, unowned updater] in phases.append(updater.phase) }
            updater.onFailure = { [unowned self] in failures.append("\($0)") }
            updater.onManualDownload = { [unowned self] in manual += 1 }
            updater.quit = { [unowned self] in quits += 1 }
        }
    }

    @MainActor func testOneClickDownloadsChecksWaitsAndSwaps() async throws {
        let data = try image("1.1.1"), (listener, url) = try await serve(data)
        defer { listener.cancel() }
        let settings = Settings(defaults: defaults), seen = Seen(), new = release("1.1.1", data, at: url)
        let asked = OSAllocatedUnfairLock(initialState: 0)
        let updater = Updater(settings: settings, update: try installed(), latest: { asked.withLock { $0 += 1 }; return new }, pause: .milliseconds(20)) { _, _ in seen.reopened += 1 }
        seen.watch(updater)
        var busy = true
        updater.isBusy = { busy }
        updater.start()
        updater.start() // a second click
        try await wait("the other download") { updater.phase == .waiting }
        XCTAssertEqual(asked.withLock { $0 }, 1, "the second click does nothing")
        XCTAssertEqual(version(app), "1.1.0", "nothing changes while something else runs")
        busy = false
        try await wait("quitting") { seen.quits == 1 }
        XCTAssertEqual(version(app), "1.1.1")
        XCTAssertEqual(version(backup), "1.1.0")
        XCTAssertEqual(settings.pendingUpdate, "1.1.1")
        XCTAssertEqual(seen.reopened, 1)
        XCTAssertEqual(seen.failures, [])
        XCTAssertEqual(seen.phases.first, .downloading(percent: 0))
        XCTAssertEqual(seen.phases.suffix(2), [.waiting, .reopening])
    }

    @MainActor func testBadDownloadsChangeNothing() async throws {
        let update = try installed(), good = try image("1.1.1"), foreign = try image("1.1.1", id: "test.other")
        let (a, goodURL) = try await serve(good), (b, foreignURL) = try await serve(foreign)
        defer { a.cancel(); b.cancel() }
        let cases: [(String, Release?)] = [
            ("damaged", release("1.1.1", good, at: goodURL, digest: digest)),
            ("size", Release(version: "1.1.1", file: .init(asset: Asset("Lineright.dmg", 5, digest), url: goodURL))),
            ("another app", release("1.1.1", foreign, at: foreignURL)),
            ("another version", release("1.2.0", good, at: goodURL)),
            ("no answer", nil)]
        for (name, answer) in cases {
            let settings = Settings(defaults: defaults), seen = Seen()
            let updater = Updater(settings: settings, update: update, latest: { answer }) { _, _ in seen.reopened += 1 }
            seen.watch(updater)
            updater.start()
            try await wait(name) { !seen.failures.isEmpty }
            XCTAssertEqual(updater.phase, .idle, name)
            XCTAssertEqual(version(app), "1.1.0", name)
            XCTAssertNil(settings.pendingUpdate, name)
            XCTAssertEqual(seen.quits + seen.reopened, 0, name)
        }
    }

    @MainActor func testOldAppReturnsWhenReopeningCannotStart() async throws {
        let data = try image("1.1.1"), (listener, url) = try await serve(data)
        defer { listener.cancel() }
        let settings = Settings(defaults: defaults), seen = Seen(), new = release("1.1.1", data, at: url)
        let updater = Updater(settings: settings, update: try installed(), latest: { new }) { _, _ in throw UpdateError.swapFailed }
        seen.watch(updater)
        updater.start()
        try await wait("failure") { !seen.failures.isEmpty }
        XCTAssertEqual(version(app), "1.1.0")
        XCTAssertEqual(seen.quits, 0)
        XCTAssertNil(settings.pendingUpdate)
    }

    @MainActor func testOpensThePageWhenItCannotUpdateItself() async throws {
        let settings = Settings(defaults: defaults), seen = Seen()
        let unsigned = Updater(settings: settings, update: nil, latest: { nil })
        seen.watch(unsigned)
        XCTAssertTrue(unsigned.menuTitle(for: "1.1.1").contains(L("Download", "Baixar")))
        unsigned.start()
        XCTAssertEqual(seen.manual, 1)

        let unchecked = Updater(settings: settings, update: try installed(), latest: { Release(version: "1.1.1", file: nil) })
        seen.watch(unchecked)
        XCTAssertTrue(unchecked.menuTitle(for: "1.1.1").contains(L("Update to 1.1.1", "Atualizar para 1.1.1")))
        unchecked.start()
        try await wait("the page") { seen.manual == 2 }
        XCTAssertEqual(unchecked.phase, .idle)
    }
}
