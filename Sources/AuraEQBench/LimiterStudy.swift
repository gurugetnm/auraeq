import Foundation
import AuraEQDSP
import AuraEQCore

/// `auraeq-bench limiter-study <mono.f32> <sampleRate> [peakNormaliseDB]`
///
/// Runs real recorded audio through the real kernel for every built-in preset,
/// with the volume-matched preamp bounded at several limiter depths, and reports
/// how hard the limiter worked and how loud the result was relative to Flat.
/// This is the evidence for `PreampCalculator.maximumLimiterDepthDB`.
func runLimiterStudy(arguments: [String]) {
    guard arguments.count >= 2,
          let data = FileManager.default.contents(atPath: arguments[0]),
          let rate = Double(arguments[1]) else {
        print("usage: auraeq-bench limiter-study <mono.f32> <sampleRate> [peakNormaliseDB]")
        exit(2)
    }
    var samples = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    if arguments.count >= 3, let target = Double(arguments[2]) {
        let peak = samples.map { abs($0) }.max() ?? 1
        let scale = Float(pow(10, target / 20)) / max(peak, 1e-9)
        samples = samples.map { $0 * scale }
    }
    let peakDB = 20 * log10(Double(samples.map { abs($0) }.max() ?? 0) + 1e-12)
    print(String(format: "input: %d frames at %.0f Hz (%.1f s), peak %.2f dBFS",
                 samples.count, rate, Double(samples.count) / rate, peakDB))

    func kWeightedPower(_ x: [Float]) -> Double {
        // BS.1770 pre-filter at 48 kHz coefficients; a loudness estimate only.
        var shelf = BiquadState(), highPass = BiquadState()
        let a = BiquadCoefficients(b0: 1.53512485958697, b1: -2.69169618940638, b2: 1.19839281085285,
                                   a1: -1.69065929318241, a2: 0.73248077421585)
        let b = BiquadCoefficients(b0: 1, b1: -2, b2: 1, a1: -1.99004745483398, a2: 0.99007225036621)
        var sum = 0.0
        for value in x {
            let y = highPass.process(shelf.process(Double(value), a), b)
            sum += y * y
        }
        return sum / Double(max(x.count, 1))
    }

    func run(_ configuration: EQConfiguration) -> (output: [Float], limitedFraction: Double, worstDB: Double, limiter: RealtimeEQKernel) {
        let kernel = RealtimeEQKernel()
        kernel.prepare(sampleRate: rate, channelCount: 1)
        kernel.setConfiguration(configuration)
        kernel.settle()
        var output: [Float] = []
        output.reserveCapacity(samples.count)
        var limitedBlocks = 0, blocks = 0
        var worst = 0.0
        var index = 0
        while index < samples.count {
            let end = min(index + 512, samples.count)
            var buffers: [[Float]] = [Array(samples[index..<end])]
            kernel.process(buffers: &buffers)
            output += buffers[0]
            let reduction = kernel.limiterGainReductionDB
            if reduction < -1 { limitedBlocks += 1 }
            worst = min(worst, reduction)
            blocks += 1
            index = end
        }
        return (output, Double(limitedBlocks) / Double(max(blocks, 1)), worst, kernel)
    }

    let flatPower = kWeightedPower(run(.flat).output)
    print("\nper preset: preamp, loudness vs Flat, share of 512-frame blocks with >1 dB of")
    print("limiting, deepest limiting; for the clip-safe preamp and each limiter bound")
    for preset in BuiltInPresets.all where preset.id != BuiltInPresets.Identifier.flat
        && preset.id != BuiltInPresets.Identifier.custom {
        let specs = preset.configuration.allFilterSpecs()
        guard !specs.isEmpty else { continue }
        let clipSafe = PreampCalculator.automaticPreampDB(specs: specs, sampleRate: rate)
        let matched = -LoudnessMatch.loudnessChangeDB(specs: specs, sampleRate: rate)
        print("\n\(preset.name): clip-safe \(String(format: "%.1f", clipSafe)) dB, loudness match \(String(format: "%.1f", matched)) dB")
        for bound in [0.0, 3, 6, 9, 12] {
            let preamp = min(max(matched, clipSafe), clipSafe + bound)
            var configuration = preset.configuration
            configuration.preampMode = .manual
            configuration.manualPreampDB = preamp
            let result = run(configuration)
            let loudness = 10 * log10(kWeightedPower(result.output) / flatPower)
            print(String(format: "  bound %4.0f dB: preamp %+6.1f  loudness %+5.1f dB  limited %5.1f%%  deepest %6.1f dB  clips %d",
                         bound, preamp, loudness, result.limitedFraction * 100, result.worstDB,
                         Int(result.limiter.clipEvents)))
        }
    }
}

/// Minimal biquad runner for the loudness estimate above.
struct BiquadState {
    var s1 = 0.0, s2 = 0.0
    mutating func process(_ x: Double, _ c: BiquadCoefficients) -> Double {
        let y = c.b0 * x + s1
        s1 = c.b1 * x - c.a1 * y + s2
        s2 = c.b2 * x - c.a2 * y
        return y
    }
}
