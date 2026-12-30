import Foundation

/// The file that Export makes and Import reads.
public struct SettingsExport: Codable, Sendable {
    /// The version of this format. Its presence also tells an Oblong file from any other JSON.
    var oblong = 1
    public private(set) var settings: Settings

    public init(_ settings: Settings) { self.settings = settings }

    public init(data: Data) throws {
        self = try JSONDecoder().decode(Self.self, from: data)
        // Makes Reflow Todo give way if the file uses its keys twice.
        settings.replaceShortcuts(with: settings.shortcuts)
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}
