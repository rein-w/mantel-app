import AppKit

/// The window tiling built into macOS, which also reacts to windows dragged to an edge.
enum MacTiling {
    static var isOn: Bool {
        let settings = UserDefaults(suiteName: "com.apple.WindowManager")
        // Both are on unless they've been turned off.
        return ["EnableTilingByEdgeDrag", "EnableTopTilingByEdgeDrag"].contains { settings?.object(forKey: $0) as? Bool ?? true }
    }

    static func openSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension")!)
    }
}
