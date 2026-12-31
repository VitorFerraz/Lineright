import Foundation
import Network

/// Stands in for LanguageTool and keeps every text it receives: what never arrives here was never sent.
final class StubChecker {
    /// Words reported as spelling mistakes, with their fix.
    static let mistakes = ["teh": "the", "Reuniao": "Reunião", "hunterteh": "x"]

    private let listener: NWListener
    private let lock = NSLock()
    private var texts: [String] = []
    private var wait: TimeInterval = 0
    let url: URL

    /// Every text received so far.
    var received: [String] { lock.withLock { texts } }
    /// Holds each answer back, to change the field while a check is running.
    var delay: TimeInterval {
        get { lock.withLock { wait } }
        set { lock.withLock { wait = newValue } }
    }

    init() throws {
        listener = try NWListener(using: .tcp)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if $0 == .ready { ready.signal() } }
        let box = Box()
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            box.owner?.read(connection, Data())
        }
        listener.start(queue: .global())
        guard ready.wait(timeout: .now() + 5) == .success, let port = listener.port else { throw URLError(.cannotConnectToHost) }
        url = URL(string: "http://127.0.0.1:\(port.rawValue)")!
        box.owner = self
    }

    private final class Box { weak var owner: StubChecker? }

    func stop() { listener.cancel() }

    private func read(_ connection: NWConnection, _ soFar: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, error in
            guard let self, error == nil else { return }
            let all = soFar + (data ?? Data())
            guard let body = Self.body(of: all) else {
                if !done { self.read(connection, all) }
                return
            }
            var form = URLComponents()
            form.percentEncodedQuery = String(decoding: body, as: UTF8.self)
            let text = form.queryItems?.first { $0.name == "text" }?.value ?? ""
            self.lock.withLock { self.texts.append(text) }
            DispatchQueue.global().asyncAfter(deadline: .now() + self.delay) {
                let answer = Self.answer(to: text)
                let head = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(answer.count)\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(head.utf8) + answer, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
    }

    /// The body, once all of it has arrived.
    private static func body(of request: Data) -> Data? {
        guard let end = request.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: request[..<end.lowerBound], as: UTF8.self).lowercased()
        let length = head.components(separatedBy: "\r\n").first { $0.hasPrefix("content-length:") }
            .flatMap { Int($0.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) } ?? 0
        let body = request[end.upperBound...]
        return body.count >= length ? body : nil
    }

    private static func answer(to text: String) -> Data {
        var matches: [[String: Any]] = []
        for (word, fix) in mistakes {
            let range = (text as NSString).range(of: word)
            guard range.location != NSNotFound else { continue }
            matches.append(["message": "Spelling", "offset": range.location, "length": range.length, "replacements": [["value": fix]],
                            "rule": ["id": "STUB", "issueType": "misspelling", "category": ["id": "TYPOS"]]])
        }
        return try! JSONSerialization.data(withJSONObject: ["matches": matches])
    }
}
