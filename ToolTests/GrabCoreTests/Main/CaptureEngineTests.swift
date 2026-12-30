import CoreGraphics
import Foundation
import Synchronization
import Testing
@testable import GrabCore

private struct Broken: Error {}
private enum Act: Sendable { case lines([String]), fail, hang, slow(Duration) }
private final class FakeReader: TextReading, CodeReading {
    struct S { var accurate: [Act] = [.lines(["ok"])], fast = Act.lines(["quick"]), codes: [String] = [], codeDelay = Duration.zero, accurateCalls = 0, fastCalls = 0 }
    let s = Mutex(S())
    func set(_ f: (inout S) -> Void) { s.withLock { f(&$0); $0.accurateCalls = 0; $0.fastCalls = 0 } }
    var calls: (accurate: Int, fast: Int) { s.withLock { ($0.accurateCalls, $0.fastCalls) } }
    func lines(in image: CGImage, mode: ReadMode, options: ReadOptions) async throws -> [TextLine] {
        let act = s.withLock { s -> Act in
            if mode == .fast { s.fastCalls += 1; return s.fast }
            s.accurateCalls += 1; return s.accurate[min(s.accurateCalls, s.accurate.count) - 1]
        }
        switch act {
        case .fail: throw Broken()
        case .slow(let d): try await Task.sleep(for: d); return [TextLine(text: "slow", box: CGRect(x: 0, y: 0, width: 100, height: 30), confidence: 0.5)]
        case .hang: await withUnsafeContinuation { (_: UnsafeContinuation<Void, Never>) in }; return []
        case .lines(let t): return t.enumerated().map { TextLine(text: $1, box: CGRect(x: 0, y: CGFloat($0) * 40, width: 100, height: 30), confidence: 0.5) }
        }
    }
    func codes(in image: CGImage) async throws -> [String] {
        let (c, d) = s.withLock { ($0.codes, $0.codeDelay) }
        try await Task.sleep(for: d); return c
    }
}
private actor FakeKeeper: ModelKeeping {
    var backups = 0, restores = 0, works = true, delay = Duration.zero
    func set(works: Bool, delay: Duration = .zero) { self.works = works; self.delay = delay }
    func backUp() async -> Bool { backups += 1; try? await Task.sleep(for: delay); return works }
    func restoreIfNeeded() -> ModelKeeper.Outcome { restores += 1; return .restored }
}
private func picture(_ w: Int = 100, _ h: Int = 100) -> CGImage {
    CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
}

@Suite struct CaptureEngineTests {
    private let reader = FakeReader(), keeper = FakeKeeper(), options = ReadOptions()
    private func engine(trust: Bool = true, prepared: Bool = true) async -> CaptureEngine {
        let e = CaptureEngine(text: reader, codes: reader, keeper: keeper, quickCheck: { _ in trust })
        if prepared { await e.prepare() }
        return e
    }

    @Test func prepareBacksUp() async { let e = await engine(); #expect(await e.state == .ready); #expect(await keeper.backups == 1) }
    @Test func accurateWins() async {
        let e = await engine(); reader.set { _ in }
        #expect(await e.read(picture(), options: options) == .text("ok", quick: false)); #expect(reader.calls.fast == 0)
    }
    @Test func restoresAndRetries() async {
        let e = await engine(); reader.set { $0.accurate = [.fail, .lines(["ok"])] }
        #expect(await e.read(picture(), options: options) == .text("ok", quick: false)); #expect(reader.calls.accurate == 2); #expect(await e.state == .ready); #expect(await keeper.restores == 2)
    }
    @Test func fallsBackOnError() async {
        let e = await engine(); reader.set { $0.accurate = [.fail] }; let t = ContinuousClock.now
        #expect(await e.read(picture(), options: options) == .text("quick", quick: true)); #expect(await e.state == .broken)
        #expect(ContinuousClock.now - t < .milliseconds(400))
    }
    @Test func fallsBackOnStall() async {
        let e = await engine(); reader.set { $0.accurate = [.hang] }; let t = ContinuousClock.now
        #expect(await e.read(picture(), options: options) == .text("quick", quick: true)); #expect(await e.state != .broken)
        let took = ContinuousClock.now - t; #expect(took > .seconds(1.4) && took < .seconds(1.7))
    }
    @Test func stallDoesNotStartSecondAccurateRead() async {
        let e = await engine(); reader.set { $0.accurate = [.hang] }
        _ = await e.read(picture(), options: options); _ = await e.read(picture(), options: options); #expect(reader.calls.accurate == 1)
    }
    @Test func rejectsPoorQuickRead() async {
        let e = await engine(trust: false); reader.set { $0.accurate = [.hang] }; #expect(await e.read(picture(), options: options) == .unclear)
    }
    @Test func quickFoundNothing() async {
        let e = await engine(); reader.set { $0.accurate = [.hang]; $0.fast = .lines([]) }; #expect(await e.read(picture(), options: options) == .unclear)
    }
    @Test func codeModeNeverUsesFast() async {
        let e = await engine(); reader.set { $0.accurate = [.hang] }; var o = options; o.codeMode = true
        #expect(await e.read(picture(), options: o) == .unclear); #expect(reader.calls.fast == 0)
    }
    @Test func nothingFound() async {
        let e = await engine(); reader.set { $0.accurate = [.lines([])] }; #expect(await e.read(picture(), options: options) == .nothingFound)
    }
    @Test func slowCodesDoNotHoldText() async {
        let e = await engine(); reader.set { $0.codes = ["late"]; $0.codeDelay = .seconds(3) }; let t = ContinuousClock.now
        #expect(await e.read(picture(), options: options) == .text("ok", quick: false)); #expect(ContinuousClock.now - t < .milliseconds(500))
    }
    @Test func codesOnly() async {
        let e = await engine(); reader.set { $0.accurate = [.lines([])]; $0.codes = ["https://example.com"] }
        #expect(await e.read(picture(), options: options) == .text("https://example.com", quick: false))
    }
    @Test func preparingUsesFast() async {
        let e = await engine(prepared: false)
        #expect(await e.read(picture(), options: options) == .text("quick", quick: true)); #expect(reader.calls.accurate == 0)
    }
    @Test func unclearWhilePreparing() async {
        let e = await engine(trust: false, prepared: false); #expect(await e.read(picture(), options: options) == .gettingReady)
        var o = options; o.codeMode = true; #expect(await e.read(picture(), options: o) == .gettingReady)
    }
    @Test func bothFail() async {
        let e = await engine(); reader.set { $0.accurate = [.fail]; $0.fast = .fail }
        guard case .failed(let why) = await e.read(picture(), options: options) else { Issue.record("expected failure"); return }; #expect(!why.isEmpty)
    }
    @Test func shorterLimitIsRespected() async {
        let e = await engine(); reader.set { $0.accurate = [.hang] }; let t = ContinuousClock.now
        _ = await e.read(picture(), options: options, limit: .milliseconds(700)); #expect(ContinuousClock.now - t < .milliseconds(900))
    }
    @Test func warmRestoresAndRecovers() async {
        let e = await engine(); reader.set { $0.accurate = [.fail] }; _ = await e.read(picture(), options: options); #expect(await e.state == .broken)
        reader.set { $0.accurate = [.lines(["ok"])] }; await e.warm(); #expect(await e.state == .ready)
    }
    @Test func readFinishingAtTheLimitDoesNotStickInPreparing() async {
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<150 { group.addTask {
                let reader = FakeReader(), e = CaptureEngine(text: reader, codes: reader, keeper: FakeKeeper(), quickCheck: { _ in true })
                await e.prepare(); reader.set { $0.accurate = [.slow(.milliseconds(20))] }
                _ = await e.read(picture(), options: ReadOptions(), limit: .milliseconds(20))
                try? await Task.sleep(for: .milliseconds(300)); #expect(await e.state == .ready)
            } }
        }
    }
    @Test func lateReadMakesItReadyAgain() async {
        let e = await engine(); reader.set { $0.accurate = [.slow(.milliseconds(400))] }
        _ = await e.read(picture(), options: options, limit: .milliseconds(150)); #expect(await e.state == .preparing)
        try? await Task.sleep(for: .milliseconds(500)); #expect(await e.state == .ready)
    }
    @Test func readThatNeverReturnsBecomesBroken() async {
        let e = CaptureEngine(text: reader, codes: reader, keeper: keeper, quickCheck: { _ in true }, stuckAfter: .milliseconds(200))
        reader.set { $0.accurate = [.hang] }; Task { await e.prepare() }
        try? await Task.sleep(for: .milliseconds(80)); #expect(await e.state == .preparing)
        try? await Task.sleep(for: .milliseconds(400)); #expect(await e.state == .broken)
    }
    @Test func failedBackupIsTriedAgain() async {
        await keeper.set(works: false); let e = await engine(); await keeper.set(works: true)
        _ = await e.read(picture(), options: options); try? await Task.sleep(for: .milliseconds(100)); #expect(await keeper.backups == 2)
    }
    @Test func captureDoesNotWaitForBackup() async {
        await keeper.set(works: false); let e = await engine(); await keeper.set(works: true, delay: .seconds(1)); let t = ContinuousClock.now
        #expect(await e.read(picture(), options: options) == .text("ok", quick: false)); #expect(ContinuousClock.now - t < .milliseconds(500))
    }
    @Test func shortLimitStillUsesFast() async {
        let e = await engine(); reader.set { $0.accurate = [.hang] }
        #expect(await e.read(picture(), options: options, limit: .milliseconds(400)) == .text("quick", quick: true))
    }
    @Test func unansweredCodeReaderIsNotNothingFound() async {
        let e = await engine(); reader.set { $0.accurate = [.lines([])]; $0.codeDelay = .seconds(5) }
        #expect(await e.read(picture(), options: options, limit: .milliseconds(300)) == .gettingReady)
    }
    @Test func limits() {
        #expect(CaptureEngine.limit(for: CGSize(width: 1000, height: 1000)) == .milliseconds(1500))
        #expect(CaptureEngine.limit(for: CGSize(width: 10, height: 10)) == .milliseconds(1500))
        #expect(CaptureEngine.limit(for: CGSize(width: 5120, height: 2880)) == .milliseconds(4500))
        #expect(CaptureEngine.limit(for: CGSize(width: 9000, height: 9000)) == .milliseconds(4500))
    }
}
