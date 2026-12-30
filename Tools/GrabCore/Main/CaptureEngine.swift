import CoreGraphics
import Foundation

public enum CaptureResult: Sendable, Equatable {
    case text(String, quick: Bool), nothingFound, unclear, gettingReady, failed(String)
}

/// Reads one picture within a time limit, falling back to fast mode and repairing the text model when needed.
public actor CaptureEngine {
    public enum ModelState: Sendable { case preparing, ready, broken }
    public private(set) var state = ModelState.preparing {
        didSet { if state == .preparing, oldValue != .preparing { watchForStuckRead() } }
    }
    /// Only a running accurate read can end `.preparing`, so the state must never be entered without one.
    private var accurateReads = 0
    private var stuckTimer: Task<Void, any Error>?
    private var backup: Task<Void, Never>?

    private let text: any TextReading, codes: any CodeReading, keeper: any ModelKeeping
    private let quickCheck: @Sendable ([TextLine]) -> Bool
    private let stuckAfter: Duration

    public init(text: any TextReading, codes: any CodeReading, keeper: any ModelKeeping,
                quickCheck: @escaping @Sendable ([TextLine]) -> Bool = QuickRead.isTrustworthy,
                stuckAfter: Duration = .seconds(300)) {
        self.text = text; self.codes = codes; self.keeper = keeper; self.quickCheck = quickCheck; self.stuckAfter = stuckAfter
    }

    /// At login: gets text and code reading ready. The first run after installing can take a minute or two.
    public func prepare(options: ReadOptions = ReadOptions()) async {
        watchForStuckRead()
        let codes = codes
        Task.detached { _ = try? await codes.codes(in: Self.blank) }
        _ = await keeper.restoreIfNeeded()
        _ = try? await accurate(Self.blank, options)
        await backup?.value
    }

    /// Preparing takes a minute or two. Long after that the read is stuck for good, and `.broken` lets the app relaunch.
    private func watchForStuckRead() {
        stuckTimer?.cancel()
        stuckTimer = Task {
            try await Task.sleep(for: stuckAfter)
            try Task.checkCancellation()
            if state == .preparing { state = .broken }
        }
    }

    /// On each shortcut press: repairs the model if macOS removed it, and wakes it up.
    public func warm(options: ReadOptions = ReadOptions()) async {
        guard state != .preparing else { return }
        _ = await keeper.restoreIfNeeded()
        _ = try? await accurate(Self.blank, options)
    }

    /// 1.5 seconds up to 1 megapixel, rising evenly to 4.5 seconds for a 5K screen.
    public static func limit(for size: CGSize) -> Duration {
        let low = 1_000_000.0, high = 5120.0 * 2880
        let share = min(max((size.width * size.height - low) / (high - low), 0), 1)
        return .milliseconds(Int((1500 + 3000 * share).rounded()))
    }

    private enum Event: Sendable {
        case accurate(Result<[TextLine], any Error>), fast(Result<[TextLine], any Error>), codes([String])
        case startFast, stopWaitingForCodes, limit
    }

    public func read(_ image: CGImage, options: ReadOptions, limit: Duration? = nil) async -> CaptureResult {
        let limit = limit ?? Self.limit(for: CGSize(width: image.width, height: image.height))
        let wasPreparing = state == .preparing
        // Vision may ignore cancellation, so nothing here waits for a task to finish: each one reports an event.
        let (events, send) = AsyncStream.makeStream(of: Event.self)
        defer { send.finish() }
        func after(_ delay: Duration, _ event: Event) { Task { try? await Task.sleep(for: delay); send.yield(event) } }

        let text = text, codeReader = codes
        after(limit, .limit)
        Task { send.yield(.codes((try? await codeReader.codes(in: image)) ?? [])) }
        if !wasPreparing {
            Task { do { send.yield(.accurate(.success(try await self.accurate(image, options)))) } catch { send.yield(.accurate(.failure(error))) } }
            // A late picture leaves a shorter limit, and fast mode still needs time inside it.
            after(min(.milliseconds(600), limit * 2 / 5), .startFast)
        }

        var accurate: Result<[TextLine], any Error>?, fast: Result<[TextLine], any Error>?, codes: [String]?
        var fastStarted = false, codesLate = false, outOfTime = false
        func startFast() {
            guard !fastStarted, !options.codeMode else { return }
            fastStarted = true
            Task { do { send.yield(.fast(.success(try await text.lines(in: image, mode: .fast, options: options)))) } catch { send.yield(.fast(.failure(error))) } }
        }
        if wasPreparing { startFast() }

        for await event in events {
            switch event {
            case .accurate(let r):
                accurate = r
                if case .failure = r { startFast() } else { after(.milliseconds(200), .stopWaitingForCodes) }
            case .fast(let r): fast = r
            case .codes(let c): codes = c
            case .startFast: if accurate == nil { startFast() }
            case .stopWaitingForCodes: codesLate = true
            case .limit: outOfTime = true
            }

            if case .success(let lines) = accurate {
                let codesSettled = codes != nil || outOfTime || (codesLate && !lines.isEmpty)
                guard codesSettled else { continue }
                let out = TextLayout.text(lines: lines, codes: codes ?? [], options: options)
                if out.isEmpty { return codes == nil ? .gettingReady : .nothingFound }
                return .text(out, quick: false)
            }
            // Accurate is out of the running when it failed, was never started, or ran out of time.
            guard accurate != nil || wasPreparing || outOfTime else { continue }
            guard outOfTime || (fast != nil || options.codeMode) && codes != nil else { continue }
            if outOfTime, accurate == nil, accurateReads > 0, state == .ready { state = .preparing }

            if case .success(let lines) = fast, !lines.isEmpty, quickCheck(lines) {
                return .text(TextLayout.text(lines: lines, codes: codes ?? [], options: options), quick: true)
            }
            if case .failure(let a) = accurate, case .failure(let f) = fast { return .failed("accurate: \(a); fast: \(f)") }
            if case .success(let lines) = fast, lines.isEmpty, let codes, !codes.isEmpty { return .text(codes.joined(separator: "\n"), quick: false) }
            return wasPreparing ? .gettingReady : .unclear
        }
        return .failed("no result")
    }

    /// An accurate read that repairs the model and tries once more if it fails.
    private func accurate(_ image: CGImage, _ options: ReadOptions) async throws -> [TextLine] {
        do { return try await accurateOnce(image, options) } catch {
            _ = await keeper.restoreIfNeeded()
            do { return try await accurateOnce(image, options) } catch { state = .broken; throw error }
        }
    }
    private func accurateOnce(_ image: CGImage, _ options: ReadOptions) async throws -> [TextLine] {
        accurateReads += 1
        defer { accurateReads -= 1 }
        let lines = try await text.lines(in: image, mode: .accurate, options: options)
        state = .ready
        backUpModel()
        return lines
    }

    /// Runs beside the capture, never before its result. The keeper copies only when something changed.
    private func backUpModel() {
        guard backup == nil else { return }
        backup = Task { _ = await keeper.backUp(); backup = nil }
    }

    private static let blank: CGImage = {
        let c = CGContext(data: nil, width: 200, height: 60, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 200, height: 60))
        c.setFillColor(CGColor(gray: 0, alpha: 1))
        for x in stride(from: 30, to: 170, by: 20) { c.fill(CGRect(x: x, y: 18, width: 4, height: 24)) }
        return c.makeImage()!
    }()
}
