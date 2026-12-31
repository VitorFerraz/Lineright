import Foundation
import os

/// The two languages v1 checks. Raw value is the LanguageTool code, always sent explicitly
/// (LanguageTool's own auto-detect picked Breton in tests).
public enum CheckLanguage: String, CaseIterable, Sendable {
    case english = "en-US"
    case portuguese = "pt-BR"

    public var displayName: String { self == .english ? "English" : "Português" }
}

/// What kind of problem a match is. Drives colour, underline pattern and the popup label.
public enum IssueKind: String, CaseIterable, Sendable {
    case spelling, grammar, style

    public var label: String {
        switch self {
        case .spelling: return "Spelling"
        case .grammar: return "Grammar"
        case .style: return "Style"
        }
    }
}

/// One LanguageTool finding. Offsets are UTF-16 units (Java string indices), same as NSString.
public struct Match: Equatable, Sendable {
    public var language: CheckLanguage?
    public var offset: Int
    public var length: Int
    public var message: String
    public var shortMessage: String
    public var replacements: [String]
    public var ruleID: String
    public var issueType: String
    public var categoryID: String
    public var categoryName: String

    public init(offset: Int, length: Int, message: String, shortMessage: String = "", replacements: [String] = [],
                ruleID: String = "", issueType: String = "", categoryID: String = "", categoryName: String = "") {
        self.offset = offset; self.length = length; self.message = message; self.shortMessage = shortMessage
        self.replacements = replacements; self.ruleID = ruleID; self.issueType = issueType
        self.categoryID = categoryID; self.categoryName = categoryName
    }

    public var range: NSRange { NSRange(location: offset, length: length) }

    /// Spelling, style or grammar (the default), from the LanguageTool category and issue type.
    public var kind: IssueKind {
        if issueType == "misspelling" || categoryID == "TYPOS" { return .spelling }
        if ["STYLE", "TYPOGRAPHY", "REDUNDANCY", "PLAIN_ENGLISH"].contains(categoryID) { return .style }
        return .grammar
    }

    /// Popup title.
    public var title: String {
        if !shortMessage.isEmpty { return shortMessage }
        switch kind {
        case .spelling: return "Spelling"
        case .style: return categoryName.isEmpty ? "Style" : categoryName
        case .grammar: return categoryName.isEmpty ? "Grammar" : categoryName
        }
    }

    /// The checked text this match covers, or nil if the range is out of bounds.
    public func matchedText(in text: String) -> String? {
        let ns = text as NSString
        guard offset >= 0, length >= 0, offset + length <= ns.length else { return nil }
        return ns.substring(with: range)
    }
}

public enum LanguageToolError: Error, Equatable {
    case notReady
    case unreachable(String)
    case badStatus(Int)
    case badResponse
}

/// Parsing and request building for `POST /v2/check`.
public enum LanguageToolAPI {
    private struct Response: Decodable {
        struct M: Decodable {
            struct Rep: Decodable { let value: String? }
            struct Rule: Decodable {
                struct Category: Decodable { let id: String?; let name: String? }
                let id: String?
                let issueType: String?
                let category: Category?
            }
            let message: String?
            let shortMessage: String?
            let replacements: [Rep]?
            let offset: Int
            let length: Int
            let rule: Rule?
        }
        let matches: [M]
    }

    public static let maxReplacements = 5

    public static func parse(_ data: Data) throws -> [Match] {
        guard let r = try? JSONDecoder().decode(Response.self, from: data) else { throw LanguageToolError.badResponse }
        return r.matches.map { m in
            Match(offset: m.offset, length: m.length,
                  message: m.message ?? "",
                  shortMessage: m.shortMessage ?? "",
                  replacements: Array((m.replacements ?? []).compactMap { $0.value }.prefix(maxReplacements)),
                  ruleID: m.rule?.id ?? "",
                  issueType: m.rule?.issueType ?? "",
                  categoryID: m.rule?.category?.id ?? "",
                  categoryName: m.rule?.category?.name ?? "")
        }
    }

    /// `application/x-www-form-urlencoded` body. Only unreserved characters stay unescaped,
    /// so `+`, `&` and `=` in the text survive.
    public static func formBody(text: String, language: CheckLanguage) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }
        return "text=\(enc(text))&language=\(enc(language.rawValue))".data(using: .utf8)!
    }
}

/// Small HTTP client for the local LanguageTool server.
public final class LanguageToolClient {
    public static let sharedURL = URL(string: "http://localhost:8081")!
    private let address: OSAllocatedUnfairLock<URL?>
    private let session: URLSession

    /// nil until a checker was found. Nothing is sent before that.
    public var baseURL: URL? {
        get { address.withLock { $0 } }
        set { address.withLock { $0 = newValue } }
    }

    public init(baseURL: URL? = LanguageToolClient.sharedURL) {
        address = OSAllocatedUnfairLock(initialState: baseURL)
        let cfg = URLSessionConfiguration.ephemeral
        cfg.connectionProxyDictionary = [:] // text for this Mac never goes through a proxy
        cfg.timeoutIntervalForRequest = 10
        self.session = URLSession(configuration: cfg)
    }

    public func check(text: String, language: CheckLanguage) async throws -> [Match] {
        guard let baseURL else { throw LanguageToolError.notReady }
        var req = URLRequest(url: baseURL.appendingPathComponent("v2/check"))
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = LanguageToolAPI.formBody(text: text, language: language)
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw LanguageToolError.badResponse }
        guard http.statusCode == 200 else { throw LanguageToolError.badStatus(http.statusCode) }
        return try LanguageToolAPI.parse(data)
    }

    /// True when `GET /v2/languages` lists both of our languages, so another program that happens to
    /// use the port is not taken for LanguageTool. Completion runs on the main queue.
    public func ping(completion: @escaping (Bool) -> Void) {
        guard let baseURL else { return DispatchQueue.main.async { completion(false) } }
        var req = URLRequest(url: baseURL.appendingPathComponent("v2/languages"))
        req.timeoutInterval = 3
        session.dataTask(with: req) { data, resp, _ in
            struct Language: Decodable { let longCode: String }
            let ok = (resp as? HTTPURLResponse)?.statusCode == 200
                && Set((data.flatMap { try? JSONDecoder().decode([Language].self, from: $0) } ?? []).map(\.longCode))
                    .isSuperset(of: CheckLanguage.allCases.map(\.rawValue))
            DispatchQueue.main.async { completion(ok) }
        }.resume()
    }
}
