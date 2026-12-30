import AppKit

@MainActor final class Clipboard: TextWriting {
    private let board: NSPasteboard
    init(_ board: NSPasteboard = .general) { self.board = board }

    func write(_ text: String) -> Bool {
        board.clearContents()
        return board.setString(text, forType: .string)
    }

    /// For the self-test: reads and clears its private clipboard.
    func take() -> String? {
        defer { board.clearContents() }
        return board.string(forType: .string)
    }
}
