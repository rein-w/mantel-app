import CoreGraphics

/// How much of each colour reaches the screen: 1 is all of it, 0 is none.
public struct ChannelGain: Sendable, Equatable {
    public var red, green, blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public static let identity = ChannelGain(red: 1, green: 1, blue: 1)
}

/// How a display is tinted.
public enum DisplayMethod: String, Sendable, Codable, CaseIterable {
    /// Change the display's colour table. Screenshots stay normal.
    case colorTable
    /// Cover the display with a see-through tinted window. Screenshots come out tinted.
    case overlay
}

public struct DisplayInfo: Sendable, Identifiable, Equatable {
    /// Stays the same across restarts and reconnections, unlike `displayID`.
    public let id: String
    public let displayID: UInt32
    public let name: String
    public let isBuiltIn: Bool

    public init(id: String, displayID: UInt32, name: String, isBuiltIn: Bool) {
        self.id = id
        self.displayID = displayID
        self.name = name
        self.isBuiltIn = isBuiltIn
    }
}

public enum DisplayStatus: Sendable, Equatable {
    /// Not tinted.
    case off
    /// macOS accepted the colour table and reads back the same values. Some Macs (reported on M5 Pro
    /// and Max built-in screens) say this while the panel shows no change, so only a person looking
    /// at the screen can be certain. Such displays need `.overlay` picked by hand.
    case working
    case usingOverlay
    case notApplied
}
