import FamilyKit
import Foundation

/// Everything Grab can say about a capture.
enum Message: Equatable, Sendable {
    case copied(String), quickCopied(String), reading, nothingFound, unclear, gettingReady, failed
    /// A second press dropped the capture being read, and was then cancelled.
    case dropped

    var title: String {
        switch self {
        case .copied(let text):
            let lines = Self.lines(text).count
            return lines > 1 ? "Copied \(lines) lines" : "Copied"
        case .quickCopied: return "Copied, check for errors"
        case .reading: return "Reading…"
        case .nothingFound: return "No text found. Nothing copied."
        case .unclear: return "Couldn’t read this clearly. Nothing copied. Try again shortly."
        case .gettingReady: return "Still getting ready. Nothing copied. Try again in a minute."
        case .failed: return "Something went wrong. Nothing copied. Try again."
        case .dropped: return "Nothing copied."
        }
    }

    /// The first line that was copied, so a wrong or partial capture is easy to spot.
    var quote: String? {
        switch self {
        case .copied(let text), .quickCopied(let text): Self.lines(text).first.map { "“\($0.prefix(120))”" }
        default: nil
        }
    }

    /// Gives the family's symbol, colour and time.
    var kind: MessageKind {
        switch self {
        case .copied: .success
        case .quickCopied, .unclear, .gettingReady: .warning
        case .failed: .failure
        case .reading, .nothingFound, .dropped: .info
        }
    }
    var symbol: String { self == .reading ? "text.viewfinder" : kind.symbol }

    /// The Mac's own alert sounds, used only if sound is on.
    var sound: String? {
        switch self {
        case .copied, .quickCopied: "Tink"
        case .nothingFound: "Bottle"
        case .unclear, .gettingReady, .failed: "Basso"
        case .reading, .dropped: nil
        }
    }

    /// How long it stays, or nothing if it waits for a result.
    var stays: Duration? {
        switch kind {
        case .success: Timing.success
        default: self == .reading ? nil : Timing.failure
        }
    }

    private static func lines(_ text: String) -> [String] {
        text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}
