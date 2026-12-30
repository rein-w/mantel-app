import AppKit
import GrabCore
import ScreenCaptureKit

@MainActor protocol OverlayShowing: AnyObject {
    var isOpen: Bool { get }
    func begin(_ done: @escaping (Selection?) -> Void)
    func show(_ image: CGImage, on display: CGDirectDisplayID)
    func cancel()
}
@MainActor protocol PictureTaking: AnyObject { func captureAll() -> [CGDirectDisplayID: Task<CGImage, any Error>] }
@MainActor protocol TextWriting: AnyObject { func write(_ text: String) -> Bool }
@MainActor protocol Reporting: AnyObject {
    func show(_ message: Message, near selection: Selection?)
    func hide()
}
protocol Reading: Sendable {
    func warm(options: ReadOptions) async
    func read(_ image: CGImage, options: ReadOptions, limit: Duration?) async -> CaptureResult
}

extension Overlay: OverlayShowing {}
extension DisplayCapturer: PictureTaking {}
extension CaptureEngine: Reading {}

/// Runs one capture at a time, from shortcut to clipboard to message.
@MainActor final class CaptureCoordinator {
    private let overlay: any OverlayShowing, pictures: any PictureTaking, engine: any Reading
    private let clipboard: any TextWriting, report: any Reporting
    private let options: () -> ReadOptions, displaySize: (CGDirectDisplayID) -> CGSize?

    /// Called when macOS says Grab may not record the screen.
    var permissionLost: () -> Void = {}
    /// Called with the time from the press to the overlay, and from release to the result.
    var timing: (_ name: String, Duration) -> Void = { _, _ in }

    /// Goes up with each press, so a result from an older capture can be recognised and dropped.
    private var capture = 0
    private var reading: Task<Void, Never>?

    init(overlay: any OverlayShowing, pictures: any PictureTaking, engine: any Reading, clipboard: any TextWriting, report: any Reporting,
         options: @escaping () -> ReadOptions, displaySize: @escaping (CGDirectDisplayID) -> CGSize?) {
        self.overlay = overlay; self.pictures = pictures; self.engine = engine; self.clipboard = clipboard; self.report = report
        self.options = options; self.displaySize = displaySize
    }

    func shortcutPressed() {
        let pressed = ContinuousClock.now
        if overlay.isOpen { overlay.cancel(); return }
        capture += 1
        let id = capture, options = options(), engine = engine
        let droppedOne = reading != nil
        reading?.cancel(); reading = nil
        report.hide()

        var shots: [CGDirectDisplayID: Task<CGImage, any Error>] = [:]
        overlay.begin { [weak self] selection in
            guard let self else { return }
            if let selection { read(selection, shots[selection.displayID], options, id) } else if droppedOne { report.show(.dropped, near: nil) }
        }
        timing("overlay", ContinuousClock.now - pressed)
        shots = pictures.captureAll()
        Task { await engine.warm(options: options) }
        for (display, shot) in shots {
            Task { [weak self] in
                guard let image = try? await shot.value, let self, capture == id else { return }
                overlay.show(image, on: display)
            }
        }
    }

    var isBusy: Bool { overlay.isOpen || reading != nil }

    /// Waits for the current capture's result.
    func finished() async { await reading?.value }

    private func read(_ selection: Selection, _ shot: Task<CGImage, any Error>?, _ options: ReadOptions, _ id: Int) {
        let released = ContinuousClock.now
        reading = Task { [weak self] in
            guard let self else { return }
            let waiting = Task { [weak self] in
                try await Task.sleep(for: .milliseconds(400))
                // The result may have arrived just as the wait ended.
                try Task.checkCancellation()
                if let self, capture == id { report.show(.reading, near: selection) }
            }
            let result = await result(selection, shot, options, released)
            waiting.cancel()
            // A newer capture has started, so this text must not reach the clipboard.
            guard capture == id else { return }
            let message = message(for: result)
            report.show(message, near: selection)
            timing("result", ContinuousClock.now - released)
            reading = nil
        }
    }

    private func message(for result: CaptureResult) -> Message {
        switch result {
        case .text(let text, let quick):
            guard clipboard.write(text) else { Log.app.error("clipboard write failed"); return .failed }
            return quick ? .quickCopied(text) : .copied(text)
        case .nothingFound: return .nothingFound
        case .unclear: return .unclear
        case .gettingReady: return .gettingReady
        case .failed(let why): Log.app.error("capture failed: \(why, privacy: .public)"); return .failed
        }
    }

    /// The time limit runs from release, so a late picture leaves less time for reading.
    private func result(_ selection: Selection, _ shot: Task<CGImage, any Error>?, _ options: ReadOptions, _ released: ContinuousClock.Instant) async -> CaptureResult {
        guard let shot else { return .failed("no picture of this display") }
        let expected = CGSize(width: selection.rect.width * 2, height: selection.rect.height * 2)
        switch await first(shot, within: CaptureEngine.limit(for: expected)) {
        case nil: return .failed("the picture took too long")
        case .failure(let error):
            if (error as? SCStreamError)?.code == .userDeclined { permissionLost() }
            return .failed("picture: \((error as NSError).domain) \((error as NSError).code)")
        case .success(let image):
            timing("picture after release", ContinuousClock.now - released)
            let size = CGSize(width: image.width, height: image.height)
            guard let points = displaySize(selection.displayID), let area = SelectionGeometry.pixelRect(selection, displayPoints: points, imagePixels: size),
                  let part = image.cropping(to: area) else { return .failed("the display changed") }
            let left = CaptureEngine.limit(for: area.size) - (ContinuousClock.now - released)
            let started = ContinuousClock.now
            defer { timing("read \(part.width)x\(part.height)", ContinuousClock.now - started) }
            return await engine.read(part, options: options, limit: max(left, .milliseconds(100)))
        }
    }

    /// Screen capture may ignore cancellation, so this never waits for it past the limit.
    private func first(_ shot: Task<CGImage, any Error>, within limit: Duration) async -> Result<CGImage, any Error>? {
        let (results, send) = AsyncStream.makeStream(of: Result<CGImage, any Error>?.self)
        Task { send.yield(await shot.result) }
        let timer = Task { try await Task.sleep(for: limit); send.yield(nil) }
        defer { timer.cancel(); send.finish() }
        for await result in results { return result }
        return nil
    }
}
