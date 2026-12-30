/// The largest channel is never allowed below this, so the screen always stays readable.
let minimumPeakGain = 0.15

extension ChannelGain {
    /// A gain that is safe to show, or nil if any value is NaN or infinite.
    /// Too-dark gains are scaled up, which keeps their hue. All black becomes dim grey.
    var safe: ChannelGain? {
        guard red.isFinite, green.isFinite, blue.isFinite else { return nil }
        func clamp(_ value: Double) -> Double { min(max(value, 0), 1) }
        let gain = ChannelGain(red: clamp(red), green: clamp(green), blue: clamp(blue))
        let peak = max(gain.red, gain.green, gain.blue)
        if peak >= minimumPeakGain { return gain }
        if peak == 0 { return ChannelGain(red: minimumPeakGain, green: minimumPeakGain, blue: minimumPeakGain) }
        // Dividing first keeps the largest channel exactly at the floor, even for tiny inputs.
        return ChannelGain(red: gain.red / peak * minimumPeakGain,
                           green: gain.green / peak * minimumPeakGain,
                           blue: gain.blue / peak * minimumPeakGain)
    }
}

/// A display's colour table: the output level for each input level, per channel, from 0 to 1.
struct ColorTable: Sendable, Equatable {
    var red, green, blue: [Float]

    /// The plain table that changes nothing.
    static func linear(count: Int) -> ColorTable {
        let count = max(count, 2)
        let ramp = (0..<count).map { Float($0) / Float(count - 1) }
        return ColorTable(red: ramp, green: ramp, blue: ramp)
    }

    var channels: [[Float]] { [red, green, blue] }

    var isWellFormed: Bool {
        red.count >= 2 && green.count == red.count && blue.count == red.count
            && channels.allSatisfy { $0.allSatisfy(\.isFinite) }
    }

    /// True for a missing, broken or all-zero table, which would leave the screen black.
    var isBlack: Bool {
        !isWellFormed || channels.allSatisfy { ($0.max() ?? 0) < 0.01 }
    }

    /// Whether this looks like the display's own calibration. False for a table caught part-way through
    /// macOS's fade to black, or one that another app has clearly tinted, dimmed or inverted.
    /// A very mild tint from another app cannot be told apart from calibration.
    var isPlausibleBaseline: Bool {
        guard isWellFormed else { return false }
        let peaks = channels.map { $0.max() ?? 0 }
        guard let highest = peaks.max(), let lowest = peaks.min(),
              highest >= 0.9, highest <= 1.01, lowest >= highest * 0.85 else { return false }
        return channels.allSatisfy { channel in
            zip(channel, channel.dropFirst()).allSatisfy { $1 >= $0 - 0.005 }
        }
    }

    func applying(_ gain: ChannelGain) -> ColorTable {
        ColorTable(red: red.map { $0 * Float(gain.red) },
                   green: green.map { $0 * Float(gain.green) },
                   blue: blue.map { $0 * Float(gain.blue) })
    }

    /// Whether two tables are the same apart from rounding by the display hardware.
    /// The tables may have different lengths.
    func matches(_ other: ColorTable, tolerance: Float = 0.01) -> Bool {
        guard isWellFormed, other.isWellFormed else { return false }
        let steps = 64
        return zip(channels, other.channels).allSatisfy { mine, theirs in
            (0...steps).allSatisfy { step in
                let position = Float(step) / Float(steps)
                return abs(Self.value(in: mine, at: position) - Self.value(in: theirs, at: position)) <= tolerance
            }
        }
    }

    private static func value(in channel: [Float], at position: Float) -> Float {
        let index = position * Float(channel.count - 1)
        let low = Int(index), high = min(low + 1, channel.count - 1)
        return channel[low] + (channel[high] - channel[low]) * (index - Float(low))
    }
}

/// The colour and opacity of the overlay window for a gain.
///
/// Multiplied, a screen level `s` becomes `s * (1 - opacity + opacity * colour)`. If macOS ignores the
/// multiply and paints the window normally, it becomes `s * (1 - opacity) + opacity * colour`. White
/// comes out the same either way, so a lost multiply only lifts the blacks. The opacity cap keeps text
/// readable in that case. The price is that no channel can go below `1 - maximumOpacity`.
struct OverlayTint: Equatable {
    static let maximumOpacity = 0.5
    let color: ChannelGain
    let opacity: Double

    init(_ gain: ChannelGain) {
        let opacity = min(1 - min(gain.red, gain.green, gain.blue), Self.maximumOpacity)
        self.opacity = opacity
        func level(_ gain: Double) -> Double { opacity > 0 ? max(0, 1 - (1 - gain) / opacity) : 1 }
        color = ChannelGain(red: level(gain.red), green: level(gain.green), blue: level(gain.blue))
    }
}
