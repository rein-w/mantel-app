import AppKit
import FamilyKit
import MantelCore
import Observation
import SwiftUI

/// Keeps the Mac awake with one click, or for a set time.
@Observable public final class KettleTool: Tool {
    public let id = ToolID.kettle
    @ObservationIgnored public var onFailure: (String) -> Void = { _ in }
    private(set) var kettle: Kettle?
    @ObservationIgnored private let host: ToolHost
    @ObservationIgnored private let mac: Mac
    @ObservationIgnored private let clock: Time

    public convenience init(host: ToolHost) { self.init(host: host, mac: host.isPretend ? .pretend : .real, clock: Time()) }
    init(host: ToolHost, mac: Mac, clock: Time) {
        self.host = host
        self.mac = mac
        self.clock = clock
    }

    public func start() async throws {
        if kettle == nil { kettle = Kettle(mac: mac, clock: clock, choices: host.choices) }
    }

    public func stop() async {
        kettle?.close()
        kettle = nil
    }

    // MARK: In the panel

    public var status: String {
        guard let kettle else { return "Off" }
        guard kettle.isOn else { return kettle.note.map(KettleWords.short) ?? KettleWords.job }
        if let end = kettle.end { return KettleWords(date: kettle.date).until(end, inRow: true) }
        return kettle.isOnBattery ? KettleWords.endlessOnBattery : KettleWords.endless
    }

    public var extra: ToolButton? {
        guard let kettle else { return nil }
        // Always without an end time, whatever was chosen on the page before, so one click does the same thing every time.
        return ToolButton(KettleWords.job, isOn: kettle.isOn) { if kettle.isOn { kettle.stop() } else { kettle.start(nil) } }
    }

    public var controls: AnyView? { kettle.map { AnyView(KettlePage(kettle: $0)) } }
    public var pages: [ToolPage] { kettle == nil ? [] : [ToolPage("Kettle") { KettleSettings() }] }
    public var shortcutSummary: String? { kettle == nil ? nil : "K in Mantel’s list" }
    public func open() { host.openPanel() }

    public var menuBarSign: MenuBarSign? {
        guard let kettle, kettle.isOn else { return nil }
        return MenuBarSign(spoken: kettle.end.map { KettleWords(date: kettle.date).until($0) } ?? status, width: 17) {
            let handle = NSBezierPath()
            handle.appendArc(withCenter: NSPoint(x: 6.5, y: 9.3), radius: 4.4, startAngle: 12, endAngle: 168)
            handle.lineWidth = 1.4
            handle.stroke()
            let pot = NSBezierPath()
            pot.move(to: NSPoint(x: 1.6, y: 3.6))
            pot.curve(to: NSPoint(x: 6.5, y: 10), controlPoint1: NSPoint(x: 1.6, y: 7.6), controlPoint2: NSPoint(x: 3.4, y: 10))
            pot.curve(to: NSPoint(x: 11.4, y: 3.6), controlPoint1: NSPoint(x: 9.6, y: 10), controlPoint2: NSPoint(x: 11.4, y: 7.6))
            pot.close()
            pot.fill()
            let spout = NSBezierPath()
            spout.move(to: NSPoint(x: 10.3, y: 5.2))
            spout.curve(to: NSPoint(x: 15.6, y: 9), controlPoint1: NSPoint(x: 13.2, y: 5.4), controlPoint2: NSPoint(x: 13.2, y: 8))
            spout.lineWidth = 2
            spout.lineCapStyle = .round
            spout.stroke()
            NSBezierPath(roundedRect: NSRect(x: 0.8, y: 1, width: 11.4, height: 1.8), xRadius: 0.9, yRadius: 0.9).fill()
        }
    }
}
