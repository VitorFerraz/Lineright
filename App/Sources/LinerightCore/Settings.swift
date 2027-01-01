import Foundation

// UI language follows the user's preferred language, never the text being checked.
private let portugueseUI = Locale.preferredLanguages.first.map {
    Locale.Language(identifier: $0).languageCode == .portuguese
} ?? false

public func L(_ en: String, _ pt: String) -> String {
    portugueseUI ? pt : en
}

/// Persistent settings in UserDefaults.
public final class Settings {
    private let defaults: UserDefaults
    private enum Key {
        static let enabled = "enabled"
        static let appOverrides = "appOverrides"
        static let hiddenWidgets = "hiddenWidgets"
        static let didPromptAX = "didPromptAccessibility"
    }

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public var reviewEnabled: Bool {
        defaults.string(forKey: "activeWritingModel") == ModelStore.revision
    }

    public var automaticReview: Bool {
        get { defaults.object(forKey: "automaticReview") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "automaticReview") }
    }

    public var dictionary: [String] {
        get { defaults.stringArray(forKey: "personalDictionary") ?? [] }
        set { defaults.set(newValue, forKey: "personalDictionary") }
    }

    public var checksForUpdates: Bool {
        get { defaults.object(forKey: "checksForUpdates") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "checksForUpdates") }
    }
    public var lastUpdateCheck: Date? {
        get { defaults.object(forKey: "lastUpdateCheck") as? Date }
        set { defaults.set(newValue, forKey: "lastUpdateCheck") }
    }
    /// The newest version GitHub told us about.
    public var latestVersion: String? {
        get { defaults.string(forKey: "latestVersion") }
        set { defaults.set(newValue, forKey: "latestVersion") }
    }

    /// The version we are switching to, from the swap until the new app confirms that it opened.
    public var pendingUpdate: String? {
        get { defaults.string(forKey: "pendingUpdate") }
        set { defaults.set(newValue, forKey: "pendingUpdate") }
    }

    /// Global on/off.
    public var isEnabled: Bool {
        get { defaults.object(forKey: Key.enabled) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.enabled) }
    }

    /// Per-app choices from the menu (bundle id → enabled).
    public var appOverrides: [String: Bool] {
        get { defaults.dictionary(forKey: Key.appOverrides) as? [String: Bool] ?? [:] }
        set { defaults.set(newValue, forKey: Key.appOverrides) }
    }

    public var didPromptAccessibility: Bool {
        get { defaults.bool(forKey: Key.didPromptAX) }
        set { defaults.set(newValue, forKey: Key.didPromptAX) }
    }

    public func isAppEnabled(_ bundleID: String?) -> Bool {
        AppPolicy.isEnabled(bundleID: bundleID, overrides: appOverrides)
    }

    public func widgetHidden(in bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return defaults.stringArray(forKey: Key.hiddenWidgets)?.contains(bundleID) == true
    }

    public func toggleWidget(in bundleID: String) {
        var hidden = Set(defaults.stringArray(forKey: Key.hiddenWidgets) ?? [])
        if !hidden.insert(bundleID).inserted { hidden.remove(bundleID) }
        defaults.set(hidden.sorted(), forKey: Key.hiddenWidgets)
    }

    /// Apps the user turned off from the menu, sorted by bundle id (the "Off in" submenu).
    public var appsTurnedOff: [String] { appOverrides.filter { !$0.value }.map(\.key).sorted() }

    public func setApp(_ bundleID: String, enabled: Bool) {
        var o = appOverrides
        o[bundleID] = enabled
        appOverrides = o
    }
}
