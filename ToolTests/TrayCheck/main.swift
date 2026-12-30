import AppKit
@testable import Tray

// Uses the tray as a person would, with a pretend pointer in windows nobody sees, and takes pictures.
// scripts/check-tray.sh <folder for pictures>

NSApplication.shared.setActivationPolicy(.prohibited)
Rig.start()
let pictures = URL(filePath: CommandLine.arguments.dropFirst().first ?? NSTemporaryDirectory())
let place = FileManager.default.temporaryDirectory.appending(path: "tray-check-\(UUID().uuidString)")
let files = FileManager.default
/// The groups don't depend on each other, so each can run in a process of its own.
let part = CommandLine.arguments.dropFirst(2).first ?? "12345"
try! files.createDirectory(at: place, withIntermediateDirectories: true)

func made(_ name: String, _ color: NSColor? = nil) -> URL {
    let url = place.appending(path: name)
    if let color {
        let image = NSImage(size: NSSize(width: 300, height: 200), flipped: false) { rect in
            NSGradient(starting: color, ending: .white)!.draw(in: rect, angle: 60)
            NSColor.white.setFill(); NSBezierPath(ovalIn: NSRect(x: 40, y: 50, width: 90, height: 90)).fill()
            return true
        }
        try! NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: url)
    } else { try! Data("Made up.\n".utf8).write(to: url) }
    return url
}

/// A tray with its own folder, on a pretend display.
final class Bench {
    let folder = place.appending(path: "store-\(UUID().uuidString)")
    var store: Store, tray: Tray, mouse: Pointer
    var opened: [Item] = []
    static let screen = NSRect(x: 100, y: 100, width: 1300, height: 800), second = NSRect(x: 1400, y: 100, width: 900, height: 700)
    init() {
        store = Store(folder: folder)
        tray = Tray(store: store)
        mouse = Pointer(window: tray.panel)
        ready()
    }
    private func ready() {
        tray.screens = { [Self.screen, Self.second] }
        tray.isCalm = { false }
        tray.shelf.openItem = { [weak self] in self?.opened.append($0) }
    }
    func restart() {
        tray.panel.orderOut(nil); tray.glow.orderOut(nil)
        store = Store(folder: folder); tray = Tray(store: store); mouse = Pointer(window: tray.panel)
        ready()
    }
    func open(_ things: [any NSPasteboardWriting], at point: NSPoint = NSPoint(x: 600, y: 500)) {
        tray.open(beside: point)
        settle(0.45)
        drop(things)
    }
    @discardableResult func drop(_ things: [any NSPasteboardWriting], wait: Double = 0.75) -> NSDragOperation {
        let drag = FakeDrag(window: tray.panel, things)
        drag.move(to: middle)
        let done = drag.drop()
        tray.dragEnded()
        settle(wait)
        return done
    }
    var middle: NSPoint { NSPoint(x: tray.panel.frame.width / 2, y: tray.panel.frame.height / 2) }
    func tile(_ index: Int) -> Tile { tray.shelf.tiles[store.items[index].id]! }
    func film(_ columns: Int, over backdrop: Backdrop = .light) -> Film {
        let film = Film(columns: columns, over: backdrop)
        film.behind = { [unowned self] in
            guard tray.glow.isVisible, let image = HoleView.picture(tray.hole.state, size: tray.glow.frame.size, scale: 2, time: 1.2, isDark: backdrop == .dark, moreContrast: false) else { return [] }
            return [(tray.glow.frame, image)]
        }
        return film
    }
    func area(_ width: CGFloat = 360, _ height: CGFloat = 330) -> NSRect {
        let body = tray.frame
        return NSRect(x: body.midX - width / 2, y: body.maxY + 40 - height, width: width, height: height)
    }
}

// MARK: Shake and names

func shakes(_ points: [CGPoint], every step: TimeInterval) -> Bool {
    var shake = Shake(), found = false
    for (index, point) in points.enumerated() where shake.add(point, at: Double(index) * step) { found = true }
    return found
}
func wave(_ size: CGFloat, strokes: Int) -> [CGPoint] {
    (0...strokes * 6).map { let t = CGFloat($0) / 6, k = t.truncatingRemainder(dividingBy: 2); return CGPoint(x: 500 + size * (k < 1 ? k : 2 - k), y: 300) }
}
let small = NSFont.systemFont(ofSize: 11)
expect(Tile.fitted("Photo 11.png", width: 71, font: small) == "Photo 11.png", "a short name stays whole")
expect(Tile.fitted("Screenshot 2026-12-27 at 10.41.07 am.png", width: 71, font: small) != Tile.fitted("Screenshot 2026-12-27 at 10.42.55 am.png", width: 71, font: small), "screenshots keep the time in their names")
expect(shakes(wave(90, strokes: 5), every: 0.02), "a quick shake opens")
expect(shakes(wave(90, strokes: 5).map { CGPoint(x: $0.y, y: $0.x) }, every: 0.02), "so does an up and down one")
expect(!shakes((0...200).map { CGPoint(x: CGFloat($0) * 8, y: CGFloat($0) * 2) }, every: 0.01), "a straight drag doesn’t")
expect(!shakes(wave(90, strokes: 2), every: 0.02) && !shakes(wave(20, strokes: 12), every: 0.02) && !shakes(wave(200, strokes: 6), every: 0.12), "nor there and back, trembling, or slow searching")

// MARK: Opening, dropping, moving

if part.contains("1") {
    let bench = Bench(), film = bench.film(4), tray = bench.tray, watcher = Watcher { tray }
    var time = 0.0
    watcher.handle(.leftMouseDown, at: NSPoint(x: 500, y: 300), time: time, count: 1)
    for point in wave(90, strokes: 5) { time += 0.02; watcher.handle(.leftMouseDragged, at: point, time: time, count: 1) }
    expect(!tray.isOpen, "shaking a window or a text selection does nothing")
    watcher.handle(.leftMouseUp, at: .zero, time: time, count: 1)
    watcher.handle(.leftMouseDown, at: NSPoint(x: 500, y: 300), time: time, count: 1)
    for point in wave(90, strokes: 5) { time += 0.02; watcher.handle(.leftMouseDragged, at: point, time: time, count: 2) }
    expect(tray.isOpen, "shaking a dragged file opens it")
    film.region = bench.area()
    settle(0.06); film.shoot("Opening", tray.panel)
    settle(0.5); film.shoot("Open and empty", tray.panel)
    expect(tray.shelf.frame.size == NSSize(width: 132, height: 132), "empty, it is a small round hole")
    let first = made("Quote for the kitchen.txt"), drag = FakeDrag(window: tray.panel, [first as NSURL])
    watcher.handle(.leftMouseDragged, at: NSPoint(x: tray.frame.minX - 40, y: tray.frame.midY), time: time + 1, count: 2)
    drag.move(to: NSPoint(x: -40, y: 66)); settle(0.3); film.shoot("A file comes near", tray.panel)
    let near = tray.hole.state.pull
    drag.move(to: NSPoint(x: 40, y: 66)); settle(0.3); film.shoot("Right above it", tray.panel)
    expect(near > 0.2 && tray.hole.state.pull > near, "it reaches for the file, more the closer it is", "\(near) \(tray.hole.state.pull)")
    let top = tray.frame.maxY
    expect(drag.drop() != [], "takes the file")
    watcher.handle(.leftMouseUp, at: .zero, time: time + 2, count: 2)
    settle(0.07); film.shoot("Dropped", tray.panel, capture: .moment)
    settle(0.1); film.shoot("Growing", tray.panel, capture: .moment)
    settle(0.6); film.shoot("One file", tray.panel)
    expect(bench.store.items.count == 1 && tray.isOpen, "and stays open with it")
    expect(abs(tray.frame.maxY - top) < 1, "its top edge doesn’t jump")
    expect(files.fileExists(atPath: first.path), "the original stays where it is")

    let under = bench.tile(0).convert(NSPoint(x: 38, y: 30), to: nil)
    bench.mouse.move(to: under); bench.mouse.move(to: NSPoint(x: under.x + 3, y: under.y)); settle(0.05)
    expect(bench.tile(0).isHovered, "a file that landed under the pointer lights up too")
    bench.mouse.leave()
    bench.drop([made("Costs.csv") as NSURL, made("Bell.png", .systemOrange) as NSURL])
    film.shoot("Three files", tray.panel)
    film.write(to: pictures.appending(path: "1-dropping.png"))

    // The one the tray's owner found.
    let moving = bench.film(4)
    let start = tray.frame.origin
    moving.region = NSRect(x: start.x - 50, y: start.y - 140, width: 500, height: 340)
    bench.mouse.move(to: NSPoint(x: 128, y: tray.frame.height - 10)); moving.shoot("Press the top", tray.panel)
    bench.mouse.down(); bench.mouse.drag(to: NSPoint(x: 268, y: tray.frame.height - 100)); moving.shoot("Moved", tray.panel)
    expect(abs(tray.frame.minX - start.x - 140) < 2 && abs(tray.frame.minY - start.y + 90) < 2, "drags by its top", "\(tray.frame.origin) from \(start)")
    expect(abs(tray.glow.frame.midX - tray.panel.frame.midX) < 1, "its glow comes along")
    bench.mouse.up()
    settle(1.2)
    let between = NSPoint(x: 5, y: tray.frame.height / 2), before = tray.frame.origin
    bench.mouse.move(to: between); bench.mouse.down(); bench.mouse.drag(to: NSPoint(x: between.x - 60, y: between.y + 30)); bench.mouse.up(); settle(0.4)
    expect(abs(tray.frame.minX - before.x + 60) < 2, "drags by the space beside the files", "\(tray.frame.origin) from \(before)")
    bench.mouse.move(to: NSPoint(x: 128, y: tray.frame.height - 10)); bench.mouse.down()
    bench.mouse.drag(to: NSPoint(x: 128, y: -900)); bench.mouse.up(); settle(0.7)
    expect(Bench.screen.contains(tray.frame), "comes back if it’s let go off the screen", "\(tray.frame)")
    bench.mouse.move(to: NSPoint(x: 128, y: tray.frame.height - 10)); bench.mouse.down()
    bench.mouse.drag(to: NSPoint(x: 128 + 900, y: 200)); bench.mouse.up(); settle(0.7)
    expect(Bench.second.contains(tray.frame), "moves to a second display", "\(tray.frame)")
    tray.screens = { [Bench.screen] }
    NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil); settle(0.7)
    expect(Bench.screen.contains(tray.frame), "comes back when that display is unplugged", "\(tray.frame)")
    tray.call(to: NSPoint(x: 300, y: 600)); settle(0.7)
    expect(tray.frame.minX - 300 < 60 && tray.frame.minX > 300, "comes over when shaken for elsewhere", "\(tray.frame)")
    let here = tray.frame
    tray.call(to: NSPoint(x: here.midX, y: here.midY)); settle(0.3)
    expect(tray.frame == here, "but stays put when it’s already there")
    moving.region = nil
    moving.write(to: pictures.appending(path: "2-moving.png"))

}

// MARK: Hover, press, menu, remove

if part.contains("4") {
    let bench = Bench(), tray = bench.tray, touch = bench.film(4, over: .dark)
    bench.open([made("Quote for the kitchen.txt") as NSURL, made("Costs.csv") as NSURL, made("Bell.png", .systemOrange) as NSURL])
    bench.mouse.leave()
    bench.mouse.move(to: bench.tile(0)); settle(0.1); touch.shoot("Pointer over a file", tray.panel)
    expect(bench.tile(0).isHovered && !bench.tile(1).isHovered, "a file lights up under the pointer")
    let stay = tray.frame
    bench.mouse.down(); touch.shoot("Pressed", tray.panel); bench.mouse.up()
    expect(tray.frame == stay && bench.opened.isEmpty, "one click does nothing by surprise")
    bench.mouse.doubleClick(bench.tile(0))
    expect(bench.opened.count == 1, "a double-click opens it")
    bench.mouse.rightClick(bench.tile(1))
    expect(Rig.menu?.items.map(\.title) == ["Open", "Show in Finder", "Copy", "", "Remove"], "a right-click offers the usual things", "\(Rig.menu?.items.map(\.title) ?? [])")
    expect(!bench.tile(1).isPressed, "and lets go of the file afterwards")

    bench.mouse.move(to: bench.tile(2)); bench.mouse.down()
    let from = bench.tile(2)
    bench.mouse.drag(to: NSPoint(x: 330, y: 20)); settle(0.1); touch.shoot("Dragging one out", tray.panel)
    expect(Rig.dragOut?.pieces.count == 1 && from.isLeaving, "dragging a file picks up just that one")
    expect(tray.frame == stay, "and the tray stays where it is")
    if let piece = Rig.dragOut?.pieces.first {
        let there = from.convert(from.picture.frame, to: nil)
        expect(abs(piece.frame.midX - there.midX) < 1 && abs(piece.frame.midY - there.midY) < 1, "its picture lifts from where it was", "\(piece.frame) \(there)")
    }
    Rig.dragOut?.end([]); settle(0.2)
    expect(bench.store.items.count == 3 && !from.isLeaving && !from.isHovered, "stays if it isn’t taken")
    bench.mouse.move(to: bench.tile(2)); bench.mouse.down(); bench.mouse.drag(to: NSPoint(x: 100, y: 100)); bench.mouse.up(); settle(0.2)
    expect(bench.store.items.count == 3, "stays if it’s dropped back on the tray")

    bench.mouse.move(to: bench.tile(0)); bench.mouse.click(NSPoint(x: bench.tile(0).convert(NSPoint(x: 61, y: 11), to: nil).x, y: bench.tile(0).convert(NSPoint(x: 61, y: 11), to: nil).y))
    settle(0.06); touch.shoot("Its cross pressed", tray.panel, capture: .moment)
    settle(0.5); touch.shoot("Gone, the rest close up", tray.panel)
    expect(bench.store.items.count == 2 && bench.store.closed.last?.items.count == 1, "the cross removes that one", "\(bench.store.items.count)")
    bench.store.bringBack(); settle(0.6)
    expect(bench.store.items.count == 3, "and it can come back")

    bench.mouse.click(tray.shelf.all); settle(0.1); touch.shoot("Drag All only clicked", tray.panel)
    expect(tray.shelf.all.subviews.contains { ($0 as? NSTextField)?.stringValue.hasPrefix("Drag from here") == true }, "clicking Drag All says what to do")
    bench.mouse.move(to: tray.shelf.all); bench.mouse.down(); bench.mouse.drag(to: NSPoint(x: 340, y: 10)); settle(0.1); touch.shoot("Dragging all", tray.panel)
    expect(Rig.dragOut?.pieces.count == 3, "Drag All takes all three")
    Rig.dragOut?.end(.copy)
    settle(0.05); touch.shoot("Taken", tray.panel, capture: .moment)
    settle(0.6)
    expect(!tray.isOpen && !tray.panel.isVisible && !tray.glow.isVisible && bench.store.items.isEmpty, "emptied, it closes")
    touch.write(to: pictures.appending(path: "3-touching.png"))
}

// MARK: Things that go wrong

if part.contains("2") {
    let bench = Bench(), film = bench.film(4), tray = bench.tray
    tray.open(beside: NSPoint(x: 600, y: 500)); tray.dragEnded(); settle(1)
    expect(!tray.isOpen && !tray.panel.isVisible, "opened by a shake and not used, it leaves")

    tray.open(beside: NSPoint(x: 600, y: 500)); settle(0.45)
    let nothing = NSPasteboardItem(); nothing.setData(Data(), forType: .fileURL)
    bench.drop([nothing], wait: 0.1); film.shoot("Couldn’t take it", tray.panel)
    expect(tray.shelf.title.stringValue.hasPrefix("Save it") && bench.store.items.isEmpty, "says so when it can’t take something", tray.shelf.title.stringValue)
    settle(0.8)
    let a = made("Screenshot 2026-12-27 at 10.41.07 am.png", .systemBlue), b = made("Screenshot 2026-12-27 at 10.42.55 am.png", .systemGreen), c = made("Notes.txt")
    if !tray.isOpen { tray.open(beside: NSPoint(x: 600, y: 500)); settle(0.4) }
    bench.drop([a as NSURL, b as NSURL, c as NSURL]); settle(0.5); film.shoot("Look-alikes can be told apart", tray.panel)
    bench.drop([a as NSURL], wait: 0.15); film.shoot("The same one again", tray.panel, capture: .moment)
    expect(bench.store.items.count == 3, "the same file isn’t added twice")
    let moved = place.appending(path: "Renamed.txt"); try! files.moveItem(at: c, to: moved)
    bench.tile(2).recheck()
    expect(bench.store.items[2].url?.lastPathComponent == "Renamed.txt" && !bench.tile(2).isMissing, "follows a file that is renamed")
    try! files.removeItem(at: b)
    bench.mouse.leave(); bench.mouse.move(to: bench.tile(1)); settle(0.1); film.shoot("One was deleted", tray.panel)
    expect(bench.tile(1).isMissing && bench.tile(1).toolTip?.hasPrefix("Can’t find") == true, "says a deleted file can’t be found")
    bench.mouse.down(); bench.mouse.drag(to: NSPoint(x: 330, y: 10)); settle(0.1)
    expect(Rig.dragOut == nil && tray.shelf.title.stringValue == "Can’t find this file", "and won’t drag it"); bench.mouse.up()
    bench.mouse.move(to: tray.shelf.all); bench.mouse.down(); bench.mouse.drag(to: NSPoint(x: 340, y: 10)); Rig.dragOut?.end(.copy); settle(0.6)
    expect(bench.store.items.count == 1 && tray.isOpen, "Drag All leaves the missing one behind, in sight")
    film.shoot("Left behind after Drag All", tray.panel)

    // Closing and getting it back, over a restart.
    bench.drop(["Unit 4, the blue door, ring twice" as NSString]); bench.drop([URL(string: "https://www.example.com/page")! as NSURL])
    let picture = NSImage(size: NSSize(width: 40, height: 30), flipped: false) { NSColor.systemPurple.setFill(); $0.fill(); return true }
    bench.drop([picture]); bench.mouse.leave(); settle(0.4); film.shoot("Text, a link and a picture", tray.panel)
    expect(bench.store.items.count == 4, "takes text, links and pictures", "\(bench.store.items.count)")
    bench.restart()
    expect(bench.store.items.count == 4 && bench.store.items[3].url != nil, "everything is still there after a restart")
    bench.tray.open(under: NSPoint(x: 800, y: 890)); settle(0.5)
    expect(bench.tray.frame.midX == 800, "opens under its menu bar icon")
    bench.mouse.click(bench.tray.shelf.cross)
    settle(0.13); film.shoot("Closing", bench.tray.panel, capture: .moment)
    settle(0.08); film.shoot("Falling in", bench.tray.panel, capture: .moment); settle(0.5)
    expect(!bench.tray.panel.isVisible && bench.store.items.isEmpty, "the cross closes it")
    bench.restart(); bench.store.bringBack()
    expect(bench.store.items.count == 4 && bench.store.items[3].url != nil, "and Bring Back returns it all, even after a restart")
    film.write(to: pictures.appending(path: "4-trouble.png"))
}

// MARK: Many, keys, edges, slow files

if part.contains("3") {
    let bench = Bench(), film = bench.film(4, over: .peach), tray = bench.tray
    let colors: [NSColor] = [.systemRed, .systemBlue, .systemGreen, .systemPurple, .systemTeal, .systemYellow]
    bench.open((1...12).map { made("Photo \($0).png", colors[$0 % 6]) as NSURL }, at: NSPoint(x: 1390, y: 104)); settle(0.6)
    film.shoot("Twelve, at the corner of the screen", tray.panel)
    expect(Bench.screen.contains(tray.frame), "stays on the screen as it grows", "\(tray.frame)")
    expect(tray.shelf.ground.frame.height > tray.shelf.scroll.frame.height + 40, "more than three rows scroll")
    tray.shelf.ground.scroll(.zero); settle(0.2); film.shoot("Scrolled to the top, more shows below", tray.panel)
    bench.mouse.move(to: tray.shelf.all); bench.mouse.down(); bench.mouse.drag(to: NSPoint(x: -30, y: 60)); settle(0.1)
    expect(Rig.dragOut?.pieces.count == 12, "Drag All takes the hidden ones too"); Rig.dragOut?.end([])
    settle(0.2)
    func key(_ code: UInt16, _ text: String) { tray.shelf.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: tray.panel.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!) }
    tray.shelf.focusFirst(); key(124, "\u{F703}"); key(125, "\u{F701}")
    expect(tray.shelf.focus == bench.store.items[4].id, "arrows move between files")
    settle(0.2); film.shoot("Chosen with the arrow keys", tray.panel)
    key(51, "\u{7F}"); settle(0.4)
    expect(bench.store.items.count == 11 && tray.shelf.focus == bench.store.items[4].id, "Delete removes the chosen one and picks the next")
    key(36, "\r"); expect(bench.opened.count == 1, "Return opens it")
    key(53, "\u{1B}"); settle(0.5); expect(!tray.panel.isVisible, "Esc closes")

    let slow = Bench()
    slow.tray.open(beside: NSPoint(x: 600, y: 500)); settle(0.4)
    let promise = FakeDrag.promising([(name: "Invoice.pdf", type: "com.adobe.pdf", data: Data("x".utf8)), (name: "Plan.txt", type: "public.plain-text", data: Data("y".utf8))], to: slow.tray.panel)
    promise.move(to: slow.middle); promise.drop(); slow.tray.dragEnded(); settle(1.2)
    expect(slow.store.items.count == 2 && slow.store.items.allSatisfy { $0.url != nil }, "keeps files another app sends, such as mail attachments", "\(slow.store.items.map(\.name))")
    let waiting = Item(thing: .arriving), late = Item(thing: .arriving)
    slow.store.add([waiting, late]); settle(0.9)
    let slowFilm = slow.film(4); film.behind = slowFilm.behind; film.shoot("Two still arriving", slow.tray.panel)
    slow.store.giveUp([late.id]); settle(0.1)
    expect(slow.store.items.count == 3 && slow.tray.shelf.title.stringValue.hasPrefix("That didn’t arrive"), "says when a file never comes, and keeps waiting for the other")
    slow.mouse.click(slow.tray.shelf.cross); settle(0.5)
    slow.store.arrived(made("Late.txt"), at: waiting.id); slow.store.bringBack()
    expect(slow.store.items.count == 3 && slow.store.items[2].url != nil, "a file that arrives after closing waits with the rest")
    slow.tray.open(under: NSPoint(x: 700, y: 890)); settle(0.4); slow.store.finish(Set(slow.store.items.map(\.id))); settle(0.6)
    settle(0.4); slow.tray.open(under: NSPoint(x: 700, y: 890)); settle(0.5); film.shoot("Opened from the menu, empty", slow.tray.panel)
    slow.mouse.move(to: slow.middle); settle(0.1); film.shoot("Pointer over it", slow.tray.panel)
    expect(!slow.tray.shelf.cross.isHidden, "empty, it still offers a way to close")

    let calm = Bench(); calm.tray.isCalm = { true }
    calm.open([made("Calm.txt") as NSURL])
    expect(calm.tray.isResting && calm.tray.panel.isVisible, "with Reduce Motion it appears without moving")
    film.write(to: pictures.appending(path: "5-many.png"))
}
// MARK: Awkward moments

if part.contains("5") {
    let bench = Bench(), tray = bench.tray, film = bench.film(4)
    let image = NSImage(size: NSSize(width: 40, height: 30), flipped: false) { NSColor.systemPurple.setFill(); $0.fill(); return true }
    bench.open([image]); let copy = bench.store.items[0].url!
    bench.mouse.move(to: bench.tile(0)); bench.mouse.down(); bench.mouse.drag(to: NSPoint(x: 330, y: 10)); Rig.dragOut?.end(.link)
    settle(0.1); tray.call(to: NSPoint(x: 900, y: 500)); settle(0.6)
    expect(tray.isOpen && tray.frame.minX == 936 && tray.frame.midY == 500 && tray.frame.width == 132, "shaken while closing, it opens beside the pointer", "\(tray.frame)")
    tray.dragEnded(); settle(1.1); expect(!tray.panel.isVisible, "and leaves again if unused")
    bench.restart()
    expect(files.fileExists(atPath: copy.path) && bench.store.closed.count == 1, "an image only the tray has survives being dragged out")
    bench.store.bringBack(); expect(bench.store.items.first?.url != nil, "and can be brought back")
    bench.store.finish(Set(bench.store.items.map(\.id)))

    let list = bench.folder.appending(path: "tray.json"); try! Data("not json".utf8).write(to: list)
    bench.restart(); bench.store.add([Item(thing: .text("x"))]); bench.restart()
    expect(files.fileExists(atPath: copy.path) && bench.store.closed.count == 1 && files.fileExists(atPath: bench.folder.appending(path: "tray-unreadable.json").path) && bench.store.items.count == 1, "a damaged list costs no files")

    let b = Bench(), t = b.tray, one = made("One.txt")
    b.open([one as NSURL]); b.store.remove([b.store.items[0].id]); settle(0.12)
    b.drop([one as NSURL]); expect(t.isOpen && t.panel.isVisible && t.panel.alphaValue == 1 && b.store.items.count == 1, "something dropped while it closes keeps it open")
    b.store.bringBack(); expect(b.store.items.count == 1, "Bring Back doesn’t add a file that’s already here")
    t.close(); settle(0.6)

    t.open(beside: NSPoint(x: 600, y: 500)); settle(0.4)
    let nothing = NSPasteboardItem(); nothing.setData(Data(), forType: .fileURL)
    b.drop([nothing], wait: 1.2); film.behind = b.film(4).behind; film.shoot("A second after a refusal", t.panel)
    expect(t.isOpen && t.shelf.title.stringValue.hasPrefix("Save it"), "a refusal stays long enough to read"); settle(3.6)
    expect(!t.panel.isVisible, "then it leaves")
    t.open(beside: NSPoint(x: 600, y: 500)); settle(0.4); let lone = Item(thing: .arriving); b.store.add([lone]); settle(0.5)
    b.store.giveUp([lone.id]); settle(0.6); film.shoot("The only file never came", t.panel)
    expect(t.isOpen && t.shelf.title.stringValue.hasPrefix("That didn’t"), "says so when the only file never comes"); t.close(); settle(0.6)

    t.open(beside: NSPoint(x: 600, y: 500)); settle(0.4)
    let twins = FakeDrag.promising([(name: "Same.txt", type: "public.plain-text", data: Data("1".utf8)), (name: "Same.txt", type: "public.plain-text", data: Data("2".utf8))], to: t.panel)
    twins.move(to: b.middle); twins.drop(); settle(1)
    expect(Set(b.store.items.compactMap { $0.url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } }) == ["1", "2"], "two attachments with one name are both kept")
    let passing = place.appending(path: "TemporaryItems"); try! files.createDirectory(at: passing, withIntermediateDirectories: true)
    let shot = passing.appending(path: "Screenshot.png"); try! files.copyItem(at: made("s.png", .systemPink), to: shot)
    b.drop([shot as NSURL]); try! files.removeItem(at: shot)
    expect(b.store.items.last?.url != nil, "a screenshot’s thumbnail is kept, though macOS deletes its file")
    film.write(to: pictures.appending(path: "6-awkward.png"))

    func command(_ letter: String) -> Bool { t.shelf.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: t.panel.windowNumber, context: nil, characters: letter, charactersIgnoringModifiers: letter, isARepeat: false, keyCode: 0)!) }
    expect(!command("q"), "without the keyboard it leaves ⌘Q alone")
    t.open(under: NSPoint(x: 700, y: 890)); settle(0.5)
    expect(command("q") && t.isOpen, "with it, ⌘Q doesn’t reach Mantel")
    b.mouse.move(to: b.tile(0)); b.mouse.down(); b.mouse.drag(to: NSPoint(x: 330, y: 10)); settle(0.1)
    expect(Rig.dragOut?.within.contains(.copy) == true, "things can go into Mantel’s own windows"); Rig.dragOut?.end([]); settle(0.2)
    expect(command("w") && !t.isOpen, "⌘W closes it"); settle(0.6)

    var going: Bench? = Bench(); going!.open(["x" as NSString]); going!.tray.shelf.say("Copied")
    going!.tray.putAway()
    expect(!going!.tray.panel.isVisible && !going!.tray.glow.isVisible && going!.store.items.count == 1, "turned off while it speaks, it goes at once and keeps what it held")
    weak let gone = going!.tray
    going = nil; settle(0.6)
    expect(gone == nil, "and nothing of it stays behind")
}
try? files.removeItem(at: place)
Rig.finish()
