import CoreGraphics
import Foundation
import Vision

public enum ReadError: Error, Equatable { case unsupportedLanguage, noPicture }

/// Apple's text and code recognition.
public struct VisionReader: TextReading, CodeReading {
    public init() {}

    public static var supportedLanguages: [Locale.Language] { RecognizeTextRequest().supportedRecognitionLanguages }

    /// At most four reads run at once: three accurate and one fast, so a stalled accurate read never blocks fast mode.
    private static let accurateSlots = Slots(3), fastSlots = Slots(1), codeSlots = Slots(1)
    private static let threads = VisionThreads()

    public func lines(in image: CGImage, mode: ReadMode, options: ReadOptions) async throws -> [TextLine] {
        let request = try Self.request(mode, options)
        let lines = try await Self.read(image, request, mode)
        // Both modes misread small text far less at double size. Doubling a large picture would take too long.
        let small: CGFloat = mode == .fast ? 14 : 16
        guard !lines.isEmpty, median(lines.map(\.box.height)) < small, image.width * image.height <= 2_000_000 else { return lines }
        return try await Self.read(Self.doubled(image), request, mode).map {
            TextLine(text: $0.text, box: $0.box.applying(CGAffineTransform(scaleX: 0.5, y: 0.5)), confidence: $0.confidence)
        }
    }

    public func codes(in image: CGImage) async throws -> [String] {
        try await withTaskExecutorPreference(Self.threads) {
            try await Self.codeSlots.run { try await DetectBarcodesRequest().perform(on: image).compactMap(\.payloadString) }
        }
    }

    private static func request(_ mode: ReadMode, _ options: ReadOptions) throws -> RecognizeTextRequest {
        var request = RecognizeTextRequest()
        request.recognitionLevel = mode == .fast ? .fast : .accurate
        request.usesLanguageCorrection = !options.codeMode
        if mode == .fast { request.minimumTextHeightFraction = 0 }
        let supported = Set(request.supportedRecognitionLanguages.compactMap(\.languageCode))
        let languages = options.languages.filter { $0.languageCode.map(supported.contains) ?? false }
        guard !languages.isEmpty else { throw ReadError.unsupportedLanguage }
        request.recognitionLanguages = languages
        return request
    }

    private static func read(_ image: CGImage, _ request: RecognizeTextRequest, _ mode: ReadMode) async throws -> [TextLine] {
        let size = CGSize(width: image.width, height: image.height), slots = mode == .fast ? fastSlots : accurateSlots
        let results = try await withThrowingTaskGroup(of: (tile: CGRect, lines: [TextLine]).self) { group in
            for tile in TilePlan.tiles(for: size) {
                group.addTask(executorPreference: threads) {
                    try await slots.run {
                        guard let part = image.cropping(to: tile) else { throw ReadError.noPicture }
                        let found = try await request.perform(on: part)
                        return (tile, found.compactMap { o in
                            o.topCandidates(1).first.map { TextLine(text: $0.string, box: o.boundingBox.toImageCoordinates(tile.size, origin: .upperLeft), confidence: $0.confidence) }
                        })
                    }
                }
            }
            var all: [(tile: CGRect, lines: [TextLine])] = []
            for try await result in group { all.append(result) }
            return all
        }
        return TilePlan.merge(results, imageSize: size)
    }

    static func doubled(_ image: CGImage) -> CGImage {
        let w = image.width * 2, h = image.height * 2
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        c.interpolationQuality = .high
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return c.makeImage() ?? image
    }
}

/// Whether a fast read is good enough to copy. Vision's own confidence is always 0.5 in fast mode, so it cannot tell.
public enum QuickRead {
    private static let codeSymbols = Set("{}[]=<>|;\\_*+^~`")

    public static func isTrustworthy(_ lines: [TextLine]) -> Bool {
        let text = lines.map(\.text).joined()
        guard !text.isEmpty, median(lines.map(\.box.height)) >= 12 else { return false }
        // Fast mode often loses braces but keeps calls and members, such as "name(" and "rows.map". Web addresses have a few too.
        let fragments = text.matches(of: /\w\((?=\w)|\w\.(?=[a-z])/).count
        return Double(text.filter(codeSymbols.contains).count) + 0.5 * Double(fragments) < 0.03 * Double(text.count)
    }
}

/// Vision blocks its thread while it works. On Swift's shared threads, enough reads at once stop the app for good.
private final class VisionThreads: TaskExecutor {
    private let queue = DispatchQueue(label: "local.grab.vision", qos: .userInitiated, attributes: .concurrent)
    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        queue.async { job.runSynchronously(on: self.asUnownedTaskExecutor()) }
    }
}

/// Lets a fixed number of reads run and queues the rest.
private actor Slots {
    private var free: Int, waiting: [CheckedContinuation<Void, Never>] = []
    init(_ count: Int) { free = count }

    nonisolated func run<T: Sendable>(_ work: () async throws -> T) async throws -> T {
        await take()
        do { let value = try await work(); await give(); return value } catch { await give(); throw error }
    }
    private func take() async {
        if free > 0 { free -= 1 } else { await withCheckedContinuation { waiting.append($0) } }
    }
    private func give() {
        if waiting.isEmpty { free += 1 } else { waiting.removeFirst().resume() }
    }
}
