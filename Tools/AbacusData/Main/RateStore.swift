import Foundation
import os

public final class RateStore: Sendable {
    /// Posted on the main queue whenever `table` changes.
    public static let didUpdateNotification = Notification.Name("AbacusRatesDidUpdate")
    /// Uses ~/Library/Application Support/Abacus/rates.json as its cache.
    public static let shared = RateStore()

    /// A live table younger than this is not fetched again unless forced.
    static let maximumAge: TimeInterval = 6 * 60 * 60
    static let requestTimeout: TimeInterval = 15

    private struct State {
        var current: RateTable = .bundled
        var failure: String?
        /// The fetch that is under way; everyone who asks meanwhile waits for this one.
        var fetch: Task<RateTable, any Error>?
    }

    /// A lock rather than an actor: the engine reads `table` on every keystroke, without waiting.
    private let state = OSAllocatedUnfairLock(initialState: State())

    private let cacheURL: URL?
    private let session: URLSession
    private let sources: [RateFeed.Source]
    private let now: @Sendable () -> Date
    private let knownCodes: Set<String>

    /// `cacheURL` nil means the standard place, ~/Library/Application Support/Abacus/rates.json.
    public convenience init(cacheURL: URL? = nil, session: URLSession = .shared) {
        self.init(cacheURL: cacheURL, session: session, sources: RateFeed.sources, now: { Date() })
    }

    /// For tests: other sources and another clock.
    init(cacheURL: URL?, session: URLSession, sources: [RateFeed.Source], now: @escaping @Sendable () -> Date) {
        self.cacheURL = cacheURL ?? RateStore.defaultCacheURL
        self.session = session
        self.sources = sources
        self.now = now
        self.knownCodes = Set(CurrencyCatalog.shared.all.map(\.code))
    }

    /// Thread-safe. The cached table if one was loaded, otherwise the bundled snapshot.
    public var table: RateTable {
        state.withLock { $0.current }
    }

    /// Short description of the last refresh failure, nil if the last refresh worked.
    public var lastError: String? {
        state.withLock { $0.failure }
    }

    /// Reads the on-disk cache, if any, into `table`.
    ///
    /// A cache that is unreadable, or older than what is already in `table`, is left alone.
    /// Currencies the cache lacks keep the rate, and the date, they already have.
    public func loadCache() {
        guard let cacheURL, let data = try? Data(contentsOf: cacheURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let read = (try? decoder.decode(RateTable.self, from: data))?.sanitized() else { return }

        let changed = state.withLock { state in
            // The snapshot in a newer build of the app can be fresher than an old cache.
            guard read.date > state.current.date else { return false }
            var cached = read
            cached.isBundled = false
            let table = cached.filled(from: state.current)
            defer { state.current = table }
            return table != state.current
        }
        if changed { announce() }
    }

    /// Fetches fresh rates. Does nothing when the table is under six hours old unless `force`.
    ///
    /// Returns the current table when nothing needed fetching, or the new one after a fetch.
    /// Throws when every source failed (the table is then left as it was). Only one fetch runs at
    /// a time: whoever asks while it is under way gets its result. A caller that is cancelled does
    /// not stop the fetch.
    @discardableResult
    public func refresh(force: Bool = false) async throws -> RateTable {
        let fetch: Task<RateTable, any Error>? = state.withLock { state in
            if !force, isFresh(state.current) { return nil }
            if let underWay = state.fetch { return underWay }
            let started = Task { try await self.fetch() }
            state.fetch = started
            return started
        }
        guard let fetch else { return table }
        return try await fetch.value
    }

    // MARK: - Fetching

    private func isFresh(_ table: RateTable) -> Bool {
        guard !table.isBundled else { return false }
        let age = now().timeIntervalSince(table.date)
        return age >= 0 && age < RateStore.maximumAge
    }

    /// Asks each source in turn until one gives usable rates.
    private func fetch() async throws -> RateTable {
        var lastFailure: any Error = RateFeed.Failure.noSources
        for source in sources {
            do {
                return store(try await payload(from: source))
            } catch {
                lastFailure = error
            }
        }
        let message = RateStore.describe(lastFailure)
        state.withLock { state in
            state.failure = message
            state.fetch = nil
        }
        throw lastFailure
    }

    private func payload(from source: RateFeed.Source) async throws -> RateFeed.Payload {
        var request = URLRequest(url: source.url,
                                 cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: RateStore.requestTimeout)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw RateFeed.Failure.badStatus(http.statusCode)
        }
        return try RateFeed.parse(data, keeping: knownCodes)
    }

    /// Makes fetched rates the current ones, saves them and tells the app.
    private func store(_ payload: RateFeed.Payload) -> RateTable {
        let (table, changed) = state.withLock { state in
            // A source that carries fewer currencies (Frankfurter has no crypto) must not make
            // the others disappear: they keep the rate they had, and its date.
            // Whole seconds, so the table reads back from the cache exactly as it was written.
            let fetched = Date(timeIntervalSince1970: now().timeIntervalSince1970.rounded(.down))
            let table = RateTable(date: fetched, rates: payload.rates, isBundled: false, published: payload.published)
                .filled(from: state.current)
            let changed = table != state.current
            state.current = table
            state.failure = nil
            state.fetch = nil
            return (table, changed)
        }
        writeCache(table)
        if changed { announce() }
        return table
    }

    private func announce() {
        // The main queue keeps its order, so observers hear of the new rates before a caller on
        // the main actor gets its answer from `refresh`; a new Task does not promise that.
        DispatchQueue.main.async { [self] in
            NotificationCenter.default.post(name: RateStore.didUpdateNotification, object: self)
        }
    }

    static func describe(_ error: Error) -> String {
        let reason = (error as? LocalizedError)?.errorDescription ?? (error as NSError).localizedDescription
        return "Couldn't update exchange rates. " + reason
    }

    // MARK: - Cache

    /// Inside Mantel’s folder. Set before the first use of `shared`; without it nothing is kept.
    nonisolated(unsafe) public static var defaultCacheURL: URL?

    private func writeCache(_ table: RateTable) {
        guard let cacheURL else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(table) else { return }
        // Failing to save only costs a fetch on the next launch, so it is not reported.
        try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? data.write(to: cacheURL, options: .atomic)
    }
}
