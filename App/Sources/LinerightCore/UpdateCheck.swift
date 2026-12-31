import Foundation

/// Asks GitHub once a day which version is the latest. Sends nothing about the user or their text.
public enum UpdateCheck {
    public static let page = URL(string: "https://github.com/VitorFerraz/Lineright/releases/latest")!
    static let api = URL(string: "https://api.github.com/repos/VitorFerraz/Lineright/releases/latest")!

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

    static func version(from data: Data) -> String? {
        struct Release: Decodable { let tag_name: String }
        guard let tag = (try? JSONDecoder().decode(Release.self, from: data))?.tag_name, let n = numbers(tag) else { return nil }
        return n.map(String.init).joined(separator: ".")
    }

    /// The latest published version, or nil when GitHub can't be reached.
    public static func latest() async -> String? {
        guard let (data, response) = try? await URLSession(configuration: .ephemeral).data(from: api),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return version(from: data)
    }
}
