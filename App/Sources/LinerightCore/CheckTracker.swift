import Foundation

/// Drops LanguageTool answers that no longer match the field.
/// Every request gets a ticket; only the newest ticket whose text still equals the field's
/// current text is accepted.
public struct CheckTracker {
    public struct Ticket: Equatable {
        public let id: Int
        public let text: String
    }

    private var lastID = 0

    public init() {}

    public mutating func begin(text: String) -> Ticket {
        lastID += 1
        return Ticket(id: lastID, text: text)
    }

    /// Forget outstanding requests (field changed or lost focus).
    public mutating func invalidate() { lastID += 1 }

    public func accept(_ t: Ticket, currentText: String?) -> Bool {
        t.id == lastID && currentText?.utf8.elementsEqual(t.text.utf8) == true
    }
}

/// Drops repeated AX notifications. Chromium sends the same notification for the field, the app
/// and the AXWebArea within a few ms.
public struct Deduper {
    public let window: TimeInterval
    private var last: [String: TimeInterval] = [:]

    public init(window: TimeInterval = 0.015) { self.window = window }

    /// True the first time `key` is seen within `window` seconds.
    public mutating func shouldHandle(_ key: String, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        if let t = last[key], now - t < window { return false }
        last[key] = now
        return true
    }
}

/// "Ignore" choices for this session: rule id + the exact matched text.
public struct IgnoreList {
    private var keys: Set<String> = []
    public init() {}

    private static func key(_ rule: String, _ text: String) -> String { rule + "\u{1F}" + text }

    public mutating func ignore(ruleID: String, text: String) { keys.insert(Self.key(ruleID, text)) }

    public func isIgnored(_ m: Match, in text: String) -> Bool {
        guard let t = m.matchedText(in: text) else { return false }
        return keys.contains(Self.key(m.ruleID, t))
    }

    public func filter(_ matches: [Match], in text: String) -> [Match] {
        matches.filter { !isIgnored($0, in: text) }
    }
}
