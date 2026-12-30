import AppKit
import Foundation
import GrabCore
import Synchronization
import Testing
@testable import Grab

@MainActor private final class World: OverlayShowing, PictureTaking, TextWriting, Reporting {
    var order: [String] = [], copied: [String] = [], messages: [Message] = [], done: ((Selection?) -> Void)?
    var writeWorks = true, pictureDelay = Duration.zero
    let engine = FakeEngine()
    var isOpen: Bool { done != nil }
    func begin(_ done: @escaping (Selection?) -> Void) { order.append("overlay"); self.done = done }
    func show(_ image: CGImage, on display: CGDirectDisplayID) {}
    func cancel() { finish(nil) }
    func finish(_ s: Selection?) { let d = done; done = nil; d?(s) }
    func captureAll() -> [CGDirectDisplayID: Task<CGImage, any Error>] {
        order.append("pictures"); let delay = pictureDelay
        return [1: Task { try await Task.sleep(for: delay); return blank() }]
    }
    func write(_ text: String) -> Bool { if writeWorks { copied.append(text) }; return writeWorks }
    func show(_ message: Message, near selection: Selection?) { messages.append(message) }
    func hide() {}

    lazy var coordinator = CaptureCoordinator(overlay: self, pictures: self, engine: engine, clipboard: self, report: self,
                                              options: { ReadOptions() }, displaySize: { _ in CGSize(width: 400, height: 300) })
    func press() { coordinator.shortcutPressed() }
    func drag() { finish(Selection(displayID: 1, rect: CGRect(x: 10, y: 10, width: 200, height: 100))) }
    func settle() async { await coordinator.finished() }
}
private final class FakeEngine: Reading {
    struct S { var results: [CaptureResult] = [.text("hello\nworld", quick: false)], delay = Duration.zero, limits: [Duration] = [] }
    let s = Mutex(S())
    func warm(options: ReadOptions) async {}
    func read(_ image: CGImage, options: ReadOptions, limit: Duration?) async -> CaptureResult {
        let (r, d) = s.withLock { s in s.limits.append(limit ?? .zero); return (s.results.count > 1 ? s.results.removeFirst() : s.results[0], s.delay) }
        try? await Task.sleep(for: d); return r
    }
    /// Waits until a read is really under way, however busy the Mac is.
    func started() async { while s.withLock({ $0.limits.isEmpty }) { try? await Task.sleep(for: .milliseconds(2)) } }
    func set(_ r: CaptureResult..., delay: Duration = .zero) { s.withLock { $0.results = r; $0.delay = delay } }
}
private nonisolated func blank() -> CGImage {
    CGContext(data: nil, width: 800, height: 600, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
}

@MainActor @Suite struct CaptureCoordinatorTests {
    private let w = World()

    @Test func copiesOnce() async {
        w.press(); w.drag(); await w.settle()
        #expect(w.copied == ["hello\nworld"]); #expect(w.messages == [.copied("hello\nworld")])
    }
    @Test func overlayShowsBeforePictures() { w.press(); #expect(w.order == ["overlay", "pictures"]) }
    @Test func secondPressCancels() async {
        w.press(); w.press(); await w.settle(); #expect(!w.isOpen); #expect(w.copied.isEmpty && w.messages.isEmpty); #expect(w.order == ["overlay", "pictures"])
    }
    @Test(arguments: 1...20) func newCaptureDropsOldResult(_ run: Int) async {
        w.engine.set(.text("old", quick: false), .text("new", quick: false), delay: .milliseconds(100))
        w.press(); w.drag(); await w.engine.started(); w.press(); w.drag(); await w.settle(); try? await Task.sleep(for: .milliseconds(200))
        #expect(w.copied == ["new"])
    }
    @Test func cancelAfterDroppedResultSaysNothingCopied() async {
        w.engine.set(.text("old", quick: false), delay: .milliseconds(100))
        w.press(); w.drag(); await w.engine.started(); w.press(); w.cancel(); try? await Task.sleep(for: .milliseconds(200))
        #expect(w.copied.isEmpty); #expect(w.messages == [.dropped])
    }
    @Test func plainCancelSaysNothing() async { w.press(); w.cancel(); await w.settle(); #expect(w.copied.isEmpty && w.messages.isEmpty) }
    @Test(arguments: [(CaptureResult.nothingFound, Message.nothingFound), (.unclear, .unclear), (.gettingReady, .gettingReady), (.failed("x"), .failed)])
    func clipboardUntouched(_ result: CaptureResult, _ message: Message) async {
        w.engine.set(result); w.press(); w.drag(); await w.settle(); #expect(w.copied.isEmpty); #expect(w.messages == [message])
    }
    @Test func quickReadIsMarked() async { w.engine.set(.text("hi", quick: true)); w.press(); w.drag(); await w.settle(); #expect(w.messages == [.quickCopied("hi")]) }
    @Test func failedWriteIsNotCopied() async { w.writeWorks = false; w.press(); w.drag(); await w.settle(); #expect(w.messages == [.failed]) }
    @Test func waitsForLatePicture() async { w.pictureDelay = .milliseconds(200); w.press(); w.drag(); await w.settle(); #expect(w.copied.count == 1) }
    @Test func limitIncludesLatePicture() async {
        w.pictureDelay = .milliseconds(500); w.press(); w.drag(); await w.settle()
        let l = w.engine.s.withLock { $0.limits }; #expect(l.count == 1 && l[0] <= .milliseconds(1000))
    }
    @Test func pictureThatNeverComesFails() async {
        w.pictureDelay = .seconds(60); let t = ContinuousClock.now; w.press(); w.drag(); await w.settle()
        #expect(w.messages.last == .failed); #expect(ContinuousClock.now - t < .seconds(2.5))
    }
    @Test func readingAfterDelay() async {
        w.engine.set(.nothingFound, delay: .milliseconds(700)); w.press(); w.drag()
        try? await Task.sleep(for: .milliseconds(250)); #expect(w.messages.isEmpty); await w.settle(); #expect(w.messages == [.reading, .nothingFound])
    }

    @Test func readingNeverReplacesTheResult() async {
        let worlds = (0..<400).map { _ in World() }
        for (i, w) in worlds.enumerated() { w.engine.set(.nothingFound, delay: .milliseconds(380 + i % 40)); w.press(); w.drag() }
        for w in worlds { await w.settle() }
        try? await Task.sleep(for: .milliseconds(100)); #expect(worlds.filter { $0.messages.last == .reading }.isEmpty)
    }

    @Test func messageText() {
        #expect(Message.copied("hello\n\nworld").title == "Copied 2 lines"); #expect(Message.copied("\n  hello \nx").quote == "“hello”")
        #expect(Message.copied("hello").title == "Copied"); #expect(Message.quickCopied("hi").title == "Copied, check for errors"); #expect(Message.quickCopied("hi").quote == "“hi”")
        #expect(Message.reading.title == "Reading…"); #expect(Message.nothingFound.title == "No text found. Nothing copied.")
        #expect(Message.unclear.title == "Couldn’t read this clearly. Nothing copied. Try again shortly."); #expect(Message.gettingReady.title == "Still getting ready. Nothing copied. Try again in a minute.")
        #expect(Message.failed.title == "Something went wrong. Nothing copied. Try again."); #expect(Message.dropped.title == "Nothing copied.")
        #expect(Message.copied("a").stays == .seconds(1.5)); #expect(Message.dropped.stays == .seconds(4)); #expect(Message.reading.stays == nil); #expect(Message.quickCopied("a").stays == .seconds(4)); #expect(Message.failed.stays == .seconds(4))
    }
    @Test func everySymbolExists() {
        let all: [Message] = [.copied("a"), .quickCopied("a"), .reading, .nothingFound, .unclear, .gettingReady, .failed, .dropped]
        for m in all { #expect(NSImage(systemSymbolName: m.symbol, accessibilityDescription: nil) != nil, "\(m.symbol)") }
    }
    @Test func pillStaysOnScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800), pill = CGSize(width: 200, height: 36)
        #expect(Pill.origin(for: pill, below: CGRect(x: 300, y: 400, width: 200, height: 100), in: screen) == CGPoint(x: 300, y: 356))
        #expect(Pill.origin(for: pill, below: CGRect(x: 300, y: 20, width: 200, height: 100), in: screen) == CGPoint(x: 300, y: 128))
        #expect(Pill.origin(for: pill, below: CGRect(x: 0, y: 0, width: 1000, height: 800), in: screen) == CGPoint(x: 400, y: 12))
        #expect(Pill.origin(for: pill, below: CGRect(x: 0, y: 400, width: 20, height: 100), in: screen).x == 12)
        #expect(Pill.origin(for: pill, below: nil, in: screen) == CGPoint(x: 400, y: 24))
        #expect(Pill.origin(for: pill, below: CGRect(x: 980, y: 400, width: 20, height: 100), in: screen).x == 788)
    }
    @Test func englishFirst() {
        func l(_ s: [String]) -> [Locale.Language] { s.map(Locale.Language.init(identifier:)) }
        let supported = l(["en-US", "fr-FR", "zh-Hans", "zh-Hant", "ja-JP"])
        #expect(Languages.choose(preferred: ["id", "en", "fr"], supported: supported) == l(["en-US", "fr-FR"]))
        #expect(Languages.choose(preferred: ["zh-Hant-TW", "en-AU"], supported: supported) == l(["en-US", "zh-Hant"]))
        #expect(Languages.choose(preferred: ["en-AU"], supported: supported) == l(["en-US"]))
    }
}
