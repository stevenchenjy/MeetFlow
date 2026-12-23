import Foundation
import Testing

@testable import amanu

struct ShareSettingsTests {
    @Test("Automatic scenes require two explicit booleans in the current readable MeetFlow file")
    func consent() throws {
        let home = Home.consentFixture()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try Home.$scoped.withValue(home) {
            #expect(!Config.autoScenesEnabled())
            try home.writeConfig(["summary": ["enabled": true]])
            #expect(!Config.autoScenesEnabled())
            for value: Any in [false, 1, "true", NSNull()] as [Any] {
                try home.writeConfig(["summary": ["enabled": true, "auto_scenes": value]])
                #expect(!Config.autoScenesEnabled())
                try home.writeConfig(["summary": ["enabled": value, "auto_scenes": true]])
                #expect(!Config.autoScenesEnabled())
            }
            try home.writeConfig(["summary": ["enabled": true, "auto_scenes": true]])
            #expect(Config.autoScenesEnabled())
            try home.writeConfig(text: "{")
            #expect(!Config.autoScenesEnabled())
        }
    }

    @MainActor @Test("Scene consent persists after Save with screen access and is cleared with notes")
    func savedDraft() throws {
        let home = Home.consentFixture()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try Home.$scoped.withValue(home) {
            try home.writeConfig(["summary": ["enabled": true]])
            let mode = WorkflowRecordingMode()
            #expect(!mode.autoScenes)
            mode.autoScenes = true
            #expect(!mode.saveSwitches(screenAccess: false))
            #expect(!Config.autoScenesEnabled())
            #expect(mode.saveSwitches(screenAccess: true))
            #expect(Config.autoScenesEnabled())
            #expect(!Config.autoRecord().enabled)
            let reopened = WorkflowRecordingMode()
            #expect(reopened.autoScenes)
            reopened.notes = false
            #expect(reopened.saveSwitches())
            #expect(!Config.autoScenesEnabled())
            let next = WorkflowRecordingMode()
            next.notes = true
            #expect(next.saveSwitches())
            #expect(!Config.autoScenesEnabled())
        }
    }
}
