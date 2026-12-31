import Foundation

/// Identity of an underline across rechecks: the same range flagged by the same rule.
public struct IssueKey: Hashable, Sendable {
    public let location: Int
    public let length: Int
    public let ruleID: String
    public init(location: Int, length: Int, ruleID: String) {
        self.location = location; self.length = length; self.ruleID = ruleID
    }
}

public extension Match {
    var key: IssueKey { IssueKey(location: offset, length: length, ruleID: ruleID) }
}

public enum UnderlineDiff {
    /// Keys in `current` that were not in `previous`: only these fade in. An unchanged underline stays static.
    public static func fresh(previous: Set<IssueKey>, current: [IssueKey]) -> Set<IssueKey> {
        Set(current).subtracting(previous)
    }
}
