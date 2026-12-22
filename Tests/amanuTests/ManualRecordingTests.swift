import Foundation
import Testing
@testable import amanu

struct ManualRecordingTests {
    private let chrome = GoogleMeetMonitor.bundleID
    private let zoom = "us.zoom."
    private func observation(_ status: GoogleMeetMonitor.Status?, _ apps: [String] = []) -> MicActivityMonitor.Result {
        .init(active: apps.count == 1, names: [], families: apps, allHolders: [], meetStatus: status)
    }

    @Test("Explicit Chrome uses only the selected app without reading the browser or checking mic activity")
    func floatingMeet() throws {
        let plan = ManualRecording.plan(selected: chrome, allowed: [chrome, zoom]) {
            Issue.record("Explicit source unexpectedly requested automatic detection")
            return observation(.needsAccessibility)
        }
        #expect(plan == .start(family: chrome, name: "Google Chrome"))
        let clients = ["com.google.Chrome.helper.Renderer", "us.zoom.xos", "com.google.Chrome.beta", "org.other"]
            .enumerated().map { index, id in
                AudioProcesses.Process(object: UInt32(index+20), pid: Int32(index+100),
                    bundleID: id, name: id, runningInput: false, runningOutput: true)
            }
        guard case .start(let selected, _) = plan else { return }
        let scope = try SystemAudioRecorder.Scope.recording("app", families: [selected])
        let (_, ids) = try SystemAudioRecorder.describe(scope, available: { clients })
        #expect(ids == [20])
        #expect(throws: SystemAudioRecorder.RecorderError.self) {
            _ = try SystemAudioRecorder.describe(scope, available: { Array(clients.dropFirst()) })
        }
    }

    @MainActor
    @Test("A selected floating-window call starts both scoped tracks in a simulated session")
    func startSession() throws {
        let home = Home.consentFixture()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try Home.$scoped.withValue(home) {
            let plan = ManualRecording.plan(selected: chrome, allowed: Config.autoRecord().callApps) {
                Issue.record("Manual selection unexpectedly depended on browser access")
                return observation(.needsAccessibility)
            }
            guard case .start(let family, let name) = plan else {
                Issue.record("Expected a scoped start")
                return
            }
            let mic = FakeMicRecorder(), system = FakeSystemRecorder()
            let session = try RecordingSession(
                root: home.defaultRecordings, context: MeetingContext(app: name, appFamilies: [family]),
                trigger: .manual, mic: mic, system: system)
            try session.start()
            #expect(mic.started && system.started)
            #expect(system.scope == .apps([chrome]))
            #expect(!Config.autoRecord().enabled)
            _ = session.stop(reason: "manual")
            #expect(mic.stopped && system.stopped)
            #expect(!PostProcessor.Policy.configured(for: session.dir).summary)
        }
    }

    @Test("The detector can offer manual Chrome, but never silently assumes a meeting")
    func requireConfirmation() {
        let allowed = [chrome, zoom]
        #expect(ManualRecording.plan(selected: nil, allowed: allowed) {
            observation(.needsAccessibility)
        } == .confirmChrome)
        #expect(ManualRecording.plan(selected: nil, allowed: allowed) {
            observation(.unverified)
        } == .verifyChrome)
        #expect(ManualRecording.plan(selected: nil, allowed: allowed, retry: true) {
            observation(.unverified)
        } == .confirmChrome)
        #expect(ManualRecording.plan(selected: nil, allowed: allowed, retry: true) {
            observation(.inCall, [chrome])
        } == .start(family: chrome, name: "Google Chrome"))
    }

    @Test("A delayed Chrome check cannot jump to a different meeting")
    func neverSwitch() {
        let allowed = [chrome, zoom]
        for clients in [[zoom], [zoom, chrome], []] {
            let result = ManualRecording.plan(selected: nil, allowed: allowed, retry: true) {
                observation(nil, clients)
            }
            guard case .blocked = result else { Issue.record("Changed target"); return }
        }
    }

    @Test("A removed or unrecognized selection cannot capture an unrelated process")
    func staleSource() {
        for family in [chrome, "com.apple.Safari", "all", ""] {
            let result = ManualRecording.plan(selected: family, allowed: [zoom, "all", "com.apple.Safari"]) {
                observation(nil, [zoom])
            }
            guard case .blocked = result else { Issue.record("Invalid selection accepted"); return }
        }
    }

    @Test("Failed audio starts give a concrete action without relying on a macOS banner")
    func visibleFailure() {
        let missing = RecordingSession.StartFailure.systemAudio(SystemAudioRecorder.RecorderError.missingTarget)
        let noTap = RecordingSession.StartFailure.systemAudio(SystemAudioRecorder.RecorderError.tapCreationFailed(-1))
        #expect(ManualRecording.message(for: missing, app: "Chrome").contains("Chrome"))
        #expect(ManualRecording.message(for: noTap, app: nil).contains("Play test tone"))
    }
}
