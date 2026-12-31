import ApplicationServices
import AppKit
import Foundation

public extension AXElement {
    var highestEditableAncestor: AXElement? { element("AXHighestEditableAncestor") }

    /// The element whose AXValue covers the whole field.
    var editableRoot: AXElement { highestEditableAncestor ?? self }

    /// The web page this element sits in, or nil in a native window.
    var webArea: AXElement? {
        var cur: AXElement? = self
        var n = 0
        while let c = cur, n < 60 { if c.role == "AXWebArea" { return c }; cur = c.parent; n += 1 }
        return nil
    }
}

/// Per-app setup (AXManualAccessibility / AXEnhancedUserInterface on the application element).
public enum AppSetup {
    public static let manual = "AXManualAccessibility"
    public static let enhanced = "AXEnhancedUserInterface"

    @discardableResult
    public static func enable(_ attr: String, pid: pid_t, value: Bool = true) -> AXError {
        AXKit.application(pid: pid).set(attr, (value ? kCFBooleanTrue : kCFBooleanFalse)!)
    }

    /// Electron detection by bundle contents (NSPrincipalClass AtomApplication or Electron Framework).
    public static func isElectron(_ app: NSRunningApplication) -> Bool {
        guard let url = app.bundleURL else { return false }
        let fw = url.appendingPathComponent("Contents/Frameworks/Electron Framework.framework")
        if FileManager.default.fileExists(atPath: fw.path) { return true }
        return (Bundle(url: url)?.object(forInfoDictionaryKey: "NSPrincipalClass") as? String) == "AtomApplication"
    }
}
