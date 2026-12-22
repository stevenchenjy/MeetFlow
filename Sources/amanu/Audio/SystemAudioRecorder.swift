import AVFoundation
import CoreAudio
import Foundation
import os.lock

/// Records system audio output to a file via a Core Audio process tap
/// (macOS 14.2+). No virtual device, no kernel extension — the tap mixes the
/// chosen processes' output to stereo and hands us buffers through a private
/// aggregate device. First use triggers the one-time "System Audio Recording"
/// TCC prompt and lights the purple recording indicator while active.
final class SystemAudioRecorder {
    /// Whose output lands on the far-end track.
    enum Scope: Equatable {
        /// Everything the Mac plays. Explicit opt-in only: notification
        /// dings, music and the video you opened afterwards all count as "the
        /// meeting", both in the transcript and in the auto-record loop's
        /// judgement of whether anyone is still talking.
        case everything
        /// Only processes belonging to these bundle-id families — the call
        /// app. Cleaner recordings, and a far-end silence signal that means
        /// what it says.
        case apps([String])

        /// Only an explicit "all" may create a global tap. A missing target
        /// (including a manual or calendar start) must not expand the scope.
        static func recording(_ setting: String, families: [String]) throws -> Scope {
            if setting == "all" { return .everything }
            let targets = Set(families.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty })
            guard let target = targets.first else { throw RecorderError.missingTarget }
            guard targets.count == 1 else { throw RecorderError.ambiguousTarget }
            return .apps([target])
        }
    }

    enum RecorderError: Error, CustomStringConvertible {
        case missingTarget
        case ambiguousTarget
        case tapUpdateFailed(OSStatus)
        case tapCreationFailed(OSStatus)
        case tapFormatUnreadable(OSStatus)
        case aggregateCreationFailed(OSStatus)
        case ioProcCreationFailed(OSStatus)
        case deviceStartFailed(OSStatus)
        case fileCreationFailed(Error)

        var description: String {
            switch self {
            case .missingTarget: return "no matching meeting audio process"
            case .ambiguousTarget: return "multiple meeting apps are active"
            case .tapUpdateFailed(let s): return "process tap refresh failed (OSStatus \(s))"
            case .tapCreationFailed(let s):
                return "process tap creation failed (OSStatus \(s)) — check System Settings → Privacy & Security → Screen & System Audio Recording"
            case .tapFormatUnreadable(let s): return "couldn't read tap stream format (OSStatus \(s))"
            case .aggregateCreationFailed(let s): return "aggregate device creation failed (OSStatus \(s))"
            case .ioProcCreationFailed(let s): return "IO proc creation failed (OSStatus \(s))"
            case .deviceStartFailed(let s): return "device start failed (OSStatus \(s))"
            case .fileCreationFailed(let e): return "output file creation failed: \(e)"
            }
        }
    }

    private(set) var scope: Scope = .apps([])
    /// The audio objects currently in the tap. Compared on refresh so a tap is
    /// only rewritten when the app's set of processes has actually changed.
    private var tappedObjects: [AudioObjectID] = []

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "me.samat.amanu.system-tap")
    private let liveAudio = LiveAudioBufferRelay()
    private(set) var isRecording = false

    // Thread-safe shared state: accessed from both the main thread and the
    // IOProc callback (background serial queue) without further sync.
    private struct LockedState {
        var file: AVAudioFile?
        var firstBufferAt: Date?
        var lastSoundAt: Date?
        var levelMeasurable = true
        var meter = AudioMeterPeak()
        var muted = false
    }
    private let state = OSAllocatedUnfairLock(initialState: LockedState())

    /// Wall-clock time of the last buffer louder than the noise floor — the
    /// far end saying something. nil means nothing audible yet.
    var lastSoundAt: Date? { state.withLock { $0.lastSoundAt } }

    /// False once a buffer arrived in a sample format we can't measure.
    var levelMeasurable: Bool { state.withLock { $0.levelMeasurable } }

    func takeMeterPeak() -> Float? { state.withLock { $0.meter.take() } }

    /// While muted the tap keeps running and silence is written instead of the
    /// audio, so the track stays wall-clock aligned across a pause.
    var isMuted: Bool {
        get { state.withLock { $0.muted } }
        set {
            state.withLock {
                $0.muted = newValue
                if newValue { $0.meter = AudioMeterPeak() }
            }
        }
    }

    private var file: AVAudioFile? {
        get { state.withLockUnchecked { $0.file } }
        set { state.withLock { $0.file = newValue } }
    }

    /// Wall-clock time of the first captured buffer — the track's true start,
    /// used to offset-align the two tracks' transcript timestamps.
    private(set) var firstBufferAt: Date? {
        get { state.withLock { $0.firstBufferAt } }
        set { state.withLock { $0.firstBufferAt = newValue } }
    }

    /// Start capturing system audio as PCM in `url` (use a .caf extension —
    /// CAF needs no finalization pass, so a crash mid-meeting loses nothing
    /// already written).
    func start(writingTo url: URL, scope: Scope) throws {
        guard !isRecording else { return }

        let (description, objects) = try Self.describe(scope)
        self.scope = scope
        tappedObjects = objects

        var newTapID = AudioObjectID(kAudioObjectUnknown)
        let status = AudioHardwareCreateProcessTap(description, &newTapID)
        guard status == noErr else { throw RecorderError.tapCreationFailed(status) }
        tapID = newTapID

        do {
            let format = try tapStreamFormat()
            try createAggregateDevice(tapUUID: description.uuid)
            file = try makeFile(url: url, format: format)
            try installIOProc(format: format)
        } catch {
            cleanup()
            throw error
        }

        isRecording = true
    }

    /// Stop capturing and finalize the file. Idempotent.
    func stop() {
        guard isRecording else { return }
        isRecording = false
        if let procID, aggregateID != kAudioObjectUnknown {
            AudioDeviceStop(aggregateID, procID)
        }
        cleanup()
        liveAudio.install(nil)
    }

    func installLiveAudioSink(_ sink: LiveAudioBufferRelay.Sink?) {
        liveAudio.install(sink)
    }

    func setLiveAudioPaused(_ paused: Bool) {
        liveAudio.isPaused = paused
    }

    /// Re-point the tap at replacement helpers of the original meeting app.
    /// The caller finalizes the recording if the target or the update fails.
    func refresh() throws {
        guard isRecording, tapID != kAudioObjectUnknown, case .apps = scope else { return }
        let (description, objects) = try Self.describe(scope)
        guard objects != tappedObjects else { return }

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyDescription,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value = description
        let status = withUnsafeMutablePointer(to: &value) { pointer in
            AudioObjectSetPropertyData(
                tapID, &address, 0, nil, UInt32(MemoryLayout<CATapDescription>.size), pointer
            )
        }
        guard status == noErr else { throw RecorderError.tapUpdateFailed(status) }
        tappedObjects = objects
        FileHandle.standardError.write(Data(
            "system tap: now following \(objects.count) process(es)\n".utf8
        ))
    }

    // MARK: -

    /// Both initial capture and refresh use this selection. An empty process
    /// list never becomes a global tap. The matcher is injectable for tests
    /// without creating a tap or asking Core Audio about active processes.
    static func describe(
        _ scope: Scope,
        available: () -> [AudioProcesses.Process]? = AudioProcesses.all
    ) throws -> (CATapDescription, [AudioObjectID]) {
        let description: CATapDescription
        var objects: [AudioObjectID] = []
        var bundleIDs: [String] = []
        switch scope {
        case .everything:
            description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        case .apps(let families):
            guard let family = families.first,
                  !family.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { throw RecorderError.missingTarget }
            guard families.count == 1 else { throw RecorderError.ambiguousTarget }
            let processes = AudioProcesses.matching(families: families, in: available() ?? []).filter {
                $0.object != kAudioObjectUnknown
            }
            objects = processes.map(\.object).sorted()
            guard !objects.isEmpty else { throw RecorderError.missingTarget }
            bundleIDs = Array(Set(processes.map(\.bundleID).filter { !$0.isEmpty })).sorted()
            description = CATapDescription(stereoMixdownOfProcesses: objects)
        }
        description.name = "amanu system tap"
        description.isPrivate = true
        description.muteBehavior = .unmuted

        if !bundleIDs.isEmpty, #available(macOS 26.0, *) {
            // Ask the system to keep following these apps across restarts: a
            // call app that relaunches mid-meeting otherwise drops out of the
            // tap silently, and a silent far-end track is the failure this
            // program exists to avoid.
            description.bundleIDs = bundleIDs
            description.isProcessRestoreEnabled = true
        }
        return (description, objects)
    }

    private func tapStreamFormat() throws -> AVAudioFormat {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let status = AudioObjectGetPropertyData(tapID, &address, 0, nil, &size, &asbd)
        guard status == noErr, let format = AVAudioFormat(streamDescription: &asbd) else {
            throw RecorderError.tapFormatUnreadable(status)
        }
        return format
    }

    private func createAggregateDevice(tapUUID: UUID) throws {
        let desc: [String: Any] = [
            kAudioAggregateDeviceNameKey: "amanu-tap",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [] as [[String: Any]],
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: tapUUID.uuidString,
                    kAudioSubTapDriftCompensationKey: true,
                ]
            ],
        ]
        var newAggregateID = AudioObjectID(kAudioObjectUnknown)
        let status = AudioHardwareCreateAggregateDevice(desc as CFDictionary, &newAggregateID)
        guard status == noErr else { throw RecorderError.aggregateCreationFailed(status) }
        aggregateID = newAggregateID
    }

    private func makeFile(url: URL, format: AVAudioFormat) throws -> AVAudioFile {
        do {
            return try AVAudioFile(
                forWriting: url,
                settings: AudioFormats.pcmSettings(
                    sampleRate: format.sampleRate, channels: format.channelCount
                ),
                commonFormat: format.commonFormat,
                interleaved: format.isInterleaved
            )
        } catch {
            throw RecorderError.fileCreationFailed(error)
        }
    }

    private func installIOProc(format: AVAudioFormat) throws {
        var status = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, queue) {
            [weak self] _, inInputData, _, _, _ in
            guard let self, let file = self.file else { return }
            if self.firstBufferAt == nil { self.firstBufferAt = Date() }
            guard let buffer = AVAudioPCMBuffer(
                pcmFormat: format,
                bufferListNoCopy: inInputData,
                deallocator: nil
            ) else { return }
            self.writeTracked(buffer, to: file)
        }
        guard status == noErr, let procID else { throw RecorderError.ioProcCreationFailed(status) }

        status = AudioDeviceStart(aggregateID, procID)
        guard status == noErr else { throw RecorderError.deviceStartFailed(status) }
    }

    /// Write one tapped buffer, tracking its level on the way through and
    /// substituting silence while paused.
    private func writeTracked(_ buffer: AVAudioPCMBuffer, to file: AVAudioFile) {
        let peak = AudioLevel.peak(of: buffer)
        let muted: Bool = state.withLock { s in
            if let peak {
                if peak >= AudioLevel.speechThreshold { s.lastSoundAt = Date() }
                if !s.muted { s.meter.add(peak) }
            } else {
                s.levelMeasurable = false
            }
            return s.muted
        }

        var outgoing = buffer
        if muted {
            // The tap's buffer is Core Audio's memory, borrowed no-copy — the
            // silence has to be written into a buffer of our own.
            guard let silent = AudioLevel.silence(like: buffer) else { return }
            outgoing = silent
        }
        do {
            try file.write(from: outgoing)
            liveAudio.forward(outgoing)
        } catch {
            FileHandle.standardError.write(Data("system track write failed: \(error)\n".utf8))
        }
    }

    private func cleanup() {
        if let procID, aggregateID != kAudioObjectUnknown {
            AudioDeviceDestroyIOProcID(aggregateID, procID)
        }
        procID = nil
        // Drain any IOProc block already running on `queue` before releasing
        // the aggregate device and closing `file`, so post-stop readers never
        // race a final write.
        queue.sync {}
        if aggregateID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
        file = nil
        state.withLock { $0.meter = AudioMeterPeak() }
    }
}
