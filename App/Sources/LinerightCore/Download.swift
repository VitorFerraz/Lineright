import CryptoKit
import Foundation

/// A file we download, with the size and SHA-256 it must have.
struct Asset: Sendable {
    let name: String
    let bytes: Int64
    let digest: String
    init(_ name: String, _ bytes: Int64, _ digest: String) {
        self.name = name
        self.bytes = bytes
        self.digest = digest
    }

    func matchesSize(_ url: URL) -> Bool {
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
        else { return false }
        return info.isRegularFile == true && info.isSymbolicLink == false && info.fileSize == Int(bytes)
    }

    func verify(_ file: URL) throws {
        guard matchesSize(file) else { throw CocoaError(.fileReadCorruptFile) }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 4 * 1024 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == digest else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }
}

/// What went wrong with a download, in words that say what to do next.
public func downloadProblem(_ error: Error) -> String {
    switch error {
    case let e as URLError where [.notConnectedToInternet, .networkConnectionLost, .cannotFindHost,
                                  .dnsLookupFailed, .timedOut, .cannotConnectToHost].contains(e.code):
        return L("No connection. Check your internet and try again.", "Sem conexão. Verifique sua internet e tente novamente.")
    case is URLError:
        return L("The download failed. Try again in a few minutes.", "O download falhou. Tente novamente em alguns minutos.")
    case CocoaError.fileReadCorruptFile:
        return L("The file arrived damaged, so it wasn’t installed. Try again.", "O arquivo chegou danificado e não foi instalado. Tente novamente.")
    case CocoaError.fileWriteOutOfSpace:
        return L("Not enough free space on this Mac.", "Não há espaço livre suficiente neste Mac.")
    default:
        return error.localizedDescription
    }
}

/// Runs a command-line tool and throws when it fails.
func runTool(_ tool: String, _ arguments: String...) async throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        process.terminationHandler = {
            continuation.resume(with: $0.terminationStatus == 0 ? .success(()) : .failure(CocoaError(.fileReadCorruptFile)))
        }
        do { try process.run() } catch { continuation.resume(throwing: error) }
    }
}

// Delegate callbacks run serially. The async URLSession.download API does not
// forward intermediate download progress on all supported macOS versions.
final class FileTransfer: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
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
