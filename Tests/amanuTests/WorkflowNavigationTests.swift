import AppKit
import SwiftUI
import Testing

@testable import amanu

@MainActor
struct WorkflowNavigationTests {
    @Test("Setup displays the saved apps independently of the extra Chrome permission")
    func configuredApps() throws {
        let home = Home.consentFixture()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try Home.$scoped.withValue(home) {
            @MainActor func form() -> WorkflowView { WorkflowView(isRecording: { false }, close: {}) }
            let all = form()
            #expect(all.configuredApps == ["Lark", "Zoom", "Tencent Meeting", "VooV", "Google Meet"])
            #expect(all.meetSelected)
            #expect(all.meetGuidance.contains("15s"))
            #expect(all.meetGuidance.contains("MeetFlow Slides"))
            #expect(all.meetGuidance.contains("click Record"))
            #expect(!all.meetGuidance.contains("click MeetFlow Slides"))
            #expect(all.meetGuidance.contains("Meet tab linked"))
            try home.writeConfig(["auto_record": ["apps": ["us.zoom.", "com.tencent.meeting"]]])
            let desktopOnly = form()
            #expect(desktopOnly.configuredApps == ["Zoom", "Tencent Meeting"])
            #expect(!desktopOnly.meetSelected)
            try home.writeConfig(["auto_record": ["apps": [GoogleMeetMonitor.bundleID],
                                                   "stop_delay_seconds": 26]])
            let meetOnly = form()
            #expect(meetOnly.configuredApps == ["Google Meet"])
            #expect(meetOnly.meetGuidance.contains("26s"))
            try home.writeConfig(["auto_record": ["apps": ["unknown"]]])
            #expect(form().configuredApps.isEmpty)
            #expect(!form().meetSelected)
        }
    }

    @Test("Asking to record is a draft and saving preserves personal preferences")
    func setupDraft() throws {
        let home = Home.consentFixture()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try Home.$scoped.withValue(home) {
            try home.writeConfig([
                "auto_record": ["apps": ["us.zoom."], "ask_to_record": false],
                "transcription": ["local_diarization": true],
                "summary": ["enabled": true, "language": "English"]
            ])
            let mode = WorkflowRecordingMode()
            #expect(!mode.askToRecord)
            #expect(mode.notes)
            mode.notes = false
            mode.requestAutomatic()
            #expect(mode.askToRecord)
            #expect(!mode.notes)
            #expect(!Config.autoRecord().enabled)
            #expect(!Config.meetingWatchSettings().enabled)
            #expect(Config.summary().enabled)
            #expect(mode.saveSwitches())
            #expect(Config.meetingWatchSettings().enabled)
            #expect(!Config.autoRecord().enabled)
            let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: home.configFile)) as? [String: Any]
            let auto = try #require(saved?["auto_record"] as? [String: Any])
            #expect(auto["enabled"] == nil)
            #expect(auto["ask_to_record"] as? Bool == true)
            #expect(!Config.summary().enabled)
            #expect(Config.autoRecord().callApps == ["us.zoom."])
            #expect(Config.transcriptionLocalDiarization())
            #expect(Config.summary().language == "English")
        }
    }

    @Test("Turning prompts off preserves the previous app’s recording choice")
    func disablePrompts() throws {
        let home = Home.consentFixture()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try Home.$scoped.withValue(home) {
            try home.writeConfig(["auto_record": ["enabled": true, "apps": [GoogleMeetMonitor.bundleID]]])
            let draft = WorkflowRecordingMode()
            #expect(draft.askToRecord)
            draft.askToRecord = false
            #expect(draft.saveSwitches())
            #expect(!Config.meetingWatchSettings().enabled)
            #expect(!WorkflowRecordingMode().askToRecord)
            #expect(Config.autoRecord().enabled)
        }
    }

    @Test("The compact setup page opens without opting in to recording or Codex")
    func compactSetup() async throws {
        _ = NSApplication.shared
        let home = Home.consentFixture()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try await Home.$scoped.withValue(home) {
            let frame = NSRect(origin: .zero, size: WorkflowWindow.size)
            let panel = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
            panel.contentMinSize = frame.size
            let mode = WorkflowRecordingMode()
            let view = WorkflowWindow.host(WorkflowView(isRecording: { false }, close: {}, mode: mode))
            panel.contentView = view
            mode.requestAutomatic()
            mode.notes = true
            mode.autoScenes = true
            panel.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(150))
            view.layoutSubtreeIfNeeded()
            #expect(view.bounds.size == frame.size)
            #expect(view.bounds.height <= 650)
            #expect(!Config.autoRecord().enabled)
            #expect(!Config.summary().enabled)
            #expect(!Config.autoScenesEnabled())
            if let path = ProcessInfo.processInfo.environment["MEETFLOW_WORKFLOW_PREVIEW_DIR"], !path.isEmpty {
                let folder = URL(fileURLWithPath: path, isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                view.wantsLayer = true
                view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
                let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let data = try #require(bitmap.representation(using: .png, properties: [:]))
                try data.write(to: folder.appendingPathComponent("setup.png"), options: .atomic)
            }
        }
    }
}
