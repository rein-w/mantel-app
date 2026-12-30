import XCTest
import os
@testable import AbacusData

/// Answers every request made through a session built with `MockURLProtocol.session()`, so the
/// tests never touch the network.
final class MockURLProtocol: URLProtocol {
    enum Reply {
        case http(Int, String)
        case failure(URLError.Code)
    }

    private struct State {
        var responder: (@Sendable (URL) -> Reply)?
        var log: [URLRequest] = []
    }
    private static let state = OSAllocatedUnfairLock(initialState: State())

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    static func respond(_ responder: @escaping @Sendable (URL) -> Reply) {
        state.withLock { $0.responder = responder }
    }

    static func reset() {
        state.withLock { $0 = State() }
    }

    static var requests: [URLRequest] {
        state.withLock { $0.log }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let request = self.request
        let responder = Self.state.withLock { state in
            state.log.append(request)
            return state.responder
        }

        guard let url = request.url, let reply = responder?(url) else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        switch reply {
        case .http(let status, let body):
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        case .failure(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        }
    }
}

/// A clock the tests can move.
final class TestClock: Sendable {
    private let value: OSAllocatedUnfairLock<Date>
    init(_ start: Date) { value = OSAllocatedUnfairLock(initialState: start) }
    var now: Date { value.withLock { $0 } }
    func advance(by seconds: TimeInterval) {
        value.withLock { $0 += seconds }
    }
}

final class RateStoreTests: XCTestCase {
    private var directory: URL!
    private var cacheURL: URL!
    private var clock: TestClock!

    /// Later than the bundled snapshot, with a fraction of a second to prove it is not stored.
    private let start = Date(timeIntervalSince1970: 1_800_000_000.75)

    private let currencyAPIBody = """
    {"date":"2026-12-30","usd":{"aud":1.6,"eur":0.9,"gbp":0.8,"jpy":150,"cad":1.4,"chf":0.85,"btc":0.00002,"xau":0.0002}}
    """
    private let frankfurterBody = """
    {"amount":1.0,"base":"USD","date":"2026-12-30","rates":{"AUD":1.7,"EUR":0.91,"GBP":0.81,"JPY":151,"CAD":1.41,"CHF":0.86}}
    """

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AbacusDataTests-\(UUID().uuidString)", isDirectory: true)
        // The store must create the folder itself.
        cacheURL = directory.appendingPathComponent("nested/rates.json")
        clock = TestClock(start)
        MockURLProtocol.reset()
    }

    override func tearDownWithError() throws {
        MockURLProtocol.reset()
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeStore() -> RateStore {
        let clock = self.clock!
        return RateStore(cacheURL: cacheURL, session: MockURLProtocol.session(),
                         sources: RateFeed.sources, now: { clock.now })
    }

    /// Refreshes, expecting every source to fail.
    private func failure(of store: RateStore, file: StaticString = #filePath, line: UInt = #line) async -> (any Error)? {
        do {
            _ = try await store.refresh()
            XCTFail("the refresh should have failed", file: file, line: line)
            return nil
        } catch {
            return error
        }
    }

    private func serveCurrencyAPI() {
        let body = currencyAPIBody
        MockURLProtocol.respond { _ in .http(200, body) }
    }

    // MARK: Starting state

    func testStartsWithTheBundledSnapshot() {
        let store = makeStore()
        XCTAssertEqual(store.table, RateTable.bundled)
        XCTAssertTrue(store.table.isBundled)
        XCTAssertNil(store.lastError)
        XCTAssertTrue(MockURLProtocol.requests.isEmpty, "nothing is fetched until asked")
        XCTAssertFalse(FileManager.default.fileExists(atPath: cacheURL.path))
    }

    // MARK: Refreshing

    func testRefreshFetchesStoresAndReports() async throws {
        serveCurrencyAPI()
        let store = makeStore()
        let table = try await store.refresh()

        XCTAssertEqual(store.table, table)
        XCTAssertFalse(table.isBundled)
        XCTAssertEqual(table.base, "USD")
        XCTAssertEqual(table.rate("USD"), 1)
        XCTAssertEqual(table.rate("AUD"), 1.6)
        XCTAssertEqual(table.rate("BTC"), 0.00002)
        XCTAssertNil(table.rate("XAU"), "codes outside the catalogue are dropped")
        XCTAssertEqual(table.date, Date(timeIntervalSince1970: 1_800_000_000), "the fetch time, to the second")
        XCTAssertNil(store.lastError)

        // Only the first source was needed.
        XCTAssertEqual(MockURLProtocol.requests.compactMap(\.url), [RateFeed.sources[0].url])
        XCTAssertTrue(FileManager.default.fileExists(atPath: cacheURL.path))
    }

    func testRequestsArePlainGETs() async throws {
        serveCurrencyAPI()
        try await makeStore().refresh()
        let request = try XCTUnwrap(MockURLProtocol.requests.first)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertNil(request.httpBody)
        XCTAssertNil(request.httpBodyStream)
        XCTAssertEqual(request.timeoutInterval, 15)
        XCTAssertFalse(request.httpShouldHandleCookies)
        XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
    }

    func testRefreshIsSkippedWhileTheTableIsFresh() async throws {
        serveCurrencyAPI()
        let store = makeStore()
        let first = try await store.refresh()
        XCTAssertEqual(MockURLProtocol.requests.count, 1)

        // Fresh: the caller gets the table already held, and nothing is fetched.
        let second = try await store.refresh()
        XCTAssertEqual(second, first)
        clock.advance(by: 5 * 3600 + 59 * 60)
        let third = try await store.refresh()
        XCTAssertEqual(third, first)
        XCTAssertEqual(MockURLProtocol.requests.count, 1)

        // Six hours on, it fetches again.
        clock.advance(by: 2 * 60)
        let later = try await store.refresh()
        XCTAssertEqual(MockURLProtocol.requests.count, 2)
        XCTAssertEqual(later.date.timeIntervalSince(first.date), 6 * 3600 + 60)
        XCTAssertEqual(store.table, later)
    }

    func testForcedRefreshAlwaysFetches() async throws {
        serveCurrencyAPI()
        let store = makeStore()
        try await store.refresh()
        try await store.refresh(force: true)
        try await store.refresh(force: true)
        XCTAssertEqual(MockURLProtocol.requests.count, 3)
    }

    func testBundledTableIsNeverTreatedAsFresh() async throws {
        // Even when the clock says the snapshot was made a minute ago.
        clock = TestClock(RateTable.bundled.date.addingTimeInterval(60))
        serveCurrencyAPI()
        let store = makeStore()
        let table = try await store.refresh()
        XCTAssertFalse(table.isBundled)
        XCTAssertEqual(MockURLProtocol.requests.count, 1)
    }

    func testFallsBackThroughTheSources() async throws {
        let frankfurter = frankfurterBody
        MockURLProtocol.respond { url in
            switch url.host {
            case "cdn.jsdelivr.net": return .http(503, "Service Unavailable")
            case "latest.currency-api.pages.dev": return .http(200, "<html>oops</html>")
            default: return .http(200, frankfurter)
            }
        }
        let store = makeStore()
        let table = try await store.refresh()

        XCTAssertEqual(MockURLProtocol.requests.compactMap(\.url), RateFeed.sources.map(\.url))
        XCTAssertEqual(table.rate("AUD"), 1.7)
        XCTAssertEqual(table.rate("EUR"), 0.91)
        XCTAssertFalse(table.isBundled)
        XCTAssertNil(store.lastError)
        // Frankfurter has no crypto and few currencies; the rest keep the rate they had.
        XCTAssertEqual(table.rate("BTC"), RateTable.bundled.rate("BTC"))
        XCTAssertEqual(table.rate("VND"), RateTable.bundled.rate("VND"))
    }

    func testFailureKeepsTheTableAndSetsLastError() async throws {
        MockURLProtocol.respond { _ in .failure(.notConnectedToInternet) }
        let store = makeStore()

        let error = await failure(of: store)
        XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet)
        XCTAssertEqual(MockURLProtocol.requests.count, RateFeed.sources.count, "every source was tried")
        XCTAssertEqual(store.table, RateTable.bundled)
        let message = try XCTUnwrap(store.lastError)
        XCTAssertTrue(message.hasPrefix("Couldn't update exchange rates."), message)
        XCTAssertLessThan(message.count, 160)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cacheURL.path))

        // The next success clears the error.
        serveCurrencyAPI()
        try await store.refresh()
        XCTAssertNil(store.lastError)
    }

    func testUnusablePayloadsEverywhereIsAFailure() async throws {
        MockURLProtocol.respond { _ in .http(200, #"{"date":"2026-12-30","usd":{}}"#) }
        let store = makeStore()
        let error = await failure(of: store)
        XCTAssertEqual(error as? RateFeed.Failure, .tooFewRates(0))
        XCTAssertEqual(store.lastError, "Couldn't update exchange rates. The rate service sent only 0 usable rates.")
        XCTAssertTrue(store.table.isBundled)
    }

    func testRefreshPostsTheNotificationOnTheMainQueue() async throws {
        serveCurrencyAPI()
        let store = makeStore()
        let posted = expectation(forNotification: RateStore.didUpdateNotification, object: store) { _ in
            XCTAssertTrue(Thread.isMainThread)
            return true
        }
        try await store.refresh()
        await fulfillment(of: [posted], timeout: 5)
        XCTAssertFalse(store.table.isBundled)
    }

    func testFailedRefreshPostsNoNotification() async {
        MockURLProtocol.respond { _ in .failure(.timedOut) }
        let store = makeStore()
        let posted = expectation(forNotification: RateStore.didUpdateNotification, object: store)
        posted.isInverted = true
        _ = await failure(of: store)
        await fulfillment(of: [posted], timeout: 0.3)
    }

    func testConcurrentRefreshesShareOneFetch() async throws {
        // The one request is held back until every caller has asked.
        let body = currencyAPIBody
        let gate = DispatchSemaphore(value: 0)
        MockURLProtocol.respond { _ in
            gate.wait()
            return .http(200, body)
        }
        let store = makeStore()
        let callers = (0..<8).map { number in
            Task { try await store.refresh(force: number.isMultiple(of: 2)) }
        }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(store.table.isBundled, "reading the table never waits for the fetch")
        gate.signal()
        for caller in callers {
            let table = try await caller.value
            XCTAssertEqual(table, store.table)
            XCTAssertFalse(table.isBundled)
        }
        XCTAssertEqual(MockURLProtocol.requests.count, 1)
    }

    func testACancelledCallerDoesNotStopTheFetch() async throws {
        let body = currencyAPIBody
        let gate = DispatchSemaphore(value: 0)
        MockURLProtocol.respond { _ in
            gate.wait()
            return .http(200, body)
        }
        let store = makeStore()
        let first = Task { try await store.refresh() }
        while MockURLProtocol.requests.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        let second = Task { try await store.refresh() }
        first.cancel()
        gate.signal()
        let table = try await second.value
        XCTAssertEqual(table.rate("AUD"), 1.6)
        XCTAssertNil(store.lastError)
        XCTAssertEqual(MockURLProtocol.requests.count, 1)
    }

    /// The app relies on this order: the note is worked out again before "updating" goes away.
    @MainActor
    func testObserversHearOfNewRatesBeforeTheCaller() async throws {
        serveCurrencyAPI()
        let store = makeStore()
        let heard = OSAllocatedUnfairLock(initialState: false)
        let token = NotificationCenter.default.addObserver(forName: RateStore.didUpdateNotification, object: store, queue: nil) { _ in
            heard.withLock { $0 = true }
        }
        defer { NotificationCenter.default.removeObserver(token) }
        try await store.refresh()
        XCTAssertTrue(heard.withLock { $0 })
    }

    // MARK: Cache

    func testCacheRoundTrip() async throws {
        serveCurrencyAPI()
        let writer = makeStore()
        let written = try await writer.refresh()

        // A second store, as on the next launch: offline, reading the same file.
        MockURLProtocol.respond { _ in .failure(.notConnectedToInternet) }
        let reader = makeStore()
        XCTAssertTrue(reader.table.isBundled)
        let posted = expectation(forNotification: RateStore.didUpdateNotification, object: reader)
        reader.loadCache()
        await fulfillment(of: [posted], timeout: 5)

        XCTAssertEqual(reader.table, written)
        XCTAssertFalse(reader.table.isBundled)
        XCTAssertEqual(reader.table.rate("AUD"), 1.6)

        // The cached table is fresh, so the reader does not go to the network.
        let kept = try await reader.refresh()
        XCTAssertEqual(kept, written)
        XCTAssertEqual(MockURLProtocol.requests.count, 1)
    }

    func testCacheFileIsReadableJSON() async throws {
        serveCurrencyAPI()
        try await makeStore().refresh()
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: cacheURL)) as? [String: Any])
        XCTAssertEqual(object["base"] as? String, "USD")
        XCTAssertEqual(object["isBundled"] as? Bool, false)
        XCTAssertEqual(object["date"] as? String, "2027-01-15T08:00:00Z")
        XCTAssertEqual((object["rates"] as? [String: Double])?["AUD"], 1.6)
    }

    func testLoadCacheReadsAHandWrittenFile() throws {
        try FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("""
        {"base":"USD","date":"2027-01-15T08:00:00Z","isBundled":true,
         "rates":{"usd":1,"aud":1.9,"EUR":0.5,"BAD":-1,"ZERO":0}}
        """.utf8).write(to: cacheURL)
        let store = makeStore()
        store.loadCache()
        XCTAssertFalse(store.table.isBundled, "a cache is never the bundled snapshot")
        // The file's own usable rates, over the bundled ones for every currency it lacks.
        let expected = RateTable.bundled.rates.merging(["USD": 1, "AUD": 1.9, "EUR": 0.5]) { _, cached in cached }
        XCTAssertEqual(store.table.rates, expected)
        XCTAssertEqual(store.table.date, Date(timeIntervalSince1970: 1_800_000_000))
    }

    // MARK: Currencies a source lacks, and dates (money item 25 and the rate-date point)

    private let day = RateFeed.day("2026-12-30")!

    private func writeCacheFile(_ json: String) throws {
        try FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(json.utf8).write(to: cacheURL)
    }

    func testACacheWithFewCurrenciesKeepsTheOthersWithTheirOwnDate() throws {
        // As written by earlier versions: no publication date.
        try writeCacheFile(#"{"base":"USD","date":"2027-01-15T08:00:00Z","isBundled":false,"rates":{"USD":1,"AUD":1.9}}"#)
        let store = makeStore()
        store.loadCache()
        let table = store.table
        let fetched = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(table.rate("AUD"), 1.9)
        XCTAssertEqual(table.rate("JPY"), RateTable.bundled.rate("JPY"))
        XCTAssertEqual(Set(table.rates.keys), Set(RateTable.bundled.rates.keys), "no currency disappears")
        XCTAssertNil(table.published)
        XCTAssertEqual(table.publishedOrFetched, fetched)
        XCTAssertEqual(table.rateDate("AUD"), fetched)
        XCTAssertEqual(table.rateDate("usd"), fetched)
        XCTAssertEqual(table.rateDate("JPY"), RateTable.bundled.date, "an old rate is not reported as fresh")
        XCTAssertNil(table.rateDate("XXX"))
    }

    func testPublicationDateIsKeptBesideTheFetchTime() async throws {
        serveCurrencyAPI()
        let table = try await makeStore().refresh()
        XCTAssertEqual(table.published, day)
        XCTAssertEqual(table.publishedOrFetched, day)
        XCTAssertEqual(table.date, Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(table.rateDate("AUD"), day)
        XCTAssertEqual(table.rateDate("VND"), RateTable.bundled.date)

        let reader = makeStore()
        reader.loadCache()
        XCTAssertEqual(reader.table, table, "both dates survive the cache")
    }

    func testAFeedWithoutADateFallsBackToTheFetchTime() async throws {
        MockURLProtocol.respond { _ in .http(200, #"{"usd":{"aud":1.6,"eur":0.9,"gbp":0.8,"jpy":150,"cad":1.4}}"#) }
        let table = try await makeStore().refresh()
        XCTAssertNil(table.published)
        XCTAssertEqual(table.publishedOrFetched, table.date)
        XCTAssertEqual(table.rateDate("AUD"), table.date)
    }

    func testRatesKeptThroughSeveralFetchesKeepTheirFirstDate() async throws {
        let store = makeStore()
        serveCurrencyAPI()
        try await store.refresh()
        // Later, a source with no bitcoin and a new day.
        let later = frankfurterBody.replacingOccurrences(of: "2026-12-30", with: "2027-01-14")
        MockURLProtocol.respond { _ in .http(200, later) }
        clock.advance(by: 86_400)
        try await store.refresh()
        clock.advance(by: 86_400)
        let table = try await store.refresh()
        XCTAssertEqual(table.rate("BTC"), 0.00002)
        XCTAssertEqual(table.rateDate("BTC"), day)
        XCTAssertEqual(table.rateDate("VND"), RateTable.bundled.date)
        XCTAssertEqual(table.rateDate("AUD"), RateFeed.day("2027-01-14"))
        // Once a fetch carries bitcoin again, it is current again.
        serveCurrencyAPI()
        let again = try await store.refresh(force: true)
        XCTAssertNil(again.olderDates?["BTC"])
    }

    func testANewerSnapshotReplacesRatesTheCacheKeptFromAnOldOne() throws {
        try writeCacheFile("""
        {"base":"USD","date":"2027-01-15T08:00:00Z","isBundled":false,"published":"2027-01-14T00:00:00Z",
         "olderDates":{"JPY":"2025-01-01T00:00:00Z","GBP":"2027-01-02T00:00:00Z"},
         "rates":{"USD":1,"AUD":1.9,"JPY":99,"GBP":0.7}}
        """)
        let store = makeStore()
        store.loadCache()
        XCTAssertEqual(store.table.rate("JPY"), RateTable.bundled.rate("JPY"))
        XCTAssertEqual(store.table.rateDate("JPY"), RateTable.bundled.date)
        XCTAssertEqual(store.table.rate("GBP"), 0.7, "kept from after the snapshot")
        XCTAssertEqual(store.table.rateDate("GBP"), Date(timeIntervalSince1970: 1_798_848_000))
        XCTAssertEqual(store.table.rateDate("AUD"), RateFeed.day("2027-01-14"))
    }

    func testLoadCacheIgnoresMissingAndBrokenFiles() throws {
        let store = makeStore()
        store.loadCache()
        XCTAssertEqual(store.table, RateTable.bundled)

        try FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        for broken in ["", "not json", "{}", #"{"base":"EUR","date":"2027-01-15T08:00:00Z","isBundled":false,"rates":{"AUD":2}}"#,
                       #"{"base":"USD","date":"2027-01-15T08:00:00Z","isBundled":false,"rates":{}}"#] {
            try Data(broken.utf8).write(to: cacheURL)
            store.loadCache()
            XCTAssertEqual(store.table, RateTable.bundled, broken)
        }
    }

    func testLoadCacheIgnoresACacheOlderThanTheSnapshot() throws {
        try FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"base":"USD","date":"2020-01-01T00:00:00Z","isBundled":false,"rates":{"USD":1,"AUD":9}}"#.utf8)
            .write(to: cacheURL)
        let store = makeStore()
        store.loadCache()
        XCTAssertEqual(store.table, RateTable.bundled)
    }
}
