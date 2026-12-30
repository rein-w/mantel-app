import AppKit
import IOKit.ps
import IOKit.pwr_mgt

struct Battery: Equatable {
    var percent: Int, isCharging: Bool
}

/// What Kettle has to know about while it is on.
enum MacChange { case wokeUp, locked, unlocked, power, clock }

/// All that Kettle asks of macOS. None of it needs a permission or changes a setting.
struct Mac {
    /// Keeps the Mac awake, and the screen on if asked, for so many seconds at most, or without a limit. Gives back what lets go of it again, or nil if macOS refuses.
    /// macOS also lets go by itself once Mantel is gone, even after a crash.
    var hold: (_ screen: Bool, _ seconds: Double?) -> (() -> Void)?
    /// Nil on a Mac without a battery.
    var battery: () -> Battery?
    /// Whether some app has switched off sleep for the whole Mac. Kettle only ever reads this.
    var sleepIsOff: () -> Bool
    /// Tells of changes until what it gives back is called.
    var watch: (_ onChange: @escaping (MacChange) -> Void) -> () -> Void

    static let real = Mac(hold: { hold($0, $1) }, battery: { readBattery() }, sleepIsOff: { readSleepIsOff() }, watch: { change in
        let watcher = Watcher(change)
        return { watcher.stop() }
    })
    /// For Mantel Dev and tests.
    static let pretend = Mac(hold: { _, _ in {} }, battery: { nil }, sleepIsOff: { false }, watch: { _ in {} })

    private static func hold(_ screen: Bool, _ seconds: Double?) -> (() -> Void)? {
        guard let mac = ask(kIOPMAssertPreventUserIdleSystemSleep, "the Mac awake", seconds) else { return nil }
        guard screen else { return mac }
        // Beside the first one, not in its place: it no longer counts once the screen is turned off by hand.
        guard let display = ask(kIOPMAssertPreventUserIdleDisplaySleep, "the screen on", seconds) else { mac(); return nil }
        return { mac(); display() }
    }

    private static func ask(_ type: String, _ what: String, _ seconds: Double?) -> (() -> Void)? {
        var id = IOPMAssertionID(kIOPMNullAssertionID)
        // The limit stands still while the Mac sleeps, so it is only there in case Kettle doesn't let go.
        let answer = IOPMAssertionCreateWithDescription(type as CFString, "Mantel: Kettle keeps \(what)" as CFString, nil,
                                                        "Kettle in Mantel is on." as CFString, nil, seconds ?? 0, kIOPMAssertionTimeoutActionRelease as CFString, &id)
        guard answer == kIOReturnSuccess else { return nil }
        var isHeld = true
        return {
            guard isHeld else { return }
            isHeld = false
            IOPMAssertionRelease(id)
        }
    }

    private static func readBattery() -> Battery? {
        guard let all = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let list = IOPSCopyPowerSourcesList(all)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let facts = IOPSGetPowerSourceDescription(all, source)?.takeUnretainedValue() as? [String: Any], facts[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let now = facts[kIOPSCurrentCapacityKey] as? Int, let full = facts[kIOPSMaxCapacityKey] as? Int, full > 0 else { continue }
            return Battery(percent: now * 100 / full, isCharging: facts[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
        }
        return nil
    }

    private static func readSleepIsOff() -> Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return false }
        defer { IOObjectRelease(root) }
        return IORegistryEntryCreateCFProperty(root, "SleepDisabled" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool ?? false
    }

    /// What a program is holding at the moment. For tests.
    static func requests(of process: pid_t) -> [(type: String, limit: Double)] {
        var all: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&all) == kIOReturnSuccess, let held = all?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return [] }
        return (held[NSNumber(value: process)] ?? []).map { ($0[kIOPMAssertionTypeKey] as? String ?? "", $0[kIOPMAssertionTimeoutKey] as? Double ?? 0) }
    }
}

/// Listens to macOS. Nothing is looked up again and again.
private final class Watcher: NSObject {
    private var onChange: ((MacChange) -> Void)?
    private var source: CFRunLoopSource?

    init(_ onChange: @escaping (MacChange) -> Void) {
        self.onChange = onChange
        super.init()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(wokeUp), name: NSWorkspace.didWakeNotification, object: nil)
        for name in [Notification.Name.NSSystemClockDidChange, .NSCalendarDayChanged, .NSSystemTimeZoneDidChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(clock), name: name, object: nil)
        }
        // Apple doesn't document these two names. Without them the screen simply stays on while locked.
        let lock = DistributedNotificationCenter.default()
        lock.addObserver(self, selector: #selector(locked), name: .init("com.apple.screenIsLocked"), object: nil, suspensionBehavior: .deliverImmediately)
        lock.addObserver(self, selector: #selector(unlocked), name: .init("com.apple.screenIsUnlocked"), object: nil, suspensionBehavior: .deliverImmediately)
        // On the main run loop, so it is always called on the main thread.
        source = IOPSNotificationCreateRunLoopSource({ me in
            guard let me else { return }
            let watcher = Unmanaged<Watcher>.fromOpaque(me).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.say(.power) }
        }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
    }

    isolated deinit { stop() }

    func stop() {
        onChange = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        if let source { CFRunLoopSourceInvalidate(source) }
        source = nil
    }

    private func say(_ change: MacChange) { onChange?(change) }
    @objc private func wokeUp() { say(.wokeUp) }
    @objc private func locked() { say(.locked) }
    @objc private func unlocked() { say(.unlocked) }
    /// The day's change can be told on another thread.
    @objc private nonisolated func clock() { Task { @MainActor in say(.clock) } }
}
