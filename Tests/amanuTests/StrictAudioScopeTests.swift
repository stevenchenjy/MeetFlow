import CoreAudio
import Foundation
import Testing

@testable import amanu

/// These tests construct descriptions and inject fake audio clients. They never
/// install taps or open a microphone, and need no system privacy permissions.
struct StrictAudioScopeTests {
    private func process(_ id: AudioObjectID, _ bundle: String) -> AudioProcesses.Process {
        AudioProcesses.Process(
            object: id, pid: Int32(id), bundleID: bundle, name: bundle,
            runningInput: true, runningOutput: true)
    }

    @Test("Only an explicit all setting creates a global tap")
    func globalRequiresOptIn() throws {
        for setting in ["app", "", "ALL", "typo"] {
            #expect(throws: SystemAudioRecorder.RecorderError.self) {
                try SystemAudioRecorder.Scope.recording(setting, families: [])
            }
            #expect(try SystemAudioRecorder.Scope.recording(setting, families: ["us.zoom."])
                == .apps(["us.zoom."]))
        }
        let scope = try SystemAudioRecorder.Scope.recording("all", families: [])
        #expect(scope == .everything)
        let (tap, objects) = try SystemAudioRecorder.describe(scope) { nil }
        #expect(tap.isExclusive)
        #expect(objects.isEmpty)
    }

    @Test("No initial target or multiple distinct app families refuse recording")
    @MainActor
    func ambiguousOrMissingRefusedBeforeEitherTrack() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for families in [[], [" "], ["us.zoom.", "com.google.Chrome"]] {
            let mic = FakeMicRecorder(), system = FakeSystemRecorder()
            let session = try RecordingSession(
                root: root, context: MeetingContext(appFamilies: families), mic: mic, system: system)
            #expect(throws: RecordingSession.StartFailure.self) {
                try session.start(systemAudioScope: "app")
            }
            #expect(!mic.started && !system.started)
            #expect(!FileManager.default.fileExists(atPath: session.dir.path))
        }
    }

    @Test("No running process, denied enumeration and unrelated processes all fail closed")
    func absentTargetRejected() {
        let targets: [[AudioProcesses.Process]?] = [
            nil, [], [process(1, "com.google.Chrome")], [process(0, "us.zoom.xos")],
            [process(2, "us.zoom.ZoomClips"), process(3, "us.zoom.ZoomPhone.helper")],
        ]
        for clients in targets {
            #expect(throws: SystemAudioRecorder.RecorderError.self) {
                try SystemAudioRecorder.describe(.apps(["us.zoom."])) { clients }
            }
        }
    }

    @Test("Tap includes only the original meeting's processes when a helper changes")
    func repointIsScoped() throws {
        let scope = try SystemAudioRecorder.Scope.recording("app", families: ["us.zoom.", "us.zoom."])
        for helper in [AudioObjectID(8), AudioObjectID(12)] {
            let (tap, objects) = try SystemAudioRecorder.describe(scope) {
                [process(helper, "us.zoom.CptHost"), process(2, "us.zoom.xos"),
                 process(5, "com.google.Chrome"), process(4, "us.zoom.ZoomPhone"),
                 process(6, "us.zoom.ZoomClips.helper")]
            }
            #expect(!tap.isExclusive)
            #expect(objects == [2, helper])
        }
    }

    @Test("A verified stable Chrome Meet never includes Beta or Canary")
    func stableChromeOnly() throws {
        let (tap, objects) = try SystemAudioRecorder.describe(.apps(["com.google.Chrome"])) {
            [process(1, "com.google.Chrome"), process(2, "com.google.Chrome.helper.renderer"),
             process(3, "com.google.Chrome.beta"), process(4, "com.google.Chrome.canary.helper")]
        }
        #expect(!tap.isExclusive)
        #expect(objects == [1, 2])
    }

    @Test("Refresh failure closes both tracks without resuming paused capture")
    @MainActor
    func lossFinishesSession() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let mic = FakeMicRecorder(), system = FakeSystemRecorder()
        let session = try RecordingSession(
            root: root, context: MeetingContext(appFamilies: ["com.tencent.meeting"]),
            mic: mic, system: system)
        try session.start(systemAudioScope: "app")
        #expect(system.scope == .apps(["com.tencent.meeting"]))
        session.pause()
        system.refreshError = SystemAudioRecorder.RecorderError.missingTarget
        session.checkTrackLiveness()
        #expect(mic.stopped && system.stopped)
        #expect(mic.isMuted && system.isMuted)
        let data = try Data(contentsOf: session.dir.appendingPathComponent("meta.json"))
        let meta = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(meta["stop_reason"] as? String == "audio-source-lost")
        #expect(meta["system_audio"] as? String == "app: com.tencent.meeting")
        #expect(!FileManager.default.fileExists(atPath: session.dir.appendingPathComponent(".recording.json").path))
    }
}
