import Foundation

public struct Place: Codable, Hashable, Sendable, Identifiable {
    public var name: String
    public var latitude: Double
    public var longitude: Double
    public var id: String { "\(name) \(latitude) \(longitude)" }

    public init(name: String, latitude: Double, longitude: Double) {
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
    }

    /// The main city of every time zone, from the list that ships with macOS. No network or permission.
    public static let all: [(zone: String, place: Place)] = {
        let text = (try? String(contentsOfFile: "/usr/share/zoneinfo/zone.tab", encoding: .utf8)) ?? ""
        return parse(zoneTable: text).sorted { $0.place.name < $1.place.name }
    }()

    /// The city for a time zone, or a rough guess from its clock offset.
    public static func matching(_ zone: TimeZone) -> Place {
        all.first { $0.zone == zone.identifier }?.place
            ?? Place(name: zone.identifier, latitude: 0, longitude: Double(zone.secondsFromGMT()) / 240)
    }

    static func parse(zoneTable: String) -> [(zone: String, place: Place)] {
        zoneTable.split(separator: "\n").compactMap { line in
            guard !line.hasPrefix("#") else { return nil }
            let parts = line.split(separator: "\t")
            guard parts.count >= 3, let split = parts[1].dropFirst().firstIndex(where: { "+-".contains($0) }),
                  let latitude = degrees(parts[1][..<split], wholeDigits: 2),
                  let longitude = degrees(parts[1][split...], wholeDigits: 3) else { return nil }
            let zone = String(parts[2])
            let city = zone.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? zone
            return (zone, Place(name: city, latitude: latitude, longitude: longitude))
        }
    }

    /// Reads "-3352" or "+1511230" as signed degrees, minutes and optional seconds.
    private static func degrees(_ text: Substring, wholeDigits: Int) -> Double? {
        let digits = text.dropFirst()
        guard digits.count >= wholeDigits + 2, let whole = Double(digits.prefix(wholeDigits)),
              let minutes = Double(digits.dropFirst(wholeDigits).prefix(2)) else { return nil }
        let seconds = Double(digits.dropFirst(wholeDigits + 2)) ?? 0
        return (text.first == "-" ? -1 : 1) * (whole + minutes / 60 + seconds / 3600)
    }
}

public enum SunTimes: Equatable, Sendable {
    case normal(rise: Date, set: Date)
    case alwaysUp
    case alwaysDown

    /// Sunrise and sunset for the calendar day holding `day`. Good to a couple of minutes.
    public static func on(_ day: Date, at place: Place, calendar: Calendar) -> SunTimes {
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? day
        func rad(_ d: Double) -> Double { d * .pi / 180 }
        let days = noon.timeIntervalSince1970 / 86400 + 2440587.5 - 2451545.0
        let n = (days + place.longitude / 360).rounded()
        let solarNoon = n - place.longitude / 360
        let anomaly = rad((357.5291 + 0.98560028 * solarNoon).truncatingRemainder(dividingBy: 360))
        let center = 1.9148 * sin(anomaly) + 0.0200 * sin(2 * anomaly) + 0.0003 * sin(3 * anomaly)
        let ecliptic = anomaly + rad(center + 180 + 102.9372)
        let transit = solarNoon + 0.0053 * sin(anomaly) - 0.0069 * sin(2 * ecliptic)
        let declination = asin(sin(ecliptic) * sin(rad(23.44)))
        let latitude = rad(place.latitude)
        let hour = (sin(rad(-0.833)) - sin(latitude) * sin(declination)) / (cos(latitude) * cos(declination))
        if hour < -1 { return .alwaysUp }
        if hour > 1 { return .alwaysDown }
        let half = acos(hour) / (2 * .pi)
        func date(_ j: Double) -> Date { Date(timeIntervalSince1970: (j + 2451545.0 - 2440587.5) * 86400) }
        return .normal(rise: date(transit - half), set: date(transit + half))
    }
}
