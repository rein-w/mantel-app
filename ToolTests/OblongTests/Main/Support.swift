import AppKit
@testable import Oblong

/// An app with its own settings file, no shortcuts and nothing on screen.
func testApp(isGranted: @escaping () -> Bool = { true }) -> AppController {
    _ = NSApplication.shared
    let store = SettingsStore(file: URL.temporaryDirectory.appending(path: "oblong-test-\(UUID().uuidString)/settings.json"))
    store.settings.shortcuts = [:]
    store.settings.snapsByDragging = false
    return AppController(store: store, isGranted: isGranted)
}
