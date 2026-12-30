import Foundation
import Testing
@testable import LanternDisplay

private let bedtime = ChannelGain(red: 1, green: 0.577, blue: 0.228)

@Suite struct GainFloorTests {
    @Test(arguments: [Double.nan, .infinity, -.infinity])
    func rejectsValuesThatAreNotNumbers(_ bad: Double) {
        #expect(ChannelGain(red: bad, green: 1, blue: 1).safe == nil)
        #expect(ChannelGain(red: 1, green: bad, blue: 1).safe == nil)
        #expect(ChannelGain(red: 1, green: 1, blue: bad).safe == nil)
    }

    @Test func leavesReadableGainsAlone() {
        #expect(bedtime.safe == bedtime)
        #expect(ChannelGain(red: 0.15, green: 0, blue: 0).safe == ChannelGain(red: 0.15, green: 0, blue: 0))
        #expect(ChannelGain(red: 9, green: -4, blue: 0.5).safe == ChannelGain(red: 1, green: 0, blue: 0.5))
    }

    @Test(arguments: [0, -1, 1e-320, 0.001, 0.1])
    func neverGoesBelowTheFloor(_ level: Double) throws {
        let gain = try #require(ChannelGain(red: level, green: level / 2, blue: 0).safe)
        #expect(max(gain.red, gain.green, gain.blue) == 0.15)
    }

    @Test func keepsHueWhenRaisingADarkGain() throws {
        let gain = try #require(ChannelGain(red: 0.1, green: 0.05, blue: 0.02).safe)
        #expect(abs(gain.green / gain.red - 0.5) < 1e-9)
        #expect(abs(gain.blue / gain.red - 0.2) < 1e-9)
    }
}

@Suite struct ColorTableTests {
    let linear = ColorTable.linear(count: 1024)

    @Test func linearRampRunsFromZeroToOne() {
        #expect(linear.red.first == 0 && linear.red.last == 1 && linear.red.count == 1024)
        #expect(ColorTable.linear(count: 0).isWellFormed)
    }

    @Test func gainScalesEachChannel() {
        let table = linear.applying(bedtime)
        #expect(table.red == linear.red)
        #expect(abs(table.green[1023] - 0.577) < 1e-6)
        #expect(abs(table.blue[512] - linear.blue[512] * 0.228) < 1e-6)
    }

    @Test func acceptsNormalAndCalibratedBaselines() {
        #expect(linear.isPlausibleBaseline)
        #expect(linear.applying(ChannelGain(red: 1, green: 0.97, blue: 0.92)).isPlausibleBaseline)
        let curved = linear.red.map { powf($0, 1.2) }
        #expect(ColorTable(red: curved, green: curved, blue: curved).isPlausibleBaseline)
    }

    @Test(arguments: [
        ChannelGain(red: 0, green: 0, blue: 0), ChannelGain(red: 0.02, green: 0.02, blue: 0.02),
        ChannelGain(red: 0.5, green: 0.5, blue: 0.5), ChannelGain(red: 1, green: 0.855, blue: 0.685), bedtime,
    ])
    func refusesFadedOrTintedBaselines(_ gain: ChannelGain) {
        #expect(!linear.applying(gain).isPlausibleBaseline)
    }

    @Test func refusesBrokenBaselines() {
        #expect(!ColorTable(red: [], green: [], blue: []).isPlausibleBaseline)
        #expect(!ColorTable(red: [0, 1], green: [0, 1], blue: [0]).isPlausibleBaseline)
        #expect(!ColorTable(red: [0, .nan, 1], green: [0, 0.5, 1], blue: [0, 0.5, 1]).isPlausibleBaseline)
        #expect(!ColorTable(red: [1, 0], green: [1, 0], blue: [1, 0]).isPlausibleBaseline)
    }

    @Test func spotsABlackTable() {
        #expect(linear.applying(ChannelGain(red: 0, green: 0, blue: 0)).isBlack)
        #expect(ColorTable(red: [], green: [], blue: []).isBlack)
        #expect(!linear.applying(ChannelGain(red: 0.15, green: 0, blue: 0)).isBlack)
    }

    @Test func readBackIgnoresRoundingAndLength() {
        func rounded(_ values: [Float]) -> [Float] { values.map { ($0 * 255).rounded() / 255 } }
        let table = linear.applying(bedtime)
        #expect(table.matches(ColorTable(red: rounded(table.red), green: rounded(table.green), blue: rounded(table.blue))))
        #expect(ColorTable.linear(count: 256).applying(bedtime).matches(table))
        #expect(!linear.matches(table))
        #expect(!table.matches(ColorTable(red: [], green: [], blue: [])))
    }
}

@Suite struct OverlayTintTests {
    private func multiplied(_ tint: OverlayTint, _ level: Double) -> [Double] {
        channels(tint.color).map { level * (1 - tint.opacity + tint.opacity * $0) }
    }
    private func paintedOver(_ tint: OverlayTint, _ level: Double) -> [Double] {
        channels(tint.color).map { level * (1 - tint.opacity) + tint.opacity * $0 }
    }
    private func channels(_ gain: ChannelGain) -> [Double] { [gain.red, gain.green, gain.blue] }
    private func luminance(_ rgb: [Double]) -> Double {
        zip([0.2126, 0.7152, 0.0722], rgb).reduce(0) { $0 + $1.0 * pow($1.1, 2.2) }
    }

    @Test func identityIsInvisible() { #expect(OverlayTint(.identity).opacity == 0) }

    @Test func matchesTheColourTableWithinItsRange() {
        let gain = ChannelGain(red: 1, green: 0.855, blue: 0.685)
        for (shown, wanted) in zip(multiplied(OverlayTint(gain), 1), channels(gain)) {
            #expect(abs(shown - wanted) < 1e-9)
        }
    }

    /// Black text on white must keep a 3:1 contrast even if macOS ignores the multiply.
    @Test func staysReadableForEveryGainIfMultiplyIsIgnored() {
        let levels = stride(from: 0.0, through: 1, by: 0.125)
        for red in levels { for green in levels { for blue in levels {
            let tint = OverlayTint(ChannelGain(red: red, green: green, blue: blue))
            #expect(tint.opacity <= OverlayTint.maximumOpacity)
            #expect(channels(tint.color).allSatisfy { (0...1).contains($0) })
            let contrast = (luminance(paintedOver(tint, 1)) + 0.05) / (luminance(paintedOver(tint, 0)) + 0.05)
            #expect(contrast >= 3, "\(red) \(green) \(blue)")
        } } }
    }
}
