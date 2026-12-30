import CoreGraphics

/// Real displays that are only looked at. For tests and the Dev build, which must not change the colours on the person's screen.
private struct PretendDisplays: DisplayHardware {
    private let real = SystemDisplays()
    func displayIDs() -> [CGDirectDisplayID] { real.displayIDs() }
    func isAsleep(_ display: CGDirectDisplayID) -> Bool { false }
    func tableSize(_ display: CGDirectDisplayID) -> Int { 256 }
    func readTable(_ display: CGDirectDisplayID) -> ColorTable? { nil }
    func writeTable(_ table: ColorTable, to display: CGDirectDisplayID) -> Bool { true }
    func restoreColorProfiles() {}
    @MainActor func describeDisplays() -> [DisplayInfo] { real.describeDisplays() }
}

private struct NoOverlays: OverlayTinting {
    func show(_ tint: OverlayTint, on display: DisplayInfo) -> Bool { true }
    func remove(_ id: DisplayInfo.ID) {}
    func removeAll() {}
}

public extension DisplayController {
    static func pretend() -> DisplayController { DisplayController(hardware: PretendDisplays(), overlays: NoOverlays()) }
}
