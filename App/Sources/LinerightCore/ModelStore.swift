import CryptoKit
import Foundation

public struct ModelStore: Sendable {
    struct Asset: Sendable {
        let name: String
        let bytes: Int64
        let digest: String
        init(_ name: String, _ bytes: Int64, _ digest: String) {
            self.name = name
            self.bytes = bytes
            self.digest = digest
        }
    }

    public static let revision = "4f665a4c50ecfe4ecdc34056ab52fe3e3c4abf9e"
    static let manifest = [
        Asset("config.json", 928, "1ec76c3aa6640ad351da97962d9d02672490ad5363aad5b791517d0e605e0058"),
        Asset("tokenizer_config.json", 1156999, "bfe25c2735e395407beb78456ea9a6984a1f00d8c16fa04a8b75f2a614cf53e1"),
        Asset("tokenizer.json", 33384568, "4667f2089529e8e7657cfb6d1c19910ae71ff5f28aa7ab2ff2763330affad795"),
        Asset("tokenizer.model", 4689074, "1299c11d7cf632ef3b4e11937501358ada021bbdf7c47638d13c0ee982f2e79c"),
        Asset("added_tokens.json", 35, "50b2f405ba56a26d4913fd772089992252d7f942123cc0a034d96424221ba946"),
        Asset("special_tokens_map.json", 662, "2f7b0adf4fb469770bb1490e3e35df87b1dc578246c5e7e6fc76ecf33213a397"),
        Asset("model.safetensors.index.json", 79914, "d4d8fb0c387778633df070716187884efce2ace932802e88005d11ad5d3f554a"),
        Asset("model.safetensors", 2560876251, "4992b5af91dcece8eb3911dd02c4196a7bb88c5379918f19a0b1e1be93f64ac6"),
    ]
    let assets: [Asset]
    public let directory: URL
    public var total: Int64 { assets.reduce(0) { $0 + $1.bytes } }
    public var installed: Bool { FileManager.default.fileExists(atPath: directory.path) }
    public var complete: Bool {
        assets.allSatisfy { matchesSize(directory.appendingPathComponent($0.name), $0) }
    }

    public init() {
        self.init(directory: URL.applicationSupportDirectory
            .appending(path: "Lineright/Models/gemma-3-4b-\(Self.revision)"), assets: Self.manifest)
    }

    init(directory: URL, assets: [Asset]) {
        self.directory = directory
        self.assets = assets
    }

    public enum Event: Sendable {
        case transferring(Int64)
        case verifying
    }

    private func matchesSize(_ url: URL, _ asset: Asset) -> Bool {
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
        else { return false }
        return info.isRegularFile == true && info.isSymbolicLink == false && info.fileSize == Int(asset.bytes)
    }

    private func verify(_ folder: URL) throws {
        for asset in assets {
            let file = folder.appendingPathComponent(asset.name)
            guard matchesSize(file, asset) else { throw CocoaError(.fileReadCorruptFile) }
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            var hash = SHA256()
            while let chunk = try handle.read(upToCount: 4 * 1024 * 1024), !chunk.isEmpty {
                try Task.checkCancellation()
                hash.update(data: chunk)
            }
            guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == asset.digest else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
    }

    public func verifyInstalled() async throws { try verify(directory) }

    /// Publish only a complete, verified snapshot. Never move or modify the import source.
    public func install(from source: URL?, progress: @escaping @Sendable (Event) -> Void) async throws {
        let fm = FileManager.default
        let parent = directory.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let staging = parent.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        var done: Int64 = 0
        for asset in assets {
            try Task.checkCancellation()
            let target = staging.appendingPathComponent(asset.name)
            if let source {
                let file = source.appendingPathComponent(asset.name)
                guard matchesSize(file, asset) else { throw CocoaError(.fileReadCorruptFile) }
                try fm.copyItem(at: file, to: target)
            } else {
                let url = URL(string: "https://huggingface.co/mlx-community/gemma-3-text-4b-it-4bit/resolve/\(Self.revision)/\(asset.name)")!
                let transfer = ModelTransfer(target: target) { [done] bytes in progress(.transferring(done + bytes)) }
                try await transfer.download(url)
            }
            done += asset.bytes
            progress(.transferring(done))
        }
        progress(.verifying)
        try verify(staging)
        try Task.checkCancellation()
        try fm.moveItem(at: staging, to: directory)
    }
}

// Delegate callbacks run serially. The async URLSession.download API does not
// forward intermediate download progress on all supported macOS versions.
private final class ModelTransfer: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let target: URL
    let update: @Sendable (Int64) -> Void
    private var completion: CheckedContinuation<Void, Error>?
    private var result: Result<Void, Error> = .failure(URLError(.badServerResponse))

    init(target: URL, update: @escaping @Sendable (Int64) -> Void) {
        self.target = target
        self.update = update
    }

    func download(_ url: URL) async throws {
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        // A pre-cancelled task may deliver completion before resume().
        session.delegateQueue.isSuspended = true
        let task = session.downloadTask(with: url)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                completion = continuation
                task.resume()
                session.delegateQueue.isSuspended = false
            }
        } onCancel: { task.cancel() }
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        update(totalBytesWritten)
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else { return }
        result = Result { try FileManager.default.moveItem(at: location, to: target) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        completion?.resume(with: error.map { .failure($0) } ?? result)
        completion = nil
    }
}
