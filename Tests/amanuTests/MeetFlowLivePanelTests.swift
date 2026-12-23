import AppKit
import Testing

@testable import amanu

@MainActor
struct MeetFlowLivePanelTests {
    @Test("Live captions can be folded during a meeting and reopened after Stop")
    func foldAndReopen() throws {
        guard Platform.supportsLocalModels else { return }
        _ = NSApplication.shared
        let home = Home.consentFixture()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try Home.$scoped.withValue(home) {
            let window = StatusWindow()
            let content = try #require(window.view)
            let entry = LiveTranscriptState.Entry.speech(.init(
                speaker: .them, text: "Ship on Friday", startMilliseconds: 3, isProvisional: false))
            window.update(state: .recording, elapsed: "0:01")
            window.updateLive(.init(isRecording: true, isEnabled: true, entries: [], status: .loading))
            let reveal = try #require(content.allDescendants.first {
                $0.identifier?.rawValue == "live-reveal"
            } as? NSButton)
            let scroll = try #require(content.allDescendants.first {
                $0.identifier?.rawValue == "live-scroll"
            } as? NSScrollView)
            #expect(reveal.isBordered && !reveal.isHiddenOrHasHiddenAncestor)
            #expect(reveal.title == "Hide")
            reveal.performClick(nil)
            #expect(scroll.isHidden)
            window.update(state: .recording, elapsed: "0:04")
            window.updateLive(.init(isRecording: true, isEnabled: true, entries: [entry], status: .live))
            #expect(scroll.isHidden)
            #expect(reveal.title == "Open")
            reveal.performClick(nil)
            #expect(!scroll.isHidden)
            #expect((scroll.documentView as? NSTextView)?.string.contains("Ship on Friday") == true)
            window.update(state: .idle, elapsed: nil)
            window.updateLive(.init(isRecording: false, isEnabled: true, entries: [entry], status: .idle))
            #expect(scroll.isHidden && !reveal.isHiddenOrHasHiddenAncestor)
            reveal.performClick(nil)
            window.update(state: .idle, elapsed: nil)
            #expect(!scroll.isHiddenOrHasHiddenAncestor)
            #expect(reveal.title == "Hide")
        }
    }

    @Test("A missing model offers an explicit download and retry without touching the recording")
    func download() throws {
        guard Platform.supportsLocalModels else { return }
        _ = NSApplication.shared
        let home = Home.consentFixture()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try Home.$scoped.withValue(home) {
            let window = StatusWindow()
            let content = try #require(window.view)
            var requests: [Bool] = []
            window.onPrepareLive = { requests.append($0) }
            window.update(state: .recording, elapsed: "0:01")
            window.updateLive(.init(isRecording: true, isEnabled: true, entries: [], status: .modelMissing))
            let download = try #require(content.allDescendants.first {
                $0.identifier?.rawValue == "live-model"
            } as? NSButton)
            let status = try #require(content.allDescendants.first {
                $0.identifier?.rawValue == "live-status"
            } as? NSTextField)
            let help = try #require(content.allDescendants.first {
                $0.identifier?.rawValue == "live-help"
            } as? NSTextField)
            #expect(requests.isEmpty)
            #expect(help.stringValue.contains("final transcript"))
            #expect(download.title == "Download")
            download.performClick(nil)
            #expect(requests == [true])
            window.updateLiveDownload(0.50)
            window.update(state: .recording, elapsed: "0:03")
            #expect(status.stringValue == "50%")
            #expect(!download.isEnabled)
            window.updateLiveDownload(nil)
            #expect(download.isEnabled && download.title == "Retry")
            download.performClick(nil)
            #expect(requests == [true, true])
            window.updateLive(.init(isRecording: true, isEnabled: true, entries: [], status: .loading))
            #expect(help.isHidden && download.isHidden)
            window.updateLive(.init(isRecording: true, isEnabled: true, entries: [], status: .live))
            #expect(status.stringValue == "Waiting for speech")
            window.updateLive(.init(isRecording: true, isEnabled: true, entries: [], status: .overloaded))
            download.performClick(nil)
            #expect(requests == [true, true, false])
            window.update(state: .idle, elapsed: nil)
            window.updateLive(.init(isRecording: false, isEnabled: false, entries: [], status: .idle))
            #expect(!window.wantsLive)
            #expect(download.isHidden)
        }
    }
}
