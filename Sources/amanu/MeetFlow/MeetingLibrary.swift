import AppKit

/// The meeting folder is the source of truth. A pin or custom name belongs
/// only to this reader. Neither is copied into a transcript or sent to Codex.
struct MeetingLibrary {
    struct Preferences: Codable, Equatable {
        var pinned = false
        var name: String?
        private static let file = ".meetflow-library.json"

        static func read(in dir: URL) -> Preferences {
            let url = dir.appendingPathComponent(file)
            guard let data = try? Data(contentsOf: url),
                  let decoded = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
            return decoded
        }

        func write(in dir: URL) throws {
            let url = dir.appendingPathComponent(Self.file)
            try JSONEncoder().encode(self).write(to: url, options: .atomic)
        }
    }

    enum Scope: Int { case all, summaries, pinned }

    struct Entry {
        let item: SessionInventory.Item
        let hasSummary: Bool
        let heading: String?
        let date: String
        let searchText: String
        var preferences: Preferences

        init(_ item: SessionInventory.Item) {
            self.item = item
            preferences = Preferences.read(in: item.dir)
            let body = (try? String(contentsOf: item.dir.appendingPathComponent("summary.md"),
                                    encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            hasSummary = !body.isEmpty
            let line = body.prefix(400).prefix { !$0.isNewline }
            let title = String(line).trimmingCharacters(in: CharacterSet(charactersIn: "#* \t"))
            if line.hasPrefix("# ") && !title.isEmpty {
                heading = title
            } else if item.title == nil {
                // The default recap starts with “## At a glance”. Use its first
                // sentence to distinguish otherwise anonymous meetings.
                let sentence = body.prefix(800).split(whereSeparator: \.isNewline)
                    .first { !$0.hasPrefix("#") && !$0.hasPrefix("|") }?
                    .prefix(120).prefix { $0 != "." && $0 != "。" }
                let excerpt = String(sentence ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "-* \t"))
                heading = excerpt.isEmpty ? nil : excerpt
            } else {
                heading = nil
            }
            date = item.started.map { SessionInventory.Item.stamp.string(from: $0) } ?? ""
            let namedDate = item.started?.formatted(date: .long, time: .omitted) ?? ""
            searchText = [item.name, item.title ?? "", date, namedDate, body].joined(separator: "\n")
        }

        var title: String { preferences.name ?? heading ?? item.title ?? item.name }
        var stamp: String {
            let duration = item.duration.map { $0 < 60 ? "\(Int($0))s" : "\(Int($0 / 60)) min" }
            return [date.isEmpty ? nil : date, duration].compactMap { $0 }.joined(separator: "  ·  ")
        }

        var status: String {
            if hasSummary { return item.summary == .done ? "Summary ready" : "Earlier summary" }
            if item.transcript == .off { return "Recording only" }
            if item.transcript.isFailed { return "Transcription failed" }
            if item.transcript.isOutstanding { return "Awaiting transcript" }
            switch item.summary {
            case .off: return "Transcript only"
            case .pending: return "Summary pending"
            case .deferred: return "Summary deferred"
            case .failed: return "Summary failed"
            case .done: return "Summary unavailable"
            }
        }

        var placeholder: String {
            if item.transcript == .off { return "This recording has no transcript or summary." }
            if item.transcript.isFailed {
                return item.hasAudio ? "Transcription failed. Use Re-transcribe to try again."
                    : "Transcription failed and the audio is no longer available."
            }
            if item.transcript.isOutstanding { return "Your summary will appear here after transcription if Codex notes were enabled for this meeting." }
            switch item.summary {
            case .off: return "No Codex summary for this recording. Select Transcript to read the conversation."
            case .pending: return "Your summary is pending. You can read the transcript while you wait."
            case .deferred: return "Codex notes were deferred. Check your connection or sign-in, then use Finish processing."
            case .failed: return "Codex couldn’t finish the summary. Use Finish processing to retry."
            case .done: return "This summary could not be read. Check the meeting folder."
            }
        }

        func matches(_ terms: [String], in scope: Scope) -> Bool {
            if scope == .summaries && !hasSummary { return false }
            if scope == .pinned && !preferences.pinned { return false }
            return terms.allSatisfy { term in
                preferences.name?.localizedStandardContains(term) == true ||
                    searchText.localizedStandardContains(term)
            }
        }
    }

    private var order: [URL]
    private(set) var entries: [URL: Entry]

    init(items: [SessionInventory.Item] = []) {
        order = items.map(\.dir)
        entries = Dictionary(uniqueKeysWithValues: items.map { ($0.dir, Entry($0)) })
    }

    mutating func update(_ preferences: Preferences, for dir: URL) throws {
        guard entries[dir] != nil else { return }
        try preferences.write(in: dir)
        entries[dir]?.preferences = preferences
    }

    mutating func remove(_ dir: URL) {
        order.removeAll { $0 == dir }
        entries.removeValue(forKey: dir)
    }

    func results(query: String, scope: Scope) -> [SessionInventory.Item] {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let found = order.compactMap { entries[$0] }.filter { $0.matches(terms, in: scope) }
        // Preserve newest-first ordering inside both groups.
        return (found.filter { $0.preferences.pinned } + found.filter { !$0.preferences.pinned }).map(\.item)
    }
}

/// A compact, single-column row leaves the rest of the window for the minutes.
@MainActor
final class MeetingLibraryRow: NSTableCellView {
    private let title = NSTextField(labelWithString: "")
    private let meta = NSTextField(labelWithString: "")
    private let status = NSTextField(labelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        meta.font = .systemFont(ofSize: 11)
        status.font = .systemFont(ofSize: 11, weight: .medium)
        let lines = NSStackView(views: [title, meta, status])
        lines.orientation = .vertical
        lines.alignment = .leading
        lines.spacing = 3
        lines.translatesAutoresizingMaskIntoConstraints = false
        addSubview(lines)
        for field in [title, meta, status] {
            field.lineBreakMode = .byTruncatingTail
            field.maximumNumberOfLines = 1
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            field.widthAnchor.constraint(equalTo: lines.widthAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            lines.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            lines.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            lines.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { return nil }

    func display(_ entry: MeetingLibrary.Entry) {
        title.stringValue = entry.title
        meta.stringValue = entry.stamp.isEmpty ? entry.item.name : entry.stamp
        status.stringValue = (entry.preferences.pinned ? "Pinned  ·  " : "") + entry.status
        toolTip = entry.title
        updateColors()
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { updateColors() }
    }

    private func updateColors() {
        let selected = backgroundStyle == .emphasized
        title.textColor = selected ? .alternateSelectedControlTextColor : .labelColor
        meta.textColor = selected ? .alternateSelectedControlTextColor : .secondaryLabelColor
        status.textColor = selected ? .alternateSelectedControlTextColor : .controlAccentColor
    }
}
