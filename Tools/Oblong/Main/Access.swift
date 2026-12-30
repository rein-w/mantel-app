import AppKit
import ApplicationServices

/// Permission to control other apps' windows.
enum Access {
    /// From macOS 27.3 people can allow only some apps to be controlled.
    static func isAllowed(toControl app: NSRunningApplication) -> Bool {
        guard #available(macOS 27.3, *), let bundleID = app.bundleIdentifier else { return true }
        let options = [kAXTrustedCheckOptionTargetBundleIdentifier: bundleID as CFString]
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }
}
