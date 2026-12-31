import Foundation
import LinerightCore

/// One inference and at most one pending request. Each request has an independent chat.
final class WritingWorker {
    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var generation = 0
    private var pending: (() -> Void)?
    private var discarded = false
    private var timer: Timer?
    private let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
    private(set) var busy = false
    /// Why the last request returned no answer; logged by the caller.
    private(set) var lastFailure = ""
    private static let timeout: TimeInterval = 120

    init() {
        pressure.setEventHandler { [weak self] in
            if self?.busy == false { self?.stop() }
        }
        pressure.resume()
    }

    private func start() throws {
        guard let url = Bundle.main.url(forAuxiliaryExecutable: "WritingModel") else {
            throw CocoaError(.executableNotLoadable)
        }
        let child = Process(), stdin = Pipe(), stdout = Pipe()
        child.executableURL = url
        child.arguments = [ModelStore().directory.path, "--review"]
        child.standardInput = stdin
        child.standardOutput = stdout
        child.standardError = FileHandle.nullDevice
        try child.run()
        input = stdin.fileHandleForWriting
        output = stdout.fileHandleForReading
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        process = child
    }

    func stop() {
        pending = nil
        generation += 1
        timer?.invalidate()
        if process?.isRunning == true { process?.terminate() }
        process = nil
        input = nil
        output = nil
        busy = false
    }

    /// Let a superseded automatic edit finish without unloading the weights on every keypress.
    func discard() {
        pending = nil
        discarded = true
    }

    func review(_ request: Data, completion: @escaping (String?) -> Void) {
        if busy {
            discarded = true
            pending = { [weak self] in self?.review(request, completion: completion) }
            return
        }
        discarded = false
        timer?.invalidate()
        if process?.isRunning != true {
            do { try start(); Log.info("writing helper started") }
            catch { lastFailure = "helper failed to start"; stop(); completion(nil); return }
        }
        guard let input, let output else { lastFailure = "helper pipes missing"; completion(nil); return }
        busy = true
        generation += 1
        let ticket = generation
        timer = Timer.scheduledTimer(withTimeInterval: Self.timeout, repeats: false) { [weak self] _ in
            guard let self, self.generation == ticket else { return }
            self.lastFailure = "timed out after \(Int(Self.timeout)) s"
            let next = self.pending
            self.stop()
            if !self.discarded { completion(nil) }
            next?()
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var failure = ""
            let answer: String?
            do { answer = try Self.exchange(request, input, output) }
            catch { answer = nil; failure = "invalid helper response" }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == ticket else { return }
                self.busy = false
                self.timer?.invalidate()
                let next = self.pending
                self.pending = nil
                if answer == nil {
                    let status = self.process.map { $0.isRunning ? "helper still running" : "helper exited with status \($0.terminationStatus)" } ?? "no helper"
                    self.lastFailure = "\(failure); \(status)"
                    self.stop()
                } else {
                    self.timer = Timer.scheduledTimer(withTimeInterval: 600, repeats: false) { [weak self] _ in
                        self?.stop()
                    }
                }
                if !self.discarded { completion(answer) }
                next?()
            }
        }
    }

    private static func exchange(_ data: Data, _ input: FileHandle, _ output: FileHandle) throws -> String {
        try input.write(contentsOf: data)
        var line = Data()
        // read(upToCount:) waits for a full buffer or EOF on macOS pipes. The helper stays open.
        while line.count < 64 * 1024 {
            let chunk = output.availableData
            guard !chunk.isEmpty else { break }
            line.append(chunk)
            if line.last == 10 { return try JSONDecoder().decode(String.self, from: line) }
        }
        throw CocoaError(.fileReadCorruptFile)
    }
}
