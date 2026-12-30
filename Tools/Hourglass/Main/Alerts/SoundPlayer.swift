import HourglassCore

/// Plays the app's own sounds, which are generated in code.
@MainActor
final class SoundPlayer {
    private struct Ticking: Equatable {
        var sound: TickSound
        var volume: Double
    }

    private let output: any SoundOutput
    private let settleTime: Duration
    /// What should be heard now, or nil for no ticking.
    private var wanted: Ticking?
    private var ticking: (sound: TickSound, playing: any PlayingSound)?
    /// An alert or a preview.
    private var single: (any PlayingSound)?
    private var release: Task<Void, Never>?
    private var recheck: Task<Void, Never>?
    private var isWatching = false
    private var isAsleep = false

    /// `settleTime` is how long the audio hardware may need after waking or changing before a second try.
    init(output: any SoundOutput = SystemSoundOutput(), settleTime: Duration = .seconds(1)) {
        self.output = output
        self.settleTime = settleTime
    }

    /// Plays an alert once. False if it could not be started.
    @discardableResult
    func play(_ sound: AlertSound, volume: Double) -> Bool {
        guard sound != .system else { stopSingle(); beep(); return true }
        return playOnce(SoundSamples.alert(sound), volume: volume)
    }

    /// Plays two ticks, a second apart.
    func preview(_ sound: TickSound, volume: Double) {
        let tick = SoundSamples.tick(sound)
        playOnce(tick + tick, volume: volume)
    }

    /// The Mac's own alert sound, at the volume set in System Settings.
    func beep() { output.beep() }

    /// Starts, stops or changes the ticking to match the timer.
    func updateTicking(isRunning: Bool, period: Period, preferences: Preferences) {
        let volume = min(max(preferences.tickVolume, 0), 1)
        let isHeard = isRunning && preferences.ticks && volume > 0 && !(preferences.muteTicksInBreaks && period != .session)
        wanted = isHeard ? Ticking(sound: preferences.tickSound, volume: volume) : nil
        if isHeard { watch() }
        matchTicking()
    }

    // MARK: Ticking

    /// Brings what is playing in line with what is wanted. Changes nothing when it already is.
    private func matchTicking() {
        guard let wanted, !isAsleep else { return stopTicking() }
        if let ticking, ticking.sound == wanted.sound, ticking.playing.isPlaying {
            if ticking.playing.volume != wanted.volume { ticking.playing.volume = wanted.volume }
            return
        }
        stopTicking()
        ticking = output.play(SoundSamples.tick(wanted.sound), volume: wanted.volume, repeats: true).map { (wanted.sound, $0) }
    }

    private func stopTicking() {
        ticking?.playing.stop()
        ticking = nil
    }

    private func watch() {
        guard !isWatching else { return }
        isWatching = true
        output.watch { [weak self] in self?.handle($0) }
    }

    private func handle(_ event: SoundOutputEvent) {
        isAsleep = event == .willSleep || (isAsleep && event == .deviceChanged)
        stopTicking()
        recheck?.cancel()
        matchTicking()
        guard wanted != nil, !isAsleep else { return }
        recheck = Task { [weak self, settleTime] in
            do { try await Task.sleep(for: settleTime) } catch { return }
            self?.matchTicking()
        }
    }

    // MARK: Single sounds

    private func stopSingle() {
        release?.cancel()
        single?.stop()
        single = nil
    }

    @discardableResult
    private func playOnce(_ samples: [Float], volume: Double) -> Bool {
        stopSingle()
        let volume = min(max(volume, 0), 1)
        guard volume > 0 else { return true }
        single = output.play(samples, volume: volume, repeats: false)
        guard single != nil else { return false }
        let length = Duration.seconds(Double(samples.count) / SoundSamples.rate + 1)
        release = Task { [weak self] in
            do { try await Task.sleep(for: length) } catch { return }
            self?.single = nil
        }
        return true
    }
}
