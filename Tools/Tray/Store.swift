import AppKit
import Observation

/// Things that were closed or removed together, and when.
struct Lot: Codable, Equatable { var items: [Item], date: Date }

/// What the tray holds, saved on every change so nothing is lost when Mantel quits or crashes.
@Observable final class Store {
    private(set) var items: [Item] = [] { didSet { save() } }
    /// What was closed or removed, newest last.
    private(set) var closed: [Lot] = [] { didSet { save() } }
    /// Why the list couldn’t be saved.
    private(set) var problem: String?
    @ObservationIgnored var changed: () -> Void = {}
    /// Something to tell the person, in a few words.
    @ObservationIgnored var said: (String) -> Void = { _ in }
    /// An item that was dropped again though it's already here.
    @ObservationIgnored var repeated: (Item.ID) -> Void = { _ in }
    /// How long another app gets to deliver a file it promised.
    @ObservationIgnored var patience: Duration = .seconds(60)
    /// How long closed things can be brought back.
    static let keeps: TimeInterval = 7 * 24 * 3600
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var forgetting: Task<Void, Never>?

    private struct Saved: Codable { var items: [Item], closed: [Lot] }
    @ObservationIgnored private let file: URL
    @ObservationIgnored let drops: URL

    @ObservationIgnored private let letGo: (URL) -> Void

    init(folder: URL, now: @escaping () -> Date = { .now }, letGo: @escaping (URL) -> Void = { try? FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) {
        (self.now, self.letGo) = (now, letGo)
        file = folder.appending(path: "tray.json")
        drops = folder.appending(path: "Drops")
        try? FileManager.default.createDirectory(at: drops, withIntermediateDirectories: true)
        let aside = folder.appending(path: "tray-unreadable.json"), files = FileManager.default
        if files.fileExists(atPath: file.path) {
            if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Saved.self, from: data) {
                (items, closed) = (saved.items, saved.closed)
            } else {
                try? files.removeItem(at: aside)
                try? files.moveItem(at: file, to: aside)
            }
        }
        findLost()
        forget()
    }
    isolated deinit { forgetting?.cancel(); retrying?.cancel() }

    private struct Weak { weak var store: Store? }
    private static var alive: [String: Weak] = [:]
    /// The one already looking after this folder, if there is one. A file still on its way keeps it alive after Tray is
    /// turned off, and two would write over each other’s list.
    static func open(_ folder: URL) -> Store {
        if let store = alive[folder.path]?.store { return store }
        let new = Store(folder: folder)
        alive[folder.path] = Weak(store: new)
        return new
    }
    /// Nobody is watching any more.
    func leave() { (changed, said, repeated) = ({}, { _ in }, { _ in }) }

    /// Lets go of what was closed too long ago, and waits for the next.
    func forget() {
        let old = closed.filter { now().timeIntervalSince($0.date) >= Self.keeps }
        if !old.isEmpty {
            closed.removeAll { old.contains($0) }
            old.forEach { discard($0.items) }
        }
        forgetting?.cancel()
        guard let next = closed.map(\.date).min() else { return }
        let wait = max(1, Self.keeps - now().timeIntervalSince(next))
        forgetting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            if !Task.isCancelled { self?.forget() }
        }
    }
    /// Puts the copies only the tray has in the Trash, because someone may have worked in one. Files elsewhere are never touched.
    private func discard(_ gone: [Item]) {
        let used = Set((items + closed.flatMap(\.items)).compactMap { $0.url.flatMap(placeInDrops) })
        for item in gone {
            guard case .file(_, _, true) = item.thing, let file = item.url, let place = placeInDrops(file), !used.contains(place) else { continue }
            letGo(file)
            // Files that came together share a folder, and the others may still be wanted. This removes only an empty one.
            rmdir(file.deletingLastPathComponent().path)
        }
    }
    private func put(_ items: [Item]) {
        closed.append(Lot(items: items, date: now()))
        forget()
    }

    /// False if it couldn’t. Then it tries again every 5 seconds, because room on the disk may come back.
    @discardableResult func save() -> Bool {
        let isKept = { (item: Item) in item.thing != .arriving }
        let saved = Saved(items: items.filter(isKept), closed: closed.map { Lot(items: $0.items.filter(isKept), date: $0.date) }.filter { !$0.items.isEmpty })
        retrying?.cancel()
        do {
            try JSONEncoder().encode(saved).write(to: file, options: .atomic)
            if problem != nil { problem = nil }
            return true
        } catch {
            problem = error.localizedDescription
            retrying = Task { [weak self] in
                try? await Task.sleep(for: .seconds(5))
                if !Task.isCancelled { self?.save() }
            }
            return false
        }
    }
    @ObservationIgnored private var retrying: Task<Void, Never>?

    /// Copies the list knows nothing of, such as after a crash or a list that couldn’t be saved. They can be brought back.
    private func findLost() {
        let files = FileManager.default, used = Set((items + closed.flatMap(\.items)).compactMap { $0.url.flatMap(placeInDrops) })
        var lost: [Item] = []
        for folder in (try? files.contentsOfDirectory(at: drops, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [] {
            let inside = (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
            if inside.isEmpty { rmdir(folder.path) }
            lost += inside.filter { !used.contains(placeInDrops($0) ?? "") }.map { .file($0, isOurs: true) }
        }
        if !lost.isEmpty { closed.append(Lot(items: lost, date: now())) }
    }
    /// “folder/name” for a copy the tray made, and nothing for any other file.
    private func placeInDrops(_ url: URL) -> String? {
        let folder = url.deletingLastPathComponent()
        return real(folder.deletingLastPathComponent()) == real(drops) ? folder.lastPathComponent + "/" + url.lastPathComponent : nil
    }

    // MARK: Changes

    func add(_ new: [Item]) { items += new; changed() }
    /// Dropped somewhere, so it's no longer waiting.
    /// The tray may hold the only copy of an image or an attachment, so those can still be brought back.
    func finish(_ ids: Set<Item.ID>) {
        let only = items.filter { item in ids.contains(item.id) && { if case .file(_, _, true) = item.thing { true } else { false } }() }
        if !only.isEmpty { put(only) }
        drop(ids)
    }
    private func drop(_ ids: Set<Item.ID>) { items.removeAll { ids.contains($0.id) }; changed() }
    func remove(_ ids: Set<Item.ID>) {
        let gone = items.filter { ids.contains($0.id) }
        guard !gone.isEmpty else { return }
        put(gone)
        drop(ids)
    }
    func bringBack() {
        let here = Set(items.compactMap { $0.url.map(real) })
        // On to an older one if everything in it is here already.
        while let last = closed.popLast() {
            let new = last.items.filter { item in item.url.map { !here.contains(real($0)) } ?? true }
            if !new.isEmpty { return add(new) }
        }
    }

    // MARK: Dropped things

    func take(_ board: NSPasteboard) -> Bool {
        if let found = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], case let urls = found.filter({ FileManager.default.fileExists(atPath: $0.path) }), !urls.isEmpty {
            var known: [String: Item.ID] = [:]
            for item in items { if let url = item.url { known[real(url)] = item.id } }
            var new: [Item] = [], isHere = false
            for url in urls {
                if let here = known[real(url)] { repeated(here); isHere = true; continue }
                guard let item = kept(url) else { continue }
                known[real(url)] = item.id
                new.append(item)
            }
            if !new.isEmpty { add(new) }
            // Refused, so that whoever has it keeps it.
            if new.isEmpty, !isHere { said("Couldn’t copy it"); return false }
            return true
        }
        if let promises = board.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver], !promises.isEmpty {
            return receive(promises)
        }
        // Only files that aren't there.
        if board.types?.contains(.fileURL) == true { return failed() }
        if let data = board.data(forType: .png) ?? board.data(forType: .tiff).flatMap({ NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }) {
            guard let folder = newFolder(), case let file = folder.appending(path: "Image.png"), (try? data.write(to: file)) != nil else { return failed() }
            add([.file(file, isOurs: true)])
            return true
        }
        if let found = board.readObjects(forClasses: [NSURL.self]) as? [URL], case let links = found.filter({ $0.scheme != nil }), !links.isEmpty {
            add(links.map { Item(thing: .link($0)) })
            return true
        }
        if let text = board.string(forType: .string), !text.isEmpty {
            add([Item(thing: .text(text))])
            return true
        }
        return failed()
    }

    /// One file can be reached by two paths, such as /var and /private/var.
    private func real(_ url: URL) -> String { (try? url.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath) ?? url.path }
    /// A file is only pointed at, unless it's a passing one, such as the screenshot thumbnail's, which macOS soon deletes.
    /// Nothing if it can’t be copied.
    private func kept(_ url: URL) -> Item? {
        // One of the tray’s own copies, dragged back in from Finder.
        if placeInDrops(url) != nil { return .file(url, isOurs: true) }
        guard url.path.contains("/TemporaryItems/") else { return .file(url) }
        guard let folder = newFolder(), case let copy = folder.appending(path: url.lastPathComponent),
              (try? FileManager.default.copyItem(at: url, to: copy)) != nil else { return nil }
        return .file(copy, isOurs: true)
    }

    private func failed() -> Bool {
        said("Save it as a file first")
        return false
    }

    private func newFolder() -> URL? {
        let folder = drops.appending(path: UUID().uuidString)
        return (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) == nil ? nil : folder
    }

    private static let queue = OperationQueue()
    private func receive(_ promises: [NSFilePromiseReceiver]) -> Bool {
        // One folder each, because two may have the same name.
        let folders = promises.compactMap { _ in newFolder() }
        guard folders.count == promises.count else { return failed() }
        let places = promises.map { _ in Item(thing: .arriving) }
        add(places)
        for ((promise, place), folder) in zip(zip(promises, places), folders) {
            // Called off the main thread, once for each file, so perhaps more than once.
            promise.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: Self.queue) { @Sendable url, error in
                let hasFailed = error != nil
                Task { @MainActor in hasFailed ? self.giveUp([place.id]) : self.arrived(url, at: place.id) }
            }
        }
        Task { [patience] in
            try? await Task.sleep(for: patience)
            giveUp(Set(places.map(\.id)))
        }
        return true
    }

    func arrived(_ url: URL, at place: Item.ID) {
        var item = Item.file(url, isOurs: true)
        item.id = place
        if let index = items.firstIndex(where: { $0.id == place && $0.thing == .arriving }) {
            items[index] = item
            changed()
        } else if let lot = closed.firstIndex(where: { $0.items.contains { $0.id == place && $0.thing == .arriving } }) {
            // Closed while it was on its way. It waits with the rest.
            closed[lot].items = closed[lot].items.map { $0.id == place ? item : $0 }
        } else {
            item.id = UUID()
            add([item])
        }
    }

    func giveUp(_ places: Set<Item.ID>) {
        let isLost = { (item: Item) in places.contains(item.id) && item.thing == .arriving }
        guard (items + closed.flatMap(\.items)).contains(where: isLost) else { return }
        closed = closed.map { Lot(items: $0.items.filter { !isLost($0) }, date: $0.date) }.filter { !$0.items.isEmpty }
        guard items.contains(where: isLost) else { return }
        items.removeAll(where: isLost)
        // Said first, so the tray stays to say it even if this was all it had.
        said("That didn’t arrive")
        changed()
    }
}
