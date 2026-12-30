import CoreGraphics
import Testing
@testable import OblongCore

struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

@MainActor
final class StressWindow: ManagedWindow {
    let id: UInt32
    var actual: CGRect
    /// Reads left before the window stops answering, or nil for never.
    var readsLeft: Int?
    var isResizable = true, isSheet = false, isSystemDialog = false, isFullScreen = false
    var minimum = CGSize.zero, maximum = CGSize(width: 1e6, height: 1e6), step: CGFloat = 1
    var refusesMove = false, refusesSize = false
    var asked: [CGRect] = []
    init(_ id: UInt32, _ frame: CGRect) { self.id = id; actual = frame }

    var frame: CGRect? {
        if let n = readsLeft { if n == 0 { return nil }; readsLeft = n - 1 }
        return actual
    }
    func setFrame(_ new: CGRect) {
        asked.append(new)
        if !refusesMove { actual.origin = new.origin }
        setSize(new.size)
    }
    func setSize(_ size: CGSize) {
        guard isResizable, !refusesSize else { return }
        actual.size.width = min(maximum.width, max(minimum.width, (size.width / step).rounded(.down) * step))
        actual.size.height = min(maximum.height, max(minimum.height, (size.height / step).rounded(.down) * step))
    }
    func raise() {}
}

@MainActor
final class StressSystem: WindowSystem {
    var displays: [Display]
    var window: StressWindow?
    init(_ displays: [Display], _ window: StressWindow? = nil) { self.displays = displays; self.window = window }
    func focusedWindow() -> ManagedWindow? { window }
    func moveCursor(to point: CGPoint) {}
    func openWindows() -> Set<UInt32> { Set([window?.id].compactMap(\.self)) }
}

func display(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, bar: CGFloat = 30, dock: CGFloat = 0) -> Display {
    Display(frame: CGRect(x: x, y: y, width: w, height: h), usable: CGRect(x: x, y: y + dock, width: w, height: h - bar - dock))
}

@MainActor
struct StressTests {
    static let setups: [[Display]] = [
        [display(0, 0, 1512, 982)],
        [display(0, 0, 1512, 982, dock: 70), display(-1920, -98, 1920, 1080)],
        [display(0, 0, 1512, 982), display(-200, 982, 1920, 1080), display(-300, -1440, 2560, 1440)],
        [display(0, 0, 1366, 767), display(1366, -400, 1080, 1920), display(2446, 0, 3440, 1440, dock: 55)],
        [display(0, 0, 640, 480), display(-1080, -900, 1080, 1920)],
        [display(0, 0, 1512, 982), display(1512, 0, 1003, 1003), display(-1512, 0, 1512, 982), display(0, 982, 800, 600), display(0, -1200, 1201, 1200)],
    ]

    struct Tally {
        var counts: [String: Int] = [:], first: [String: String] = [:]
        mutating func add(_ kind: String, _ detail: @autoclosure () -> String) {
            if counts[kind, default: 0] == 0 { first[kind] = detail() }
            counts[kind, default: 0] += 1
        }
        func dump(_ name: String) { for (k, n) in counts.sorted(by: { $0.value > $1.value }) { print("[\(name)] \(k): \(n)  e.g. \(first[k]!)") } }
    }
    static func sane(_ r: CGRect) -> Bool {
        [r.origin.x, r.origin.y, r.size.width, r.size.height].allSatisfy { $0.isFinite } && r.size.width > 0 && r.size.height > 0
    }

    /// Long random sequences over changing displays and awkward windows.
    @Test func randomSequences() {
        var rng = SeededRandom(state: 42), tally = Tally(), steps = 0
        for run in 0..<3000 {
            let all = Self.setups[run % Self.setups.count]
            let system = StressSystem(all), gap = CGFloat([0, 1, 5, 10, 25, 50, 100].randomElement(using: &rng)!)
            let mode = RepeatMode.allCases.randomElement(using: &rng)!
            let engine = Engine(system: system, planner: Planner(repeatMode: mode, gap: gap))
            func randomFrame() -> CGRect {
                let d = all.randomElement(using: &rng)!.frame.flipped(primaryHeight: all[0].frame.height)
                return CGRect(x: d.minX + .random(in: -50...400, using: &rng).rounded(), y: d.minY + .random(in: 30...300, using: &rng).rounded(),
                              width: .random(in: 100...1600, using: &rng).rounded(), height: .random(in: 80...1000, using: &rng).rounded())
            }
            let windows = (1...3).map { StressWindow(UInt32($0), randomFrame()) }
            for w in windows {
                switch Int.random(in: 0..<9, using: &rng) {
                case 0: w.minimum = CGSize(width: 900, height: 600); w.setSize(w.actual.size)
                case 1: w.maximum = CGSize(width: 500, height: 400); w.setSize(w.actual.size)
                case 2: w.isResizable = false
                case 3: w.step = 13; w.setSize(w.actual.size)
                case 4: w.refusesSize = true
                case 5: w.refusesMove = true
                case 6: w.isSystemDialog = true
                default: break
                }
            }
            // What Restore should return to: the frame before the first action since the last move by hand.
            var expected: [UInt32: CGRect] = [:], placed: [UInt32: CGRect] = [:]
            var log: [String] = []
            for _ in 0..<30 {
                steps += 1
                let w = windows.randomElement(using: &rng)!
                system.window = w
                switch Int.random(in: 0..<20, using: &rng) {
                case 0: system.displays = Array(all.prefix(Int.random(in: 0...all.count, using: &rng)))
                case 1: system.displays = all
                case 2, 3:
                    let old = w.actual
                    w.actual.origin.x += 80
                    engine.dragBegan(w, from: old, restoringSize: Bool.random(using: &rng))
                    if placed[w.id] == nil || !placed[w.id]!.isClose(to: old) { expected[w.id] = old }
                    placed[w.id] = nil
                    if let d = system.displays.randomElement(using: &rng) {
                        let p = CGPoint(x: Bool.random(using: &rng) ? d.frame.minX : .random(in: d.frame.minX...d.frame.maxX, using: &rng),
                                        y: Bool.random(using: &rng) ? d.frame.minY : .random(in: d.frame.minY...d.frame.maxY, using: &rng))
                        if let t = SnapZones.target(at: p, among: system.displays, previous: nil) {
                            let preview = engine.preview(t.action, window: old, on: t.display)
                            w.asked = []
                            let before = w.actual
                            engine.perform(t.action, on: (w, t.display))
                            placed[w.id] = w.actual
                            log.append("\(w.id) drop \(t.action) from \(old)")
                            if w.isResizable, !w.isSystemDialog, let primary = system.displays.first, let preview,
                               preview.flipped(primaryHeight: primary.frame.height) != (w.asked.first ?? before) {
                                tally.add("drop differs from preview", "\(preview) \(w.asked) \(log)")
                            }
                        }
                    }
                case 4: w.actual = randomFrame(); w.setSize(w.actual.size); log.append("\(w.id) hand \(w.actual)")
                case 5:
                    w.readsLeft = Int.random(in: 0...3, using: &rng)
                    let a = Action.allCases.randomElement(using: &rng)!
                    let before = w.actual
                    let outcome = engine.perform(a)
                    w.readsLeft = nil
                    if outcome == .rejected || a == .restore { if a == .restore, outcome != .rejected { placed[w.id] = nil } else { expected[w.id] = nil } } else {
                        if placed[w.id] == nil || !placed[w.id]!.isClose(to: before) { expected[w.id] = before }
                        // Its last frame is unknown, so move it by hand to start again.
                        placed[w.id] = nil; expected[w.id] = nil; w.actual.origin.x += 137.25
                    }
                case 6, 7:
                    let outcome = engine.perform(.restore)
                    placed[w.id] = nil
                    log.append("\(w.id) restore")
                    if outcome == .moved, let e = expected[w.id], system.displays.count == all.count,
                       w.isResizable, !w.refusesSize, !w.refusesMove, !w.actual.isClose(to: e) {
                        tally.add("restore wrong", "\(w.id) got \(w.actual) want \(e) gap \(gap) mode \(mode) log \(log.filter { $0.hasPrefix("\(w.id) ") }.suffix(8))")
                    }
                default:
                    let a = Action.allCases.filter { $0 != .restore }.randomElement(using: &rng)!
                    let before = w.actual
                    w.asked = []
                    let outcome = engine.perform(a)
                    log.append("\(w.id) \(a) \(before)")
                    if placed[w.id] == nil || !placed[w.id]!.isClose(to: before), !system.displays.isEmpty { expected[w.id] = before }
                    guard outcome != .rejected else { continue }
                    placed[w.id] = w.actual
                    guard outcome == .moved, let primary = system.displays.first else { continue }
                    let detail = "\(a) mode \(mode) gap \(gap) from \(before) to \(w.actual) asked \(w.asked) displays \(system.displays.map(\.usable)) log \(log.suffix(4))"
                    let kind = !w.isResizable ? "fixed" : w.refusesSize ? "refusesSize" : w.isSystemDialog ? "dialog" : w.minimum.width > 0 ? "minimum" : w.step > 1 ? "step" : "normal"
                    if !w.asked.allSatisfy(Self.sane) { tally.add("bad frame asked", detail) }
                    if !w.refusesMove, let d = system.displays.containing(w.actual.flipped(primaryHeight: primary.frame.height)) {
                        let u = d.usable.flipped(primaryHeight: primary.frame.height), r = w.actual
                        if r.minY < u.minY || r.minY > u.maxY - 20 { tally.add("title bar unreachable (\(kind))", detail) }
                        let fits = r.width <= u.width && r.height <= u.height
                        if fits, r.minX < u.minX || r.maxX > u.maxX || r.maxY > u.maxY { tally.add("hangs off though it fits, by \(max(u.minX - r.minX, r.maxX - u.maxX, r.maxY - u.maxY) <= gap ? "at most" : "more than") the gap (\(kind))", detail) }
                    } else if !w.refusesMove { tally.add("off every display (\(kind))", detail) }
                    if kind == "dialog" || kind == "fixed", w.actual == before, let g = a.region(portrait: system.displays.count > 0 && false), system.displays.count == 1, !u(system, g, gap).insetBy(dx: -1, dy: -1).contains(w.actual), u(system, g, gap).width >= w.actual.width, u(system, g, gap).height >= w.actual.height {
                        tally.add("not placed", detail)
                    }
                }
            }
        }
        #expect(steps == 90_000)
        for kind in ["bad frame asked", "drop differs from preview"] {
            #expect(tally.counts[kind] == nil, "\(tally.first[kind] ?? "")")
        }
    }
    private func u(_ s: StressSystem, _ g: Region, _ gap: CGFloat) -> CGRect { g.frame(in: s.displays[0].usable, gap: gap).flipped(primaryHeight: s.displays[0].frame.height) }

    /// Regions that touch are exactly one gap apart, and never overlap, on any size of display.
    @Test func neighboursShareOneGap() {
        var rng = SeededRandom(state: 9)
        let rows: [[Action]] = [[.leftHalf, .rightHalf], [.firstThird, .centerThird, .lastThird], [.firstTwoThirds, .lastThird], [.firstThird, .lastTwoThirds],
                                [.firstFourth, .secondFourth, .thirdFourth, .lastFourth], [.firstThreeFourths, .lastFourth], [.firstFourth, .lastThreeFourths],
                                [.topLeftSixth, .topCenterSixth, .topRightSixth], [.bottomLeftSixth, .bottomCenterSixth, .bottomRightSixth]]
        for _ in 0..<20000 {
            let area = CGRect(x: CGFloat(Int.random(in: -3000...3000, using: &rng)), y: CGFloat(Int.random(in: -3000...3000, using: &rng)),
                              width: CGFloat(Int.random(in: 900...5000, using: &rng)), height: CGFloat(Int.random(in: 400...890, using: &rng)))
            let gap = CGFloat(Int.random(in: 0...50, using: &rng))
            for row in rows {
                let frames = row.map { $0.region(portrait: false)!.frame(in: area, gap: gap) }
                #expect(frames.first!.minX == area.minX + gap && frames.last!.maxX == area.maxX - gap)
                for (a, b) in zip(frames, frames.dropFirst()) { #expect(b.minX - a.maxX == gap) }
            }
        }
    }

    @Test func todoLayouts() {
        var rng = SeededRandom(state: 13), tally = Tally()
        for _ in 0..<50000 {
            let area = display(0, 0, CGFloat(Int.random(in: 640...3000, using: &rng)), 900).usable
            let gap = CGFloat(Int.random(in: 0...100, using: &rng)), width = CGFloat(Int.random(in: 100...2000, using: &rng))
            let usable = TodoLayout.usable(area, sidebarWidth: width), bar = TodoLayout.sidebar(in: area, width: width, gap: gap)
            if !Self.sane(bar) { tally.add("sidebar", "\(bar) gap \(gap) width \(width)") }
            if bar.minX < area.minX { tally.add("sidebar off left", "\(bar) \(area) width \(width)") }
            let w = CGRect(x: CGFloat(Int.random(in: -300...2000, using: &rng)), y: 100, width: CGFloat(Int.random(in: 100...2500, using: &rng)), height: 300)
            if let c = TodoLayout.cleared(w, from: usable, gap: gap) {
                if !Self.sane(c) { tally.add("cleared", "\(c) from \(w) usable \(usable) gap \(gap)") }
                else if c.maxX > usable.maxX { tally.add("not cleared", "\(c) from \(w) usable \(usable) gap \(gap)") }
                else if c.width < 80, w.width >= 100 { tally.add("cleared to a sliver", "\(c) from \(w) usable \(usable) gap \(gap)") }
                if Self.sane(c), let again = TodoLayout.cleared(c, from: usable, gap: gap), again != c { tally.add("not idempotent", "\(c) \(again)") }
            }
            for a in [Action.leftHalf, .maximize, .firstThird] {
                if let p = Planner(repeatMode: .nothing, gap: gap).plan(a, window: w, on: Display(frame: area, usable: usable), among: [], previous: nil), !Self.sane(p.frame) {
                    tally.add("place beside sidebar \(a)", "\(p.frame) usable \(usable) gap \(gap)")
                }
            }
        }
        #expect(tally.counts.filter { ["sidebar", "sidebar off left", "cleared", "not cleared"].contains($0.key) || $0.key.hasPrefix("place") }.isEmpty, "\(tally.first)")
    }
}
