import AVFoundation
import Foundation

/// Synthesises a paper page-turn sound: a rustling swoosh with a little
/// crinkle, then a soft "flap" as the page settles. Generated in code, so
/// there is no audio asset to license or ship.
enum PageTurnSynth {
    static let sampleRate = 44_100.0
    static let duration = 0.42

    static func samples(seed: UInt64) -> [Float] {
        var rng = SplitMix64(seed: seed)
        let count = Int(sampleRate * duration)
        // Small per-variant differences so repeated turns don't sound identical.
        let peak = 0.16 + rng.unit() * 0.04
        let flapAt = 0.32 + rng.unit() * 0.03

        var output = [Float](repeating: 0, count: count)
        var swooshLow: Double = 0, swooshHighCut: Double = 0
        var flapLow: Double = 0, flapLow2: Double = 0
        var crinkle: Double = 1, crinkleTarget: Double = 1, crinkleCountdown = 0

        for index in 0..<count {
            let t = Double(index) / sampleRate
            let noise = rng.unit() * 2 - 1

            // Swoosh envelope: rises gently, falls a little more slowly.
            let width = t < peak ? 0.075 : 0.095
            let swooshEnv = exp(-pow((t - peak) / width, 2))

            // Crinkle: the paper's texture, a random gain that jumps every few ms.
            if crinkleCountdown <= 0 {
                crinkleTarget = 0.45 + rng.unit() * 0.55
                crinkleCountdown = Int(sampleRate * (0.002 + rng.unit() * 0.006))
            }
            crinkleCountdown -= 1
            crinkle += (crinkleTarget - crinkle) * 0.08

            // Brighter at the peak of the movement, duller at the ends.
            let cutoff = 1800 + 5200 * swooshEnv
            swooshLow += onePole(cutoff) * (noise - swooshLow)
            swooshHighCut += onePole(350) * (swooshLow - swooshHighCut)
            let swoosh = (swooshLow - swooshHighCut) * swooshEnv * crinkle

            // Flap: a short, darker burst as the page lands.
            let flapEnv = exp(-pow((t - flapAt) / 0.014, 2))
            flapLow += onePole(1100) * (noise - flapLow)
            flapLow2 += onePole(1100) * (flapLow - flapLow2)
            let flap = flapLow2 * flapEnv * 2.2

            // Fade the tail so the clip never ends with a click.
            let fadeOut = min(1, (duration - t) / 0.03)
            output[index] = Float((swoosh + flap) * fadeOut)
        }

        let maxAmplitude = output.map(abs).max() ?? 1
        let gain = maxAmplitude > 0 ? 0.85 / maxAmplitude : 0
        return output.map { $0 * gain }
    }

    /// 16-bit mono PCM WAV.
    static func wav(seed: UInt64) -> Data {
        let pcm = samples(seed: seed).map { Int16(max(-1, min(1, $0)) * Float(Int16.max)) }
        let dataSize = UInt32(pcm.count * 2)
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); append(36 + dataSize)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8)); append(UInt32(16))
        append(UInt16(1)); append(UInt16(1))                       // PCM, mono
        append(UInt32(sampleRate)); append(UInt32(sampleRate * 2)) // sample rate, byte rate
        append(UInt16(2)); append(UInt16(16))                      // block align, bits per sample
        data.append(contentsOf: Array("data".utf8)); append(dataSize)
        for sample in pcm { append(sample) }
        return data
    }

    private static func onePole(_ cutoff: Double) -> Double {
        1 - exp(-2 * Double.pi * cutoff / sampleRate)
    }
}

/// Small deterministic RNG so each sound variant is reproducible.
struct SplitMix64 {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform in [0, 1).
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
}

/// Plays the page-turn sound, cycling through a few variants.
@MainActor
final class PageTurnSound {
    static let shared = PageTurnSound()

    private let players: [AVAudioPlayer]
    private var nextIndex = 0

    private init() {
        players = (1...3).compactMap { try? AVAudioPlayer(data: PageTurnSynth.wav(seed: UInt64($0))) }
        players.forEach { $0.prepareToPlay() }
    }

    func play(volume: Double = ReaderPreferences.soundVolume) {
        guard !players.isEmpty else { return }
        let player = players[nextIndex]
        nextIndex = (nextIndex + 1) % players.count
        player.stop()
        player.currentTime = 0
        player.volume = Float(volume)
        player.play()
    }
}
