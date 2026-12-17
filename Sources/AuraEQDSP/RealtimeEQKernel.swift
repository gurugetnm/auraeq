import Foundation
import os.lock

/// The equaliser as the audio thread sees it.
///
/// Everything this class needs is allocated once in `init`. `process` does no
/// allocation, takes no blocking lock, calls nothing that can page, and logs
/// nothing. All of the expensive work — designing biquads, computing preamp
/// headroom — happens in `setConfiguration`, which is called from a normal thread.
///
/// ### How a parameter change crosses the thread boundary
/// `setConfiguration` writes a complete coefficient set into a staging buffer under
/// an unfair lock. `process` tries that lock with `os_unfair_lock_trylock`: if the
/// writer happens to hold it, the audio thread keeps its current coefficients and
/// picks the change up on the next callback a few milliseconds later. The audio
/// thread therefore never waits on another thread, which is the property that
/// matters — a missed deadline is a dropout, a late parameter is not.
///
/// ### Why it is click-free
/// The section count is fixed at `maxSections`; unused sections hold identity
/// coefficients. That means any configuration can be reached from any other by
/// interpolating coefficients one-to-one, with no section appearing or disappearing.
/// Coefficients are then ramped per sample across the block, which is the same
/// mechanism Accelerate's `vDSP_biquadm` uses for smooth EQ changes.
///
/// `@unchecked Sendable`: the unsafe buffers are partitioned by thread — `process`
/// owns the state and current/target buffers, `setConfiguration` owns the staging
/// buffer, and the lock covers the single hand-off point.
public final class RealtimeEQKernel: @unchecked Sendable {

    /// Ten graphic bands plus a generous parametric allowance.
    public static let maxSections = 32
    public static let maxChannels = 8
    private static let coefficientsPerSection = 5

    // MARK: Audio-thread owned storage

    /// Flat `[(channel * maxSections + section) * 2 + tap]` delay state.
    private let state: UnsafeMutablePointer<Double>
    /// Flat `[section * 5 + k]`, k in b0,b1,b2,a1,a2.
    private let currentCoefficients: UnsafeMutablePointer<Double>
    private let targetCoefficients: UnsafeMutablePointer<Double>
    private let coefficientStep: UnsafeMutablePointer<Double>

    private var sampleRate: Double = 48_000
    private var channelCount: Int = 2
    /// Sections that are not identity in either the current or the target set.
    private var activeSections: Int = 0
    private var rampSamplesRemaining: Int = 0
    private var rampLengthSamples: Int = 1_440   // 30 ms at 48 kHz
    private var preampGain = SmoothedValue(value: 1)
    private var wetMix = SmoothedValue(value: 1)
    private var stateNeedsReset = true
    private var isCurrentlyEnabled = true

    // MARK: Hand-off

    private let lock = UnsafeMutablePointer<os_unfair_lock_s>.allocate(capacity: 1)
    private let stagedCoefficients: UnsafeMutablePointer<Double>
    private var stagedSectionCount = 0
    private var stagedPreampGain: Double = 1
    private var stagedEnabled = true
    private var stagedLimiterActive = false
    private var hasStagedUpdate = false

    // MARK: Metering
    //
    // Each field is a naturally aligned 64-bit scalar, so on arm64 a single load or
    // store cannot tear. The meters are allowed to read a block where `peak` is from
    // one callback and `rms` from the next; for a level display that is invisible,
    // and it buys the audio thread a write with no synchronisation at all.

    // MARK: Output limiter (audio-thread owned)
    //
    // A stereo-linked look-ahead peak limiter after the filters. The audio is
    // delayed by `lookahead - 1` frames; the gain is the box-filtered running
    // minimum of the gain each incoming frame needs. That construction guarantees
    // the gain has already fallen to what a peak needs by the time the peak leaves
    // the delay line, so no output sample exceeds `limiterThreshold`, with no
    // instantaneous gain jumps (a jump would be audible as a click).
    //
    // The delay is always in the path, limiter active or not, so latency never
    // changes when a preset is switched: a latency change mid-stream is a click.

    public static let maxLookahead = 512
    /// −1 dBFS: just below the soft clipper's knee, so the soft clipper only
    /// ever sees what the limiter could not catch (nothing, in exact arithmetic).
    public static let limiterThreshold = 0.891_250_938
    private let delayLine: UnsafeMutablePointer<Double>
    private var delayLength = 63
    private var delayIndex = 0
    private var lookahead = 64
    private let holdValues: UnsafeMutablePointer<Double>
    private let holdTimes: UnsafeMutablePointer<Int>
    private var holdHead = 0
    private var holdCount = 0
    private let boxRing: UnsafeMutablePointer<Double>
    private var boxIndex = 0
    private var boxSum = 64.0
    private var limiterGain = 1.0
    private var releaseCoefficient = 0.0002
    private var frameCounter = 0
    private var limiterActive = false
    private var limiterNeedsReset = true
    private let frameScratch: UnsafeMutablePointer<Double>
    private var limitedBlockCount: UInt64 = 0
    private var currentGainReduction: Double = 1

    private var inputPeak: Double = 0
    private var outputPeak: Double = 0
    private var outputRMS: Double = 0
    private var clipEventCount: UInt64 = 0

    public init() {
        let stateCount = RealtimeEQKernel.maxChannels * RealtimeEQKernel.maxSections * 2
        let coefficientCount = RealtimeEQKernel.maxSections * RealtimeEQKernel.coefficientsPerSection

        state = .allocate(capacity: stateCount)
        state.initialize(repeating: 0, count: stateCount)
        currentCoefficients = .allocate(capacity: coefficientCount)
        targetCoefficients = .allocate(capacity: coefficientCount)
        coefficientStep = .allocate(capacity: coefficientCount)
        stagedCoefficients = .allocate(capacity: coefficientCount)
        currentCoefficients.initialize(repeating: 0, count: coefficientCount)
        targetCoefficients.initialize(repeating: 0, count: coefficientCount)
        coefficientStep.initialize(repeating: 0, count: coefficientCount)
        stagedCoefficients.initialize(repeating: 0, count: coefficientCount)
        lock.initialize(to: os_unfair_lock_s())

        let maxLookahead = RealtimeEQKernel.maxLookahead
        delayLine = .allocate(capacity: RealtimeEQKernel.maxChannels * maxLookahead)
        delayLine.initialize(repeating: 0, count: RealtimeEQKernel.maxChannels * maxLookahead)
        holdValues = .allocate(capacity: maxLookahead + 1)
        holdValues.initialize(repeating: 1, count: maxLookahead + 1)
        holdTimes = .allocate(capacity: maxLookahead + 1)
        holdTimes.initialize(repeating: 0, count: maxLookahead + 1)
        boxRing = .allocate(capacity: maxLookahead)
        boxRing.initialize(repeating: 1, count: maxLookahead)
        frameScratch = .allocate(capacity: RealtimeEQKernel.maxChannels)
        frameScratch.initialize(repeating: 0, count: RealtimeEQKernel.maxChannels)

        writeIdentity(into: currentCoefficients)
        writeIdentity(into: targetCoefficients)
        writeIdentity(into: stagedCoefficients)
    }

    deinit {
        state.deallocate()
        currentCoefficients.deallocate()
        targetCoefficients.deallocate()
        coefficientStep.deallocate()
        stagedCoefficients.deallocate()
        lock.deallocate()
        delayLine.deallocate()
        holdValues.deallocate()
        holdTimes.deallocate()
        boxRing.deallocate()
        frameScratch.deallocate()
    }

    private func writeIdentity(into buffer: UnsafeMutablePointer<Double>) {
        for section in 0..<RealtimeEQKernel.maxSections {
            let base = section * RealtimeEQKernel.coefficientsPerSection
            buffer[base + 0] = 1
            buffer[base + 1] = 0
            buffer[base + 2] = 0
            buffer[base + 3] = 0
            buffer[base + 4] = 0
        }
    }

    // MARK: - Setup (not the audio thread)

    /// Called when the stream format is known or changes.
    ///
    /// Safe only while IO is stopped: it snaps the smoothers and clears state rather
    /// than ramping, because there is no continuous signal to be clicked.
    public func prepare(sampleRate: Double, channelCount: Int, rampSeconds: Double = 0.03) {
        self.sampleRate = sampleRate > 0 ? sampleRate : 48_000
        self.channelCount = min(max(channelCount, 1), RealtimeEQKernel.maxChannels)
        self.rampLengthSamples = max(1, Int(self.sampleRate * max(0.001, rampSeconds)))
        preampGain.setSampleRate(self.sampleRate, timeConstant: 0.02)
        wetMix.setSampleRate(self.sampleRate, timeConstant: 0.02)
        rampSamplesRemaining = 0
        stateNeedsReset = true
        // 1.5 ms of look-ahead: long enough for a transparent attack, short enough
        // that the added latency is negligible next to the output device's own.
        lookahead = min(RealtimeEQKernel.maxLookahead, max(2, Int((self.sampleRate * 0.0015).rounded())))
        delayLength = lookahead - 1
        // 100 ms release time constant.
        releaseCoefficient = 1 - exp(-1 / (self.sampleRate * 0.1))
        delayLine.update(repeating: 0, count: RealtimeEQKernel.maxChannels * RealtimeEQKernel.maxLookahead)
        delayIndex = 0
        limiterNeedsReset = true
    }

    public var currentSampleRate: Double { sampleRate }

    /// Frames of delay the kernel adds: the limiter's look-ahead. Constant for a
    /// given sample rate, whatever the configuration.
    public var latencyFrames: Int { delayLength }

    /// Blocks in which the limiter reduced the gain by more than 0.1 dB.
    public var limitedBlocks: UInt64 { limitedBlockCount }

    /// The limiter's gain reduction in the most recent block, in decibels (≤ 0).
    public var limiterGainReductionDB: Double { 20 * log10(max(currentGainReduction, 1e-6)) }

    /// Design a configuration's coefficients and stage them for the audio thread.
    ///
    /// All of the `pow`, `sin`, `log10` and array work happens here, on the caller's
    /// thread. The audio thread only ever copies doubles.
    public func setConfiguration(_ configuration: EQConfiguration) {
        let specs = configuration.isEnabled ? configuration.allFilterSpecs() : []
        let limited = Array(specs.prefix(RealtimeEQKernel.maxSections))
        let preampDB = PreampCalculator.effectivePreampDB(for: configuration, sampleRate: sampleRate)
        let gain = PreampCalculator.linearGain(fromDB: preampDB)

        os_unfair_lock_lock(lock)
        writeIdentity(into: stagedCoefficients)
        for (index, spec) in limited.enumerated() {
            let coefficients = BiquadDesigner.coefficients(for: spec, sampleRate: sampleRate)
            let base = index * RealtimeEQKernel.coefficientsPerSection
            stagedCoefficients[base + 0] = coefficients.b0
            stagedCoefficients[base + 1] = coefficients.b1
            stagedCoefficients[base + 2] = coefficients.b2
            stagedCoefficients[base + 3] = coefficients.a1
            stagedCoefficients[base + 4] = coefficients.a2
        }
        stagedSectionCount = limited.count
        stagedPreampGain = gain
        stagedEnabled = configuration.isEnabled
        // Guard every configuration that can change levels. Flat and bypass are
        // left alone so they stay bit-exact (apart from the constant delay).
        stagedLimiterActive = configuration.isEnabled && !configuration.isFlat
            || (configuration.isEnabled && preampDB > 0)
        hasStagedUpdate = true
        os_unfair_lock_unlock(lock)
    }

    /// Current meter values. Safe to call from any thread.
    public func levels() -> (input: LevelReading, output: LevelReading) {
        let clipped = clipEventCount
        return (
            LevelReading(peak: inputPeak, rms: 0, didClip: false),
            LevelReading(peak: outputPeak, rms: outputRMS, didClip: clipped != lastSeenClipCount)
        )
    }

    private var lastSeenClipCount: UInt64 = 0

    /// Total blocks in which the soft clipper engaged, since launch.
    public var clipEvents: UInt64 { clipEventCount }

    public func acknowledgeClipEvents() { lastSeenClipCount = clipEventCount }

    // MARK: - Audio thread

    /// Pick up any staged configuration. Never blocks.
    @inline(__always)
    private func pollForUpdate() {
        guard os_unfair_lock_trylock(lock) else { return }
        if hasStagedUpdate {
            let count = RealtimeEQKernel.maxSections * RealtimeEQKernel.coefficientsPerSection
            targetCoefficients.update(from: stagedCoefficients, count: count)
            // Run every section that is non-identity in either set, so a band being
            // switched off still gets ramped back to identity instead of jumping.
            activeSections = max(activeSections, stagedSectionCount)
            preampGain.setTarget(stagedPreampGain)
            wetMix.setTarget(stagedEnabled ? 1 : 0)
            isCurrentlyEnabled = stagedEnabled
            limiterActive = stagedLimiterActive
            rampSamplesRemaining = rampLengthSamples
            hasStagedUpdate = false
        }
        os_unfair_lock_unlock(lock)
    }

    /// Process interleaved-by-channel-pointer audio in place.
    ///
    /// - Parameters:
    ///   - channels: one pointer per channel, each with at least `frameCount` floats.
    ///     Non-interleaved, which is what a Core Audio `AudioBufferList` from a tap
    ///     gives for a multi-channel float stream.
    ///   - frameCount: frames to process.
    ///
    /// Realtime-safe: no allocation, no locking that can block, no Foundation calls.
    public func process(channels: UnsafeMutablePointer<UnsafeMutablePointer<Float>?>, channelCount: Int, frameCount: Int) {
        pollForUpdate()

        let usableChannels = min(channelCount, self.channelCount)
        guard frameCount > 0, usableChannels > 0 else { return }

        if stateNeedsReset {
            let stateCount = RealtimeEQKernel.maxChannels * RealtimeEQKernel.maxSections * 2
            state.update(repeating: 0, count: stateCount)
            stateNeedsReset = false
        }

        let sections = activeSections
        let coefficientCount = sections * RealtimeEQKernel.coefficientsPerSection

        // Set up a per-sample linear coefficient ramp for this block.
        var isRamping = false
        if rampSamplesRemaining > 0 && coefficientCount > 0 {
            let rampFrames = min(rampSamplesRemaining, frameCount)
            let inverse = 1.0 / Double(rampFrames)
            for index in 0..<coefficientCount {
                coefficientStep[index] = (targetCoefficients[index] - currentCoefficients[index]) * inverse
            }
            isRamping = true
            rampSamplesRemaining -= rampFrames
        }

        var blockInputPeak = 0.0
        var blockOutputPeak = 0.0
        var blockSumOfSquares = 0.0
        var blockDidClip = false

        // Fully bypassed and settled: pass through, meter, and let the filter state
        // go stale. It is reset on the way back in, where the wet ramp hides it.
        let fullyBypassed = !isCurrentlyEnabled && wetMix.hasSettled && wetMix.current < 1e-6
        if fullyBypassed {
            stateNeedsReset = true
            limiterNeedsReset = true
            // Through the delay line only, so latency matches the processing path.
            let startIndex = delayIndex
            for channel in 0..<usableChannels {
                guard let pointer = channels[channel] else { continue }
                let line = delayLine.advanced(by: channel * RealtimeEQKernel.maxLookahead)
                var index = startIndex
                for frame in 0..<frameCount {
                    let value = Double(pointer[frame])
                    let magnitude = abs(value)
                    if magnitude > blockInputPeak { blockInputPeak = magnitude }
                    let delayed = line[index]
                    line[index] = value
                    index += 1
                    if index == delayLength { index = 0 }
                    blockSumOfSquares += delayed * delayed
                    pointer[frame] = Float(delayed)
                }
            }
            delayIndex = (startIndex + frameCount) % delayLength
            currentGainReduction = 1
            inputPeak = blockInputPeak
            outputPeak = blockInputPeak
            outputRMS = (blockSumOfSquares / Double(frameCount * usableChannels)).squareRoot()
            return
        }

        if limiterNeedsReset {
            resetLimiter()
            limiterNeedsReset = false
        }
        var blockMinimumGain = 1.0

        for frame in 0..<frameCount {
            if isRamping {
                for index in 0..<coefficientCount {
                    currentCoefficients[index] += coefficientStep[index]
                }
            }
            let preamp = preampGain.next()
            let wet = wetMix.next()
            let dry = 1.0 - wet

            // 1. Filter every channel of this frame.
            var framePeak = 0.0
            for channel in 0..<usableChannels {
                guard let pointer = channels[channel] else { frameScratch[channel] = 0; continue }
                let input = Double(pointer[frame])
                let magnitude = abs(input)
                if magnitude > blockInputPeak { blockInputPeak = magnitude }

                var value = input * preamp
                let stateBase = channel * RealtimeEQKernel.maxSections * 2
                for section in 0..<sections {
                    let coefficientBase = section * RealtimeEQKernel.coefficientsPerSection
                    let s1Index = stateBase + section * 2
                    let s2Index = s1Index + 1
                    let output = currentCoefficients[coefficientBase] * value + state[s1Index]
                    state[s1Index] = currentCoefficients[coefficientBase + 1] * value
                        - currentCoefficients[coefficientBase + 3] * output + state[s2Index]
                    state[s2Index] = currentCoefficients[coefficientBase + 2] * value
                        - currentCoefficients[coefficientBase + 4] * output
                    value = output
                }
                // Crossfade with the untouched input so enable/disable and device
                // changes are smooth rather than stepped.
                let mixed = value * wet + input * dry
                frameScratch[channel] = mixed
                let mixedMagnitude = abs(mixed)
                if mixedMagnitude > framePeak { framePeak = mixedMagnitude }
            }

            // 2. The gain this frame needs, linked across channels so the stereo
            //    image does not shift when one side is limited.
            let required = (limiterActive && framePeak > RealtimeEQKernel.limiterThreshold)
                ? RealtimeEQKernel.limiterThreshold / framePeak
                : 1.0
            let gain = nextLimiterGain(required: required)
            if gain < blockMinimumGain { blockMinimumGain = gain }

            // 3. Delay, apply the gain, protect, write.
            for channel in 0..<usableChannels {
                guard let pointer = channels[channel] else { continue }
                let line = delayLine.advanced(by: channel * RealtimeEQKernel.maxLookahead)
                let delayed = line[delayIndex]
                line[delayIndex] = frameScratch[channel]
                var result = delayed * gain
                // A sample past full scale is clipping; the indicator lights only
                // for that, not for a -1 dBFS peak.
                if abs(result) > 1.0 { blockDidClip = true }
                // The soft clipper is a backstop behind the limiter, which already
                // holds everything at or below its knee. With the limiter off (Flat,
                // or the crossfade into bypass) nothing is reshaped: running it
                // there distorted every peak between -1 and 0 dBFS of loud masters
                // on Flat, a bug found by the bit-exact test on 2026-12-17.
                if limiterActive && abs(result) > OutputSafety.kneeStart {
                    result = OutputSafety.softClip(result)
                }
                result = OutputSafety.sanitise(result)

                let outputMagnitude = abs(result)
                if outputMagnitude > blockOutputPeak { blockOutputPeak = outputMagnitude }
                blockSumOfSquares += result * result
                pointer[frame] = Float(result)
            }
            delayIndex += 1
            if delayIndex == delayLength { delayIndex = 0 }
        }

        currentGainReduction = blockMinimumGain
        if blockMinimumGain < 0.988_553_1 { limitedBlockCount &+= 1 }   // −0.1 dB

        if isRamping && rampSamplesRemaining == 0 {
            currentCoefficients.update(from: targetCoefficients, count: coefficientCount)
            // Shrink the active window once the ramp has landed, so sections that are
            // now identity stop costing anything.
            var highest = 0
            for section in 0..<RealtimeEQKernel.maxSections {
                let base = section * RealtimeEQKernel.coefficientsPerSection
                let isIdentity = currentCoefficients[base] == 1
                    && currentCoefficients[base + 1] == 0
                    && currentCoefficients[base + 2] == 0
                    && currentCoefficients[base + 3] == 0
                    && currentCoefficients[base + 4] == 0
                if !isIdentity { highest = section + 1 }
            }
            activeSections = highest
        }

        inputPeak = blockInputPeak
        outputPeak = blockOutputPeak
        outputRMS = (blockSumOfSquares / Double(frameCount * usableChannels)).squareRoot()
        if blockDidClip { clipEventCount &+= 1 }
    }

    // MARK: Limiter internals (audio thread)

    private func resetLimiter() {
        holdHead = 0
        holdCount = 0
        boxRing.update(repeating: 1, count: lookahead)
        boxIndex = 0
        boxSum = Double(lookahead)
        limiterGain = 1
    }

    /// Advance the limiter by one frame. `required` is the gain the frame now
    /// entering the delay line needs; the result is the gain to apply to the frame
    /// now leaving it.
    @inline(__always)
    private func nextLimiterGain(required: Double) -> Double {
        let now = frameCounter
        frameCounter &+= 1
        let capacity = RealtimeEQKernel.maxLookahead + 1

        // Running minimum over the last `lookahead` frames: a monotonic deque.
        while holdCount > 0 {
            let back = (holdHead + holdCount - 1) % capacity
            if holdValues[back] >= required { holdCount -= 1 } else { break }
        }
        let slot = (holdHead + holdCount) % capacity
        holdValues[slot] = required
        holdTimes[slot] = now
        holdCount += 1
        if holdTimes[holdHead] <= now - lookahead {
            holdHead = (holdHead + 1) % capacity
            holdCount -= 1
        }
        let held = holdValues[holdHead]

        // Box filter of the same length: the gain ramps down smoothly and has
        // reached `held` exactly when the frame that needed it leaves the delay.
        boxSum += held - boxRing[boxIndex]
        boxRing[boxIndex] = held
        boxIndex += 1
        if boxIndex == lookahead {
            boxIndex = 0
            // Recompute exactly once per period so rounding cannot accumulate.
            var sum = 0.0
            for index in 0..<lookahead { sum += boxRing[index] }
            boxSum = sum
        }
        let target = min(1.0, boxSum / Double(lookahead))

        // Fall with the box filter; recover with a 100 ms release.
        if target < limiterGain {
            limiterGain = target
        } else if limiterGain < 1 {
            limiterGain += (target - limiterGain) * releaseCoefficient
            if target == 1, limiterGain > 0.999_999 { limiterGain = 1 }
        }
        return limiterGain
    }

    /// Convenience wrapper for tests and the benchmark harness.
    public func process(buffers: inout [[Float]]) {
        guard !buffers.isEmpty else { return }
        let frameCount = buffers[0].count
        let channelCount = buffers.count
        var pointers = [UnsafeMutablePointer<Float>?](repeating: nil, count: channelCount)
        withUnsafeTemporaryAllocation(of: Float.self, capacity: frameCount * channelCount) { scratch in
            for channel in 0..<channelCount {
                let base = scratch.baseAddress!.advanced(by: channel * frameCount)
                base.update(from: buffers[channel], count: frameCount)
                pointers[channel] = base
            }
            pointers.withUnsafeMutableBufferPointer { pointerBuffer in
                process(channels: pointerBuffer.baseAddress!, channelCount: channelCount, frameCount: frameCount)
            }
            for channel in 0..<channelCount {
                let base = scratch.baseAddress!.advanced(by: channel * frameCount)
                for frame in 0..<frameCount { buffers[channel][frame] = base[frame] }
            }
        }
    }

    /// Settle the smoothers and the coefficient ramp without pushing audio through.
    /// Tests use this to measure the steady-state response of a configuration.
    public func settle() {
        let coefficientCount = RealtimeEQKernel.maxSections * RealtimeEQKernel.coefficientsPerSection
        pollForUpdate()
        currentCoefficients.update(from: targetCoefficients, count: coefficientCount)
        rampSamplesRemaining = 0
        preampGain.snap(to: preampGain.target)
        wetMix.snap(to: wetMix.target)
    }
}
