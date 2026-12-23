import AppKit
import SwiftUI
import Testing

@testable import amanu

@MainActor
struct WorkflowNavigationTests {
    @Test("An automatic recording request is a draft and saving preserves personal preferences")
    func setupDraft() throws {
        let home = Home.consentFixture()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try Home.$scoped.withValue(home) {
            try home.writeConfig([
                "auto_record": ["apps": ["us.zoom."]],
                "transcription": ["local_diarization": true],
                "summary": ["enabled": true, "language": "English"]
            ])
            let mode = WorkflowRecordingMode()
            #expect(!mode.automatic)
            #expect(mode.notes)
            mode.notes = false
            mode.requestAutomatic()
            #expect(mode.automatic)
            #expect(!mode.notes)
            #expect(!Config.autoRecord().enabled)
            #expect(Config.summary().enabled)
            #expect(mode.saveSwitches())
            #expect(Config.autoRecord().enabled)
            #expect(!Config.summary().enabled)
            #expect(Config.autoRecord().callApps == ["us.zoom."])
            #expect(Config.transcriptionLocalDiarization())
            #expect(Config.summary().language == "English")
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
                let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let data = try #require(bitmap.representation(using: .png, properties: [:]))
                try data.write(to: folder.appendingPathComponent("setup.png"), options: .atomic)
            }
        }
    }
}
