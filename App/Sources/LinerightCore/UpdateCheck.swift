import Foundation

/// Asks GitHub once a day which version is the latest. Sends nothing about the user or their text.
public enum UpdateCheck {
    public static let page = URL(string: "https://github.com/VitorFerraz/Lineright/releases/latest")!
    static let api = URL(string: "https://api.github.com/repos/VitorFerraz/Lineright/releases/latest")!
    /// Every download of ours starts with this.
    static let files = URL(string: "https://github.com/VitorFerraz/Lineright/releases/download/")!
    /// For testing an update before it is published: a local copy of GitHub's answer, with the image
    /// beside it. The size, SHA-256, certificate and version still have to match.
    public static let override = ProcessInfo.processInfo.environment["LINERIGHT_UPDATE_URL"].flatMap(URL.init(string:))

    /// True when `latest` ("v1.2.0" or "1.2.0") is a higher version than `current`.
    public static func isNewer(_ latest: String, than current: String) -> Bool {
        guard let a = numbers(latest), let b = numbers(current) else { return false }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    private static func numbers(_ version: String) -> [Int]? {
        let parts = version.drop { $0 == "v" }.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        return parts.isEmpty || parts.contains(nil) ? nil : parts.compactMap { $0 }
    }

    static func version(from data: Data) -> String? { release(from: data)?.version }

    /// Reads GitHub's answer. `file` is nil when it lacks anything we need to check a download.
    static func release(from data: Data, files: URL = files) -> Release? {
        struct Answer: Decodable {
            struct File: Decodable { let name: String; let size: Int64; let digest: String?; let browser_download_url: String }
            let tag_name: String
            let assets: [File]?
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data), let n = numbers(answer.tag_name) else { return nil }
        var file: Release.File?
        if let found = answer.assets?.first(where: { $0.name == "Lineright.dmg" }), found.size > 0,
           let digest = found.digest, digest.range(of: "^sha256:[0-9a-f]{64}$", options: .regularExpression) != nil,
           let url = URL(string: found.browser_download_url), url.absoluteString.hasPrefix(files.absoluteString),
           !url.pathComponents.contains("..") {
            file = .init(asset: Asset(found.name, found.size, String(digest.dropFirst(7))), url: url)
        }
        return Release(version: n.map(String.init).joined(separator: "."), file: file)
    }

    /// The latest published release, or nil when GitHub can't be reached.
    public static func latest() async -> Release? {
        guard let (data, response) = try? await URLSession(configuration: .ephemeral).data(from: override ?? api),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return release(from: data, files: override?.deletingLastPathComponent() ?? files)
    }
}

/// A published version and, when GitHub said enough to check it, the disk image that holds it.
public struct Release: Sendable {
    struct File: Sendable { let asset: Asset; let url: URL }
    public let version: String
    let file: File?
}
