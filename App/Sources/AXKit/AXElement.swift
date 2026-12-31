import ApplicationServices
import AppKit
import Foundation

/// Error thrown by every AXKit call that talks to another process.
public struct AXFailure: Error, CustomStringConvertible {
    public let code: AXError
    public let context: String
    public init(_ code: AXError, _ context: String) { self.code = code; self.context = context }
    public var name: String { AXKit.name(of: code) }
    public var description: String { "\(context): \(name) (\(code.rawValue))" }
}

public enum AXKit {
    /// Human-readable AXError names.
    public static func name(of e: AXError) -> String {
        switch e {
        case .success: return "success"
        case .failure: return "failure"
        case .illegalArgument: return "illegalArgument"
        case .invalidUIElement: return "invalidUIElement"
        case .invalidUIElementObserver: return "invalidUIElementObserver"
        case .cannotComplete: return "cannotComplete"
        case .attributeUnsupported: return "attributeUnsupported"
        case .actionUnsupported: return "actionUnsupported"
        case .notificationUnsupported: return "notificationUnsupported"
        case .notImplemented: return "notImplemented"
        case .notificationAlreadyRegistered: return "notificationAlreadyRegistered"
        case .notificationNotRegistered: return "notificationNotRegistered"
        case .apiDisabled: return "apiDisabled"
        case .noValue: return "noValue"
        case .parameterizedAttributeUnsupported: return "parameterizedAttributeUnsupported"
        case .notEnoughPrecision: return "notEnoughPrecision"
        @unknown default: return "unknown"
        }
    }

    /// True when this process may use the AX API.
    public static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Messaging timeout for every AX call this process makes.
    @discardableResult
    public static func setGlobalMessagingTimeout(_ seconds: Float) -> AXError {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), seconds)
    }

    public static var systemWide: AXElement { AXElement(AXUIElementCreateSystemWide()) }

    public static func application(pid: pid_t) -> AXElement { AXElement(AXUIElementCreateApplication(pid)) }

    public static func runningApp(bundleID: String) -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
    }
}

/// Small value wrapper around AXUIElement with typed readers.
/// Every call is timed so slow cross-process calls can be spotted.
public struct AXElement: Hashable {
    public let raw: AXUIElement
    public init(_ raw: AXUIElement) { self.raw = raw }

    public static func == (a: AXElement, b: AXElement) -> Bool { CFEqual(a.raw, b.raw) }
    public func hash(into h: inout Hasher) { h.combine(CFHash(raw)) }

    // MARK: timing

    /// Slowest calls seen in this process (name, ms). Used to answer "does the 1 s timeout behave".
    nonisolated(unsafe) public static var callLog: [(String, Double, AXError)] = []
    nonisolated(unsafe) public static var logCalls = true

    @inline(__always)
    static func timed<T>(_ label: String, _ body: () -> (T, AXError)) -> (T, AXError) {
        let t0 = DispatchTime.now().uptimeNanoseconds
        let r = body()
        let ms = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
        if logCalls { callLog.append((label, ms, r.1)) }
        return r
    }

    // MARK: raw access

    public func rawAttribute(_ name: String) -> (CFTypeRef?, AXError) {
        AXElement.timed(name) {
            var v: CFTypeRef?
            let e = AXUIElementCopyAttributeValue(raw, name as CFString, &v)
            return (v, e)
        }
    }

    public func attribute(_ name: String) throws -> CFTypeRef {
        let (v, e) = rawAttribute(name)
        guard e == .success else { throw AXFailure(e, name) }
        guard let v else { throw AXFailure(.noValue, name) }
        return v
    }

    public func rawParameterized(_ name: String, _ param: CFTypeRef) -> (CFTypeRef?, AXError) {
        AXElement.timed(name) {
            var v: CFTypeRef?
            let e = AXUIElementCopyParameterizedAttributeValue(raw, name as CFString, param, &v)
            return (v, e)
        }
    }

    public func parameterized(_ name: String, _ param: CFTypeRef) throws -> CFTypeRef {
        let (v, e) = rawParameterized(name, param)
        guard e == .success else { throw AXFailure(e, name) }
        guard let v else { throw AXFailure(.noValue, name) }
        return v
    }

    @discardableResult
    public func set(_ name: String, _ value: CFTypeRef) -> AXError {
        AXElement.timed("set " + name) {
            ((), AXUIElementSetAttributeValue(raw, name as CFString, value))
        }.1
    }

    public func isSettable(_ name: String) -> Bool {
        var b = DarwinBoolean(false)
        let e = AXUIElementIsAttributeSettable(raw, name as CFString, &b)
        return e == .success && b.boolValue
    }

    public var attributeNames: [String] {
        var a: CFArray?
        guard AXUIElementCopyAttributeNames(raw, &a) == .success, let a else { return [] }
        return (a as? [String]) ?? []
    }

    public var parameterizedAttributeNames: [String] {
        var a: CFArray?
        guard AXUIElementCopyParameterizedAttributeNames(raw, &a) == .success, let a else { return [] }
        return (a as? [String]) ?? []
    }

    public var actionNames: [String] {
        var a: CFArray?
        guard AXUIElementCopyActionNames(raw, &a) == .success, let a else { return [] }
        return (a as? [String]) ?? []
    }

    public var pid: pid_t? {
        var p: pid_t = 0
        return AXUIElementGetPid(raw, &p) == .success ? p : nil
    }

    // MARK: typed readers

    public func string(_ name: String) -> String? { (try? attribute(name)) as? String }
    public func int(_ name: String) -> Int? { ((try? attribute(name)) as? NSNumber)?.intValue }
    public func bool(_ name: String) -> Bool? { ((try? attribute(name)) as? NSNumber)?.boolValue }

    public func element(_ name: String) -> AXElement? {
        guard let v = try? attribute(name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return AXElement(v as! AXUIElement)
    }

    public func elements(_ name: String) -> [AXElement] {
        guard let v = try? attribute(name), let arr = v as? [AnyObject] else { return [] }
        return arr.compactMap { o in
            CFGetTypeID(o) == AXUIElementGetTypeID() ? AXElement(o as! AXUIElement) : nil
        }
    }

    public func range(_ name: String) -> NSRange? {
        guard let v = try? attribute(name) else { return nil }
        return AXConv.range(v)
    }

    public func rect(_ name: String) -> CGRect? {
        guard let v = try? attribute(name) else { return nil }
        return AXConv.rect(v)
    }

    public var role: String? { string(kAXRoleAttribute) }
    public var subrole: String? { string(kAXSubroleAttribute) }
    public var value: String? { string(kAXValueAttribute) }
    public var children: [AXElement] { elements(kAXChildrenAttribute) }
    public var parent: AXElement? { element(kAXParentAttribute) }

    /// Global AX frame (top-left origin). Tries AXFrame first: one call instead of two.
    public var frame: CGRect? {
        if let r = rect("AXFrame") { return r }
        guard let p = try? attribute(kAXPositionAttribute), let s = try? attribute(kAXSizeAttribute) else { return nil }
        var pt = CGPoint.zero, sz = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &pt)
        AXValueGetValue(s as! AXValue, .cgSize, &sz)
        return CGRect(origin: pt, size: sz)
    }

    public var focusedElement: AXElement? { element(kAXFocusedUIElementAttribute) }

    // MARK: range-based text (native, Chromium input/textarea)

    public func bounds(for r: NSRange) -> Result<CGRect, AXFailure> {
        let (v, e) = rawParameterized(kAXBoundsForRangeParameterizedAttribute, AXConv.value(r))
        guard e == .success, let v, let rect = AXConv.rect(v) else { return .failure(AXFailure(e == .success ? .noValue : e, "AXBoundsForRange")) }
        return .success(rect)
    }

    public func string(for r: NSRange) -> String? {
        (try? parameterized(kAXStringForRangeParameterizedAttribute, AXConv.value(r))) as? String
    }

    public func lineForIndex(_ i: Int) -> Int? {
        ((try? parameterized(kAXLineForIndexParameterizedAttribute, i as CFNumber)) as? NSNumber)?.intValue
    }

    public func rangeForLine(_ l: Int) -> NSRange? {
        guard let v = try? parameterized(kAXRangeForLineParameterizedAttribute, l as CFNumber) else { return nil }
        return AXConv.range(v)
    }

    @discardableResult
    public func setSelectedRange(_ r: NSRange) -> AXError { set(kAXSelectedTextRangeAttribute, AXConv.value(r)) }

    // MARK: tree helpers

    /// Depth-first search, bounded by `limit` visited nodes.
    public func findFirst(limit: Int = 2000, where pred: (AXElement) -> Bool) -> AXElement? {
        var stack: [AXElement] = [self]
        var seen = 0
        while let e = stack.popLast(), seen < limit {
            seen += 1
            if pred(e) { return e }
            stack.append(contentsOf: e.children.reversed())
        }
        return nil
    }

    public func descendants(limit: Int = 5000, where pred: (AXElement) -> Bool) -> [AXElement] {
        var out: [AXElement] = []
        var stack: [AXElement] = [self]
        var seen = 0
        while let e = stack.popLast(), seen < limit {
            seen += 1
            if pred(e) { out.append(e) }
            stack.append(contentsOf: e.children.reversed())
        }
        return out
    }

    /// Short JSON-friendly description.
    public var brief: [String: Any] {
        var d: [String: Any] = [:]
        d["role"] = role ?? NSNull()
        if let s = subrole { d["subrole"] = s }
        if let s = string(kAXIdentifierAttribute), !s.isEmpty { d["identifier"] = s }
        if let s = string(kAXDescriptionAttribute), !s.isEmpty { d["description"] = s }
        if let s = string(kAXTitleAttribute), !s.isEmpty { d["title"] = String(s.prefix(60)) }
        if let s = string("AXDOMIdentifier"), !s.isEmpty { d["domId"] = s }
        return d
    }
}

/// Conversions between AXValue/CF types and Swift types.
public enum AXConv {
    public static func value(_ r: NSRange) -> AXValue {
        var cf = CFRange(location: r.location, length: r.length)
        return AXValueCreate(.cfRange, &cf)!
    }

    public static func range(_ v: CFTypeRef) -> NSRange? {
        guard CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var cf = CFRange()
        guard AXValueGetValue(v as! AXValue, .cfRange, &cf) else { return nil }
        return NSRange(location: cf.location, length: cf.length)
    }

    public static func rect(_ v: CFTypeRef) -> CGRect? {
        guard CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var r = CGRect.zero
        guard AXValueGetValue(v as! AXValue, .cgRect, &r) else { return nil }
        return r
    }

    /// AX global rect (origin top-left of the primary screen) -> AppKit global rect (origin bottom-left).
    /// Uses NSScreen.screens[0] (the primary), never NSScreen.main.
    public static func appKitRect(fromAX r: CGRect) -> CGRect {
        let primary = NSScreen.screens.first?.frame ?? .zero
        return CGRect(x: r.origin.x, y: primary.maxY - r.maxY, width: r.width, height: r.height)
    }

    /// Rejects zero, NaN and absurd rects, and rects outside every screen.
    public static func isUsable(_ r: CGRect) -> Bool {
        guard r.width.isFinite, r.height.isFinite, r.origin.x.isFinite, r.origin.y.isFinite else { return false }
        guard r.height > 0, r.height < 2000, r.width < 10000 else { return false }
        let ak = appKitRect(fromAX: r)
        return NSScreen.screens.contains { $0.frame.intersects(ak.insetBy(dx: -1, dy: -1)) }
    }

    /// JSON-friendly rendering of any AX value.
    public static func json(_ v: CFTypeRef?) -> Any {
        guard let v else { return NSNull() }
        let t = CFGetTypeID(v)
        if t == AXValueGetTypeID() {
            let ax = v as! AXValue
            switch AXValueGetType(ax) {
            case .cfRange: let r = range(v)!; return ["loc": r.location, "len": r.length]
            case .cgRect: return rectJSON(rect(v)!)
            case .cgPoint: var p = CGPoint.zero; AXValueGetValue(ax, .cgPoint, &p); return ["x": p.x, "y": p.y]
            case .cgSize: var s = CGSize.zero; AXValueGetValue(ax, .cgSize, &s); return ["w": s.width, "h": s.height]
            default: return "<AXValue>"
            }
        }
        if t == AXUIElementGetTypeID() { return AXElement(v as! AXUIElement).brief }
        if t == CFStringGetTypeID() { return v as! String }
        if t == CFBooleanGetTypeID() { return (v as! NSNumber).boolValue }
        if t == CFNumberGetTypeID() { return v as! NSNumber }
        if t == CFArrayGetTypeID() { return (v as! [AnyObject]).prefix(20).map { json($0) } }
        if t == CFAttributedStringGetTypeID() { return (v as! NSAttributedString).string }
        return "<" + (CFCopyTypeIDDescription(t) as String) + ">"
    }

    public static func rectJSON(_ r: CGRect) -> [String: Any] {
        ["x": round1(r.origin.x), "y": round1(r.origin.y), "w": round1(r.width), "h": round1(r.height)]
    }

    static func round1(_ v: CGFloat) -> Double { (Double(v) * 10).rounded() / 10 }
}
