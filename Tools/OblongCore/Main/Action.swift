/// Everything Oblong can do to a window, in menu order. Raw values are saved in the settings file.
public enum Action: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable, Identifiable {
    case leftHalf, rightHalf, centerHalf, topHalf, bottomHalf
    case topLeft, topRight, bottomLeft, bottomRight
    case firstThird, centerThird, lastThird, firstTwoThirds, lastTwoThirds
    case maximize, almostMaximize, maximizeHeight, smaller, larger, center, restore
    case nextDisplay, previousDisplay
    case moveLeft, moveRight, moveUp, moveDown
    case firstFourth, secondFourth, thirdFourth, lastFourth, firstThreeFourths, lastThreeFourths
    case topLeftSixth, topCenterSixth, topRightSixth, bottomLeftSixth, bottomCenterSixth, bottomRightSixth

    public var id: Self { self }

    public enum Group: String, CaseIterable, Sendable {
        case halves, corners, thirds, sizing, displays
        case edges = "Move to Edge", fourths = "Fourths", sixths = "Sixths"

        public var actions: [Action] { Action.allCases.filter { $0.group == self } }
    }

    public var group: Group {
        switch self {
        case .leftHalf, .rightHalf, .centerHalf, .topHalf, .bottomHalf: .halves
        case .topLeft, .topRight, .bottomLeft, .bottomRight: .corners
        case .firstThird, .centerThird, .lastThird, .firstTwoThirds, .lastTwoThirds: .thirds
        case .maximize, .almostMaximize, .maximizeHeight, .smaller, .larger, .center, .restore: .sizing
        case .nextDisplay, .previousDisplay: .displays
        case .moveLeft, .moveRight, .moveUp, .moveDown: .edges
        case .firstFourth, .secondFourth, .thirdFourth, .lastFourth, .firstThreeFourths, .lastThreeFourths: .fourths
        case .topLeftSixth, .topCenterSixth, .topRightSixth, .bottomLeftSixth, .bottomCenterSixth, .bottomRightSixth: .sixths
        }
    }

    public var title: String {
        switch self {
        case .smaller: "Make Smaller"
        case .larger: "Make Larger"
        default:
            // "firstTwoThirds" becomes "First Two Thirds".
            rawValue.reduce(into: "") { $0 += $1.isUppercase ? " \($1)" : ($0.isEmpty ? $1.uppercased() : String($1)) }
        }
    }

    /// False for actions that only move a window.
    public var resizes: Bool {
        switch self {
        case .center, .nextDisplay, .previousDisplay, .moveLeft, .moveRight, .moveUp, .moveDown: false
        default: true
        }
    }
}
