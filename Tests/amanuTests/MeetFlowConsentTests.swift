import Foundation
import Testing

@testable import amanu

extension Home {
    static func consentFixture(model: FakeModel = .working("codex-cli")) -> Home {
        let home = Home.withModels([model])
        return Home(
            url: home.url, usesMeetFlow: true, environment: [:], discoversTools: false,
            languageModels: home.languageModels)
    }
}

struct MeetFlowConsentTests {
    @MainActor
    @Test("The summary setting at recording start follows both manifest and finished session")
    func startDecisionIsFrozen() throws {
        let home = Home.consentFixture()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try Home.$scoped.withValue(home) {
            for allowed in [true, false] {
                try home.writeConfig(["summary": ["enabled": allowed]])
                let session = try RecordingSession(
                    root: home.defaultRecordings,
                    context: MeetingContext(appFamilies: ["us.zoom."]),
                    mic: FakeMicRecorder(), system: FakeSystemRecorder())
                try session.start()
                let data = try Data(contentsOf: session.dir.appendingPathComponent(".recording.json"))
                let manifest = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
                #expect(manifest[SessionState.Key.summaryAllowed] as? Bool == allowed)
                try home.writeConfig(["summary": ["enabled": !allowed]])
                session.stop()
                #expect(SessionState.value(session.dir, SessionState.Key.summaryAllowed) as? Bool == allowed)
                #expect(!PostProcessor.Policy.configured(for: session.dir).summary)
                try home.writeConfig(["summary": ["enabled": true]])
                #expect(PostProcessor.Policy.configured(for: session.dir).summary == allowed)
            }
        }
    }

    @MainActor
    @Test("Crash recovery uses the recording's original choice, not today's preferences")
    func recoveryKeepsDecision() throws {
        let home = Home.consentFixture()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try Home.$scoped.withValue(home) {
            try home.writeConfig(["summary": ["enabled": true]])
            for value in [true, false] {
                let dir = home.defaultRecordings.appendingPathComponent("call-\(value)")
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let manifest: [String: Any] = [
                    "files": ["mic": "mic.caf"], SessionState.Key.summaryAllowed: value,
                ]
                try JSONSerialization.data(withJSONObject: manifest)
                    .write(to: dir.appendingPathComponent(".recording.json"))
                try Data([1]).write(to: dir.appendingPathComponent("mic.caf"))
                let recovered = RecordingSession.recoverInterrupted(root: home.defaultRecordings)
                #expect(recovered.count == 1)
                #expect(PostProcessor.Policy.configured(for: dir).summary == value)
            }
        }
    }

    @Test("Neither background sweeps nor explicit retries can send earlier unapproved meetings")
    func oldRecordingsStayLocal() async throws {
        let model = FakeModel.working("codex-cli")
        let home = Home.consentFixture(model: model)
        defer { try? FileManager.default.removeItem(at: home.url) }
        try await Home.$scoped.withValue(home) {
            try home.writeConfig(["summary": ["enabled": true]])
            try FileManager.default.createDirectory(at: home.defaultRecordings, withIntermediateDirectories: true)
            let key = SessionState.Key.summaryAllowed
            let cases: [[String: Any]] = [
                [:], [key: false], [key: 1], [key: "true"],
                [key: true, SessionState.Key.transcriptOnly: true],
            ]
            for (index, meta) in cases.enumerated() {
                let dir = home.defaultRecordings.appendingPathComponent("unapproved-\(index)")
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try JSONSerialization.data(withJSONObject: meta)
                    .write(to: dir.appendingPathComponent("meta.json"))
                try SessionFixture.transcript.write(to: dir)
                #expect(PostProcessor.outstanding(dir, retryingFailed: true).isEmpty)
                let work = await PostProcessor.finish(
                    dir, policy: .init(names: true, summary: true), retryingFailed: true)
                #expect(work.isEmpty)
                #expect(SessionInventory.item(for: dir)?.summary == .off)
            }
            #expect(await PostProcessor.sweep(root: home.defaultRecordings) == 0)
            #expect(model.callCount == 0)
        }
    }

    @Test("An authorized recording can be retried after a failed job, only while the switch is on")
    func retryAuthorizedRecording() async throws {
        let model = FakeModel.working("codex-cli")
        let home = Home.consentFixture(model: model)
        defer { try? FileManager.default.removeItem(at: home.url) }
        let dir = try SessionFixture.make(meta: [
            SessionState.Key.summaryAllowed: true, SessionState.Key.summaryStatus: SessionState.failed,
        ])
        defer { try? FileManager.default.removeItem(at: dir) }
        try await Home.$scoped.withValue(home) {
            try home.writeConfig(["summary": ["enabled": false]])
            #expect(PostProcessor.outstanding(dir, retryingFailed: true).isEmpty)
            try home.writeConfig(["summary": ["enabled": true]])
            #expect(PostProcessor.outstanding(dir).isEmpty)
            let work = await PostProcessor.finish(dir, retryingFailed: true)
            #expect(work.summary)
            #expect(model.callCount == 1)
            #expect(PostProcessor.outstanding(dir, retryingFailed: true).isEmpty)
        }
    }

    @Test("Disabling summaries while processing a long call prevents later submissions")
    func revocationStopsRemainingChunks() async throws {
        let model = FakeModel("codex-cli") { _, _, _ in
            try Home.current.writeConfig(["summary": ["enabled": false]])
            return "first part"
        }
        model.promptLimit = 25
        let home = Home.consentFixture(model: model)
        defer { try? FileManager.default.removeItem(at: home.url) }
        let dir = try SessionFixture.make(meta: [SessionState.Key.summaryAllowed: true])
        defer { try? FileManager.default.removeItem(at: dir) }
        try await Home.$scoped.withValue(home) {
            try home.writeConfig(["summary": ["enabled": true]])
            await PostProcessor.finish(dir)
            #expect(model.callCount == 1)
            #expect(!PostProcessor.hasCurrentSummary(dir))
        }
    }
}
