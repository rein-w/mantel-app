import Testing
@testable import Grab

@MainActor @Suite struct RetryTests {
    private struct Broken: Error {}
    @Test func triesAgainUntilItWorks() async throws {
        var tries = 0
        try await retrying(after: [.milliseconds(1), .milliseconds(1)]) { tries += 1; if tries < 3 { throw Broken() } }; #expect(tries == 3)
    }
    @Test func givesUpWithTheLastError() async {
        var tries = 0
        await #expect(throws: Broken.self) { try await retrying(after: [.milliseconds(1)]) { tries += 1; throw Broken() } }; #expect(tries == 2)
    }
}
