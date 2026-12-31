import ApplicationServices
import Foundation

public enum SyntheticKeys {
    /// Private tag so our own event taps can ignore these events.
    public static let userDataTag: Int64 = 0x6c696e657269

    /// Types text as unicode key events posted to a pid. Newlines are refused.
    public static func type(_ text: String, toPid pid: pid_t, chunk: Int = 1, gapMicros: UInt32 = 8_000) {
        precondition(!text.contains("\n") && !text.contains("\r"), "SyntheticKeys never types newlines")
        let src = CGEventSource(stateID: .hidSystemState)
        var units = Array(text.utf16)[...]
        while !units.isEmpty {
            var n = min(chunk, units.count)
            if UTF16.isLeadSurrogate(units[units.startIndex + n - 1]), n < units.count { n += 1 }
            var piece = Array(units.prefix(n))
            units = units.dropFirst(n)
            for down in [true, false] {
                guard let ev = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: down) else { continue }
                ev.keyboardSetUnicodeString(stringLength: piece.count, unicodeString: &piece)
                ev.setIntegerValueField(.eventSourceUserData, value: userDataTag)
                ev.postToPid(pid)
            }
            usleep(gapMicros)
        }
    }
}
