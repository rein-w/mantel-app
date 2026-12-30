import AppKit
import ScreenCaptureKit

/// Takes a picture of every display. The list of displays is fetched ahead of time, never on a shortcut press.
@MainActor final class DisplayCapturer {
    private var targets: [(id: CGDirectDisplayID, filter: SCContentFilter, configuration: SCStreamConfiguration)] = []
    private var observer: (any NSObjectProtocol)?

    var isReady: Bool { !targets.isEmpty }
    /// Without permission the old list is no use.
    func forget() { targets = [] }

    /// The self-test passes its own window so that it is not left out of the picture.
    func refresh(including windowNumber: Int? = nil) async throws {
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    do { try await self?.refreshPatiently() } catch { Log.app.error("screen list after a display change: \((error as NSError).code)") }
                }
            }
        }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        // Without this the overlay's dimming would end up in the picture.
        let grab = content.applications.filter { $0.processID == getpid() }
        let shown = content.windows.filter { windowNumber == Int($0.windowID) }
        targets = content.displays.map { display in
            let filter = SCContentFilter(display: display, excludingApplications: grab, exceptingWindows: shown)
            let configuration = SCStreamConfiguration(), scale = CGFloat(filter.pointPixelScale)
            configuration.width = Int(filter.contentRect.width * scale)
            configuration.height = Int(filter.contentRect.height * scale)
            configuration.showsCursor = false
            return (display.displayID, filter, configuration)
        }
        if grab.isEmpty { Log.app.error("own windows are missing from the screen list") }
    }

    /// Right after login or a display change, macOS may not be ready to answer.
    func refreshPatiently() async throws {
        try await retrying(after: [.milliseconds(500), .seconds(2), .seconds(5)]) { try await self.refresh() }
    }

    func captureAll() -> [CGDirectDisplayID: Task<CGImage, any Error>] {
        Dictionary(uniqueKeysWithValues: targets.map { target in
            let (filter, configuration) = (target.filter, target.configuration)
            return (target.id, Task { try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration) })
        })
    }
}

/// Tries once, then again after each wait. Throws the last error.
@MainActor func retrying(after waits: [Duration], _ work: () async throws -> Void) async throws {
    for wait in waits {
        do { return try await work() } catch { try await Task.sleep(for: wait) }
    }
    try await work()
}
