import Foundation
import CoreAudio
import AudioToolbox
import AuraEQDSP

/// The state the render callback touches, in one object with everything
/// preallocated.
///
/// Separated from `AudioEngine` deliberately. The engine does Swift things —
/// strings, errors, dictionaries, closures — and none of that may be reachable
/// from the audio thread. This object holds only fixed-size buffers and scalars,
/// so the callback can be read and audited on its own.
///
/// `@unchecked Sendable`: the buffers are written only by the render callback. The
/// counters are naturally aligned 64-bit scalars, so a reader on another thread
/// sees a whole value, never half of one.
final class RenderContext: @unchecked Sendable {

    let kernel: RealtimeEQKernel

    /// Per-channel pointers handed to the kernel. Preallocated; never resized on
    /// the audio thread.
    private let channelPointers: UnsafeMutablePointer<UnsafeMutablePointer<Float>?>
    /// Non-interleaved scratch, used only when a stream turns out to be
    /// interleaved and the audio has to be deinterleaved before processing.
    private let scratch: UnsafeMutablePointer<Float>
    private let scratchCapacityPerChannel: Int
    private let maxChannels: Int

    // Counters read by the UI and the watchdog. Monotonic, so a stale read is
    // still a valid earlier value.
    private(set) var renderedFrames: UInt64 = 0
    private(set) var consecutiveSilentBlocks: UInt64 = 0
    private(set) var nonSilentBlocks: UInt64 = 0
    private(set) var droppedBlocks: UInt64 = 0
    private(set) var lastBlockFrames: UInt32 = 0

    /// Whether processed audio is written to the output device.
    ///
    /// False for the capture check, which uses an *unmuted* tap: the original audio
    /// is still playing, so writing the processed copy as well would play it twice,
    /// a few milliseconds apart. Set only while the device is stopped.
    var outputEnabled = true

    // MARK: Measurement probe
    //
    // Records channel 0 of the tapped input and of the processed output, straight
    // from the live callback, into buffers allocated here. Used to measure the
    // real transfer function of the running engine on real system audio. The
    // audio thread only copies floats into preallocated memory while armed.

    let probeCapacity: Int
    let probeInput: UnsafeMutablePointer<Float>
    let probeOutput: UnsafeMutablePointer<Float>
    private(set) var probeFrames = 0
    /// Set on a normal thread to start a capture; cleared by the audio thread
    /// when the buffers are full.
    var probeArmed = false

    /// Arm the probe. Call only when not armed.
    func armProbe() {
        probeFrames = 0
        probeArmed = true
    }

    init(kernel: RealtimeEQKernel, maxChannels: Int = 8, maxFramesPerBlock: Int = 8_192) {
        self.kernel = kernel
        self.maxChannels = maxChannels
        self.scratchCapacityPerChannel = maxFramesPerBlock
        probeCapacity = 1 << 16
        probeInput = .allocate(capacity: probeCapacity)
        probeInput.initialize(repeating: 0, count: probeCapacity)
        probeOutput = .allocate(capacity: probeCapacity)
        probeOutput.initialize(repeating: 0, count: probeCapacity)
        channelPointers = .allocate(capacity: maxChannels)
        channelPointers.initialize(repeating: nil, count: maxChannels)
        scratch = .allocate(capacity: maxChannels * maxFramesPerBlock)
        scratch.initialize(repeating: 0, count: maxChannels * maxFramesPerBlock)
    }

    deinit {
        channelPointers.deallocate()
        scratch.deallocate()
        probeInput.deallocate()
        probeOutput.deallocate()
    }

    func resetCounters() {
        renderedFrames = 0
        consecutiveSilentBlocks = 0
        nonSilentBlocks = 0
        droppedBlocks = 0
    }

    /// Whether audio has ever actually arrived through the tap.
    ///
    /// This is the signal the permission check waits on: without the System Audio
    /// Recording permission a tap still succeeds and delivers permanent digital
    /// silence, so "the tap was created" proves nothing and "non-silent audio
    /// arrived" proves everything.
    var hasReceivedAudio: Bool { nonSilentBlocks > 0 }

    /// One IO cycle: tapped audio in, equalised audio out.
    ///
    /// Realtime-safe: no allocation, no locks that can block, no logging, no
    /// Foundation. Every pointer it uses was allocated in `init`.
    func render(
        input: UnsafePointer<AudioBufferList>?,
        output: UnsafeMutablePointer<AudioBufferList>?
    ) {
        guard let output else { return }
        let outputBuffers = UnsafeMutableAudioBufferListPointer(output)

        // Silence the output first. Everything after this either fills it with
        // processed audio or leaves silence behind, so a format we cannot handle
        // produces quiet rather than noise.
        for buffer in outputBuffers {
            if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
        }

        guard let input else {
            droppedBlocks &+= 1
            return
        }
        let inputBuffers = UnsafeMutableAudioBufferListPointer(
            UnsafeMutablePointer(mutating: input))

        guard let firstInput = inputBuffers.first, let firstOutput = outputBuffers.first,
              firstInput.mData != nil, firstOutput.mData != nil else {
            droppedBlocks &+= 1
            return
        }

        let inputIsNonInterleaved = inputBuffers.count > 1 || firstInput.mNumberChannels == 1
        let outputIsNonInterleaved = outputBuffers.count > 1 || firstOutput.mNumberChannels == 1

        let inputChannels = inputIsNonInterleaved
            ? inputBuffers.count
            : Int(firstInput.mNumberChannels)
        let outputChannels = outputIsNonInterleaved
            ? outputBuffers.count
            : Int(firstOutput.mNumberChannels)
        let channels = min(inputChannels, outputChannels, maxChannels)
        guard channels > 0 else {
            droppedBlocks &+= 1
            return
        }

        let frames = inputIsNonInterleaved
            ? Int(firstInput.mDataByteSize) / MemoryLayout<Float>.size
            : Int(firstInput.mDataByteSize) / (MemoryLayout<Float>.size * inputChannels)
        let outputFrames = outputIsNonInterleaved
            ? Int(firstOutput.mDataByteSize) / MemoryLayout<Float>.size
            : Int(firstOutput.mDataByteSize) / (MemoryLayout<Float>.size * outputChannels)
        let frameCount = min(frames, outputFrames, scratchCapacityPerChannel)
        guard frameCount > 0 else {
            droppedBlocks &+= 1
            return
        }

        if inputIsNonInterleaved && outputIsNonInterleaved {
            // The common case: copy each tap channel straight into the matching
            // output channel and equalise in place. One copy, no scratch.
            for channel in 0..<channels {
                guard let source = inputBuffers[channel].mData,
                      let destination = outputBuffers[channel].mData else {
                    droppedBlocks &+= 1
                    return
                }
                memcpy(destination, source, frameCount * MemoryLayout<Float>.size)
                channelPointers[channel] = destination.assumingMemoryBound(to: Float.self)
            }
        } else {
            // Deinterleave into scratch, equalise, interleave back out. Slower, but
            // it means an unexpected stream layout degrades to working audio rather
            // than to silence.
            for channel in 0..<channels {
                let destination = scratch.advanced(by: channel * scratchCapacityPerChannel)
                if inputIsNonInterleaved {
                    guard let source = inputBuffers[channel].mData else {
                        droppedBlocks &+= 1
                        return
                    }
                    memcpy(destination, source, frameCount * MemoryLayout<Float>.size)
                } else {
                    guard let source = firstInput.mData?.assumingMemoryBound(to: Float.self) else {
                        droppedBlocks &+= 1
                        return
                    }
                    for frame in 0..<frameCount {
                        destination[frame] = source[frame * inputChannels + channel]
                    }
                }
                channelPointers[channel] = destination
            }
        }

        kernel.process(channels: channelPointers, channelCount: channels, frameCount: frameCount)

        if !(inputIsNonInterleaved && outputIsNonInterleaved) {
            for channel in 0..<channels {
                let source = scratch.advanced(by: channel * scratchCapacityPerChannel)
                if outputIsNonInterleaved {
                    if let destination = outputBuffers[channel].mData {
                        memcpy(destination, source, frameCount * MemoryLayout<Float>.size)
                    }
                } else if let destination = firstOutput.mData?.assumingMemoryBound(to: Float.self) {
                    for frame in 0..<frameCount {
                        destination[frame * outputChannels + channel] = source[frame]
                    }
                }
            }
        }

        // Duplicate the last processed channel into any remaining output channels,
        // so a stereo tap feeding a multi-channel device is not half silent.
        if outputIsNonInterleaved && outputChannels > channels {
            for channel in channels..<min(outputChannels, outputBuffers.count) {
                if let destination = outputBuffers[channel].mData,
                   let source = outputBuffers[channels - 1].mData {
                    memcpy(destination, source, frameCount * MemoryLayout<Float>.size)
                }
            }
        }

        if probeArmed {
            let room = min(frameCount, probeCapacity - probeFrames)
            if room > 0, let processed = channelPointers[0] {
                let destinationIn = probeInput.advanced(by: probeFrames)
                if inputIsNonInterleaved, let source = inputBuffers[0].mData {
                    memcpy(destinationIn, source, room * MemoryLayout<Float>.size)
                } else if let source = firstInput.mData?.assumingMemoryBound(to: Float.self) {
                    for frame in 0..<room { destinationIn[frame] = source[frame * inputChannels] }
                }
                memcpy(probeOutput.advanced(by: probeFrames), processed,
                       room * MemoryLayout<Float>.size)
                probeFrames += room
            }
            if probeFrames >= probeCapacity { probeArmed = false }
        }

        if !outputEnabled {
            for buffer in outputBuffers {
                if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
            }
        }

        renderedFrames &+= UInt64(frameCount)
        lastBlockFrames = UInt32(frameCount)
        if kernel.levels().input.peak > 1e-7 {
            nonSilentBlocks &+= 1
            consecutiveSilentBlocks = 0
        } else {
            consecutiveSilentBlocks &+= 1
        }
    }
}
