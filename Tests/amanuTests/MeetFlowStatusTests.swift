import AppKit
import Testing

@testable import amanu

@MainActor
struct MeetFlowStatusTests {
    @Test("Manual Chrome is an explicit choice and recording errors survive idle updates")
    func manualPickerAndHints() throws {
        _ = NSApplication.shared
        let home = Home.consentFixture()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try Home.$scoped.withValue(home) {
            let status = StatusWindow()
            let content = try #require(status.view)
            let panel = try #require(content.window)
            let picker = try #require(content.allDescendants.first {
                $0.identifier?.rawValue == "manual-source"
            } as? NSPopUpButton)
            let record = try #require(content.allDescendants.first {
                $0.identifier?.rawValue == "record-now"
            } as? NSButton)
            #expect(!content.allDescendants.contains { $0.identifier?.rawValue == "edit-notes" })
            #expect(!content.allDescendants.contains { $0.identifier?.rawValue == "setup-automatic" })
            let meters = try #require(status.rowsView.views.first {
                $0.identifier?.rawValue == "recording-audio-meters"
            })
            #expect(meters.isHidden)
            #expect(["Allow microphone", "Open microphone settings", "Record now"].contains(record.title))
            #expect(!record.isHidden)
            let settings = try #require(content.allDescendants.first {
                $0.identifier?.rawValue == "meeting-settings"
            } as? NSButton)
            let library = try #require(content.allDescendants.first {
                $0.identifier?.rawValue == "meeting-library"
            } as? NSButton)
            var openedLibrary = false
            status.onShowRecordings = { openedLibrary = true }
            #expect(library.title == "Meeting library")
            library.performClick(nil)
            #expect(openedLibrary)
            var starts = 0
            var openedSettings = false
            status.onToggle = { starts += 1 }
            status.onShowSettings = { openedSettings = true }
            #expect(status.manualSource == nil)
            #expect(picker.titleOfSelectedItem == "Detect call")
            settings.performClick(nil)
            #expect(openedSettings)
            picker.selectItem(withTitle: "Google Meet / Chrome")
            _ = picker.sendAction(picker.action, to: picker.target)
            #expect(starts == 0)
            #expect(status.manualSource == GoogleMeetMonitor.bundleID)
            #expect(!Config.autoRecord().enabled)
            let help = try #require(status.rowsView.views.first {
                $0.identifier?.rawValue == "manual-source-help"
            } as? NSTextField)
            #expect(help.stringValue.contains("All audible Chrome tabs"))
            #expect(help.stringValue.contains("Keep the Meet tab visible for auto-stop"))
            #expect(help.stringValue.contains("Meet tab linked"))

            let message = "No Chrome audio found. Join the meeting with audio, then click Record now again."
            status.showRecordingHint(message)
            status.update(state: .idle, elapsed: nil)
            status.updateAutoRecord(enabled: false, decision: nil)
            status.refreshManualSources()
            #expect(status.manualSource == GoogleMeetMonitor.bundleID)
            let hint = try #require(status.rowsView.views.first {
                $0.identifier?.rawValue == "recording-hint"
            } as? NSTextField)
            #expect(!hint.isHidden)
            #expect(hint.stringValue == message)
            panel.layoutIfNeeded()
            #expect(hint.frame.height > 18)
            #expect(status.rowsView.fittingSize.height <= panel.contentLayoutRect.height + 1)
            if let path = ProcessInfo.processInfo.environment["MEETFLOW_STATUS_PNG"], !path.isEmpty {
                content.wantsLayer = true
                content.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
                let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
                content.cacheDisplay(in: content.bounds, to: bitmap)
                let png = try #require(bitmap.representation(using: .png, properties: [:]))
                try png.write(to: URL(fileURLWithPath: path), options: .atomic)
            }

            status.showRecordingHint(nil)
            status.update(state: .recording, elapsed: "0:01")
            #expect(!picker.isEnabled)
            #expect(!meters.isHidden)
            #expect(record.title == "Stop recording")
            panel.layoutIfNeeded()
            #expect(status.rowsView.fittingSize.height <= panel.contentLayoutRect.height + 1)
            status.update(state: .paused, elapsed: "0:01")
            #expect(!picker.isEnabled)
            status.update(state: .idle, elapsed: nil)
            #expect(picker.isEnabled)
            #expect(Config.update(changes: [(.autoRecordApps, ["us.zoom."])]))
            status.refreshManualSources()
            #expect(status.manualSource == nil)
            #expect(picker.itemTitles == ["Detect call", "Zoom"])
            #expect(starts == 0)
        }
    }
}
