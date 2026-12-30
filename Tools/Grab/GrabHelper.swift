import AppKit
import GrabCore
import ScreenCaptureKit

/// Grab without a menu, settings or shortcut of its own: it captures when told to and says how that went.
@MainActor final class GrabHelper {
    private struct Choices: Decodable { var keepLineBreaks = true, codeMode = false, playSound = false }

    private let overlay = Overlay(), capturer = DisplayCapturer(), pill = Pill()
    private let engine: CaptureEngine
    private let languages = Languages.choose(preferred: Locale.preferredLanguages, supported: VisionReader.supportedLanguages)
    private var choices = Choices()
    private lazy var coordinator = makeCoordinator()

    init(folder: URL) {
        let vision = VisionReader()
        engine = CaptureEngine(text: vision, codes: vision, keeper: ModelKeeper.standard(backupFolder: folder.appending(path: "model")))
    }

    func hear(_ line: String) {
        if line == "capture" { return capture() }
        if line.hasPrefix("options "), let new = try? JSONDecoder().decode(Choices.self, from: Data(line.dropFirst(8).utf8)) { choices = new }
    }

    private func say(_ line: String) { try? FileHandle.standardOutput.write(contentsOf: Data((line + "\n").utf8)) }

    private var options: ReadOptions {
        var options = ReadOptions()
        options.languages = languages
        options.keepLineBreaks = choices.keepLineBreaks
        options.codeMode = choices.codeMode
        return options
    }

    private func makeCoordinator() -> CaptureCoordinator {
        let coordinator = CaptureCoordinator(
            overlay: overlay, pictures: capturer, engine: engine, clipboard: Clipboard(), report: self,
            options: { [weak self] in self?.options ?? ReadOptions() },
            displaySize: { id in NSScreen.screens.first { $0.displayID == id }?.frame.size })
        coordinator.permissionLost = { [weak self] in self?.capturer.forget(); self?.say("needs") }
        coordinator.timing = { name, time in Log.app.info("\(name, privacy: .public) \(time.milliseconds) ms") }
        return coordinator
    }

    func launch() async {
        overlay.prepare()
        pill.prepare()
        say("status Getting ready…")
        let options = options
        Task {
            // The text model can take a minute or two the first time.
            await engine.prepare(options: options)
            if CGPreflightScreenCaptureAccess() { say("status Copy text from the screen") }
            askForFreshStartIfStuck()
        }
        guard CGPreflightScreenCaptureAccess() else { return say("needs") }
        do { try await capturer.refreshPatiently() } catch { screenListFailed(error) }
    }

    private func capture() {
        if capturer.isReady { return coordinator.shortcutPressed() }
        guard CGPreflightScreenCaptureAccess() else { return say("needs") }
        // Just after login, or after an earlier failure, the list of displays may still be missing.
        Task {
            do { try await capturer.refresh() } catch { return screenListFailed(error) }
            if !overlay.isOpen { coordinator.shortcutPressed() }
        }
    }

    private func screenListFailed(_ error: any Error) {
        Log.app.error("screen list: \((error as NSError).code)")
        if (error as? SCStreamError)?.code == .userDeclined || !CGPreflightScreenCaptureAccess() { say("needs") } else { show(.failed, near: nil) }
    }

    /// Waits until nothing is on screen. Mantel decides whether it is too soon after the last time.
    private func askForFreshStartIfStuck() {
        Task {
            guard await engine.state == .broken else { return }
            repeat { try? await Task.sleep(for: .seconds(10)) } while coordinator.isBusy
            say("stuck")
        }
    }
}

extension GrabHelper: Reporting {
    func show(_ message: Message, near selection: Selection?) {
        guard let screen = NSScreen.screens.first(where: { $0.displayID == selection?.displayID }) ?? NSScreen.main else { return }
        // Selections are measured from the top left of the display, windows from the bottom left of the main one.
        let area = selection.map { CGRect(x: screen.frame.minX + $0.rect.minX, y: screen.frame.maxY - $0.rect.maxY, width: $0.rect.width, height: $0.rect.height) }
        pill.show(message, near: area, on: screen)
        guard message != .reading else { return }
        if choices.playSound, let sound = message.sound { NSSound(named: sound)?.play() }
        askForFreshStartIfStuck()
        say("status Last capture: " + message.title)
    }
    func hide() { pill.hide() }
}

extension Duration {
    var milliseconds: Int { Int((self / .milliseconds(1)).rounded()) }
}
