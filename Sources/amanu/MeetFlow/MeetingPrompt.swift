import AppKit

/// A direct, in-app question. The meeting watcher owns its lifetime, so a
/// stale item never waits in Notification Center after a call disappears.
@MainActor
final class MeetingPrompt {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private let present: (NSPanel) -> Void
    private var panel: NSPanel?
    private var response: ((Bool) -> Void)?

    init(present: @escaping (NSPanel) -> Void = { $0.orderFrontRegardless() }) {
        self.present = present
    }

    func show(appName: String, respond: @escaping (Bool) -> Void) {
        dismiss()
        let panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                          backing: .buffered, defer: true)
        panel.title = "MeetFlow · \(appName)"
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true

        let source = NSTextField(labelWithString: panel.title)
        source.font = .systemFont(ofSize: 12, weight: .medium)
        source.textColor = .secondaryLabelColor
        source.lineBreakMode = .byTruncatingTail
        let question = NSTextField(labelWithString: "Record this meeting?")
        question.font = .systemFont(ofSize: 17, weight: .semibold)
        let chrome = appName.contains("Google Meet") || appName.contains("Chrome")
        let detail = NSTextField(wrappingLabelWithString:
            "Get everyone’s consent first. Recording stops automatically when the call ends."
            + (chrome ? "\nAll audible Chrome tabs are included." : ""))
        detail.font = .systemFont(ofSize: 13)
        detail.preferredMaxLayoutWidth = 306

        let skip = NSButton(title: "Skip", target: self, action: #selector(skipCall(_:)))
        let record = NSButton(title: "Record", target: self, action: #selector(recordCall(_:)))
        record.bezelColor = .controlAccentColor
        let buttons = NSStackView(views: [skip, record])
        buttons.distribution = .fillEqually
        buttons.spacing = 8

        let stack = NSStackView(views: [source, question, detail, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 5
        stack.setCustomSpacing(14, after: detail)
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 18, bottom: 16, right: 18)
        NSLayoutConstraint.activate([
            // A leading-aligned stack's fitting width can omit the trailing inset.
            stack.widthAnchor.constraint(equalTo: detail.widthAnchor, constant: 36),
            source.widthAnchor.constraint(lessThanOrEqualToConstant: detail.preferredMaxLayoutWidth),
            detail.widthAnchor.constraint(equalToConstant: detail.preferredMaxLayoutWidth),
            buttons.widthAnchor.constraint(equalTo: detail.widthAnchor),
        ])

        let background = NSVisualEffectView(frame: NSRect(origin: .zero, size: stack.fittingSize))
        background.material = .popover
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 16
        background.layer?.masksToBounds = true
        stack.frame = background.bounds
        stack.autoresizingMask = [.width, .height]
        background.addSubview(stack)
        panel.setContentSize(background.frame.size)
        panel.contentView = background

        let pointer = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main {
            let frame = screen.visibleFrame
            panel.setFrameTopLeftPoint(NSPoint(x: frame.maxX - panel.frame.width - 16, y: frame.maxY - 16))
        }
        self.panel = panel
        response = respond
        present(panel)
    }

    func dismiss() {
        response = nil
        panel?.orderOut(nil)
        panel = nil
    }

    @objc private func skipCall(_ sender: NSButton) { answer(false, from: sender) }
    @objc private func recordCall(_ sender: NSButton) { answer(true, from: sender) }

    private func answer(_ record: Bool, from sender: NSButton) {
        // A previous panel's queued click must never accept a new meeting.
        guard let panel, sender.window === panel, let response else { return }
        dismiss()
        response(record)
    }
}
