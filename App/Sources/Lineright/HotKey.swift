import AppKit
import Carbon.HIToolbox

/// One global hotkey through Carbon `RegisterEventHotKey` (works without extra permissions and
/// does not reach the frontmost app). Lives as long as the app.
final class HotKey {
    private let id: UInt32
    private let action: () -> Void
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?

    /// Ctrl+Option+G: show the suggestion at the caret.
    static func showAtCaret(_ action: @escaping () -> Void) -> HotKey {
        HotKey(keyCode: UInt32(kVK_ANSI_G), modifiers: UInt32(controlKey | optionKey), id: 1, action: action)
    }

    static func review(_ action: @escaping () -> Void) -> HotKey {
        HotKey(keyCode: UInt32(kVK_ANSI_R), modifiers: UInt32(controlKey | optionKey), id: 2, action: action)
    }

    init(keyCode: UInt32, modifiers: UInt32, id: UInt32, action: @escaping () -> Void) {
        self.id = id
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        let installed = InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var hk = EventHotKeyID()
            let err = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                        nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let me = Unmanaged<HotKey>.fromOpaque(userData).takeUnretainedValue()
            guard err == noErr, hk.id == me.id else { return OSStatus(eventNotHandledErr) }
            DispatchQueue.main.async { me.action() }
            return noErr
        }, 1, &spec, me, &handler)
        let signature: OSType = 0x4D47_524D // "MGRM"
        let registered = RegisterEventHotKey(keyCode, modifiers, EventHotKeyID(signature: signature, id: id),
                                             GetApplicationEventTarget(), 0, &ref)
        Log.info("hotkey \(id): handler \(installed), register \(registered)\(registered == noErr ? "" : " (taken by another app?)")")
    }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
    }
}
