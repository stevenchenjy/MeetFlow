import Foundation
import Testing
@testable import amanu

struct MeetFlowProfileTests {
    @Test("The personal profile is off until authorized and isolated from upstream storage")
    func firstRun() throws {
        let home = Home.consentFixture()
        defer { try? FileManager.default.removeItem(at: home.url) }
        Home.$scoped.withValue(home) {
            #expect(Home.current.configFile.path.hasSuffix("/.config/meetflow/config.json"))
            #expect(Home.current.defaultRecordings.path.hasSuffix("/Recordings/MeetFlow"))
            #expect(!Config.autoRecord().enabled)
            #expect(!Config.summary().enabled)
            #expect(Config.summary().language == "English")
            #expect(Config.transcriptionLanguageMode() == "auto")
            #expect(Config.summary().template.contains("[HH:MM:SS]"))
            #expect(Config.autoRecord().callApps.count == 5)
            #expect(!Config.useCalendar())
            #expect(Config.keepAudio())
            #expect(Config.systemAudioScope() == "app")
            #expect(!AnalyticsIdentity.isEnabled())
        }
    }

    @Test("App and CLI read the same persisted choices after restart")
    func restart() {
        let home = Home.consentFixture()
        defer { try? FileManager.default.removeItem(at: home.url) }
        Home.$scoped.withValue(home) {
            #expect(Config.update(changes: [
                (.autoRecordEnabled, true), (.autoRecordApps, ["us.zoom."]),
                (.summaryEnabled, true), (.summaryLanguage, "Simplified Chinese")
            ]))
        }
        let fresh = Home(url: home.url, usesMeetFlow: true, environment: [:], discoversTools: false, languageModels: { _ in [] })
        Home.$scoped.withValue(fresh) {
            #expect(Config.autoRecord().enabled)
            #expect(Config.autoRecord().callApps == ["us.zoom."])
            #expect(Config.summary().enabled)
            #expect(Config.summary().language == "Simplified Chinese")
            #expect(Config.summary().backend == "codex-cli")
        }
    }

    @Test("A pasted upstream config cannot broaden capture or call metered APIs")
    func constrain() throws {
        let home = Home.consentFixture()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try Home.$scoped.withValue(home) {
            try home.writeConfig([
                "auto_record": ["enabled": true, "any_app": true, "apps": ["org.other"]],
                "system_audio": "all", "calendar": true, "analytics": true, "keep_audio": false,
                "speaker_names": ["enabled": true], "summary": ["enabled": true, "backend": "auto"],
                "transcription": ["engine": "openai"], "on_stop": "unused"
            ])
            let rule = Config.autoRecord()
            #expect(!rule.enabled)
            #expect(!rule.callApps.isEmpty)
            #expect(!rule.callApps.contains("org.other"))
            #expect(Config.systemAudioScope() == "app")
            #expect(Config.transcriptionEngine() == "whisper")
            #expect(Config.summary().backend == "codex-cli")
            #expect(Config.summary().enabled)
            #expect(!Config.speakerNames().enabled)
            #expect(Config.onStop() == nil)
            #expect(!Config.useCalendar())
            #expect(!AnalyticsIdentity.isEnabled())
        }
    }

    @Test("Broken settings revoke automatic recording even after a valid reading")
    func invalidAfterReading() throws {
        let home = Home.consentFixture()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try Home.$scoped.withValue(home) {
            #expect(Config.update(changes: [(.autoRecordEnabled, true)]))
            #expect(Config.autoRecord().enabled)
            try Data("{".utf8).write(to: home.configFile)
            #expect(!Config.autoRecord().enabled)
        }
    }

    @Test("Numeric or malformed consent flags never count as a yes")
    func malformed() throws {
        let home = Home.consentFixture()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try Home.$scoped.withValue(home) {
            try home.writeConfig(["summary": ["enabled": 1], "auto_record": ["enabled": 1]])
            #expect(!Config.summary().enabled)
            #expect(!Config.autoRecord().enabled)
            try home.writeConfig(["auto_record": ["enabled": true, "apps": "us.zoom."]])
            #expect(!Config.autoRecord().enabled)
        }
    }
}

import AppKit
import SwiftUI

@MainActor
struct MeetFlowWindowTests {
    @Test("The workflow panel renders offscreen without changing recording or cloud permissions")
    func preview() async throws {
        _ = NSApplication.shared
        let home = Home.consentFixture()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try await Home.$scoped.withValue(home) {
            let frame = NSRect(x: 0, y: 0, width: 640, height: 735)
            let panel = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
            let view = NSHostingView(rootView: WorkflowView(isRecording: { false }, close: {}))
            view.frame = frame
            panel.contentView = view
            panel.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(120))
            view.layoutSubtreeIfNeeded()
            #expect(view.bounds.width >= 540)
            #expect(view.bounds.height >= 440)
            #expect(!Config.autoRecord().enabled)
            #expect(!Config.summary().enabled)
            if let path = ProcessInfo.processInfo.environment["MEETFLOW_PREVIEW_PNG"], !path.isEmpty {
                let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let data = try #require(bitmap.representation(using: .png, properties: [:]))
                try data.write(to: URL(fileURLWithPath: path), options: .atomic)
            }
        }
    }
}
