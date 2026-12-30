import Carbon.HIToolbox
import Foundation

/// Hands shortcuts to macOS, so tests can stand in for it.
@MainActor
protocol HotKeyRegistering: AnyObject {
    /// Called with the id given to `register`, once per press.
    var onPress: (UInt32) -> Void { get set }
    /// False if macOS turned the shortcut down.
    func register(_ combo: KeyCombo, id: UInt32) -> Bool
    func unregister(id: UInt32)
}

/// Carbon hot keys. The API is old, but nothing newer works without the Accessibility permission.
@MainActor
final class CarbonHotKeys: HotKeyRegistering {
    var onPress: (UInt32) -> Void = { _ in }

    private static let signature: OSType = 0x4847_4C53 // "HGLS"
    private var hotKeys: [UInt32: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?

    isolated deinit {
        for hotKey in hotKeys.values { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
    }

    func register(_ combo: KeyCombo, id: UInt32) -> Bool {
        unregister(id: id)
        // Tests and scenarios must not take shortcuts away from the person using the Mac.
        guard Bundle.isRunningAsApp, installHandler() else { return false }
        var hotKey: EventHotKeyRef?
        // Exclusive, so macOS reports a clash instead of letting two apps act on one press.
        let status = RegisterEventHotKey(
            combo.keyCode, combo.keys.carbonModifiers, EventHotKeyID(signature: Self.signature, id: id),
            GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &hotKey
        )
        guard status == noErr, let hotKey else { return false }
        hotKeys[id] = hotKey
        return true
    }

    func unregister(id: UInt32) {
        if let hotKey = hotKeys.removeValue(forKey: id) { UnregisterEventHotKey(hotKey) }
    }

    /// Done on first use, so an app without shortcuts listens for nothing.
    private func installHandler() -> Bool {
        if handler != nil { return true }
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(
            GetApplicationEventTarget(), hotKeyPressed, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), &handler
        )
        return status == noErr && handler != nil
    }

    fileprivate func pressed(_ id: EventHotKeyID) -> Bool {
        guard id.signature == Self.signature, hotKeys[id.id] != nil else { return false }
        onPress(id.id)
        return true
    }
}

private let hotKeyPressed: EventHandlerUPP = { _, event, owner in
    guard let event, let owner else { return OSStatus(eventNotHandledErr) }
    var id = EventHotKeyID()
    let status = GetEventParameter(
        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
        nil, MemoryLayout<EventHotKeyID>.size, nil, &id
    )
    guard status == noErr else { return status }
    let hotKeys = Unmanaged<CarbonHotKeys>.fromOpaque(owner).takeUnretainedValue()
    // macOS calls this on the main thread, which a C function cannot declare.
    return MainActor.assumeIsolated { hotKeys.pressed(id) } ? noErr : OSStatus(eventNotHandledErr)
}
