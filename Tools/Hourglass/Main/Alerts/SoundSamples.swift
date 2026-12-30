import Foundation

/// Generates the app's sounds as mono samples. Plays nothing.
enum SoundSamples {
    static let rate = 44_100.0

    /// Empty for `.system`, which macOS plays.
    static func alert(_ sound: AlertSound) -> [Float] {
        switch sound {
        case .system:
            return []
        case .bell:
            // Uneven overtones, the higher ones fading sooner, make it sound like metal.
            return render(seconds: 2.4, peak: 0.7, tones: [
                Tone(294, level: 0.45, decay: 0.9), Tone(588, decay: 0.7), Tone(701, level: 0.4, decay: 0.45),
                Tone(884, level: 0.3, decay: 0.35), Tone(1181, level: 0.45, decay: 0.3), Tone(1610, level: 0.2, decay: 0.15),
            ])
        case .chime:
            return render(seconds: 2.2, peak: 0.6, tones: zip([784, 988, 1175], [0, 0.17, 0.34]).flatMap { pitch, start in
                [Tone(pitch, start: start, decay: 0.5, attack: 0.006),
                 Tone(pitch * 2, start: start, level: 0.18, decay: 0.25, attack: 0.006)]
            })
        case .marimba:
            return render(seconds: 1.3, peak: 0.7, tones: zip([392, 523.3, 440], [0, 0.18, 0.36]).flatMap { pitch, start in
                [Tone(pitch, start: start, decay: 0.16), Tone(pitch * 3.93, start: start, level: 0.25, decay: 0.035),
                 Tone(pitch * 9.2, start: start, level: 0.08, decay: 0.012)]
            })
        case .glass:
            // Two close pitches give a slight shimmer.
            return render(seconds: 1.6, peak: 0.5, tones: [
                Tone(1760, decay: 0.38), Tone(1766, level: 0.7, decay: 0.38),
                Tone(4066, level: 0.3, decay: 0.14), Tone(7110, level: 0.1, decay: 0.05),
            ])
        case .strings:
            return render(seconds: 2.4, peak: 0.45, release: 0.9, tones: [220, 277.2, 329.6, 440].flatMap { pitch in
                (1...5).flatMap { overtone in
                    [0.998, 1.002].map { detune in
                        Tone(pitch * Double(overtone) * detune, level: pow(Double(overtone), -1.6), decay: 6, attack: 0.3, vibrato: 0.003)
                    }
                }
            })
        }
    }

    /// Exactly one second with a single tick at the start, to be repeated without a gap.
    static func tick(_ sound: TickSound) -> [Float] {
        switch sound {
        case .clock:
            render(seconds: 1, peak: 0.3, tones: [Tone(2350, decay: 0.007), Tone(3900, level: 0.6, decay: 0.004), Tone(1150, level: 0.3, decay: 0.012)])
        case .soft:
            render(seconds: 1, peak: 0.3, tones: [Tone(330, decay: 0.03, attack: 0.012)])
        case .wood:
            render(seconds: 1, peak: 0.3, tones: [Tone(820, decay: 0.018), Tone(2050, level: 0.35, decay: 0.007)])
        case .click:
            render(seconds: 1, peak: 0.25, tones: [Tone(5200, decay: 0.0015, attack: 0.0005), Tone(7300, level: 0.7, decay: 0.001, attack: 0.0005)])
        }
    }

    /// A tone that rises quickly and fades away.
    private struct Tone {
        let pitch, start, level, decay, attack, vibrato: Double

        init(_ pitch: Double, start: Double = 0, level: Double = 1, decay: Double, attack: Double = 0.002, vibrato: Double = 0) {
            (self.pitch, self.start, self.level) = (pitch, start, level)
            (self.decay, self.attack, self.vibrato) = (decay, attack, vibrato)
        }
    }

    /// Mixes the tones, sets the loudest sample to `peak`, and fades the last `release` seconds to nothing.
    private static func render(seconds: Double, peak: Double, release: Double = 0.1, tones: [Tone]) -> [Float] {
        let count = Int(seconds * rate)
        var mix = [Double](repeating: 0, count: count)
        for tone in tones {
            let first = Int(tone.start * rate)
            // Past 12 decays a tone is far too quiet to hear.
            let last = min(count, first + Int((tone.attack + tone.decay * 12) * rate))
            for index in first..<last {
                let time = Double(index - first) / rate
                let wobble = tone.vibrato == 0 ? 0 : tone.vibrato * tone.pitch / 5 * sin(2 * .pi * 5 * time)
                let rise = time < tone.attack ? 0.5 - 0.5 * cos(.pi * time / tone.attack) : 1
                mix[index] += tone.level * rise * exp(-time / tone.decay) * sin(2 * .pi * tone.pitch * time + wobble)
            }
        }
        let loudest = mix.reduce(0) { max($0, abs($1)) }
        let fade = Int(release * rate)
        return mix.enumerated().map { index, value in
            let left = count - 1 - index
            let fall = left < fade ? 0.5 - 0.5 * cos(.pi * Double(left) / Double(fade)) : 1
            return Float(value / loudest * peak * fall)
        }
    }

    /// The samples as a 16-bit WAV file in memory.
    static func wav(_ samples: [Float]) -> Data {
        var data = Data(capacity: 44 + samples.count * 2)
        func add<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); add(36 + bytes)
        data.append(contentsOf: Array("WAVEfmt ".utf8)); add(UInt32(16))
        add(UInt16(1)); add(UInt16(1))   // PCM, one channel
        add(UInt32(rate)); add(UInt32(rate) * 2); add(UInt16(2)); add(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); add(bytes)
        for sample in samples { add(Int16(max(-1, min(1, sample)) * 32_767)) }
        return data
    }
}
