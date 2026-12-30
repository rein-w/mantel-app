import CoreGraphics
import Testing
@testable import GrabCore

@Suite struct TilePlanTests {
    private func line(_ t: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat) -> TextLine {
        TextLine(text: t, box: CGRect(x: x, y: y, width: w, height: 30), confidence: 1)
    }
    let left = CGRect(x: 0, y: 0, width: 1700, height: 1000), right = CGRect(x: 1580, y: 0, width: 1700, height: 1000)
    let size = CGSize(width: 3280, height: 1000)

    @Test func smallPictureIsOneTile() {
        #expect(TilePlan.tiles(for: CGSize(width: 1600, height: 600)) == [CGRect(x: 0, y: 0, width: 1600, height: 600)])
    }
    @Test(arguments: [CGSize(width: 5120, height: 2880), CGSize(width: 1701, height: 1001), CGSize(width: 3024, height: 1964)])
    func tilesCoverPicture(_ s: CGSize) {
        let t = TilePlan.tiles(for: s)
        #expect(t.allSatisfy { $0.width <= 1700 && $0.height <= 1000 && CGRect(origin: .zero, size: s).contains($0) })
        for (lo, hi, end) in [(\CGRect.minX, \CGRect.maxX, s.width), (\CGRect.minY, \CGRect.maxY, s.height)] {
            let spans = Set(t.map { [$0[keyPath: lo], $0[keyPath: hi]] }).sorted { $0[0] < $1[0] }
            #expect(spans.first![0] == 0 && spans.last![1] == end)
            #expect(zip(spans, spans.dropFirst()).allSatisfy { $0[1] - $1[0] >= 120 })
        }
    }
    @Test func dropsRepeatedLine() {
        let m = TilePlan.merge([(left, [line("Hello there", 1590, 100, 90)]), (right, [line("Hello there", 10, 100, 90)])], imageSize: size)
        #expect(m.map(\.text) == ["Hello there"])
    }
    @Test func joinsSplitLine() {
        let m = TilePlan.merge([(left, [line("The quick brown fo", 1400, 100, 300)]), (right, [line("rown fox jumps", 20, 100, 260)])], imageSize: size)
        #expect(m.map(\.text) == ["The quick brown fox jumps"])
        #expect(m.first?.box == CGRect(x: 1400, y: 100, width: 460, height: 30))
    }
    @Test func keepsSeparateNeighbours() {
        let m = TilePlan.merge([(left, [line("Left", 100, 100, 80)]), (right, [line("Right", 400, 100, 90)])], imageSize: size)
        #expect(Set(m.map(\.text)) == ["Left", "Right"])
    }
    @Test func dropsHalfLineAtTileEdge() {
        let top = CGRect(x: 0, y: 0, width: 1000, height: 1000), low = CGRect(x: 0, y: 880, width: 1000, height: 1000)
        var cut = line("H4lf c0t", 50, 985, 200); cut.box.size.height = 15
        let m = TilePlan.merge([(top, [cut]), (low, [line("Half cut", 50, 105, 200)])], imageSize: CGSize(width: 1000, height: 1880))
        #expect(m.map(\.text) == ["Half cut"])
    }
}
