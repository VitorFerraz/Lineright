import Foundation

/// The checker: LanguageTool with English and Portuguese plus its own Java runtime, downloaded once
/// during setup. Made by scripts/build-engine.sh; size and SHA-256 are pinned here.
public struct EngineStore: Sendable {
    public static let version = "6.8-1"
    static let package = Asset("lineright-engine-6.8-1-arm64.tar.xz", 105553920, "c2ad4093e5fc20a56994b3241adacf6b83c3e5b612aa69a4b1dd96ee8d435699")
    static let source = URL(string: "https://github.com/VitorFerraz/Lineright/releases/download/engine-\(version)/\(package.name)")!

    let asset: Asset
    let url: URL
    /// .../Engine/<version>, holding `java` and `languagetool`.
    public let directory: URL
    public var total: Int64 { asset.bytes }

    public init() {
        // The override is for testing a package before it is published. The SHA-256 still has to match.
        let override = ProcessInfo.processInfo.environment["LINERIGHT_ENGINE_URL"].flatMap(URL.init(string:))
        self.init(directory: .applicationSupportDirectory.appending(path: "Lineright/Engine/\(Self.version)"),
                  asset: Self.package, url: override ?? Self.source)
    }

    init(directory: URL, asset: Asset, url: URL) {
        self.directory = directory
        self.asset = asset
        self.url = url
    }

    var java: URL { directory.appending(path: "java/bin/java") }
    var languageTool: URL { directory.appending(path: "languagetool") }

    public var installed: Bool {
        FileManager.default.isExecutableFile(atPath: java.path)
            && FileManager.default.fileExists(atPath: languageTool.appending(path: "languagetool-server.jar").path)
    }

    /// Downloads, checks and unpacks into a staging folder. The final folder appears only when complete.
    public func install(progress: @escaping @Sendable (ModelStore.Event) -> Void) async throws {
        let fm = FileManager.default
        let parent = directory.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let staging = parent.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }

        let archive = staging.appendingPathComponent(asset.name)
        try await FileTransfer(target: archive) { progress(.transferring($0)) }.download(url)
        progress(.verifying)
        try asset.verify(archive)
        try await Self.unpack(archive, into: staging)
        try Task.checkCancellation()

        let ready = staging.appendingPathComponent("engine")
        guard EngineStore(directory: ready, asset: asset, url: url).installed else { throw CocoaError(.fileReadCorruptFile) }
        if fm.fileExists(atPath: directory.path) { try fm.removeItem(at: directory) } // an incomplete copy
        try fm.moveItem(at: ready, to: directory)
        // Older versions of the package.
        for old in (try? fm.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)) ?? []
        where old.lastPathComponent != directory.lastPathComponent && old.lastPathComponent != staging.lastPathComponent {
            try? fm.removeItem(at: old)
        }
    }

    private static func unpack(_ archive: URL, into folder: URL) async throws {
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-xJf", archive.path, "-C", folder.path]
        tar.standardError = FileHandle.nullDevice
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            tar.terminationHandler = {
                continuation.resume(with: $0.terminationStatus == 0 ? .success(()) : .failure(CocoaError(.fileReadCorruptFile)))
            }
            do { try tar.run() } catch { continuation.resume(throwing: error) }
        }
    }
}
