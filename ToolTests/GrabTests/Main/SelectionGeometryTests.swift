import CoreGraphics
import Testing
@testable import Grab

@Suite struct SelectionGeometryTests {
    private func pixels(_ r: CGRect, points: CGSize, pixels: CGSize) -> CGRect? {
        SelectionGeometry.pixelRect(Selection(displayID: 1, rect: r), displayPoints: points, imagePixels: pixels)
    }
    @Test func retinaDisplay() {
        #expect(pixels(CGRect(x: 10, y: 10, width: 100, height: 50), points: CGSize(width: 1440, height: 900), pixels: CGSize(width: 2880, height: 1800))
                == CGRect(x: 20, y: 20, width: 200, height: 100))
    }
    @Test func standardDisplay() {
        let r = CGRect(x: 10, y: 10, width: 100, height: 50), s = CGSize(width: 1920, height: 1080)
        #expect(pixels(r, points: s, pixels: s) == r)
    }
    @Test func scaledDisplay() {
        #expect(pixels(CGRect(x: 0, y: 0, width: 1512, height: 982), points: CGSize(width: 1512, height: 982), pixels: CGSize(width: 3024, height: 1964))
                == CGRect(x: 0, y: 0, width: 3024, height: 1964))
    }
    @Test func partPixelsAreIncluded() {
        #expect(pixels(CGRect(x: 10.3, y: 10.3, width: 5, height: 5), points: CGSize(width: 100, height: 100), pixels: CGSize(width: 100, height: 100))
                == CGRect(x: 10, y: 10, width: 6, height: 6))
    }
    @Test func clipsPastTheEdge() {
        #expect(pixels(CGRect(x: 90, y: 90, width: 50, height: 50), points: CGSize(width: 100, height: 100), pixels: CGSize(width: 200, height: 200))
                == CGRect(x: 180, y: 180, width: 20, height: 20))
    }
    @Test func emptyGivesNothing() {
        #expect(pixels(.zero, points: CGSize(width: 100, height: 100), pixels: CGSize(width: 100, height: 100)) == nil)
        #expect(pixels(CGRect(x: 200, y: 0, width: 9, height: 9), points: CGSize(width: 100, height: 100), pixels: CGSize(width: 100, height: 100)) == nil)
    }
}
