import AppKit
import Testing

@testable import amanu

@MainActor
struct MeetingPromptTests {
    @Test("The meeting prompt keeps typing in the call and has no default Record shortcut")
    func nonactivating() throws {
        _ = NSApplication.shared
        var hidden: NSPanel?
        let prompt = MeetingPrompt { hidden = $0 }
        defer { prompt.dismiss() }
        var replies: [Bool] = []
        prompt.show(appName: "Google Meet") { replies.append($0) }
        let panel = try #require(hidden)
        #expect(!panel.canBecomeKey && !panel.canBecomeMain)
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(panel.collectionBehavior.contains(.fullScreenAuxiliary))
        #expect(!panel.hidesOnDeactivate)
        let views = try #require(panel.contentView).allDescendants
        let labels = views.compactMap { ($0 as? NSTextField)?.stringValue }
        #expect(labels.contains("Record this meeting?"))
        #expect(labels.contains { $0.contains("Chrome tabs") })
        let buttons = views.compactMap { $0 as? NSButton }
        #expect(Set(buttons.map(\.title)) == ["Record", "Skip"])
        #expect(buttons.allSatisfy { $0.keyEquivalent.isEmpty })
        #expect(replies.isEmpty)
        let record = try #require(buttons.first { $0.title == "Record" })
        record.performClick(nil)
        record.performClick(nil)
        #expect(replies == [true])
    }

    @Test("Replacing or dismissing the meeting prompt invalidates old clicks without answering")
    func staleClick() throws {
        _ = NSApplication.shared
        var hidden: [NSPanel] = []
        let prompt = MeetingPrompt { hidden.append($0) }
        var replies: [Bool] = []
        func button(_ title: String) throws -> NSButton {
            let views = try #require(hidden.last?.contentView).allDescendants
            return try #require(views.compactMap { $0 as? NSButton }.first { $0.title == title })
        }
        prompt.show(appName: "Zoom") { replies.append($0) }
        let old = try button("Record")
        prompt.show(appName: "Lark") { replies.append($0) }
        old.performClick(nil)
        #expect(replies.isEmpty)
        try button("Skip").performClick(nil)
        #expect(replies == [false])
        prompt.show(appName: "Zoom") { replies.append($0) }
        let dismissed = try button("Record")
        prompt.dismiss()
        dismissed.performClick(nil)
        #expect(replies == [false])
    }
}
