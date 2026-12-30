import AppKit
import ColorSync

/// Everything that reads or writes a display's colour table, so tests can use a pretend display.
protocol DisplayHardware: Sendable {
    func displayIDs() -> [CGDirectDisplayID]
    func isAsleep(_ display: CGDirectDisplayID) -> Bool
    func tableSize(_ display: CGDirectDisplayID) -> Int
    func readTable(_ display: CGDirectDisplayID) -> ColorTable?
    func writeTable(_ table: ColorTable, to display: CGDirectDisplayID) -> Bool
    /// Puts every display back to its own colour profile.
    func restoreColorProfiles()
    @MainActor func describeDisplays() -> [DisplayInfo]
}

struct SystemDisplays: DisplayHardware {
    func displayIDs() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    func isAsleep(_ display: CGDirectDisplayID) -> Bool { CGDisplayIsAsleep(display) != 0 }

    func tableSize(_ display: CGDirectDisplayID) -> Int {
        let size = Int(CGDisplayGammaTableCapacity(display))
        return size >= 2 ? size : 256
    }

    func readTable(_ display: CGDirectDisplayID) -> ColorTable? {
        let size = tableSize(display)
        var red = [Float](repeating: 0, count: size), green = red, blue = red
        var count: UInt32 = 0
        guard CGGetDisplayTransferByTable(display, UInt32(size), &red, &green, &blue, &count) == .success else { return nil }
        let used = min(Int(count), size)
        return ColorTable(red: Array(red.prefix(used)), green: Array(green.prefix(used)), blue: Array(blue.prefix(used)))
    }

    func writeTable(_ table: ColorTable, to display: CGDirectDisplayID) -> Bool {
        guard table.isWellFormed else { return false }
        return CGSetDisplayTransferByTable(display, UInt32(table.red.count), table.red, table.green, table.blue) == .success
    }

    func restoreColorProfiles() { CGDisplayRestoreColorSyncSettings() }

    @MainActor func describeDisplays() -> [DisplayInfo] {
        displayIDs().compactMap { display in
            guard let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue(),
                  let id = CFUUIDCreateString(nil, uuid) as String? else { return nil }
            let isBuiltIn = CGDisplayIsBuiltin(display) != 0
            // A display that mirrors another one has no NSScreen, and so no name.
            let name = NSScreen.with(displayID: display)?.localizedName ?? (isBuiltIn ? "Built-in Display" : "Display")
            return DisplayInfo(id: id, displayID: display, name: name, isBuiltIn: isBuiltIn)
        }
    }
}

extension NSScreen {
    static func with(displayID: CGDirectDisplayID) -> NSScreen? {
        screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
        }
    }
}

/// Puts the screen back to normal without needing any app state.
///
/// Safe to call from any thread. Not safe directly inside a C `signal` handler: catch the signal with
/// a `DispatchSource` signal source and call this from its event handler.
public enum ScreenRescue {
    public static func reset() { reset(SystemDisplays()) }

    static func reset(_ hardware: some DisplayHardware) {
        hardware.restoreColorProfiles()
        for display in hardware.displayIDs() where hardware.readTable(display)?.isBlack ?? true {
            _ = hardware.writeTable(.linear(count: hardware.tableSize(display)), to: display)
        }
    }
}
