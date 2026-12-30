import CoreGraphics
import Foundation

/// One recognised line. The box is in picture pixels, origin top left.
public struct TextLine: Sendable, Equatable {
    public var text: String
    public var box: CGRect
    public var confidence: Float
    public init(text: String, box: CGRect, confidence: Float) { self.text = text; self.box = box; self.confidence = confidence }
}

public enum ReadMode: Sendable { case accurate, fast }

public struct ReadOptions: Sendable, Equatable {
    public var keepLineBreaks = true
    public var codeMode = false
    public var languages: [Locale.Language] = [Locale.Language(identifier: "en-US")]
    public init() {}
}

public protocol TextReading: Sendable {
    func lines(in image: CGImage, mode: ReadMode, options: ReadOptions) async throws -> [TextLine]
}

public protocol CodeReading: Sendable {
    func codes(in image: CGImage) async throws -> [String]
}

public protocol ModelKeeping: Sendable {
    func backUp() async -> Bool
    func restoreIfNeeded() async -> ModelKeeper.Outcome
}

func median(_ values: [CGFloat]) -> CGFloat {
    values.isEmpty ? 0 : values.sorted()[values.count / 2]
}
