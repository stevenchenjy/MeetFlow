import Foundation
import Testing

@testable import amanu

struct MeetFlowNotificationTests {
    @Test("Announce only the available result and never follow a lost-call warning with a success banner")
    func completionTitle() throws {
        let home = Home.consentFixture()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try Home.$scoped.withValue(home) {
            let dir = home.url.appendingPathComponent("test-session")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            func writeMeta(_ reason: String, stale: Bool = false) throws {
                let meta: [String: Any] = ["stop_reason": reason, SessionState.Key.summaryStale: stale]
                try JSONSerialization.data(withJSONObject: meta).write(to: dir.appendingPathComponent("meta.json"))
            }
            try writeMeta("call-ended")
            #expect(TranscriptionCoordinator.completionTitle(for: dir) == "MeetFlow · Transcript ready")
            try Data("# Test recap".utf8).write(to: dir.appendingPathComponent("summary.md"))
            #expect(TranscriptionCoordinator.completionTitle(for: dir) == "MeetFlow · Recap ready")
            try writeMeta("manual", stale: true)
            #expect(TranscriptionCoordinator.completionTitle(for: dir) == "MeetFlow · Transcript ready")
            try writeMeta("meet-unverified")
            #expect(TranscriptionCoordinator.completionTitle(for: dir) == nil)
        }
    }
}
