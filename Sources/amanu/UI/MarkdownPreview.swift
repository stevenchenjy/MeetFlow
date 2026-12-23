import AppKit

/// Foundation parses Markdown; AppKit needs explicit fonts and paragraph
/// breaks to display its block and inline presentation intents in NSTextView.
@MainActor
enum MarkdownPreview {
    static func render(_ markdown: String, reading: Bool = false) -> NSAttributedString {
        let baseFont = NSFont.systemFont(ofSize: reading ? 14 : 13)
        guard let parsed = try? AttributedString(markdown: markdown) else {
            return NSAttributedString(string: markdown, attributes: [
                .font: baseFont, .foregroundColor: NSColor.labelColor,
            ])
        }
        let result = NSMutableAttributedString(string: "")
        var previousBlock: Int?
        var tables: [Int: NSTextTable] = [:]
        var rows: [Int: [Int: Int]] = [:]
        var cells: [Int: NSTextTableBlock] = [:]
        var lastParagraph: NSParagraphStyle?
        for run in parsed.runs {
            let components = run.presentationIntent?.components ?? []
            let block = components.first?.identity
            let paragraph = NSMutableParagraphStyle()
            paragraph.paragraphSpacing = 8
            paragraph.lineSpacing = reading ? 3 : 2
            var cell: (id: Int, column: Int)?
            var rowID: Int?
            var header = false
            var font = baseFont
            var prefix = ""
            var isCode = false
            // Components run from the innermost block outwards, so the first
            // list item is the one this text belongs to and the component
            // after it is the list that numbers it. Taking the last instead
            // gave every item of a nested list its parent's number.
            let depth = components.filter {
                if case .listItem = $0.kind { return true }
                return false
            }.count
            var listed = false
            for (index, component) in components.enumerated() {
                switch component.kind {
                case .header(let level):
                    font = .systemFont(ofSize: max(14, 24 - CGFloat(level) * 2), weight: .semibold)
                    paragraph.paragraphSpacingBefore = 8
                case .listItem(let ordinal):
                    guard !listed else { break }
                    listed = true
                    let ordered = components.indices.contains(index + 1)
                        && components[index + 1].kind == .orderedList
                    prefix = ordered ? "\(ordinal). " : "• "
                    let indent = CGFloat(depth - 1) * 20
                    paragraph.firstLineHeadIndent = indent
                    paragraph.headIndent = indent + 20
                    paragraph.paragraphSpacing = 4
                case .tableCell(let column) where reading:
                    cell = (component.identity, column)
                case .tableHeaderRow where reading:
                    header = true
                    rowID = component.identity
                    font = .systemFont(ofSize: 13, weight: .semibold)
                case .tableRow where reading:
                    rowID = component.identity
                case .table(let columns) where reading:
                    // Keep inline emphasis and links within a single table cell.
                    guard let cell, let rowID, !columns.isEmpty else { break }
                    let id = component.identity
                    let table = tables[id] ?? NSTextTable()
                    table.numberOfColumns = columns.count
                    tables[id] = table
                    let row = rows[id]?[rowID] ?? rows[id]?.count ?? 0
                    rows[id, default: [:]][rowID] = row
                    let block = cells[cell.id] ?? NSTextTableBlock(
                        table: table, startingRow: row, rowSpan: 1,
                        startingColumn: cell.column, columnSpan: 1)
                    block.setWidth(6, type: .absolute, for: .padding)
                    block.backgroundColor = header ? .controlAccentColor.withAlphaComponent(0.13)
                        : (row.isMultiple(of: 2) ? .quaternaryLabelColor.withAlphaComponent(0.06) : nil)
                    cells[cell.id] = block
                    paragraph.textBlocks = [block]
                    paragraph.paragraphSpacing = 0
                case .blockQuote:
                    paragraph.firstLineHeadIndent = 16
                    paragraph.headIndent = 16
                case .codeBlock:
                    isCode = true
                default:
                    break
                }
            }
            let inline = run.inlinePresentationIntent ?? []
            if isCode || inline.contains(.code) {
                font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            }
            if inline.contains(.stronglyEmphasized) {
                font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
            }
            if inline.contains(.emphasized) {
                font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
            }
            var attributes: [NSAttributedString.Key: Any] = [
                .font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph,
            ]
            if inline.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if block != previousBlock {
                // Keep newlines and list markers free of inline links/emphasis
                // so a link at the start of a bullet does not turn the bullet
                // itself into a link.
                let plain: [NSAttributedString.Key: Any] = [
                    .font: baseFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph,
                ]
                if result.length > 0 {
                    var separator = plain
                    if reading, let lastParagraph { separator[.paragraphStyle] = lastParagraph }
                    result.append(NSAttributedString(string: "\n", attributes: separator))
                }
                if !prefix.isEmpty { result.append(NSAttributedString(string: prefix, attributes: plain)) }
                previousBlock = block
            }
            // Meeting transcripts and LLM summaries are untrusted input: only
            // expose web links, never `file://`, `shortcuts://`, or other schemes.
            if let link = run.link, Self.isSafeLink(link) {
                attributes[.link] = link
            }
            result.append(NSAttributedString(string: String(parsed[run.range].characters), attributes: attributes))
            lastParagraph = paragraph
        }
        if let lastParagraph, !lastParagraph.textBlocks.isEmpty {
            result.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: lastParagraph]))
        }
        return result
    }

    static func isSafeLink(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }
}
