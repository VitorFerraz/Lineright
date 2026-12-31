import ApplicationServices
import Foundation

/// AXObserver wrapper. Callbacks arrive on the run loop the observer was added to.
/// The refcon is an integer id looked up in a table, never a raw pointer to self.
public final class AXNotificationObserver {
    public typealias Handler = (_ notification: String, _ element: AXElement, _ info: [String: Any]?) -> Void

    nonisolated(unsafe) private static var handlers: [Int: Handler] = [:]
    nonisolated(unsafe) private static var nextID = 1

    public let pid: pid_t
    private let observer: AXObserver
    private let id: Int
    private var registered: [(AXElement, String)] = []

    public init?(pid: pid_t, handler: @escaping Handler) {
        var obs: AXObserver?
        let cb: AXObserverCallbackWithInfo = { _, element, name, info, refcon in
            let key = Int(bitPattern: refcon)
            guard let h = AXNotificationObserver.handlers[key] else { return }
            h(name as String, AXElement(element), info as? [String: Any])
        }
        guard AXObserverCreateWithInfoCallback(pid, cb, &obs) == .success, let obs else { return nil }
        self.pid = pid
        self.observer = obs
        self.id = AXNotificationObserver.nextID
        AXNotificationObserver.nextID += 1
        AXNotificationObserver.handlers[id] = handler
        CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(obs), .defaultMode)
    }

    @discardableResult
    public func add(_ name: String, on el: AXElement) -> AXError {
        let refcon = UnsafeMutableRawPointer(bitPattern: id)
        let e = AXObserverAddNotification(observer, el.raw, name as CFString, refcon)
        if e == .success { registered.append((el, name)) }
        return e
    }

    public func removeAll(on el: AXElement? = nil) {
        registered.removeAll { pair in
            guard el == nil || pair.0 == el! else { return false }
            AXObserverRemoveNotification(observer, pair.0.raw, pair.1 as CFString)
            return true
        }
    }

    deinit {
        removeAll()
        CFRunLoopSourceInvalidate(AXObserverGetRunLoopSource(observer))
        AXNotificationObserver.handlers[id] = nil
    }
}
