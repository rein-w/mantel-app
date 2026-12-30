import AppKit
import CoreImage
import Testing
@testable import GrabCore

private func picture(_ w: Int, _ h: Int, background: CGFloat = 1, _ items: [(String, CGFloat, CGFloat, NSFont, CGFloat)]) -> CGImage {
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.setFillColor(CGColor(gray: background, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
    for (s, x, y, f, grey) in items {
        let l = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: f, .init(kCTForegroundColorAttributeName as String): CGColor(gray: grey, alpha: 1)]))
        c.textPosition = CGPoint(x: x, y: CGFloat(h) - y - f.pointSize); CTLineDraw(l, c)
    }
    return c.makeImage()!
}
private func page(_ lines: [String], _ size: CGFloat = 28, mono: Bool = false, background: CGFloat = 1, ink: CGFloat = 0) -> CGImage {
    let f = mono ? NSFont.monospacedSystemFont(ofSize: size, weight: .regular) : NSFont.systemFont(ofSize: size)
    return picture(1100, Int(size * 1.7 * CGFloat(lines.count)) + 40, background: background, lines.enumerated().map { ($1, 20, 20 + size * 1.7 * CGFloat($0), f, ink) })
}
private func distance(_ a: String, _ b: String) -> Int {
    let a = Array(a), b = Array(b); var d = Array(0...b.count)
    for i in a.indices { var p = d[0]; d[0] = i + 1; for j in b.indices { let t = d[j + 1]; d[j + 1] = min(d[j + 1] + 1, d[j] + 1, p + (a[i] == b[j] ? 0 : 1)); p = t } }
    return d[b.count]
}
private let para = ["Text recognition should be quick,", "even when the Mac is busy."]
private let code = ["let items = rows.map { $0.id }", "if (x != 0 && y >= 1_000) {", "    return \"\\(name): [\\(x)]\"", "}"]
private let codeLines = ["for (i = 0; i < n; i++) { sum += a[i] * b[i]; }", "const f = async (x) => ({ ...x, id: x?.id ?? 0 })", "if (x != 0 && y >= 1_000) {", "SELECT a.id, b.* FROM t1 a JOIN t2 b ON a.id = b.id;"]

@Suite(.serialized) struct VisionReaderTests {
    let reader = VisionReader()
    private func read(_ im: CGImage, _ mode: ReadMode = .accurate, code: Bool = false) async throws -> String {
        var o = ReadOptions(); o.codeMode = code
        return TextLayout.text(lines: try await reader.lines(in: im, mode: mode, options: o), codes: [], options: o)
    }
    @Test func readsParagraphs() async throws {
        #expect(try await read(page(para)) == para.joined(separator: "\n"))
        #expect(try await read(page(para, background: 0.12, ink: 0.85)) == para.joined(separator: "\n"))
        #expect(try await read(page(para, ink: 0.72)) == para.joined(separator: "\n"))
    }
    @Test func readsColumns() async throws {
        let f = NSFont.systemFont(ofSize: 28)
        let im = picture(1100, 140, [("First column one", 20, 20, f, 0), ("Second column one", 600, 20, f, 0), ("First column two", 20, 70, f, 0), ("Second column two", 600, 70, f, 0)])
        #expect(try await read(im) == "First column one\nFirst column two\nSecond column one\nSecond column two")
    }
    @Test func blankHasNoLines() async throws { #expect(try await reader.lines(in: picture(600, 200, []), mode: .accurate, options: ReadOptions()).isEmpty) }
    @Test func tinyPicturesAreNotErrors() async throws {
        for (w, h) in [(4, 4), (8, 8), (4, 600), (600, 4)] {
            for mode in [ReadMode.accurate, .fast] { _ = try await reader.lines(in: picture(w, h, []), mode: mode, options: ReadOptions()) }
            _ = try await reader.codes(in: picture(w, h, []))
        }
    }
    @Test func readsQRCode() async throws {
        let f = CIFilter(name: "CIQRCodeGenerator")!; f.setValue(Data("https://example.com/a?b=1".utf8), forKey: "inputMessage")
        let o = f.outputImage!.transformed(by: .init(scaleX: 10, y: 10)), padded = o.composited(over: CIImage(color: .white).cropped(to: o.extent.insetBy(dx: -40, dy: -40)))
        #expect(try await reader.codes(in: CIContext().createCGImage(padded, from: padded.extent)!) == ["https://example.com/a?b=1"])
    }
    @Test func hardTextIsNoWorseThanTheOldEngine() async throws {
        let small = para.joined(separator: "\n"), smallOld = "Text recognition should be quick.\neven when the Mac is busy."
        #expect(distance(try await read(page(para, 11)), small) <= distance(smallOld, small))
        let price = "AU$1,204.50   0O1lI   50%\nABN 51 824 753 556", priceOld = "AU$1,204.50 001II 50%\nABN 51 824 753 556"
        #expect(distance(try await read(page(price.components(separatedBy: "\n"))), price) <= distance(priceOld, price))
        let all = code.joined(separator: "\n"), codeOld = "let items = rows.map { $0.id }\nif (× ! = 0 8& y >= 1_000) {\nreturn \"\\(name): [\\(x)]\""
        let got = try await read(page(code, 24, mono: true), code: true); print("⏱ code mode reads: \(got.debugDescription)")
        #expect(distance(got, all) <= distance(codeOld, all))
    }
    @Test func enlargingSmallText() async throws {
        let want = para.joined(separator: "\n")
        for s in [9, 10, 11, 12] as [CGFloat] {
            let im = page(para, s); print("⏱ accurate \(s)px errors: \(distance(try await read(im), want)) as is, \(distance(try await read(VisionReader.doubled(im)), want)) doubled")
        }
    }
    @Test func quickCheckAcceptsTextAndRejectsCode() async throws {
        let o = ReadOptions()
        for s in [14, 28] as [CGFloat] { #expect(QuickRead.isTrustworthy(try await reader.lines(in: page(para, s), mode: .fast, options: o))) }
        for s in [14, 24, 28] as [CGFloat] {
            #expect(!QuickRead.isTrustworthy(try await reader.lines(in: page(codeLines, s, mono: true), mode: .fast, options: o)))
            #expect(!QuickRead.isTrustworthy(try await reader.lines(in: page(code, s, mono: true), mode: .fast, options: o)))
        }
        #expect(!QuickRead.isTrustworthy(try await reader.lines(in: page(para, 10), mode: .fast, options: o)))
    }
    @Test func quickCheckOnMangledCode() {
        func lines(_ t: [String]) -> [TextLine] { t.map { TextLine(text: $0, box: CGRect(x: 0, y: 0, width: 100, height: 24), confidence: 0.5) } }
        #expect(!QuickRead.isTrustworthy(lines(["let items", "if (x !=", "return", "'l(name): 11(x)I", "rows.map 1 $0.id I"])))
        #expect(QuickRead.isTrustworthy(lines(["See example.com for details"])))
        #expect(QuickRead.isTrustworthy(lines(["Invoice total: $4,218.90 (including GST)", "Due 14 January 2027"])))
    }
    @Test func fastModeKeepsOriginalPositions() async throws {
        let l = try await reader.lines(in: page(para, 12), mode: .fast, options: ReadOptions())
        #expect(l.count == 2); #expect(l.allSatisfy { $0.box.height < 20 && $0.box.minX < 30 && $0.box.maxY < 90 })
    }
    @Test func fastRefusesUnsupportedLanguage() async {
        var o = ReadOptions(); o.languages = [Locale.Language(identifier: "ja-JP")]
        await #expect(throws: ReadError.unsupportedLanguage) { try await reader.lines(in: page(para), mode: .fast, options: o) }
    }
    @Test(.timeLimit(.minutes(3))) func readsDensePicture() async throws {
        let want = (0..<100).flatMap { i in (0..<3).map { "Row \(i) part \($0) the quick brown fox jumps over 1234 lazy dogs" } }, f = NSFont.systemFont(ofSize: 22)
        let im = picture(5120, 2880, want.enumerated().map { ($1, CGFloat(300 + ($0 % 3) * 1560), CGFloat(30 + ($0 / 3) * 28), f, 0) })
        var times: [Duration] = []
        for _ in 0..<10 {
            let t = ContinuousClock.now, got = try await reader.lines(in: im, mode: .accurate, options: ReadOptions()); times.append(ContinuousClock.now - t)
            #expect(got.count == 300); #expect(Set(got.map(\.text)) == Set(want))
        }
        print("⏱ dense 5K: slowest \(times.max()!)"); #expect(times.max()! < .seconds(5))
    }
}
