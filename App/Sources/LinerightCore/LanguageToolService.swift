import Foundation

/// Finds or runs the checker, and points `client` at it. Main thread only.
///
/// A LanguageTool already running on port 8081 (for example from Homebrew) is used as it is. Otherwise
/// the downloaded one starts on a free port, accepts connections from this Mac only, restarts if it
/// crashes, and ends when the app does, even if the app is killed.
public final class LanguageToolService {
    public enum State: Equatable, Sendable {
        case looking, missing, starting, running, external
        /// Installed, but it stopped several times in a row.
        case failed
    }

    public private(set) var state = State.looking { didSet { if state != oldValue { onChange?(state) } } }
    public var onChange: ((State) -> Void)?
    public var onLog: ((String) -> Void)?

    private let client: LanguageToolClient
    private let store: EngineStore
    private let shared: URL
    private let retryDelay: TimeInterval
    private var process: Process?
    /// The child ends when this pipe closes.
    private var lifeline: Pipe?
    private var failures = 0
    private var busy = false
    private var stopped = false

    public convenience init(client: LanguageToolClient, store: EngineStore) {
        self.init(client: client, store: store, shared: LanguageToolClient.sharedURL, retryDelay: 1)
    }

    init(client: LanguageToolClient, store: EngineStore, shared: URL, retryDelay: TimeInterval) {
        self.client = client
        self.store = store
        self.shared = shared
        self.retryDelay = retryDelay
    }

    /// Call at launch, after an install, and whenever the checker does not answer.
    public func ensure() {
        guard !stopped, !busy, process == nil else { return }
        busy = true
        client.baseURL = nil
        if state == .external || state == .running { state = .looking }
        LanguageToolClient(baseURL: shared).ping { [weak self] found in
            guard let self, !self.stopped else { return }
            self.busy = false
            if found {
                self.client.baseURL = self.shared
                self.state = .external
            } else if self.store.installed {
                self.launch()
            } else {
                self.state = .missing
            }
        }
    }

    public func stop() {
        stopped = true
        client.baseURL = nil
        try? lifeline?.fileHandleForWriting.close()
    }

    /// Runs its arguments as a child and ends it when standard input closes.
    private static let guardScript = """
    exec 3<&0
    "$@" </dev/null 3<&- & child=$!
    ( read -r _ <&3; kill $child 2>/dev/null ) & watch=$!
    wait $child; status=$?
    kill $watch 2>/dev/null
    exit $status
    """

    private func launch() {
        guard let port = Self.freePort() else { return childEnded(status: -1) }
        let child = Process(), pipe = Pipe()
        child.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Less than 1 GB and both languages no longer fit: every check then waits on garbage collection.
        child.arguments = ["-c", Self.guardScript, "lineright-checker", store.java.path,
                           "-Xmx1g", "-XX:+UseSerialGC", "-Dfile.encoding=UTF-8", "-cp", "languagetool-server.jar",
                           "org.languagetool.server.HTTPServer", "--port", String(port)]
        child.currentDirectoryURL = store.languageTool
        child.environment = ["PATH": "/usr/bin:/bin"]
        child.standardInput = pipe
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        child.terminationHandler = { [weak self] ended in
            DispatchQueue.main.async {
                guard let self, self.process === ended else { return }
                self.childEnded(status: ended.terminationStatus)
            }
        }
        do { try child.run() } catch { return childEnded(status: -1) }
        process = child
        lifeline = pipe
        if state != .failed { state = .starting }
        onLog?("checker: started on port \(port)")
        waitUntilReady(child, URL(string: "http://localhost:\(port)")!, deadline: Date() + 60)
    }

    private func waitUntilReady(_ child: Process, _ url: URL, deadline: Date) {
        LanguageToolClient(baseURL: url).ping { [weak self] ok in
            guard let self, !self.stopped, self.process === child else { return }
            if ok {
                self.failures = 0
                self.client.baseURL = url
                self.state = .running
            } else if Date() > deadline {
                try? self.lifeline?.fileHandleForWriting.close() // ends it, which restarts it
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.waitUntilReady(child, url, deadline: deadline) }
            }
        }
    }

    private func childEnded(status: Int32) {
        process = nil
        lifeline = nil
        client.baseURL = nil
        guard !stopped else { return }
        failures += 1
        onLog?("checker: ended with status \(status), \(failures) in a row")
        state = failures < 3 ? .starting : .failed
        busy = true // until the retry
        DispatchQueue.main.asyncAfter(deadline: .now() + min(60, retryDelay * pow(2, Double(failures - 1)))) { [weak self] in
            self?.busy = false
            self?.ensure()
        }
    }

    /// A port nobody uses right now, chosen by the system.
    private static func freePort() -> UInt16? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, size) == 0 && getsockname(fd, $0, &size) == 0 }
        }
        return ok ? UInt16(bigEndian: address.sin_port) : nil
    }
}
