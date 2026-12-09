import Testing
import Foundation
@testable import AuraEQDSP

/// Sample rate and block size used throughout these tests. 512 frames at 48 kHz is
/// about 10.7 ms, which is in the range Core Audio actually asks for.
private let sampleRate = 48_000.0
private let blockSize = 512

/// Tests the object the audio thread actually runs.
struct RealtimeEQKernelTests {

    /// Push a sine through the kernel block by block and return the output.
    func render(
        kernel: RealtimeEQKernel,
        frequency: Double,
        amplitude: Double,
        blocks: Int,
        channelCount: Int = 2,
        beforeBlock: ((Int) -> Void)? = nil
    ) -> [[Float]] {
        var output: [[Float]] = Array(repeating: [], count: channelCount)
        let step = 2.0 * Double.pi * frequency / sampleRate
        var sampleIndex = 0
        for block in 0..<blocks {
            beforeBlock?(block)
            var buffers: [[Float]] = (0..<channelCount).map { _ in
                (0..<blockSize).map { offset in
                    Float(amplitude * sin(step * Double(sampleIndex + offset)))
                }
            }
            kernel.process(buffers: &buffers)
            for channel in 0..<channelCount { output[channel].append(contentsOf: buffers[channel]) }
            sampleIndex += blockSize
        }
        return output
    }

    @Test("A flat, enabled configuration is effectively transparent")
    func flatIsTransparent() {
        let kernel = RealtimeEQKernel()
        kernel.prepare(sampleRate: sampleRate, channelCount: 2)
        kernel.setConfiguration(EQConfiguration(manualPreampDB: 0, preampMode: .manual))
        kernel.settle()

        let step = 2.0 * Double.pi * 1_000 / sampleRate
        var buffers: [[Float]] = (0..<2).map { _ in
            (0..<blockSize).map { Float(0.5 * sin(step * Double($0))) }
        }
        let original = buffers
        kernel.process(buffers: &buffers)
        for channel in 0..<2 {
            for index in 0..<blockSize {
                #expect(abs(buffers[channel][index] - original[channel][index]) < 1e-5,
                        Comment(rawValue: "channel \(channel) sample \(index)"))
            }
        }
    }

    @Test("Bypass restores the input exactly once the crossfade has finished")
    func bypassIsExact() {
        let kernel = RealtimeEQKernel()
        kernel.prepare(sampleRate: sampleRate, channelCount: 2)
        var configuration = EQConfiguration(graphicGainsDB: [8, 6, 3, 0, 0, 0, 0, 0, 0, 0])
        configuration.isEnabled = false
        kernel.setConfiguration(configuration)
        kernel.settle()
        // Run a block so the crossfade settles and the kernel enters its
        // fully-bypassed fast path.
        _ = render(kernel: kernel, frequency: 1_000, amplitude: 0.5, blocks: 8)

        var buffers: [[Float]] = (0..<2).map { _ in
            (0..<blockSize).map { Float(0.7 * sin(2.0 * Double.pi * 440 * Double($0) / sampleRate)) }
        }
        let original = buffers
        kernel.process(buffers: &buffers)
        #expect(buffers == original, "a bypassed kernel must not alter a single sample")
    }

    @Test("Steady-state response matches the analytic curve for the shipped XM5 correction")
    func steadyStateMatchesAnalytic() {
        for probe in [60.0, 162.0, 500.0, 1_069.0, 3_000.0, 8_000.0] {
            let kernel = RealtimeEQKernel()
            kernel.prepare(sampleRate: sampleRate, channelCount: 1)
            let configuration = EQConfiguration(
                parametricFilters: AutoEQReferenceTests.xm5Filters,
                manualPreampDB: 0,
                preampMode: .manual
            )
            kernel.setConfiguration(configuration)
            kernel.settle()

            // A low amplitude keeps the soft clipper out of the measurement.
            let output = render(
                kernel: kernel, frequency: probe, amplitude: 0.1, blocks: 60, channelCount: 1)

            // Measure over the last third, after the filters have settled.
            let samples = output[0]
            let start = samples.count * 2 / 3
            var outputEnergy = 0.0
            var inputEnergy = 0.0
            let step = 2.0 * Double.pi * probe / sampleRate
            for index in start..<samples.count {
                let input = 0.1 * sin(step * Double(index))
                inputEnergy += input * input
                outputEnergy += Double(samples[index]) * Double(samples[index])
            }
            let measured = 10.0 * log10(outputEnergy / inputEnergy)
            let analytic = FrequencyResponse.magnitudeDB(
                specs: AutoEQReferenceTests.xm5Filters, atFrequency: probe, sampleRate: sampleRate)
            #expect(abs(measured - analytic) < 0.1,
                    Comment(rawValue: "\(probe) Hz: analytic \(analytic), measured \(measured)"))
        }
    }

    @Test("Switching presets mid-stream produces no step discontinuity")
    func presetChangeIsClickFree() {
        let kernel = RealtimeEQKernel()
        kernel.prepare(sampleRate: sampleRate, channelCount: 1, rampSeconds: 0.03)
        kernel.setConfiguration(EQConfiguration(manualPreampDB: 0, preampMode: .manual))
        kernel.settle()

        let frequency = 200.0
        let amplitude = 0.5
        // A 200 Hz sine at 0.5 amplitude changes by at most this much per sample.
        let signalMaxSlope = amplitude * 2.0 * Double.pi * frequency / sampleRate

        let aggressive = EQConfiguration(
            graphicGainsDB: [10, 8, -6, -8, 4, 6, -10, 8, 10, -12],
            parametricFilters: AutoEQReferenceTests.xm5Filters,
            manualPreampDB: 0,
            preampMode: .manual
        )

        let output = render(
            kernel: kernel, frequency: frequency, amplitude: amplitude, blocks: 80, channelCount: 1
        ) { block in
            // Change configuration repeatedly, in both directions, mid-stream.
            if block == 10 { kernel.setConfiguration(aggressive) }
            if block == 30 { kernel.setConfiguration(EQConfiguration(manualPreampDB: 0, preampMode: .manual)) }
            if block == 50 { kernel.setConfiguration(aggressive) }
        }

        var worstSlope = 0.0
        var worstIndex = 0
        let samples = output[0]
        for index in 1..<samples.count {
            let slope = abs(Double(samples[index]) - Double(samples[index - 1]))
            if slope > worstSlope { worstSlope = slope; worstIndex = index }
        }

        // A hard coefficient switch on this signal steps by of order the signal
        // amplitude. Boosting the low bands legitimately steepens the waveform, so
        // the bar is a multiple of the input's own slope rather than equality --
        // but it is far below the ~0.5 jump an un-ramped switch would cause.
        #expect(worstSlope < signalMaxSlope * 12,
                Comment(rawValue: "worst slope \(worstSlope) at \(worstIndex), signal slope \(signalMaxSlope)"))
        #expect(samples.allSatisfy { $0.isFinite })
    }

    @Test("Toggling the master switch mid-stream produces no step discontinuity")
    func enableToggleIsClickFree() {
        let kernel = RealtimeEQKernel()
        kernel.prepare(sampleRate: sampleRate, channelCount: 1)
        var enabled = EQConfiguration(graphicGainsDB: [10, 8, 4, 0, 0, 0, 0, 0, 6, 0],
                                      manualPreampDB: 0, preampMode: .manual)
        var disabled = enabled
        disabled.isEnabled = false
        kernel.setConfiguration(enabled)
        kernel.settle()

        let frequency = 200.0, amplitude = 0.5
        let signalMaxSlope = amplitude * 2.0 * Double.pi * frequency / sampleRate
        let output = render(
            kernel: kernel, frequency: frequency, amplitude: amplitude, blocks: 60, channelCount: 1
        ) { block in
            if block == 10 { kernel.setConfiguration(disabled) }
            if block == 30 { enabled.isEnabled = true; kernel.setConfiguration(enabled) }
        }

        var worstSlope = 0.0
        let samples = output[0]
        for index in 1..<samples.count {
            worstSlope = max(worstSlope, abs(Double(samples[index]) - Double(samples[index - 1])))
        }
        #expect(worstSlope < signalMaxSlope * 12, Comment(rawValue: "worst slope \(worstSlope)"))
    }

    @Test("Stereo channels are processed identically and stay independent")
    func stereoIsPreserved() {
        let kernel = RealtimeEQKernel()
        kernel.prepare(sampleRate: sampleRate, channelCount: 2)
        kernel.setConfiguration(EQConfiguration(
            graphicGainsDB: [6, 4, 0, 0, 0, 0, 0, 0, 3, 0], manualPreampDB: 0, preampMode: .manual))
        kernel.settle()

        // Left gets a sine, right gets the same sine at half level. A correct
        // implementation keeps the 2:1 ratio and does not leak between channels.
        let step = 2.0 * Double.pi * 100 / sampleRate
        var buffers: [[Float]] = [
            (0..<blockSize * 8).map { Float(0.4 * sin(step * Double($0))) },
            (0..<blockSize * 8).map { Float(0.2 * sin(step * Double($0))) },
        ]
        kernel.process(buffers: &buffers)
        let tail = (blockSize * 4)..<(blockSize * 8)
        for index in tail {
            let left = Double(buffers[0][index])
            let right = Double(buffers[1][index])
            if abs(left) > 0.01 {
                #expect(abs(left / right - 2.0) < 0.01,
                        Comment(rawValue: "ratio \(left / right) at \(index)"))
            }
        }
    }

    @Test("The clipping indicator reports a measurement, not a guess")
    func clippingIsDetected() {
        let kernel = RealtimeEQKernel()
        kernel.prepare(sampleRate: sampleRate, channelCount: 1)
        // A big boost with the preamp pinned at 0 dB is the way to force clipping.
        kernel.setConfiguration(EQConfiguration(
            graphicGainsDB: [0, 0, 0, 0, 0, 12, 0, 0, 0, 0], manualPreampDB: 0, preampMode: .manual))
        kernel.settle()

        let before = kernel.clipEvents
        _ = render(
            kernel: kernel, frequency: 1_000, amplitude: 0.95, blocks: 20, channelCount: 1)
        #expect(kernel.clipEvents > before, "a 12 dB boost on a near-full-scale sine must clip")

        // And with the automatic preamp doing its job, it must not.
        let safeKernel = RealtimeEQKernel()
        safeKernel.prepare(sampleRate: sampleRate, channelCount: 1)
        safeKernel.setConfiguration(EQConfiguration(
            graphicGainsDB: [0, 0, 0, 0, 0, 12, 0, 0, 0, 0], preampMode: .automatic))
        safeKernel.settle()
        _ = render(
            kernel: safeKernel, frequency: 1_000, amplitude: 0.95, blocks: 20, channelCount: 1)
        #expect(safeKernel.clipEvents == 0, "the automatic preamp should have prevented clipping")

        // The indicator must stay dark for a signal that only grazes the soft knee.
        // The automatic preamp guarantees headroom relative to full scale, so a
        // 0.95 input plus a 12 dB band lands near -1 dBFS -- inside the knee, but
        // not clipped. Reporting that as clipping would be a false positive.
        let grazingKernel = RealtimeEQKernel()
        grazingKernel.prepare(sampleRate: sampleRate, channelCount: 1)
        grazingKernel.setConfiguration(EQConfiguration(
            graphicGainsDB: [0, 0, 0, 0, 0, 12, 0, 0, 0, 0],
            manualPreampDB: -12.0,
            preampMode: .manual))
        grazingKernel.settle()
        _ = render(kernel: grazingKernel, frequency: 1_000, amplitude: 0.95, blocks: 20, channelCount: 1)
        #expect(grazingKernel.clipEvents == 0, "grazing the soft knee is not clipping")
    }

    @Test("Output never leaves the representable range, whatever the configuration")
    func outputIsAlwaysBounded() {
        let kernel = RealtimeEQKernel()
        kernel.prepare(sampleRate: sampleRate, channelCount: 2)
        kernel.setConfiguration(EQConfiguration(
            graphicGainsDB: [Double](repeating: 12, count: 10),
            parametricFilters: AutoEQReferenceTests.xm5Filters,
            manualPreampDB: 12,
            preampMode: .manual
        ))
        kernel.settle()

        var generator = SystemRandomNumberGenerator()
        for _ in 0..<40 {
            var buffers: [[Float]] = (0..<2).map { _ in
                (0..<blockSize).map { _ in Float.random(in: -1...1, using: &generator) }
            }
            kernel.process(buffers: &buffers)
            for channel in buffers {
                for sample in channel {
                    #expect(sample.isFinite)
                    #expect(abs(sample) <= 1.0)
                }
            }
        }
    }

    @Test("More filters than the kernel can run are dropped rather than overflowing")
    func respectsSectionLimit() {
        let kernel = RealtimeEQKernel()
        kernel.prepare(sampleRate: sampleRate, channelCount: 2)
        let tooMany = (0..<80).map { index in
            FilterSpec(type: .peaking, frequency: 30 + Double(index) * 200, gainDB: 1, q: 2)
        }
        kernel.setConfiguration(EQConfiguration(parametricFilters: tooMany,
                                                manualPreampDB: 0, preampMode: .manual))
        kernel.settle()
        var buffers: [[Float]] = (0..<2).map { _ in [Float](repeating: 0.1, count: blockSize) }
        kernel.process(buffers: &buffers)
        #expect(buffers.allSatisfy { $0.allSatisfy(\.isFinite) })
    }

    @Test("A sample-rate change re-designs the filters rather than keeping stale ones")
    func sampleRateChange() {
        let kernel = RealtimeEQKernel()
        let configuration = EQConfiguration(
            graphicGainsDB: [0, 0, 0, 0, 0, 0, 0, 0, 0, 10], manualPreampDB: 0, preampMode: .manual)

        for rate in [44_100.0, 48_000.0, 96_000.0, 192_000.0] {
            kernel.prepare(sampleRate: rate, channelCount: 1)
            kernel.setConfiguration(configuration)
            kernel.settle()
            #expect(kernel.currentSampleRate == rate)

            var buffers: [[Float]] = [(0..<2_048).map {
                Float(0.2 * sin(2.0 * Double.pi * 1_000 * Double($0) / rate))
            }]
            kernel.process(buffers: &buffers)
            #expect(buffers[0].allSatisfy { $0.isFinite && abs($0) <= 1.0 },
                    Comment(rawValue: "fs \(rate)"))
        }
    }

    @Test("Metering reports the levels actually seen")
    func meteringReflectsSignal() {
        let kernel = RealtimeEQKernel()
        kernel.prepare(sampleRate: sampleRate, channelCount: 1)
        kernel.setConfiguration(EQConfiguration(manualPreampDB: 0, preampMode: .manual))
        kernel.settle()

        var buffers: [[Float]] = [(0..<blockSize).map {
            Float(0.5 * sin(2.0 * Double.pi * 1_000 * Double($0) / sampleRate))
        }]
        kernel.process(buffers: &buffers)
        let levels = kernel.levels()
        #expect(abs(levels.input.peak - 0.5) < 0.02, Comment(rawValue: "\(levels.input.peak)"))
        // RMS of a sine is its amplitude over root two.
        #expect(abs(levels.output.rms - 0.5 / 2.0.squareRoot()) < 0.02,
                Comment(rawValue: "\(levels.output.rms)"))

        var silence: [[Float]] = [[Float](repeating: 0, count: blockSize)]
        kernel.process(buffers: &silence)
        #expect(kernel.levels().output.peak == 0)
    }
}
