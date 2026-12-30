import AppKit
import AVFoundation
import CoreAudio

/// A sound that has been started.
@MainActor
protocol PlayingSound: AnyObject {
    var isPlaying: Bool { get }
    var volume: Double { get set }
    func stop()
}

enum SoundOutputEvent { case willSleep, didWake, deviceChanged }

/// Plays samples on the Mac's speakers. Tests use a silent one.
@MainActor
protocol SoundOutput: AnyObject {
    /// Nil if the sound could not be started.
    func play(_ samples: [Float], volume: Double, repeats: Bool) -> (any PlayingSound)?
    /// Reports events for as long as the app runs.
    func watch(_ onEvent: @escaping @MainActor (SoundOutputEvent) -> Void)
    func beep()
}

extension Bundle {
    /// False in tests and command-line runs, which must stay silent and cannot use notifications.
    static let isRunningAsApp = main.bundleURL.pathExtension == "app" && main.bundleIdentifier != nil
}

/// `AVAudioPlayer` uses the audio hardware only while it plays, so there is no engine to manage.
@MainActor
final class SystemSoundOutput: SoundOutput {
    func play(_ samples: [Float], volume: Double, repeats: Bool) -> (any PlayingSound)? {
        guard Bundle.isRunningAsApp,
              let player = try? AVAudioPlayer(data: SoundSamples.wav(samples), fileTypeHint: AVFileType.wav.rawValue)
        else { return nil }
        player.volume = Float(volume)
        player.numberOfLoops = repeats ? -1 : 0
        return player.play() ? Playing(player) : nil
    }

    func beep() {
        if Bundle.isRunningAsApp { NSSound.beep() }
    }

    func watch(_ onEvent: @escaping @MainActor (SoundOutputEvent) -> Void) {
        guard Bundle.isRunningAsApp else { return }
        let center = NSWorkspace.shared.notificationCenter
        for (name, event) in [(NSWorkspace.willSleepNotification, SoundOutputEvent.willSleep), (NSWorkspace.didWakeNotification, .didWake)] {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { onEvent(event) }
            }
        }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { _, _ in
            MainActor.assumeIsolated { onEvent(.deviceChanged) }
        }
    }

    private final class Playing: PlayingSound {
        private let player: AVAudioPlayer
        init(_ player: AVAudioPlayer) { self.player = player }

        var isPlaying: Bool { player.isPlaying }
        var volume: Double {
            get { Double(player.volume) }
            set { player.volume = Float(newValue) }
        }

        /// Fades out first, because cutting a sound off makes a click.
        func stop() {
            player.setVolume(0, fadeDuration: 0.04)
            Task { [player] in
                try? await Task.sleep(for: .milliseconds(60))
                player.stop()
            }
        }
    }
}
