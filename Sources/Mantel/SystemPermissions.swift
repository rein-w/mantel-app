import AppKit
import MantelCore
import UserNotifications

extension MacPermissions {
    /// - Parameter grab: Grab's program. A new process hears the truth about Screen Recording, and macOS counts it as Mantel.
    static func system(grab: URL) -> MacPermissions {
        MacPermissions(
            now: { need in
                switch need {
                case .accessibility: AXIsProcessTrusted()
                case .screenRecording: CGPreflightScreenCaptureAccess()
                case .notifications, .automation: nil
                }
            },
            check: { need, afresh in
                switch need {
                case .accessibility: AXIsProcessTrusted() ? .allowed : .refused
                case .screenRecording:
                    if !afresh, CGPreflightScreenCaptureAccess() { .allowed } else { await maySeeTheScreen(grab) ? .allowed : .refused }
                case .notifications: await notifications()
                case .automation: await automation(ask: false)
                }
            },
            prompt: { need in
                switch need {
                case .accessibility: _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                case .screenRecording: CGRequestScreenCaptureAccess()
                case .notifications: _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                case .automation: _ = await automation(ask: true)
                }
            },
            openList: { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:" + list($0))!) })
    }

    private static func list(_ need: Need) -> String {
        let privacy = "com.apple.preference.security"
        return switch need {
        // From macOS 27.3 this address may lead to the wrong half of the old list, so there it opens the page above both.
        case .accessibility: if #available(macOS 27.3, *) { privacy } else { privacy + "?Privacy_Accessibility" }
        case .screenRecording: privacy + "?Privacy_ScreenCapture"
        case .notifications: "com.apple.Notifications-Settings.extension?id=" + (Bundle.main.bundleIdentifier ?? "")
        case .automation: privacy + "?Privacy_Automation"
        }
    }

    private static func maySeeTheScreen(_ grab: URL) async -> Bool {
        let check = Process()
        check.executableURL = grab
        check.arguments = ["--may-see-the-screen"]
        let (ends, ended) = AsyncStream.makeStream(of: Int32.self)
        check.terminationHandler = { ended.yield($0.terminationStatus); ended.finish() }
        guard (try? check.run()) != nil else { return false }
        for await status in ends { return status == 0 }
        return false
    }

    private static func notifications() async -> PermissionAnswer {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .notDetermined: .notAsked
        case .denied: .refused
        default: .allowed
        }
    }

    /// Only for System Events, which switches dark mode. macOS only answers while it is running. It has no windows and quits by itself.
    private static func automation(ask: Bool) async -> PermissionAnswer? {
        let id = "com.apple.systemevents"
        if NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            let quietly = NSWorkspace.OpenConfiguration()
            quietly.activates = false
            quietly.addsToRecentItems = false
            _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: quietly)
        }
        return switch await mayControl(id, ask: ask) {
        case noErr: .allowed
        case OSStatus(errAEEventNotPermitted): .refused
        case -1744: .notAsked // errAEEventWouldRequireUserConsent
        default: nil
        }
    }

    /// Waits for the person's answer, so it stays off the main thread.
    @concurrent private nonisolated static func mayControl(_ bundleID: String, ask: Bool) async -> OSStatus {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        return AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, ask)
    }
}
