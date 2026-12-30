import Foundation

/// A key and its modifiers.
public struct Shortcut: Hashable, Codable, Sendable {
    public var keyCode: Int
    public var modifierFlags: UInt

    public init(keyCode: Int, modifierFlags: UInt) {
        self.keyCode = keyCode
        self.modifierFlags = modifierFlags
    }

    /// Rejects key codes no keyboard has, which macOS wouldn't accept.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        keyCode = try values.decode(Int.self, forKey: .keyCode)
        // Other bits, such as Fn, would stop two equal shortcuts from matching.
        modifierFlags = try values.decode(UInt.self, forKey: .modifierFlags) & (Self.shift | Self.control | Self.option | Self.command)
        guard (0...127).contains(keyCode) else {
            throw DecodingError.dataCorruptedError(forKey: .keyCode, in: values, debugDescription: "No such key: \(keyCode)")
        }
    }

    public static let shift: UInt = 1 << 17, control: UInt = 1 << 18, option: UInt = 1 << 19, command: UInt = 1 << 20
}

public enum ShortcutSet: CaseIterable, Sendable {
    /// Built on Control-Option, and on Option-Command.
    case controlOption, optionCommand

    public var shortcuts: [Action: Shortcut] {
        let co = Shortcut.control | Shortcut.option, cos = co | Shortcut.shift, coc = co | Shortcut.command
        let oc = Shortcut.option | Shortcut.command, cc = Shortcut.control | Shortcut.command, ccs = cc | Shortcut.shift
        let left = 123, right = 124, down = 125, up = 126, delete = 51
        let keys: [Action: (UInt, Int)] = switch self {
        case .controlOption: [
            .leftHalf: (co, left), .rightHalf: (co, right), .topHalf: (co, up), .bottomHalf: (co, down),
            .topLeft: (co, 32), .topRight: (co, 34), .bottomLeft: (co, 38), .bottomRight: (co, 40),
            .firstThird: (co, 2), .centerThird: (co, 3), .lastThird: (co, 5), .firstTwoThirds: (co, 14), .lastTwoThirds: (co, 17),
            .maximize: (co, 36), .maximizeHeight: (cos, up), .smaller: (co, 27), .larger: (co, 24), .center: (co, 8),
            .restore: (co, delete), .nextDisplay: (coc, right), .previousDisplay: (coc, left),
        ]
        case .optionCommand: [
            .leftHalf: (oc, left), .rightHalf: (oc, right), .topHalf: (oc, up), .bottomHalf: (oc, down),
            .topLeft: (cc, left), .topRight: (cc, right), .bottomLeft: (ccs, left), .bottomRight: (ccs, right),
            .maximize: (oc, 3), .maximizeHeight: (cos, up), .smaller: (cos, left), .larger: (cos, right), .center: (oc, 8),
            .restore: (co, delete), .nextDisplay: (coc, right), .previousDisplay: (coc, left),
        ]
        }
        return keys.mapValues { Shortcut(keyCode: $0.1, modifierFlags: $0.0) }
    }
}

public struct Settings: Equatable, Codable, Sendable {
    public var snapsByDragging = true
    public var hidesMenuBarIcon = false
    public var repeatMode = RepeatMode.adjacentDisplay
    public var gap = 0.0
    public var allowsAnyShortcut = false
    public var restoresSizeWhenUnsnapped = true
    public var movesCursorAcrossDisplays = false
    public var showsTodo = false
    public var todoEnabled = false
    public var todoApp: String?
    public var todoWidth = 400.0
    public var reflowShortcut: Shortcut? = Shortcut(keyCode: 45, modifierFlags: Shortcut.control | Shortcut.option)
    public var ignoredApps: Set<String> = []
    public var shortcuts = ShortcutSet.controlOption.shortcuts

    public static let gapRange = 0.0...100, todoWidthRange = 100.0...2000

    public init() {}

    /// Only the wording is the other way round. The file keeps `hidesMenuBarIcon`.
    public var showsMenuBarIcon: Bool {
        get { !hidesMenuBarIcon }
        set { hidesMenuBarIcon = !newValue }
    }

    /// Todo mode only applies while its feature is switched on and an app is chosen.
    public var activeTodoApp: String? { showsTodo && todoEnabled ? todoApp : nil }

    /// Reflow Todo gives way while Todo mode is hidden, because nobody can see that it uses the keys.
    public mutating func setShortcut(_ shortcut: Shortcut?, for action: Action) {
        shortcuts[action] = shortcut
        if shortcut != nil, reflowShortcut == shortcut { reflowShortcut = nil }
    }

    /// Reflow Todo gives way if one of the new shortcuts uses the same keys.
    public mutating func replaceShortcuts(with new: [Action: Shortcut]) {
        shortcuts = new
        if let reflow = reflowShortcut, new.values.contains(reflow) { reflowShortcut = nil }
    }

    /// How windows behave goes back to normal. The chosen apps and other shortcuts stay.
    public mutating func restoreWindowDefaults() {
        let new = Settings()
        snapsByDragging = new.snapsByDragging
        repeatMode = new.repeatMode
        gap = new.gap
        restoresSizeWhenUnsnapped = new.restoresSizeWhenUnsnapped
        movesCursorAcrossDisplays = new.movesCursorAcrossDisplays
        showsTodo = new.showsTodo
        todoWidth = new.todoWidth
        reflowShortcut = new.reflowShortcut
        replaceShortcuts(with: shortcuts)
    }

    /// Settings missing from the file, or not readable, keep their defaults, so older files still load.
    public init(from decoder: any Decoder) throws {
        self.init()
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) {
            if let stored = try? values.decodeIfPresent(T.self, forKey: key) { value = stored }
        }
        read(.snapsByDragging, &snapsByDragging)
        read(.hidesMenuBarIcon, &hidesMenuBarIcon)
        read(.repeatMode, &repeatMode)
        read(.gap, &gap)
        read(.allowsAnyShortcut, &allowsAnyShortcut)
        read(.restoresSizeWhenUnsnapped, &restoresSizeWhenUnsnapped)
        read(.movesCursorAcrossDisplays, &movesCursorAcrossDisplays)
        read(.showsTodo, &showsTodo)
        read(.todoEnabled, &todoEnabled)
        todoApp = try? values.decodeIfPresent(String.self, forKey: .todoApp)
        read(.todoWidth, &todoWidth)
        if values.contains(.reflowShortcut) {
            reflowShortcut = try? values.decodeIfPresent(Shortcut.self, forKey: .reflowShortcut)
        }
        read(.ignoredApps, &ignoredApps)
        gap = Self.gapRange.clamp(gap)
        todoWidth = Self.todoWidthRange.clamp(todoWidth)
        if let stored = try? values.decodeIfPresent([String: Lossy<Shortcut>].self, forKey: .shortcuts) {
            shortcuts = [:]
            for (name, entry) in stored {
                if let action = Action(rawValue: name), let shortcut = entry.value { shortcuts[action] = shortcut }
            }
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(snapsByDragging, forKey: .snapsByDragging)
        try values.encode(hidesMenuBarIcon, forKey: .hidesMenuBarIcon)
        try values.encode(repeatMode, forKey: .repeatMode)
        try values.encode(gap, forKey: .gap)
        try values.encode(allowsAnyShortcut, forKey: .allowsAnyShortcut)
        try values.encode(restoresSizeWhenUnsnapped, forKey: .restoresSizeWhenUnsnapped)
        try values.encode(movesCursorAcrossDisplays, forKey: .movesCursorAcrossDisplays)
        try values.encode(showsTodo, forKey: .showsTodo)
        try values.encode(todoEnabled, forKey: .todoEnabled)
        try values.encodeIfPresent(todoApp, forKey: .todoApp)
        try values.encode(todoWidth, forKey: .todoWidth)
        // Written even when nil, so a cleared shortcut stays cleared.
        try values.encode(reflowShortcut, forKey: .reflowShortcut)
        try values.encode(ignoredApps.sorted(), forKey: .ignoredApps)
        try values.encode(shortcuts, forKey: .shortcuts)
    }

    private enum CodingKeys: String, CodingKey {
        case snapsByDragging, hidesMenuBarIcon, repeatMode, gap, allowsAnyShortcut, restoresSizeWhenUnsnapped
        case movesCursorAcrossDisplays, showsTodo, todoEnabled, todoApp, todoWidth, reflowShortcut, ignoredApps, shortcuts
    }
}

/// A value that's skipped when it can't be read, so that one bad entry doesn't lose the others.
struct Lossy<Value: Codable & Sendable>: Codable, Sendable {
    var value: Value?

    init(_ value: Value) { self.value = value }
    init(from decoder: any Decoder) { value = try? Value(from: decoder) }
    func encode(to encoder: any Encoder) throws { try value?.encode(to: encoder) }
}

extension ClosedRange<Double> {
    public func clamp(_ value: Double) -> Double {
        value.isNaN ? lowerBound : Swift.min(upperBound, Swift.max(lowerBound, value))
    }
}
