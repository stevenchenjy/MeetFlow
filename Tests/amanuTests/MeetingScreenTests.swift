import AppKit
import Foundation
import Testing

@testable import amanu

@MainActor
private final class FakeFrames: MeetingFrameSource {
    var response: (@MainActor (WindowFrames.State) -> Void)?
    var stops = 0
    func choose(onFrame: @escaping @Sendable (CGImage) -> Void,
                onState: @escaping @MainActor (WindowFrames.State) -> Void) {
        response = onState
    }
    func stop() { stops += 1 }
}

struct MeetingScreenTests {
    @Test("Stop and pause invalidate late picker callbacks without restarting capture")
    @MainActor func lifecycle() throws {
        let source = FakeFrames()
        let selection = MeetingScreen(started: Date(), source: source)
        #expect(source.response == nil)
        selection.choose()
        #expect(selection.status.mode == .choosing)
        let late = try #require(source.response)
        selection.finish()
        #expect(source.stops == 1)
        late(.streaming)
        #expect(selection.status.mode == .ready)
        selection.choose()
        source.response?(.streaming)
        late(.failed)
        #expect(selection.status.mode == .streaming)
        #expect(selection.takeScenes().isEmpty)
        source.response?(.streaming)
        #expect(selection.status == .init())
        selection.choose()
        source.response?(.cancelled)
        #expect(selection.status.mode == .ready)
        selection.choose()
        source.response?(.failed)
        #expect(selection.status.mode == .failed)
    }

    @Test("No sidecar without permission or after removal, replacement, or opt-out")
    func consent() throws {
        let home = Home.consentFixture()
        let dir = try SessionFixture.make(meta: [SessionState.Key.summaryAllowed: false])
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: home.url)
        }
        let first = MeetingScene(seconds: 12, text: "Sales", jpeg: Data([255,216,9,255,217]))
        let file = dir.appendingPathComponent(MeetingScenes.filename)
        try Home.$scoped.withValue(home) {
            try home.writeConfig(["summary": ["enabled": true]])
            #expect(throws: Error.self) { try MeetingScenes.save([first], in: dir) }
            try SessionState.amend(dir, with: [SessionState.Key.summaryAllowed: true])
            #expect(throws: Error.self) { try MeetingScenes.save(Array(repeating: first, count: 7), in: dir) }
            #expect(!FileManager.default.fileExists(atPath: file.path))
            try MeetingScenes.save([first], in: dir)
            #expect(MeetingScenes.forSummary(in: dir) == [first])
            let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
            #expect(attrs[.posixPermissions] as? Int == 0o600)
            try home.writeConfig(["summary": ["enabled": false]])
            #expect(MeetingScenes.forSummary(in: dir).isEmpty)
            try home.writeConfig(["summary": ["enabled": true]])
            try JSONEncoder().encode([first, first]).write(to: file)
            #expect(MeetingScenes.forSummary(in: dir).isEmpty)
            MeetingScenes.remove(in: dir)
            #expect(!FileManager.default.fileExists(atPath: file.path))
            #expect(SessionState.value(dir, MeetingScenes.key) == nil)
        }
    }

    @MainActor @Test("Screen action only appears in a notes-enabled recording and fits the panel")
    func panel() throws {
        _ = NSApplication.shared
        let home = Home.consentFixture()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try Home.$scoped.withValue(home) {
            try home.writeConfig(["summary": ["enabled": true]])
            let window = StatusWindow()
            let content = try #require(window.view)
            let panel = try #require(content.window)
            let button = try #require(content.allDescendants.first { $0.identifier?.rawValue == "screen-context" } as? NSButton)
            #expect(button.isHiddenOrHasHiddenAncestor)
            window.update(state: .recording, elapsed: "2:14")
            #expect(button.isHiddenOrHasHiddenAncestor)
            window.updateScreen(.init())
            #expect(!button.isHiddenOrHasHiddenAncestor)
            #expect(button.title == "Add screen context…")
            window.setActiveSource(GoogleMeetMonitor.bundleID, automatic: true, status: "Auto-stop on")
            window.updateScreen(.init(mode: .streaming, count: 3))
            panel.layoutIfNeeded()
            #expect(button.title == "Finish")
            #expect(window.rowsView.fittingSize.height <= panel.contentLayoutRect.height + 1)
            window.updateScreen(.init(mode: .automatic(.waiting)))
            #expect(button.title == "Turn off")
            window.updateScreen(.init(mode: .automatic(.presenting), count: 3))
            let line = LiveTranscriptState.Entry.speech(.init(
                speaker: .them, text: "We’ll review the revised budget on Friday.",
                startMilliseconds: 130_000, isProvisional: false))
            window.updateLive(.init(isRecording: true, isEnabled: true, entries: [line], status: .live))
            panel.layoutIfNeeded()
            #expect(button.title == "Finish")
            #expect(window.rowsView.fittingSize.height <= panel.contentLayoutRect.height + 1)
            if let path = ProcessInfo.processInfo.environment["MEETFLOW_SCREEN_PREVIEW"] {
                content.wantsLayer = true
                content.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
                let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
                content.cacheDisplay(in: content.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            window.updateScreen(.init(count: 3))
            window.update(state: .paused, elapsed: "2:15")
            #expect(!button.isEnabled)
            window.updateScreen(nil)
            #expect(button.isHiddenOrHasHiddenAncestor)
        }
    }
}
