import Foundation

public struct AppRule: Codable, Hashable, Sendable, Identifiable {
    public enum Effect: String, Codable, CaseIterable, Sendable { case off, gentler }
    public var bundleID: String
    public var name: String
    public var effect: Effect
    public var id: String { bundleID }

    public init(bundleID: String, name: String, effect: Effect) {
        self.bundleID = bundleID
        self.name = name
        self.effect = effect
    }
}

public struct DisplayPreference: Codable, Hashable, Sendable {
    public static let strengthRange = 0.5...1.5
    public var isOn = true
    /// Makes this display warmer or cooler than the schedule. 1 follows it exactly.
    public var strength = 1.0
    public init() {}
}

/// Reasons to show something other than the scheduled tone.
public struct Conditions: Equatable, Sendable {
    public var isPaused = false
    public var isFullScreen = false
    public var rule: AppRule.Effect?
    public init() {}

    public func adjust(_ tone: Tone) -> Tone {
        if isPaused || isFullScreen || rule == .off { return .neutral }
        return rule == .gentler ? tone.mixed(with: .neutral, amount: 0.5) : tone
    }
}

extension DisplayPreference {
    public func adjust(_ tone: Tone) -> Tone { isOn ? tone.scaledWarmth(by: strength) : .neutral }
}
