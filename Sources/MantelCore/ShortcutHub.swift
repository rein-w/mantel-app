import Carbon.HIToolbox
import FamilyKit
import Foundation
import Observation

/// Hands shortcuts to macOS, so tests can stand in for it.
public protocol ShortcutRegistering: AnyObject {
    var onPress: (UInt32) -> Void { get set }
    var onRelease: (UInt32) -> Void { get set }
    func register(_ keys: ShortcutKeys, id: UInt32) -> Bool
    func unregister(id: UInt32)
}

/// Every system-wide shortcut Mantel and its tools hold. One place, so a press reaches only its owner and a clash can name the other.
@Observable public final class ShortcutHub {
    public enum Owner: Hashable {
        case mantel, tool(ToolID)
        var name: String { if case .tool(let id) = self { id.name } else { "Mantel" } }
        /// Mantel first, then the tools as they are listed.
        static let all = [mantel] + ToolID.allCases.map(tool)
    }

    public struct Entry {
        let keys: ShortcutKeys, title: String, action: () -> Void, onRelease: (() -> Void)?
        /// - Parameters:
        ///   - title: what it does, such as “Left Half”.
        ///   - onRelease: always follows `action`, even if the shortcut is taken away while held down.
        public init(_ keys: ShortcutKeys, title: String, onRelease: (() -> Void)? = nil, action: @escaping () -> Void) {
            self.keys = keys
            self.title = title
            self.onRelease = onRelease
            self.action = action
        }
    }

    private struct Slot {
        let entry: Entry
        /// Set while macOS holds it for us.
        var id: UInt32?
        var isDown = false
    }

    /// The one the tools use. Until the app sets it up, it takes nothing from macOS.
    public static var shared = ShortcutHub(registrar: NoShortcuts())

    /// Why shortcuts that are wanted don't work.
    public private(set) var problems: [Owner: [ShortcutKeys: String]] = [:]

    @ObservationIgnored private let registrar: any ShortcutRegistering
    @ObservationIgnored private var slots: [Owner: [Slot]] = [:]
    /// Of two that want the same keys, the first here gets them, whichever started first.
    private var order: [Owner] { Owner.all.filter { slots[$0] != nil } }
    @ObservationIgnored private var nextID: UInt32 = 1
    @ObservationIgnored private var isPaused = false

    public init(registrar: any ShortcutRegistering) {
        self.registrar = registrar
        registrar.onPress = { [weak self] in self?.key($0, isDown: true) }
        registrar.onRelease = { [weak self] in self?.key($0, isDown: false) }
    }

    /// Replaces everything this owner holds. Returns the ones that don't work, and why.
    @discardableResult public func set(_ new: [Entry], for owner: Owner) -> [ShortcutKeys: String] {
        release(owner)
        slots[owner] = new.isEmpty ? nil : new.map { Slot(entry: $0) }
        update()
        return problems[owner] ?? [:]
    }

    public func remove(_ owner: Owner) { set([], for: owner) }

    public func problem(with keys: ShortcutKeys?, for owner: Owner) -> String? { keys.flatMap { problems[owner]?[$0] } }

    /// Who already uses these keys, for the shortcut recorder. For the asker's own, what they do.
    public func userOf(_ keys: ShortcutKeys, asking: Owner) -> String? {
        slots[asking]?.first { $0.entry.keys == keys }?.entry.title ?? otherUser(of: keys, than: asking)
    }

    /// The other tool that uses these keys, if any.
    public func otherUser(of keys: ShortcutKeys, than owner: Owner) -> String? {
        order.first { $0 != owner && slots[$0]?.contains { $0.entry.keys == keys } == true }?.name
    }

    /// While a new shortcut is being recorded, or the old ones would fire.
    public func pause() {
        isPaused = true
        order.forEach(release)
    }

    public func resume() {
        guard isPaused else { return }
        isPaused = false
        update()
    }

    /// Tries shortcuts another app had taken once more. For when that app may have closed.
    public func retry() { if !problems.isEmpty { update() } }

    /// Tries everything that isn't held yet.
    private func update() {
        guard !isPaused else { return }
        var found: [Owner: [ShortcutKeys: String]] = [:], interrupted: [Entry] = []
        let order = order
        for (place, owner) in order.enumerated() {
            for index in slots[owner]?.indices ?? 0..<0 where slots[owner]![index].id == nil {
                let keys = slots[owner]![index].entry.keys
                if let user = holder(of: keys), order[(place + 1)...].contains(user.owner) { interrupted += letGo(user.owner, user.index) }
                if let user = holder(of: keys) {
                    found[owner, default: [:]][keys] = "\(keys.label) is already used by \(user.owner == owner ? user.title : user.owner.name)."
                } else if registrar.register(keys, id: nextID) {
                    slots[owner]![index].id = nextID
                    nextID += 1
                } else { found[owner, default: [:]][keys] = KeyRecorder.takenByAnotherApp }
            }
        }
        if found != problems { problems = found }
        interrupted.forEach { $0.onRelease?() }
    }

    private func holder(of keys: ShortcutKeys) -> (owner: Owner, index: Int, title: String)? {
        for (owner, list) in slots {
            if let index = list.firstIndex(where: { $0.id != nil && $0.entry.keys == keys }) { return (owner, index, list[index].entry.title) }
        }
        return nil
    }

    private func release(_ owner: Owner) {
        (slots[owner]?.indices ?? 0..<0).flatMap { letGo(owner, $0) }.forEach { $0.onRelease?() }
    }

    /// Gives one back to macOS. Returns it if it was held down, for its `onRelease`.
    private func letGo(_ owner: Owner, _ index: Int) -> [Entry] {
        guard let slot = slots[owner]?[index], let id = slot.id else { return [] }
        registrar.unregister(id: id)
        slots[owner]![index].id = nil
        slots[owner]![index].isDown = false
        return slot.isDown ? [slot.entry] : []
    }

    private func key(_ id: UInt32, isDown: Bool) {
        for (owner, list) in slots {
            guard let index = list.firstIndex(where: { $0.id == id }) else { continue }
            slots[owner]![index].isDown = isDown
            // Already down on a new press means the release was missed, such as when the Mac slept.
            if list[index].isDown { list[index].entry.onRelease?() }
            if isDown { list[index].entry.action() }
            return
        }
    }
}

/// Takes no shortcuts. For tests, and for the Dev build, which leaves the person's shortcuts alone.
public final class NoShortcuts: ShortcutRegistering {
    public var onPress: (UInt32) -> Void = { _ in }
    public var onRelease: (UInt32) -> Void = { _ in }
    public init() {}
    public func register(_ keys: ShortcutKeys, id: UInt32) -> Bool { true }
    public func unregister(id: UInt32) {}
}

/// Carbon's hot keys are old, but nothing newer works without permission to watch the keyboard.
public final class CarbonShortcuts: ShortcutRegistering {
    public var onPress: (UInt32) -> Void = { _ in }
    public var onRelease: (UInt32) -> Void = { _ in }
    fileprivate static let signature: OSType = 0x4D4E_544C // "MNTL"
    private var held: [UInt32: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?

    public init() {}

    isolated deinit {
        for key in held.values { UnregisterEventHotKey(key) }
        if let handler { RemoveEventHandler(handler) }
    }

    public func register(_ keys: ShortcutKeys, id: UInt32) -> Bool {
        if handler == nil {
            let kinds = [kEventHotKeyPressed, kEventHotKeyReleased].map { EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0)) }
            InstallEventHandler(GetApplicationEventTarget(), shortcutChanged, kinds.count, kinds, Unmanaged.passUnretained(self).toOpaque(), &handler)
        }
        var key: EventHotKeyRef?
        // Exclusive, so macOS reports a clash instead of letting two apps act on one press.
        let status = RegisterEventHotKey(UInt32(keys.keyCode), keys.carbonModifiers, EventHotKeyID(signature: Self.signature, id: id),
                                         GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &key)
        guard status == noErr, let key else { return false }
        held[id] = key
        return true
    }

    public func unregister(id: UInt32) {
        if let key = held.removeValue(forKey: id) { UnregisterEventHotKey(key) }
    }

    fileprivate func changed(_ id: EventHotKeyID, isDown: Bool) -> Bool {
        guard id.signature == Self.signature, held[id.id] != nil else { return false }
        isDown ? onPress(id.id) : onRelease(id.id)
        return true
    }
}

private nonisolated let shortcutChanged: EventHandlerUPP = { _, event, owner in
    guard let event, let owner else { return OSStatus(eventNotHandledErr) }
    var id = EventHotKeyID()
    let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                   MemoryLayout<EventHotKeyID>.size, nil, &id)
    guard status == noErr else { return status }
    nonisolated(unsafe) let hub = owner
    let isDown = GetEventKind(event) == UInt32(kEventHotKeyPressed)
    // macOS calls this on the main thread, which a C function can't say.
    return MainActor.assumeIsolated {
        Unmanaged<CarbonShortcuts>.fromOpaque(hub).takeUnretainedValue().changed(id, isDown: isDown)
    } ? noErr : OSStatus(eventNotHandledErr)
}
