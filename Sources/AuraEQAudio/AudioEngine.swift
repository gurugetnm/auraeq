import Foundation
import CoreAudio
import AudioToolbox
import AuraEQDSP
import AuraEQCore

/// Owns the capture-process-replay loop and everything that can go wrong with it.
///
/// ### Threading
/// Every HAL call runs on `halQueue`, a dedicated serial queue. This is not a
/// style choice: creating an aggregate device makes Core Audio call back into the
/// process, and doing it on the main queue deadlocks the whole app. The render
/// callback runs on Core Audio's own realtime thread and touches only
/// `RenderContext`.
///
/// ### What it refuses to do
/// It will not create a muting tap until audio has been observed arriving through
/// an unmuted one. Without the System Audio Recording permission a tap is created
/// successfully and then delivers digital silence for ever; muting the output on
/// top of that gives a silent Mac with no visible cause and no error to show.
///
/// And every start, even with the permission confirmed, begins unmuted with
/// AuraEQ's own output silent (standby), and engages the mute only on the first
/// IO cycle. Measured 2026-12-17: with nothing playing, the tap's IO does not run
/// at all until some process starts audio, so "no IO yet" cannot tell a quiet Mac
/// from a refused permission. Standby is harmless in both cases.
public final class AudioEngine {

    public enum State: Equatable, Sendable {
        /// Not running. System audio is untouched.
        case stopped
        /// Starting up; audio is untouched until this completes.
        case starting
        /// Running and equalising.
        case running
        /// Running, but passing audio through unprocessed.
        case bypassed
        /// Could not start, or had to stop. System audio is untouched.
        case failed(reason: String)

        public var isActive: Bool {
            switch self {
            case .running, .bypassed: return true
            case .stopped, .starting, .failed: return false
            }
        }
    }

    /// What a built engine is doing, finer than `State`.
    ///
    /// The lifecycle, in the terms of the multipoint work (docs/RELIABILITY_REPORT.md):
    /// Idle = `State.stopped`; Error = `State.failed`; Bypassed = `State.bypassed`;
    /// Processing, Suspended (`waitingForAudio`), Suspending, Resuming and
    /// Recovering are below. Suspending and resuming are transient: each is one
    /// pass on `halQueue`, never anything on the audio thread.
    public enum Activity: String, Equatable, Sendable {
        /// No engine built. System audio is untouched.
        case idle
        /// Tap and aggregate built and started, but no IO is running because
        /// nothing is playing, so the output device is released (a Bluetooth
        /// stream closes). The tap is unmuted and AuraEQ's output silent, so
        /// this state can never mute anything. The first IO wakes it.
        case waitingForAudio
        /// IO running, tap muted, equalising (or bypassing).
        case processing
        /// Releasing the output after the Mac went idle.
        case suspending
        /// IO started again; engaging the mute.
        case resuming
        /// Rebuilding after a device, rate or system change.
        case recovering
    }

    /// Why the engine cannot run, in terms that can be shown to a user.
    public enum StartFailure: Error, LocalizedError, Equatable {
        case noOutputDevice
        case unsupportedSystemVersion
        case permissionNotConfirmed
        case tapCreationFailed(String)
        case aggregateCreationFailed(String)
        case ioProcFailed(String)
        case deviceStartFailed(String)
        case ownProcessNotExcludable

        public var errorDescription: String? {
            switch self {
            case .noOutputDevice:
                return "There is no audio output device to equalise."
            case .unsupportedSystemVersion:
                return "AuraEQ needs macOS 14.2 or later, which is when Core Audio gained "
                    + "process taps. There is no way to do this on an earlier version without "
                    + "installing an audio driver."
            case .permissionNotConfirmed:
                return "AuraEQ has not yet confirmed that it can capture system audio. "
                    + "Run the audio check in Settings first."
            case .tapCreationFailed(let detail):
                return "Could not create the audio tap: \(detail)"
            case .aggregateCreationFailed(let detail):
                return "Could not create the audio device: \(detail)"
            case .ioProcFailed(let detail):
                return "Could not install the audio callback: \(detail)"
            case .deviceStartFailed(let detail):
                return "Could not start audio: \(detail)"
            case .ownProcessNotExcludable:
                return "Core Audio has no process object for AuraEQ yet, so AuraEQ cannot "
                    + "leave its own output out of the tap. Starting anyway would feed its "
                    + "output back into itself, so it has not started."
            }
        }
    }

    /// A snapshot for the diagnostics panel. Every field is a reading, not an
    /// estimate; anything unknown is nil rather than a plausible-looking number.
    public struct Diagnostics: Sendable, Equatable {
        public var state: State
        public var outputDeviceName: String?
        public var outputDeviceUID: String?
        public var tapSampleRate: Double?
        public var tapChannelCount: Int?
        public var aggregateBufferFrames: UInt32?
        /// Output latency the HAL reports for the aggregate, in frames.
        public var reportedLatencyFrames: UInt32?
        public var renderedFrames: UInt64
        public var droppedBlocks: UInt64
        public var consecutiveSilentBlocks: UInt64
        public var hasReceivedAudio: Bool
        public var clipEvents: UInt64
        /// Blocks in which the output limiter reduced the gain by more than 0.1 dB.
        public var limitedBlocks: UInt64 = 0
        /// Constant delay the kernel adds (the limiter's look-ahead), in frames.
        public var kernelLatencyFrames: Int = 0
        public var activity: Activity = .idle
        /// Times the output was released because the Mac went idle.
        public var suspendCount: UInt64 = 0
        /// Times processing resumed after such a release.
        public var resumeCount: UInt64 = 0
        public var silenceGuardCount: UInt64 = 0
        public var isGuardingSilence: Bool = false
        public var lastMuteSwitchError: String?
        /// How many of this process's audio objects the current tap excludes.
        /// Must be at least 1 while muting, or AuraEQ would capture itself.
        public var excludedProcessCount: Int?
        /// Whether the current tap mutes the original audio (equalising) or not
        /// (the capture check).
        public var tapIsMuting: Bool?
        /// Seconds from starting the device to its first IO cycle (to within
        /// the 50 ms the start-up check polls at). Nil until IO has run.
        public var firstIOLatency: TimeInterval?

        /// Reported latency in milliseconds, when the HAL gave us both a latency
        /// and a sample rate. Nil otherwise — not zero.
        public var reportedLatencyMilliseconds: Double? {
            guard let frames = reportedLatencyFrames, let rate = tapSampleRate, rate > 0 else {
                return nil
            }
            return Double(frames) / rate * 1_000.0
        }
    }

    // MARK: - Configuration

    private let halQueue = DispatchQueue(
        label: "com.gurugetnm.auraeq.hal", qos: .userInitiated)
    private let notificationQueue = DispatchQueue(
        label: "com.gurugetnm.auraeq.hal.notifications", qos: .userInitiated)

    private let kernel = RealtimeEQKernel()
    private let renderContext: RenderContext

    private var tap: ProcessTap?
    private var aggregate: AggregateDevice?
    private var ioProcID: AudioDeviceIOProcID?
    private var isDeviceStarted = false

    private var defaultDeviceListener: SystemAudioDevices.ListenerToken?
    private var deviceListListener: SystemAudioDevices.ListenerToken?
    private var sampleRateListener: SystemAudioDevices.ListenerToken?

    private var currentDevice: AudioDeviceDescriptor?
    private var pendingConfiguration: EQConfiguration = .flat
    private var restartWorkItem: DispatchWorkItem?

    /// Set once audio has been seen arriving through a tap. Persisted by the app so
    /// the check is not repeated on every launch.
    private var captureConfirmed: Bool

    private var state: State = .stopped {
        didSet {
            guard state != oldValue else { return }
            let newState = state
            onStateChange?(newState)
        }
    }

    /// Called on `halQueue` whenever the engine's state changes. The app is
    /// responsible for hopping to the main actor.
    public var onStateChange: ((State) -> Void)?

    private var activity: Activity = .idle {
        didSet {
            guard activity != oldValue else { return }
            onActivityChange?(activity)
        }
    }
    /// Called on `halQueue` whenever `Activity` changes.
    public var onActivityChange: ((Activity) -> Void)?

    // MARK: Idle release (Bluetooth multipoint)

    private var idlePolicy = OutputIdlePolicy()
    private var idleTracker = OutputIdleTracker(policy: OutputIdlePolicy())
    private var idleTimer: DispatchSourceTimer?
    private static let idlePollInterval: TimeInterval = 0.5
    /// Listens for the output device starting while the engine is dormant.
    private var dormantListener: SystemAudioDevices.ListenerToken?
    /// Each wait for first IO carries a generation, so a listener wake-up can
    /// replace a slow poll chain instead of running beside it.
    private var engageGeneration: UInt64 = 0
    private var dormantListenerSerial: UInt64 = 0
    private var fastPollUntil: Date = .distantPast
    private var suspendCount: UInt64 = 0
    private var resumeCount: UInt64 = 0
    /// The current engine was built by an idle release, so its first IO is a
    /// resume. Cleared by any other rebuild.
    private var builtBySuspend = false
    /// The last failure to change the live tap's mute, for the diagnostics.
    private var lastMuteSwitchError: String?
    /// The silence guard has unmuted the tap while IO keeps running; waiting
    /// for real signal to engage the mute again. See `silenceGuardLocked`.
    private var isGuardingSilence = false
    private var guardBaselineNonSilentBlocks: UInt64 = 0
    private var guardStartedAt = Date.distantPast
    /// Seconds of digital silence from the tap, while another process is
    /// running output, before the mute is lifted.
    private static let silenceGuardAfter: TimeInterval = 2.0
    private var silenceGuardCount: UInt64 = 0
    /// Since when the output device has been running for another client while
    /// this engine still has no IO. Audio is playing and the tap is not given
    /// it: a refused permission, or the HAL not scheduling us.
    private var noIOWhileDeviceRunningSince: Date?
    /// One rebuild has already been tried for the current no-IO episode.
    private var noIORecoveryAttempted = false
    /// How long audio may play without reaching the tap before AuraEQ acts.
    private static let noIOTolerance: TimeInterval = 4
    /// Called on `halQueue` when audio is playing but AuraEQ cannot capture it
    /// even after rebuilding. The engine has torn itself down (native audio).
    public var onCaptureBlocked: (() -> Void)?
    /// Called when the output device changes, so the app can switch profiles.
    public var onOutputDeviceChange: ((AudioDeviceDescriptor?) -> Void)?

    public init(captureConfirmed: Bool) {
        self.captureConfirmed = captureConfirmed
        self.renderContext = RenderContext(kernel: kernel)
    }

    deinit {
        // Best effort. The real guarantee is the tap's mutedWhenTapped behaviour:
        // once this process stops rendering, the mute releases by itself.
        halQueue.sync { teardownLocked() }
    }

    public static var isSupportedSystem: Bool {
        if #available(macOS 14.2, *) { return true }
        return false
    }

    // MARK: - Public control
    //
    // All of these are asynchronous because every one of them ends in a HAL call
    // that must not run on the caller's thread if that thread is the main one.

    /// When to release the output while nothing plays. See `OutputIdlePolicy`.
    public func setIdlePolicy(_ policy: OutputIdlePolicy) {
        halQueue.async {
            guard policy != self.idlePolicy else { return }
            self.idlePolicy = policy
            self.idleTracker = OutputIdleTracker(policy: policy)
            self.updateIdleMonitorLocked()
        }
    }

    public func setCaptureConfirmed(_ confirmed: Bool) {
        halQueue.async { self.captureConfirmed = confirmed }
    }

    /// Apply a configuration. Cheap and safe to call on every slider movement:
    /// the coefficient design happens here, and the audio thread only copies.
    public func apply(_ configuration: EQConfiguration) {
        halQueue.async {
            self.pendingConfiguration = configuration
            self.kernel.setConfiguration(configuration)
            if self.state.isActive {
                self.state = configuration.isEnabled ? .running : .bypassed
            }
        }
    }

    /// Current meter values, read without touching `halQueue`.
    ///
    /// The kernel's meter fields are naturally aligned scalars written by the audio
    /// thread, so reading them from the main thread cannot tear. Going through the
    /// HAL queue would be pointless indirection twenty times a second.
    public func currentLevels() -> (input: LevelReading, output: LevelReading) {
        kernel.levels()
    }

    /// Clip events counted by the kernel, read without touching `halQueue`, for
    /// the same reason as `currentLevels`.
    public func currentClipEventCount() -> UInt64 {
        kernel.clipEvents
    }

    /// The limiter's gain reduction in the most recent block, read without
    /// touching `halQueue`.
    public func currentLimiterGainReductionDB() -> Double {
        kernel.limiterGainReductionDB
    }

    public func currentState(_ completion: @escaping (State) -> Void) {
        halQueue.async { completion(self.state) }
    }

    public func diagnostics(_ completion: @escaping (Diagnostics) -> Void) {
        halQueue.async {
            completion(Diagnostics(
                state: self.state,
                outputDeviceName: self.currentDevice?.name,
                outputDeviceUID: self.currentDevice?.uid,
                tapSampleRate: self.tap?.sampleRate,
                tapChannelCount: self.tap?.channelCount,
                aggregateBufferFrames: try? self.aggregate?.bufferFrameSize(),
                reportedLatencyFrames: self.aggregate?.outputLatencyFrames(),
                renderedFrames: self.renderContext.renderedFrames,
                droppedBlocks: self.renderContext.droppedBlocks,
                consecutiveSilentBlocks: self.renderContext.consecutiveSilentBlocks,
                hasReceivedAudio: self.renderContext.hasReceivedAudio,
                clipEvents: self.kernel.clipEvents,
                limitedBlocks: self.kernel.limitedBlocks,
                kernelLatencyFrames: self.kernel.latencyFrames,
                activity: self.activity,
                suspendCount: self.suspendCount,
                resumeCount: self.resumeCount,
                silenceGuardCount: self.silenceGuardCount,
                isGuardingSilence: self.isGuardingSilence,
                lastMuteSwitchError: self.lastMuteSwitchError,
                excludedProcessCount: self.tap?.excludedProcessCount,
                tapIsMuting: self.tap.map { $0.muteBehaviour == .mutedWhenTapped && self.renderContext.outputEnabled },
                firstIOLatency: self.firstIOLatency
            ))
        }
    }

    /// Start equalising the current default output device.
    public func start(completion: ((Result<Void, StartFailure>) -> Void)? = nil) {
        halQueue.async {
            let result = self.startLocked(muting: true)
            completion?(result)
        }
    }

    public func stop(completion: (() -> Void)? = nil) {
        halQueue.async {
            self.teardownLocked()
            self.state = .stopped
            completion?()
        }
    }

    /// Install the listeners that keep the engine attached to the right device.
    public func beginObservingDeviceChanges() {
        halQueue.async { self.installListenersLocked() }
    }

    /// What a capture check found.
    ///
    /// The three cases are genuinely distinguishable, which was established by
    /// measurement rather than assumed. Community write-ups describe a tap without
    /// the System Audio Recording permission as "delivering silence"; what actually
    /// happens on macOS 27.2 is that **the IOProc is never invoked at all**. The
    /// tap is created, the aggregate is created, `AudioDeviceStart` returns
    /// `noErr`, and then no IO cycle ever runs.
    ///
    /// That is a much more useful signal than silence, because an IO cycle happens
    /// on the device's clock whether or not anything is playing. So:
    ///
    /// * no IO cycles at all  -> capture is blocked, which means the permission;
    /// * IO cycles but silence -> capture works, nothing was playing;
    /// * IO cycles with audio  -> capture works, confirmed end to end.
    public enum CaptureCheck: Equatable, Sendable {
        /// Audio arrived through the tap. Capture is confirmed.
        case audioCaptured
        /// The render callback ran, so capture works, but every block was silent.
        /// Nothing was playing — this is not a permission problem.
        case workingButNothingPlaying
        /// The render callback never ran. The System Audio Recording permission has
        /// not been granted to this application.
        case blockedByPermission
        /// The engine could not even be built.
        case couldNotStart(StartFailure)
    }

    /// Check whether system audio capture actually works, using an **unmuted** tap.
    ///
    /// Unmuted deliberately: the user keeps hearing their audio normally throughout,
    /// and nothing is recorded or written anywhere — the check only counts how many
    /// IO cycles ran and whether any sample was non-zero.
    public func verifyCapture(
        timeout: TimeInterval = 8,
        completion: @escaping (CaptureCheck) -> Void
    ) {
        halQueue.async {
            self.teardownLocked()
            let result = self.startLocked(muting: false)
            if case .failure(let failure) = result {
                self.teardownLocked()
                self.state = .stopped
                completion(.couldNotStart(failure))
                return
            }
            let startedAt = Date()
            self.pollForCapture(startedAt: startedAt, timeout: timeout) { outcome in
                self.halQueue.async {
                    self.teardownLocked()
                    self.state = .stopped
                    // Only real, non-silent audio confirms capture. IO cycles with
                    // nothing but zeros were measured to mean "nothing playing" on an
                    // unsigned binary, but that is not proof the permission is held,
                    // and the cost of being wrong is a silent Mac.
                    if outcome == .audioCaptured {
                        self.captureConfirmed = true
                    }
                    completion(outcome)
                }
            }
        }
    }

    /// How long to let IO get going before concluding that none is running.
    ///
    /// A Bluetooth device can take a moment to produce its first cycle, and calling
    /// that a permission failure would be wrong.
    ///
    /// 2 s was too short in practice: see `ioStartTimeout`.
    private static let ioGracePeriod: TimeInterval = 6.0

    /// How long a started engine may go without its first IO cycle before it is
    /// treated as blocked. A Bluetooth output that was just released by another
    /// client can take several seconds to resume; a muting tap whose IO has not
    /// started mutes nothing, so waiting is safe.
    public static let ioStartTimeout: TimeInterval = 8.0

    /// Seconds from `AudioDeviceStart` to the first IO cycle of the current
    /// engine, once it has happened. Recorded for the diagnostics.
    private var deviceStartedAt: Date?
    private var firstIOLatency: TimeInterval?

    private func pollForCapture(
        startedAt: Date,
        timeout: TimeInterval,
        completion: @escaping (CaptureCheck) -> Void
    ) {
        let elapsed = Date().timeIntervalSince(startedAt)
        let ioIsRunning = renderContext.renderedFrames > 0

        if renderContext.hasReceivedAudio {
            completion(.audioCaptured)
            return
        }
        // No IO at the end: if audio is playing on the device (it is running for
        // another client), the tap is being refused it, which is the permission.
        // If nothing is playing there is no IO either, measured 2026-12-17, and
        // that proves nothing, so it is reported as nothing playing.
        if elapsed >= timeout || (!ioIsRunning && elapsed >= AudioEngine.ioGracePeriod) {
            if ioIsRunning {
                completion(.workingButNothingPlaying)
            } else {
                isOutputRunningElsewhere { running in
                    completion(running ? .blockedByPermission : .workingButNothingPlaying)
                }
            }
            return
        }
        halQueue.asyncAfter(deadline: .now() + 0.25) {
            self.pollForCapture(startedAt: startedAt, timeout: timeout, completion: completion)
        }
    }

    /// True when the engine has been started but the render callback has not run.
    ///
    /// Checked by the app a moment after starting: it is how a missing permission
    /// is detected while the engine is live, not just during the explicit check.
    /// Wait for the current engine's first IO cycle.
    ///
    /// This replaces a single look after a fixed delay, which misread a slow
    /// Bluetooth start as a missing permission.
    public enum FirstIO: Equatable, Sendable {
        /// IO ran, this many seconds after the device was started.
        case started(TimeInterval)
        /// The engine stayed up but no IO ran within the timeout: the permission
        /// is missing (or macOS is not scheduling IO for another reason).
        case timedOut
        /// The engine was stopped or rebuilt while waiting. Says nothing about
        /// the permission.
        case engineNotRunning
    }

    /// True when the output device is running for some other client. Combined
    /// with no IO through the tap, that is the signature of a refused permission:
    /// audio is playing and the tap is not given any of it.
    public func isOutputRunningElsewhere(_ completion: @escaping (Bool) -> Void) {
        halQueue.async {
            guard let uid = self.currentDevice?.uid,
                  let id = SystemAudioDevices.deviceID(forUID: uid) else {
                completion(false); return
            }
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain)
            var running: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            let status = AudioObjectGetPropertyData(id, &address, 0, nil, &size, &running)
            completion(status == noErr && running != 0)
        }
    }

    public func waitForFirstIO(
        timeout: TimeInterval = AudioEngine.ioStartTimeout,
        completion: @escaping (FirstIO) -> Void
    ) {
        halQueue.async {
            let original = self.deviceStartedAt
            func poll() {
                guard self.state.isActive, let startedAt = self.deviceStartedAt,
                      startedAt == original else {
                    completion(.engineNotRunning); return
                }
                if self.renderContext.renderedFrames > 0 {
                    let latency = self.firstIOLatency ?? Date().timeIntervalSince(startedAt)
                    self.firstIOLatency = latency
                    completion(.started(latency))
                } else if Date().timeIntervalSince(startedAt) > timeout {
                    completion(.timedOut)
                } else {
                    self.halQueue.asyncAfter(deadline: .now() + 0.05) { poll() }
                }
            }
            poll()
        }
    }

    public func isCaptureBlocked(_ completion: @escaping (Bool) -> Void) {
        halQueue.async {
            completion(self.state.isActive && self.renderContext.renderedFrames == 0)
        }
    }

    // MARK: - Start and teardown (halQueue only)

    /// - Parameter muteFromCreation: build the tap already muted. Only for the
    ///   fallback in `engageMuteOnFirstIOLocked`, after IO has proven the permission.
    private func startLocked(muting: Bool, muteFromCreation: Bool = false) -> Result<Void, StartFailure> {
        guard AudioEngine.isSupportedSystem else {
            state = .failed(reason: StartFailure.unsupportedSystemVersion.localizedDescription)
            return .failure(.unsupportedSystemVersion)
        }
        if muting && !captureConfirmed {
            // The rule this enforces: never mute what we cannot prove we can replace.
            state = .failed(reason: StartFailure.permissionNotConfirmed.localizedDescription)
            return .failure(.permissionNotConfirmed)
        }

        teardownLocked()
        state = .starting

        guard let device = SystemAudioDevices.defaultOutputDescriptor() else {
            state = .failed(reason: StartFailure.noOutputDevice.localizedDescription)
            return .failure(.noOutputDevice)
        }
        currentDevice = device

        // Clear out anything a previous crash left registered.
        AggregateDevice.destroyOrphans()

        let excluded = AudioEngine.ownProcessObjectIDs()
        if muting && excluded.isEmpty {
            // Measured on macOS 27.3: the process object exists from the first HAL
            // call, so this should never trigger. If it ever does, a muting tap that
            // includes our own output is a feedback loop; refuse instead.
            state = .failed(reason: StartFailure.ownProcessNotExcludable.localizedDescription)
            return .failure(.ownProcessNotExcludable)
        }
        let createdTap: ProcessTap
        do {
            createdTap = try ProcessTap(
                deviceUID: device.uid,
                excludedProcessObjectIDs: excluded,
                // Unmuted at first: see the type's documentation.
                muteBehaviour: muting && muteFromCreation ? .mutedWhenTapped : .unmuted
            )
        } catch {
            state = .failed(reason: "\(error)")
            return .failure(.tapCreationFailed("\(error)"))
        }
        tap = createdTap

        let tapUID: String
        do {
            tapUID = try createdTap.readTapUID()
        } catch {
            teardownLocked()
            state = .failed(reason: "\(error)")
            return .failure(.tapCreationFailed("\(error)"))
        }

        let createdAggregate: AggregateDevice
        do {
            createdAggregate = try AggregateDevice(outputDeviceUID: device.uid, tapUID: tapUID)
        } catch {
            teardownLocked()
            state = .failed(reason: "\(error)")
            return .failure(.aggregateCreationFailed("\(error)"))
        }
        aggregate = createdAggregate

        // Design the filters for the rate the tap actually reports, not the rate
        // the device claimed before the tap existed.
        kernel.prepare(
            sampleRate: createdTap.sampleRate,
            channelCount: createdTap.channelCount
        )
        kernel.setConfiguration(pendingConfiguration)
        renderContext.resetCounters()
        // Only a muting tap may write to the output: with an unmuted one the
        // original audio is still playing and the user would hear it twice.
        renderContext.outputEnabled = muting && muteFromCreation

        // unowned(unsafe) so the callback does no reference counting. The context
        // outlives every callback because it is torn down only after
        // AudioDeviceStop has returned.
        unowned(unsafe) let context = renderContext
        var procID: AudioDeviceIOProcID?
        let ioStatus = AudioDeviceCreateIOProcIDWithBlock(
            &procID,
            createdAggregate.deviceID,
            nil   // nil: run the block directly on Core Audio's realtime thread
        ) { _, inputData, _, outputData, _ in
            context.render(input: inputData, output: outputData)
        }
        guard ioStatus == noErr, let procID else {
            teardownLocked()
            let detail = HALError(status: ioStatus,
                                  operation: "AudioDeviceCreateIOProcIDWithBlock").description
            state = .failed(reason: detail)
            return .failure(.ioProcFailed(detail))
        }
        ioProcID = procID

        let startStatus = AudioDeviceStart(createdAggregate.deviceID, procID)
        guard startStatus == noErr else {
            teardownLocked()
            let detail = HALError(status: startStatus, operation: "AudioDeviceStart").description
            state = .failed(reason: detail)
            return .failure(.deviceStartFailed(detail))
        }
        isDeviceStarted = true
        deviceStartedAt = Date()
        firstIOLatency = nil

        installSampleRateListenerLocked(deviceUID: device.uid)
        state = pendingConfiguration.isEnabled ? .running : .bypassed
        if muting && !muteFromCreation {
            activity = .waitingForAudio
            engageGeneration &+= 1
            engageMuteOnFirstIOLocked(tap: createdTap, startedAt: deviceStartedAt!,
                                      generation: engageGeneration)
        } else if muting {
            activity = .processing
            updateIdleMonitorLocked()
        } else {
            activity = .waitingForAudio
        }
        return .success(())
    }

    /// Engage the mute on the first IO cycle of this engine.
    ///
    /// IO through the tap is proof the permission is granted (without it there
    /// is none at all), so this is the earliest moment muting is safe. Polls,
    /// quickly at first and then every quarter second for as long as nothing
    /// plays; the poll is a few loads on a background queue.
    private func engageMuteOnFirstIOLocked(tap expectedTap: ProcessTap, startedAt: Date,
                                           generation: UInt64) {
        guard generation == engageGeneration, let currentTap = tap, currentTap === expectedTap,
              deviceStartedAt == startedAt, state.isActive else { return }
        guard renderContext.renderedFrames > 0 else {
            if checkNoIOWhileDeviceRunningLocked() { return }
            // Poll quickly just after a start and just after the device starts
            // running for someone; otherwise sleep, with a listener to wake us.
            // A dormant engine then costs one wake-up every few seconds.
            let now = Date()
            let interval: TimeInterval
            if now < fastPollUntil {
                interval = 0.01
            } else if now.timeIntervalSince(startedAt) < 10 {
                interval = 0.05
            } else {
                installDormantListenerLocked()
                interval = 2.0
            }
            halQueue.asyncAfter(deadline: .now() + interval) {
                self.engageMuteOnFirstIOLocked(tap: expectedTap, startedAt: startedAt,
                                               generation: generation)
            }
            return
        }
        dormantListener = nil
        dormantListenerSerial &+= 1
        if firstIOLatency == nil { firstIOLatency = Date().timeIntervalSince(startedAt) }
        noIOWhileDeviceRunningSince = nil
        noIORecoveryAttempted = false
        // IO alone is not enough: a tap whose permission was revoked runs IO and
        // delivers zeros. Engage only on real signal; until then guard, which
        // keeps the monitor (and the idle release) running.
        guard renderContext.nonSilentBlocks > 0 else {
            isGuardingSilence = true
            guardBaselineNonSilentBlocks = 0
            guardStartedAt = Date()
            updateIdleMonitorLocked()
            waitForSignalLocked(tap: currentTap)
            return
        }
        activity = .resuming
        do {
            // Mute first, then output: the switch costs a gap of a few
            // milliseconds, never a moment of doubled audio.
            try currentTap.setMuteBehaviour(.mutedWhenTapped)
            renderContext.outputEnabled = true
            if builtBySuspend { resumeCount &+= 1 }
            builtBySuspend = false
            noIOWhileDeviceRunningSince = nil
            noIORecoveryAttempted = false
            activity = .processing
            idleTracker.reset()
            updateIdleMonitorLocked()
        } catch {
            // The live switch failed. IO has proven the permission, so rebuilding
            // with a muting tap from the start is allowed; the silence guard
            // still watches it, so a tap delivering only zeros is caught.
            lastMuteSwitchError = "\(error)"
            teardownLocked()
            _ = startLocked(muting: true, muteFromCreation: true)
            return
        }
        onStateChange?(state)
    }



    /// The failure path for a dormant engine: audio is playing on the output
    /// device, yet no IO reaches the tap. After `noIOTolerance`, rebuild once;
    /// if that engine is starved too, tear down (system audio is then native,
    /// as it already was, since a dormant tap is unmuted) and report it.
    ///
    /// Without this a revoked permission would leave AuraEQ saying "ready"
    /// for ever while nothing is equalised. Returns true if it acted.
    private func checkNoIOWhileDeviceRunningLocked() -> Bool {
        guard activity == .waitingForAudio, let uid = currentDevice?.uid,
              let deviceID = SystemAudioDevices.deviceID(forUID: uid) else { return false }
        var address = HALObject.address(kAudioDevicePropertyDeviceIsRunningSomewhere)
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &running) == noErr,
              running != 0 else {
            // Playback stopped: the episode is over, and the next one gets
            // its own retry.
            noIOWhileDeviceRunningSince = nil
            noIORecoveryAttempted = false
            return false
        }
        let since = noIOWhileDeviceRunningSince ?? Date()
        noIOWhileDeviceRunningSince = since
        guard Date().timeIntervalSince(since) >= AudioEngine.noIOTolerance else { return false }
        noIOWhileDeviceRunningSince = nil
        if !noIORecoveryAttempted {
            noIORecoveryAttempted = true
            scheduleRestart(reason: "audio playing but not reaching the tap")
        } else {
            noIORecoveryAttempted = false
            teardownLocked()
            state = .failed(reason: "AuraEQ is not receiving system audio. "
                + "Check System Audio Recording in Privacy & Security.")
            onCaptureBlocked?()
        }
        return true
    }

    /// While dormant, wake as soon as the output device starts running for any
    /// client: that is another process starting playback, and our IO follows.
    ///
    /// The handler wakes whatever engine is current when it runs, never one it
    /// captured: a notification queued before the token was released can still
    /// arrive after a rebuild. Measured 2026-12-17: a handler that captured the
    /// previous engine's tap killed the new engine's wait, which left it with IO
    /// running and the mute never engaged, holding the stream open again.
    private func installDormantListenerLocked() {
        guard dormantListener == nil, let uid = currentDevice?.uid,
              let deviceID = SystemAudioDevices.deviceID(forUID: uid) else { return }
        dormantListenerSerial &+= 1
        let serial = dormantListenerSerial
        dormantListener = try? SystemAudioDevices.observeRunningSomewhere(
            deviceID: deviceID, queue: notificationQueue
        ) { [weak self] in
            guard let self else { return }
            self.halQueue.async {
                guard serial == self.dormantListenerSerial, self.dormantListener != nil,
                      self.activity == .waitingForAudio,
                      let tap = self.tap, let startedAt = self.deviceStartedAt else { return }
                self.fastPollUntil = Date().addingTimeInterval(3)
                self.engageGeneration &+= 1
                self.engageMuteOnFirstIOLocked(tap: tap, startedAt: startedAt,
                                               generation: self.engageGeneration)
            }
        }
    }

    /// Run the idle monitor exactly when it is needed: processing, on an output
    /// the policy covers.
    /// The monitor runs whenever IO runs with the tap muted, or while the
    /// silence guard waits: the guard applies to every output, the idle
    /// release only where its policy does.
    private func updateIdleMonitorLocked() {
        let wanted = activity == .processing || isGuardingSilence
        if wanted, idleTimer == nil {
            let timer = DispatchSource.makeTimerSource(queue: halQueue)
            timer.schedule(deadline: .now() + AudioEngine.idlePollInterval,
                           repeating: AudioEngine.idlePollInterval,
                           leeway: .milliseconds(100))
            timer.setEventHandler { [weak self] in self?.idleTickLocked() }
            idleTracker.reset()
            idleTimer = timer
            timer.resume()
        } else if !wanted, let timer = idleTimer {
            timer.cancel()
            idleTimer = nil
        }
    }

    private func idleTickLocked() {
        guard activity == .processing || isGuardingSilence,
              let rate = tap?.sampleRate, rate > 0 else { return }
        let silentSeconds = Double(renderContext.consecutiveSilentBlocks)
            * Double(renderContext.lastBlockFrames) / rate
        let inputSilent = silentSeconds >= AudioEngine.idlePollInterval
        let otherAudio = SystemAudioDevices.isAnyProcessRunningOutput(
            excluding: Set(AudioEngine.ownProcessObjectIDs()))

        if activity == .processing, otherAudio,
           silentSeconds >= AudioEngine.silenceGuardAfter {
            silenceGuardLocked()
            return
        }

        let isBluetooth = currentDevice?.transport == .bluetooth
        guard idlePolicy.applies(toBluetooth: isBluetooth) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if idleTracker.observe(otherAudioRunning: otherAudio, inputSilent: inputSilent, at: now) {
            suspendLocked()
        }
    }

    /// Lift the mute when the tap delivers only digital silence while another
    /// process is playing.
    ///
    /// Measured 2026-12-17: revoking System Audio Recording while AuraEQ runs
    /// does not stop IO; the tap keeps running and delivers zeros while still
    /// muting the real audio. The Mac went silent. A player that really sends
    /// digital silence is indistinguishable, but unmuting it costs nothing,
    /// so the rule is simply: never hold a mute over silence while something
    /// else is playing. Real signal re-engages the mute.
    private func silenceGuardLocked() {
        guard let currentTap = tap else { return }
        do {
            try currentTap.setMuteBehaviour(.unmuted)
        } catch {
            // Cannot unmute in place: remove everything, which is native audio.
            lastMuteSwitchError = "unmute: \(error)"
            teardownLocked()
            scheduleRestart(reason: "could not lift the mute")
            return
        }
        renderContext.outputEnabled = false
        silenceGuardCount &+= 1
        isGuardingSilence = true
        guardBaselineNonSilentBlocks = renderContext.nonSilentBlocks
        guardStartedAt = Date()
        activity = .waitingForAudio
        updateIdleMonitorLocked()
        waitForSignalLocked(tap: currentTap)
    }

    /// While guarding, engage the mute again as soon as the tap carries signal.
    private func waitForSignalLocked(tap expectedTap: ProcessTap) {
        guard isGuardingSilence, let currentTap = tap, currentTap === expectedTap else { return }
        guard renderContext.nonSilentBlocks > guardBaselineNonSilentBlocks else {
            // 20 ms at first so a start is caught quickly; then 100 ms, so a
            // player that streams silence for a long time costs little.
            let interval = Date().timeIntervalSince(guardStartedAt) < 10 ? 0.02 : 0.1
            halQueue.asyncAfter(deadline: .now() + interval) { self.waitForSignalLocked(tap: expectedTap) }
            return
        }
        activity = .resuming
        do {
            try currentTap.setMuteBehaviour(.mutedWhenTapped)
            renderContext.outputEnabled = true
            isGuardingSilence = false
            if builtBySuspend { resumeCount &+= 1 }
            builtBySuspend = false
            activity = .processing
            idleTracker.reset()
            updateIdleMonitorLocked()
        } catch {
            lastMuteSwitchError = "re-mute: \(error)"
            teardownLocked()
            scheduleRestart(reason: "could not engage the mute again")
        }
    }

    /// Release the output: rebuild into the dormant standby, which holds no
    /// stream open and wakes by itself when audio starts. Settings and the
    /// selected configuration live in `pendingConfiguration` and carry over.
    ///
    /// If the rebuild fails, nothing of ours is left, which is native system
    /// audio; a normal restart is then scheduled.
    private func suspendLocked() {
        activity = .suspending
        suspendCount &+= 1
        teardownLocked()
        let result = startLocked(muting: true)
        builtBySuspend = true
        if case .failure = result {
            activity = .idle
            scheduleRestart(reason: "recover after releasing the output")
        }
    }

    /// Tear everything down, in the reverse of the order it was built.
    ///
    /// Stopping the device before destroying the IOProc, and destroying the
    /// aggregate before the tap, is what keeps Core Audio from calling into
    /// freed memory. Each step is independently safe to repeat.
    private func teardownLocked() {
        sampleRateListener = nil
        isGuardingSilence = false
        dormantListener = nil
        dormantListenerSerial &+= 1
        idleTimer?.cancel()
        idleTimer = nil
        engageGeneration &+= 1
        activity = .idle
        if let aggregate, let ioProcID {
            if isDeviceStarted { AudioDeviceStop(aggregate.deviceID, ioProcID) }
            AudioDeviceDestroyIOProcID(aggregate.deviceID, ioProcID)
        }
        isDeviceStarted = false
        deviceStartedAt = nil
        ioProcID = nil
        aggregate?.destroy()
        aggregate = nil
        tap?.destroy()
        tap = nil
    }

    /// The audio process objects belonging to this process, which must be excluded
    /// from the tap or AuraEQ captures its own output and feeds back.
    ///
    /// Returns an empty array if the HAL has no process object for us yet, which it
    /// will not until we have done audio IO. That is the chicken-and-egg case: on
    /// the very first start there is nothing to exclude, because we have not
    /// produced audio yet, so there is nothing of ours in the tap either.
    private static func ownProcessObjectIDs() -> [AudioObjectID] {
        var ids: [AudioObjectID] = []
        if let objectID = SystemAudioDevices.processObjectID(forPID: getpid()) {
            ids.append(objectID)
        }
        // Every other AuraEQ process too; see processObjectIDs(bundleID:).
        if let bundleID = Bundle.main.bundleIdentifier {
            for id in SystemAudioDevices.processObjectIDs(bundleID: bundleID) where !ids.contains(id) {
                ids.append(id)
            }
        }
        return ids
    }

    // MARK: - Device change handling

    private func installListenersLocked() {
        guard defaultDeviceListener == nil else { return }
        defaultDeviceListener = try? SystemAudioDevices.observeDefaultOutputDevice(
            queue: notificationQueue
        ) { [weak self] in
            self?.handleDeviceTopologyChange()
        }
        deviceListListener = try? SystemAudioDevices.observeDeviceList(
            queue: notificationQueue
        ) { [weak self] in
            self?.handleDeviceTopologyChange()
        }
    }

    private func installSampleRateListenerLocked(deviceUID: String) {
        guard let deviceID = SystemAudioDevices.deviceID(forUID: deviceUID) else { return }
        sampleRateListener = try? SystemAudioDevices.observeSampleRate(
            deviceID: deviceID,
            queue: notificationQueue
        ) { [weak self] in
            // A rate change invalidates every filter coefficient, so the only
            // correct response is to rebuild on the new rate. On halQueue: this
            // block runs on notificationQueue, and restart state is halQueue's.
            guard let self else { return }
            self.halQueue.async { self.scheduleRestart(reason: "sample rate changed") }
        }
    }

    private func handleDeviceTopologyChange() {
        halQueue.async {
            let newDevice = SystemAudioDevices.defaultOutputDescriptor()
            let changed = newDevice?.uid != self.currentDevice?.uid
            if changed {
                self.onOutputDeviceChange?(newDevice)
            }
            guard self.state.isActive || self.state == .starting else {
                self.currentDevice = newDevice
                return
            }
            if changed {
                self.scheduleRestart(reason: "output device changed")
            }
        }
    }

    /// Rebuild the engine shortly, coalescing bursts of notifications.
    ///
    /// A Bluetooth headphone connecting produces several property changes in quick
    /// succession, and a device that is mid-connection often refuses to be tapped.
    /// Waiting out the burst is the difference between reconnecting cleanly and
    /// failing three times on the way.
    private func scheduleRestart(reason: String) {
        restartWorkItem?.cancel()
        activity = .recovering
        builtBySuspend = false
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.teardownLocked()
            let result = self.startLocked(muting: true)
            if case .failure = result {
                // Retry once more after a longer pause: a Bluetooth device can take
                // a second or two to become tappable after it appears.
                self.halQueue.asyncAfter(deadline: .now() + 1.5) {
                    _ = self.startLocked(muting: true)
                }
            }
        }
        restartWorkItem = item
        halQueue.asyncAfter(deadline: .now() + 0.4, execute: item)
    }

    /// Record channel 0 of the live callback's input and output.
    ///
    /// Captures `probeCapacity` frames of whatever is really playing, before and
    /// after the equaliser, so the running engine's transfer function can be
    /// measured on real system audio. Returns nil if the engine is not running or
    /// the capture does not complete within `timeout`.
    public func captureProbe(
        timeout: TimeInterval = 5,
        completion: @escaping ((input: [Float], output: [Float], sampleRate: Double)?) -> Void
    ) {
        halQueue.async {
            guard self.state.isActive, let rate = self.tap?.sampleRate else {
                completion(nil); return
            }
            self.renderContext.armProbe()
            let deadline = Date().addingTimeInterval(timeout)
            func poll() {
                let context = self.renderContext
                if !context.probeArmed, context.probeFrames >= context.probeCapacity {
                    let count = context.probeFrames
                    let input = Array(UnsafeBufferPointer(start: context.probeInput, count: count))
                    let output = Array(UnsafeBufferPointer(start: context.probeOutput, count: count))
                    completion((input, output, rate))
                } else if Date() > deadline {
                    context.probeArmed = false
                    completion(nil)
                } else {
                    self.halQueue.asyncAfter(deadline: .now() + 0.1) { poll() }
                }
            }
            poll()
        }
    }

    /// Restart the engine, for example after waking from sleep or a `coreaudiod`
    /// restart. Safe to call when it is already stopped.
    public func restart() {
        halQueue.async { self.scheduleRestart(reason: "external request") }
    }
}
