import AppKit
import Testing

@testable import amanu

@MainActor
@Suite(.serialized)
struct MeetingLibraryTests {
    private static func session(_ name: String, in root: URL, summary: String? = nil) throws -> URL {
        let dir = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: [
            "started": "2026-09-15T12:00:00Z", "duration_seconds": 720, "title": name,
        ]).write(to: dir.appendingPathComponent("meta.json"))
        try JSONEncoder().encode(Transcript(
            engine: "whisper", model: "test", created_at: "2026-09-15T12:12:00Z",
            segments: [.init(speaker: "me", start_ms: 0, end_ms: 1000, text: "Hello.")]
        )).write(to: dir.appendingPathComponent("transcript.json"))
        try summary?.write(to: dir.appendingPathComponent("summary.md"), atomically: true, encoding: .utf8)
        // Use the same directory URL representation as the inventory. macOS
        // can expose a temporary home under either /var or /private/var.
        return try #require(FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil).first { $0.lastPathComponent == name })
    }

    @Test("The library searches dates, titles and recap content and keeps pins beside the original files")
    func searchAndOrganize() throws {
        let home = Home.consentFixture()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try Home.$scoped.withValue(home) {
            let root = home.defaultRecordings
            let body = "# Product launch\n\nApprove the Reykjavík schedule."
            let first = try Self.session("A-planning", in: root, summary: body)
            let second = try Self.session("B-review", in: root, summary: "  \n ")
            let original = try Data(contentsOf: first.appendingPathComponent("meta.json"))
            let items = SessionInventory.scan(root: root)
            var library = MeetingLibrary(items: items)
            #expect(library.entries[first]?.title == "Product launch")
            #expect(library.results(query: "", scope: .all).map(\.dir) == [second, first])
            #expect(library.results(query: "2026-09 REYKJAVIK planning", scope: .all).map(\.dir) == [first])
            #expect(library.results(query: "", scope: .summaries).map(\.dir) == [first])
            try library.update(.init(pinned: true, name: "Launch team"), for: first)
            var reopened = MeetingLibrary(items: items)
            #expect(reopened.results(query: "", scope: .all).map(\.dir) == [first, second])
            #expect(reopened.results(query: "team", scope: .pinned).map(\.dir) == [first])
            #expect(reopened.entries[first]?.title == "Launch team")
            #expect(try Data(contentsOf: first.appendingPathComponent("meta.json")) == original)
            #expect(RecordingsWindow.summary(in: first) == body)
            reopened.remove(first)
            #expect(reopened.results(query: "team", scope: .all).isEmpty)
        }
    }

    @Test("MeetFlow opens in Summary, keeps the transcript available and never shows stale search results")
    func reader() async throws {
        _ = NSApplication.shared
        let home = Home.consentFixture()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try await Home.$scoped.withValue(home) {
            let root = home.defaultRecordings
            try home.writeConfig(["summary": ["enabled": false]])
            _ = try Self.session("Release planning", in: root, summary: """
                # Roadmap

                ## Rollout decision

                Ship on Friday. Begin with **10% of accounts** and review the load test before expanding the pilot.

                ## Follow-up

                | Owner | Next step | Due |
                | --- | --- | --- |
                | Alex | Send the revised load test report | Thursday |
                | Kim | Review the pilot metrics | Next week |

                ## Open question

                When can the remaining accounts join the pilot?
                """)
            _ = try Self.session("Design review", in: root)
            let window = RecordingsWindow(root: root)
            await window.settled()
            let view = try #require(window.view)
            let views = view.allDescendants
            let table = try #require(views.compactMap { $0 as? NSTableView }.first)
            let search = try #require(views.compactMap { $0 as? NSSearchField }.first)
            let tabs = try #require(views.compactMap { $0 as? NSTabView }.first)
            let pin = try #require(views.first { $0.identifier?.rawValue == "pin-meeting" } as? NSButton)
            let text = try #require(tabs.tabViewItems.first?.view?.allDescendants.compactMap { $0 as? NSTextView }.first)
            #expect(view.window?.title == "Meeting library")
            #expect(table.numberOfRows == 2)
            #expect(tabs.selectedTabViewItem?.identifier as? String == "summary")
            #expect(text.string.contains("Ship on Friday."))
            view.window?.layoutIfNeeded()
            #expect(view.fittingSize.width <= view.bounds.width + 1)
            #expect(text.visibleRect.width > 420)
            if let path = ProcessInfo.processInfo.environment["MEETFLOW_LIBRARY_PNG"], !path.isEmpty {
                view.window?.displayIfNeeded()
                let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let png = try #require(bitmap.representation(using: .png, properties: [:]))
                try png.write(to: URL(fileURLWithPath: path), options: .atomic)
            }
            tabs.selectTabViewItem(at: 1)
            table.selectRowIndexes([1], byExtendingSelection: false)
            #expect(tabs.selectedTabViewItem?.identifier as? String == "summary")
            #expect(text.string.contains("No Codex summary"))
            pin.performClick(nil)
            #expect(table.selectedRow == 0)
            #expect(pin.title == "Unpin")
            search.stringValue = "Friday"
            _ = search.sendAction(search.action, to: search.target)
            #expect(table.numberOfRows == 1)
            #expect(text.string.contains("Ship on Friday."))
            search.stringValue = "absent-term"
            _ = search.sendAction(search.action, to: search.target)
            #expect(table.numberOfRows == 0)
            #expect(!text.string.contains("Friday"))
            #expect(!pin.isEnabled)
            withExtendedLifetime(window) {}
        }
    }

    @Test("Recap tables keep their cells, emphasis, and surrounding text")
    func tables() throws {
        let rendered = MarkdownPreview.render("""
            ## Actions

            | Owner | Task |
            | --- | --- |
            | Jo | Send **notes** |

            Close on Friday.
            """, reading: true)
        func cell(_ label: String) throws -> NSTextTableBlock {
            let range = (rendered.string as NSString).range(of: label)
            try #require(range.location != NSNotFound)
            let style = try #require(rendered.attribute(
                .paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle)
            return try #require(style.textBlocks.first as? NSTextTableBlock)
        }
        let owner = try cell("Owner")
        let task = try cell("Task")
        let notes = try cell("notes")
        #expect(owner.startingColumn != task.startingColumn)
        #expect(task.startingRow != notes.startingRow)
        #expect(task.startingColumn == notes.startingColumn)
        #expect(rendered.string.hasSuffix("Close on Friday."))
    }
}
