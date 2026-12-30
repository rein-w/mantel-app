import AVFoundation
import HourglassCore
import Testing
@testable import Hourglass

@MainActor
final class FakePlaying: PlayingSound {
    let samples: [Float]
    let repeats: Bool
    var volume: Double
    var isPlaying = true
    init(_ samples: [Float], volume: Double, repeats: Bool) { (self.samples, self.volume, self.repeats) = (samples, volume, repeats) }
    func stop() { isPlaying = false }
}

@MainActor
final class FakeSoundOutput: SoundOutput {
    var fails = false
    private(set) var played: [FakePlaying] = []
    private(set) var beeps = 0
    private(set) var watchers: [(SoundOutputEvent) -> Void] = []
    var playing: [FakePlaying] { played.filter(\.isPlaying) }

    func play(_ samples: [Float], volume: Double, repeats: Bool) -> (any PlayingSound)? {
        if fails { return nil }
        played.append(FakePlaying(samples, volume: volume, repeats: repeats))
        return played.last
    }
    func watch(_ onEvent: @escaping @MainActor (SoundOutputEvent) -> Void) { watchers.append(onEvent) }
    func beep() { beeps += 1 }
    func report(_ event: SoundOutputEvent) { for watcher in watchers { watcher(event) } }
}

struct SoundSampleTests {
    static let alerts = AlertSound.allCases.filter { $0 != .system }

    private func peak(_ samples: some Sequence<Float>) -> Float { samples.reduce(0) { max($0, abs($1)) } }

    private func expectClean(_ samples: [Float]) {
        #expect(!samples.contains { !$0.isFinite })
        #expect(peak(samples) > 0.1 && peak(samples) < 0.95)
        #expect(abs(samples.first ?? 1) < 0.001 && abs(samples.last ?? 1) < 0.001)
        // The last 2 ms are already almost silent, so the end does not click.
        #expect(peak(samples.suffix(88)) < 0.01)
        #expect(abs(samples.reduce(0, +) / Float(samples.count)) < 0.005)
    }

    /// 1 for the same sound at any volume, near 0 for unrelated ones.
    private func likeness(_ first: [Float], _ second: [Float]) -> Float {
        func sum(_ a: [Float], _ b: [Float]) -> Float { zip(a, b).reduce(0) { $0 + $1.0 * $1.1 } }
        return abs(sum(first, second)) / (sum(first, first) * sum(second, second)).squareRoot()
    }

    @Test(arguments: alerts) func alertsAreShortAndClean(sound: AlertSound) {
        let samples = SoundSamples.alert(sound)
        let seconds = Double(samples.count) / SoundSamples.rate
        #expect(seconds > 0.5 && seconds <= 2.5)
        expectClean(samples)
    }

    @Test(arguments: TickSound.allCases) func ticksAreOneSecondWithOneShortTick(sound: TickSound) {
        let samples = SoundSamples.tick(sound)
        #expect(samples.count == Int(SoundSamples.rate))
        expectClean(samples)
        #expect(peak(samples) <= 0.3)
        #expect(peak(samples.dropFirst(Int(0.25 * SoundSamples.rate))) < 0.001)
    }

    @Test func soundsDiffer() {
        for group in [Self.alerts.map(SoundSamples.alert), TickSound.allCases.map(SoundSamples.tick)] {
            for first in group.indices {
                for second in group.indices where second > first { #expect(likeness(group[first], group[second]) < 0.5) }
            }
        }
    }

    /// Loads the data the way the app does, without playing it.
    @Test func theFileFormatIsReadable() throws {
        let player = try AVAudioPlayer(data: SoundSamples.wav(SoundSamples.tick(.clock)))
        #expect(player.duration == 1)
        #expect(player.format.sampleRate == SoundSamples.rate && player.numberOfChannels == 1)
    }
}

@MainActor @Suite(.timeLimit(.minutes(1)))
struct SoundPlayerTests {
    private let output = FakeSoundOutput()
    private let player: SoundPlayer
    private var preferences = Preferences()

    init() {
        player = SoundPlayer(output: output, settleTime: .milliseconds(20))
        preferences.ticks = true
    }

    private func update(running: Bool = true, period: Period = .session, _ preferences: Preferences) {
        player.updateTicking(isRunning: running, period: period, preferences: preferences)
    }

    @Test func ticksOnceHoweverOftenItIsUpdated() {
        for _ in 0..<5 { update(preferences) }
        #expect(output.played.count == 1 && output.watchers.count == 1)
        #expect(output.playing.first?.repeats == true)
        #expect(output.playing.first?.volume == 0.5)
        #expect(output.playing.first?.samples == SoundSamples.tick(.clock))
    }

    @Test func usesNothingWhenOff() {
        update(Preferences())
        #expect(output.played.isEmpty && output.watchers.isEmpty)
    }

    @Test func stopsWithTheTimerThePreferenceOrTheVolume() {
        var off = preferences; off.ticks = false
        var silent = preferences; silent.tickVolume = 0
        for stop in [{ self.update(running: false, self.preferences) }, { self.update(off) }, { self.update(silent) }] {
            update(preferences)
            #expect(output.playing.count == 1)
            stop()
            #expect(output.playing.isEmpty)
        }
    }

    @Test(arguments: [Period.shortBreak, .longBreak]) func followsTheMuteInBreaksSetting(period: Period) {
        update(preferences)
        update(period: period, preferences)
        #expect(output.playing.isEmpty)
        var unmuted = preferences; unmuted.muteTicksInBreaks = false
        update(period: period, unmuted)
        #expect(output.playing.count == 1)
    }

    @Test func changesVolumeInPlaceAndSoundAtOnce() {
        update(preferences)
        var changed = preferences; changed.tickVolume = 0.8
        update(changed)
        #expect(output.played.count == 1 && output.playing.first?.volume == 0.8)
        changed.tickSound = .wood
        update(changed)
        #expect(output.playing.map(\.samples) == [SoundSamples.tick(.wood)])
    }

    @Test func isSilentDuringSleepAndTicksAgainAfter() {
        update(preferences)
        output.report(.willSleep)
        #expect(output.playing.isEmpty)
        update(preferences)
        output.report(.deviceChanged)
        #expect(output.playing.isEmpty)
        output.report(.didWake)
        #expect(output.playing.count == 1)
    }

    @Test func staysSilentAfterWakingIfTheTimerStopped() {
        update(preferences)
        output.report(.willSleep)
        update(running: false, preferences)
        output.report(.didWake)
        #expect(output.playing.isEmpty)
    }

    @Test func movesToANewOutputDevice() {
        update(preferences)
        output.report(.deviceChanged)
        #expect(output.played.count == 2 && output.playing.count == 1)
    }

    @Test func triesAgainWhenTheNewDeviceIsNotReady() async throws {
        update(preferences)
        output.fails = true
        output.report(.deviceChanged)
        #expect(output.playing.isEmpty)
        output.fails = false
        let deadline = ContinuousClock.now + .seconds(5)
        while output.playing.isEmpty, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        #expect(output.playing.count == 1)
    }

    @Test func playsOneSingleSoundAtATimeAndLeavesTheTickingAlone() {
        update(preferences)
        player.play(.bell, volume: 2)
        player.preview(.wood, volume: 0.3)
        #expect(output.played.map(\.repeats) == [true, false, false])
        #expect(output.played.map(\.isPlaying) == [true, false, true])
        #expect(output.played[1].volume == 1)
    }

    @Test func theSystemSoundIsTheMacsOwn() {
        player.play(.system, volume: 1)
        #expect(output.beeps == 1 && output.played.isEmpty)
    }

    @Test func theSystemSoundStopsTheOneBefore() {
        player.play(SoundSampleTests.alerts[0], volume: 1)
        #expect(output.playing.count == 1)
        player.play(.system, volume: 1)
        #expect(output.beeps == 1 && output.playing.isEmpty)
    }
}
