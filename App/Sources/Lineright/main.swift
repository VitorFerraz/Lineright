import AppKit

// Menu-bar only (also LSUIElement in Info.plist): no Dock icon, never becomes the active app on its own.
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
