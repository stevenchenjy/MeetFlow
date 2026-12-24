import AppKit

/// A small ordinary window with the same controls as the menu bar.
///
/// It exists because the menu bar is not a dependable place to put the only
/// control surface of a recorder. When it runs out of room macOS parks the
/// status item off-screen — position x = −9406 on this machine — and a menu
/// bar manager can hide it outright. The item stays clickable and completely
/// invisible, which for a program whose whole job is "am I recording?" is the
/// worst failure it can have.
///
/// So: a window you can leave in a corner, plus a Dock icon that shows the
/// same state. The menu bar item stays too — three ways to see one truth.
@MainActor
final class StatusWindow {
    var onToggle: (() -> Void)?
    var onTogglePause: (() -> Void)?
    var onToggleAutoRecord: (() -> Void)?
    var onToggleLive: ((Bool) -> Void)?
    var onPrepareLive: ((_ needsDownload: Bool) -> Void)?
    var onShowSettings: (() -> Void)?
    var onScreenContext: (() -> Void)?
    var onDiscardScenes: (() -> Void)?
    var onOpenFolder: (() -> Void)?
    var onShowRecordings: (() -> Void)?
    var onChooseImport: (() -> Void)?
    var onImportFiles: (([URL]) -> Void)?
    var onCancelImport: (() -> Void)?

    private let panel: NSWindow
    /// The rows, kept because the window's height is measured from them.
    private let rows = NSStackView()
    private let icon = NSImageView()
    private let audioMeters = RecordingMetersView()
    private let stateLabel = NSTextField(labelWithString: localised("ready", "готов"))
    private let usesMeetFlow = Home.current.usesMeetFlow
    private let audioAccess = NSTextField(wrappingLabelWithString: "")
    private let audioSetup = NSButton(title: "Setup…", target: nil, action: nil)
    private var idleAction = "Record now"
    private var isCapturing = false
    private var notesStatus = ""
    private let screenRow = NSStackView()
    private let screenAction = NSButton(title: "Add screen context…", target: nil, action: nil)
    private let removeScenes = NSButton(title: "Remove", target: nil, action: nil)
    private let screenLabel = NSTextField(labelWithString: "")
    private var screenPrompt: NSAlert?
    private var screenAvailable = false
    private let outputDetail = NSTextField(wrappingLabelWithString: "")
    private let activeSource = NSTextField(labelWithString: "Selected meeting app")
    private let sourcePicker = NSPopUpButton(frame: .zero, pullsDown: false)
    private let sourceHelp = NSTextField(wrappingLabelWithString: "")
    private let recordingHint = NSTextField(wrappingLabelWithString: "")
    private let transcriptionLabel = NSTextField(labelWithString: "")
    /// What is wrong with the config file, when something is — see
    /// `Config.Problem`. Hidden, and so no row at all, the rest of the time.
    private let configProblemLabel = NSTextField(labelWithString: "")
    private let toggleButton = NSButton(
        title: localised("Start recording", "Начать запись"), target: nil, action: nil)
    private let pauseButton = NSButton(
        title: localised("Pause", "Пауза"), target: nil, action: nil)
    private let autoRecordCheckbox = NSButton(
        checkboxWithTitle: localised("Record meetings automatically", "Записывать встречи автоматически"),
        target: nil, action: nil)
    private let decisionLabel = NSTextField(labelWithString: "")
    private let liveCheckbox = NSButton(
        checkboxWithTitle: localised("Live transcript", "Расшифровка на лету"),
        target: nil, action: nil)
    private let liveStatus = NSTextField(labelWithString: "")
    private let liveReveal = NSButton(title: "", target: nil, action: nil)
    private let liveModel = NSButton(title: "Download", target: nil, action: nil)
    private let liveHelp = NSTextField(wrappingLabelWithString: "")
    private var liveNeedsDownload = false
    private var liveFolded = false
    private let liveText = NSTextView()
    private let liveScroll = NSScrollView()
    private let liveSection = NSStackView()
    private let importStatus = MediaImportStatusView()

    /// The window is deliberately small. It answers one question — am I being
    /// recorded — and a recorder that needs a big window to say so is a worse
    /// recorder. The live transcript is the one thing that needs room, so it
    /// borrows it while it runs and gives it back afterwards.
    ///
    /// The height here is only where the window starts. What is in it comes
    /// and goes — the transcription line, the line saying why it is not
    /// recording, the live section — so the height it actually needs is
    /// measured; see `fittingHeight`.
    private static var compactSize: NSSize {
        Home.current.usesMeetFlow ? NSSize(width: 396, height: 250) : NSSize(width: 320, height: 312)
    }
    private static let expandedHeight: CGFloat = 460
    private var liveTextVisible = false
    private var heightBeforeLive: CGFloat?
    private var liveRevealedAfterStop = false

    init() {
        panel = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: Self.compactSize.width,
                                height: Self.compactSize.height),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.title = Home.current.usesMeetFlow ? "MeetFlow" : "amanu"
        // An ordinary window at the ordinary level: it goes behind whatever
        // you bring forward, like everything else. State that must be visible
        // without hunting for a window is the Dock icon's job — it turns red
        // while recording — so this one doesn't need to sit on top of your
        // work all day.
        panel.level = .normal
        panel.hidesOnDeactivate = false
        // Closing must hide, not destroy: the Dock icon reopens this window.
        panel.isReleasedWhenClosed = false
        panel.minSize = Self.compactSize

        stateLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium).tabularFigures
        transcriptionLabel.font = .systemFont(ofSize: 11)
        transcriptionLabel.textColor = .secondaryLabelColor
        transcriptionLabel.lineBreakMode = .byTruncatingTail
        decisionLabel.font = .systemFont(ofSize: 11)
        decisionLabel.textColor = .secondaryLabelColor
        decisionLabel.lineBreakMode = .byTruncatingTail
        // Both start with nothing to say and are told later — the
        // transcription line, on a Mac with nothing to transcribe, is never
        // told at all. An empty label is still a row: it left a blank line
        // under the state and 22 points of window paying for it.
        transcriptionLabel.isHidden = true
        decisionLabel.isHidden = true
        configProblemLabel.font = .systemFont(ofSize: 11)
        configProblemLabel.textColor = .systemOrange
        configProblemLabel.lineBreakMode = .byTruncatingTail
        configProblemLabel.isHidden = true

        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 18),
            icon.heightAnchor.constraint(equalToConstant: 18),
        ])

        for button in [toggleButton, pauseButton] {
            button.bezelStyle = .rounded
            button.target = self
        }
        toggleButton.action = #selector(toggleClicked)
        pauseButton.action = #selector(pauseClicked)
        pauseButton.isEnabled = false

        autoRecordCheckbox.target = self
        autoRecordCheckbox.action = #selector(autoRecordClicked)

        liveCheckbox.target = self
        liveCheckbox.action = #selector(liveClicked)
        liveCheckbox.isEnabled = true
        if usesMeetFlow {
            liveCheckbox.title = "Show live transcript while recording"
            liveCheckbox.font = .systemFont(ofSize: 12)
            liveCheckbox.toolTip = "Live captions use a separate local model. Record now starts the recording."
            liveCheckbox.identifier = NSUserInterfaceItemIdentifier("live-enabled")
            liveStatus.identifier = NSUserInterfaceItemIdentifier("live-status")
            liveModel.identifier = NSUserInterfaceItemIdentifier("live-model")
            liveModel.target = self
            liveModel.action = #selector(prepareLiveClicked)
            liveModel.isHidden = true
            liveHelp.identifier = NSUserInterfaceItemIdentifier("live-help")
            liveHelp.isHidden = true
            liveHelp.font = .systemFont(ofSize: 12)
            liveHelp.textColor = .secondaryLabelColor
            liveHelp.preferredMaxLayoutWidth = Self.compactSize.width - 32
            liveHelp.setContentCompressionResistancePriority(.required, for: .vertical)
            liveScroll.identifier = NSUserInterfaceItemIdentifier("live-scroll")
        }
        liveStatus.font = .systemFont(ofSize: 11)
        liveStatus.textColor = .secondaryLabelColor
        liveStatus.lineBreakMode = .byTruncatingTail

        // The way back to a transcript the end of the recording folded away.
        // It sits where the status line does: a recording that has stopped
        // has no status to report, so the row has the space free.
        liveReveal.isBordered = usesMeetFlow
        liveReveal.target = self
        liveReveal.action = #selector(liveRevealClicked)
        liveReveal.isHidden = true
        // Named so the suite that walks this window can click it. Finding it
        // by the words on it would be finding it by the very thing under
        // test — translate them and the click silently stops happening.
        liveReveal.identifier = NSUserInterfaceItemIdentifier("live-reveal")
        setRevealTitle(showing: false)

        liveText.isEditable = false
        liveText.isSelectable = true
        liveText.drawsBackground = false
        liveText.font = .systemFont(ofSize: 12)
        liveText.textContainerInset = NSSize(width: 8, height: 8)
        liveText.isVerticallyResizable = true
        liveText.isHorizontallyResizable = false
        liveText.autoresizingMask = [.width]
        liveText.textContainer?.widthTracksTextView = true
        liveScroll.documentView = liveText
        liveScroll.hasVerticalScroller = true
        liveScroll.autohidesScrollers = true
        liveScroll.drawsBackground = false
        liveScroll.borderType = .bezelBorder
        liveScroll.isHidden = true

        let liveHeader = NSStackView(views: [liveCheckbox, NSView(), liveStatus, liveReveal])
        if usesMeetFlow { liveHeader.addArrangedSubview(liveModel) }
        liveHeader.orientation = .horizontal
        liveHeader.spacing = 8
        liveSection.setViews(usesMeetFlow ? [liveHeader, liveHelp, liveScroll] : [liveHeader, liveScroll], in: .top)
        liveSection.orientation = .vertical
        liveSection.alignment = .leading
        liveSection.spacing = 6
        // Slack in the window belongs at the bottom of it, not inside the
        // last row. A nested stack hugs its contents loosely, so a window
        // with room to spare handed the spare room to this one, and the
        // checkbox floated up out of the corner it belongs in and into the
        // Manage recordings button. It only gives when it has a transcript
        // to show; `showLiveText` says when that is.
        liveSection.setContentHuggingPriority(.required, for: .vertical)
        // The live transcript runs a local streaming model. On an Intel Mac
        // there is none, so the checkbox would be an offer that turns itself
        // back off — hidden instead, and the window stays compact.
        liveSection.isHidden = !Platform.supportsLocalModels
        if usesMeetFlow {
            liveHeader.widthAnchor.constraint(equalTo: liveSection.widthAnchor).isActive = true
            liveHelp.widthAnchor.constraint(equalTo: liveSection.widthAnchor).isActive = true
            liveStatus.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }

        let openFolder = NSButton(
            title: localised("Open recordings folder", "Открыть папку записей"),
            target: self, action: #selector(openFolderClicked))
        openFolder.bezelStyle = .rounded

        let manage = NSButton(
            title: localised("Manage recordings…", "Управление записями…"),
            target: self, action: #selector(showRecordingsClicked))
        manage.bezelStyle = .rounded

        let importButton = NSButton(
            title: localised("Import…", "Импортировать…"),
            target: self, action: #selector(chooseImportClicked))
        importButton.bezelStyle = .rounded
        importButton.identifier = NSUserInterfaceItemIdentifier("choose-media-import")

        let header = NSStackView(views: [icon, stateLabel])
        header.orientation = .horizontal
        header.spacing = 6
        var sourceRows: [NSView] = []
        var summaryRows: [NSView] = []
        if usesMeetFlow {
            stateLabel.font = .systemFont(ofSize: 19, weight: .semibold).tabularFigures
            header.spacing = 9
            audioSetup.target = self
            audioSetup.action = #selector(settingsClicked)
            audioSetup.bezelStyle = .rounded
            audioSetup.identifier = NSUserInterfaceItemIdentifier("meeting-settings")
            header.addArrangedSubview(NSView())
            header.addArrangedSubview(audioSetup)
            audioAccess.font = .systemFont(ofSize: 12, weight: .medium)
            audioAccess.identifier = NSUserInterfaceItemIdentifier("audio-access")
            audioAccess.preferredMaxLayoutWidth = Self.compactSize.width - 32
            audioAccess.setContentCompressionResistancePriority(.required, for: .vertical)
            toggleButton.identifier = NSUserInterfaceItemIdentifier("record-now")
            toggleButton.controlSize = .large
            toggleButton.font = .systemFont(ofSize: 14, weight: .semibold)
            toggleButton.bezelColor = .controlAccentColor
            pauseButton.controlSize = .large
            pauseButton.isHidden = true
            audioMeters.isHidden = true
            outputDetail.font = .systemFont(ofSize: 12)
            outputDetail.textColor = .secondaryLabelColor
            outputDetail.preferredMaxLayoutWidth = Self.compactSize.width - 32
            outputDetail.setContentCompressionResistancePriority(.required, for: .vertical)
            outputDetail.identifier = NSUserInterfaceItemIdentifier("after-recording")
            func divider() -> NSView {
                let line = NSBox()
                line.boxType = .separator
                return line
            }
            summaryRows = [outputDetail, divider()]
            let label = NSTextField(labelWithString: "Audio source")
            label.font = .systemFont(ofSize: 13, weight: .semibold)
            sourcePicker.identifier = NSUserInterfaceItemIdentifier("manual-source")
            sourcePicker.setAccessibilityLabel(label.stringValue)
            sourcePicker.target = self
            sourcePicker.action = #selector(sourceChanged)
            sourcePicker.setContentHuggingPriority(.defaultLow, for: .horizontal)
            activeSource.isHidden = true
            activeSource.font = .systemFont(ofSize: 13, weight: .medium)
            activeSource.textColor = .secondaryLabelColor
            let sourceRow = NSStackView(views: [label, sourcePicker, activeSource])
            sourceRow.orientation = .horizontal
            sourceRow.alignment = .centerY
            sourceRow.spacing = 10
            sourceHelp.font = .systemFont(ofSize: 12)
            sourceHelp.textColor = .secondaryLabelColor
            sourceHelp.identifier = NSUserInterfaceItemIdentifier("manual-source-help")
            recordingHint.font = .systemFont(ofSize: 12, weight: .medium)
            recordingHint.textColor = .labelColor
            recordingHint.identifier = NSUserInterfaceItemIdentifier("recording-hint")
            recordingHint.isHidden = true
            for field in [sourceHelp, recordingHint, decisionLabel] {
                field.lineBreakMode = .byWordWrapping
                field.maximumNumberOfLines = 0
                field.preferredMaxLayoutWidth = Self.compactSize.width - 32
                field.setContentCompressionResistancePriority(.required, for: .vertical)
            }
            sourceRows = [audioAccess, divider(), sourceRow, sourceHelp, recordingHint]
        }

        let buttons = NSStackView(views: [toggleButton, pauseButton])
        buttons.orientation = .horizontal
        buttons.distribution = .fillEqually
        buttons.spacing = 8

        importStatus.onCancel = { [weak self] in self?.onCancelImport?() }
        let upperRows: [NSView] = [header, audioMeters, configProblemLabel, transcriptionLabel]
        let lowerRows: [NSView] = [buttons, autoRecordCheckbox, decisionLabel,
            importStatus, importButton, openFolder, manage, liveSection,
        ]
        var footer: NSStackView?
        if usesMeetFlow {
            manage.title = "Meeting library"
            manage.keyEquivalent = "l"
            manage.keyEquivalentModifierMask = .command
            manage.identifier = NSUserInterfaceItemIdentifier("meeting-library")
            manage.toolTip = "Search and read meeting summaries, transcripts and recordings (⌘L)"
            importButton.title = "Import audio…"
            for (button, symbol) in [(manage, "books.vertical"), (importButton, "square.and.arrow.down")] {
                button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                button.imagePosition = .imageLeading
                button.imageScaling = .scaleProportionallyDown
                button.controlSize = .regular
            }
            let files = NSStackView(views: [manage, importButton])
            files.orientation = .horizontal
            files.distribution = .fillEqually
            files.spacing = 7
            footer = files
            screenAction.identifier = NSUserInterfaceItemIdentifier("screen-context")
            screenAction.target = self
            screenAction.action = #selector(screenClicked)
            removeScenes.target = self
            removeScenes.action = #selector(discardClicked)
            removeScenes.toolTip = "Stop sampling and discard all scenes from this meeting"
            screenLabel.font = .systemFont(ofSize: 12, weight: .medium)
            screenLabel.lineBreakMode = .byTruncatingTail
            screenLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            screenRow.orientation = .horizontal
            screenRow.spacing = 6
            screenRow.setViews([screenLabel, screenAction, removeScenes], in: .leading)
            screenRow.isHidden = true
            let now: [NSView] = [header, configProblemLabel] + sourceRows + [audioMeters, buttons, screenRow, liveSection]
            let later: [NSView] = [decisionLabel] + summaryRows + [transcriptionLabel, importStatus, files]
            rows.setViews(now + later, in: .top)
        } else {
            rows.setViews(upperRows + lowerRows, in: .top)
        }
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = usesMeetFlow ? 10 : 8
        rows.edgeInsets = NSEdgeInsets(top: usesMeetFlow ? 16 : 14, left: 16, bottom: usesMeetFlow ? 16 : 14, right: 16)
        if usesMeetFlow {
            rows.setCustomSpacing(3, after: header)
            rows.setCustomSpacing(3, after: sourceRows[2])
            rows.setCustomSpacing(5, after: buttons)
        }
        rows.translatesAutoresizingMaskIntoConstraints = false

        // The rows live in a plain view rather than being the window's own
        // content view. A stack view put there directly is sized by its own
        // constraints instead of by the window, and the two can then disagree
        // — a running copy was found with its rows laid out for a window 22
        // points shorter than the one they were in, unmoved by resizing it —
        // which is the state that draws one row over another. An ordinary
        // view resizes with the window, always, and the rows hang from its
        // top edge.
        let container = MediaDropView()
        container.onFiles = { [weak self] urls in self?.onImportFiles?(urls) }
        container.addSubview(rows)
        panel.contentView = container

        // Buttons and the one-line statuses stretch to the window's width; a
        // long "why isn't it recording" line then truncates instead of
        // resizing the window on every tick.
        let fill = rows.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        // Weak on purpose: the rows reach the bottom of a window with room to
        // spare, which is how the live transcript grows into one, and this
        // gives way rather than squeezing the rows together in a window with
        // none. Too short a window then shows fewer rows; it never shows two
        // in the same place.
        fill.priority = .defaultLow
        NSLayoutConstraint.activate([
            rows.topAnchor.constraint(equalTo: container.topAnchor),
            rows.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            fill,
            audioMeters.widthAnchor.constraint(equalTo: rows.widthAnchor, constant: -32),
            buttons.widthAnchor.constraint(equalTo: rows.widthAnchor, constant: -32),
            transcriptionLabel.widthAnchor.constraint(equalTo: rows.widthAnchor, constant: -32),
            configProblemLabel.widthAnchor.constraint(equalTo: rows.widthAnchor, constant: -32),
            decisionLabel.widthAnchor.constraint(equalTo: rows.widthAnchor, constant: -32),
            importStatus.widthAnchor.constraint(equalTo: rows.widthAnchor, constant: -32),
            liveSection.widthAnchor.constraint(equalTo: rows.widthAnchor, constant: -32),
            liveScroll.widthAnchor.constraint(equalTo: liveSection.widthAnchor),
            liveScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 140),
        ])

        let fullWidth: [NSView]
        if let footer {
            fullWidth = [header, footer, screenRow] + sourceRows + summaryRows
        } else {
            fullWidth = [importButton, openFolder, manage]
        }
        NSLayoutConstraint.activate(fullWidth.map {
            $0.widthAnchor.constraint(equalTo: rows.widthAnchor, constant: -32)
        })
        panel.setFrameAutosaveName(usesMeetFlow ? "meetflow.compact" : "amanu.status")
        if panel.frame.origin == .zero { panel.center() }
        if usesMeetFlow { liveSection.isHidden = true }
        refreshManualSources()
        // The autosaved frame remembers whatever height the window last had —
        // including the tall one it takes while a live transcript is running.
        // Idle, it opens compact again; the position is still remembered.
        let compactFrame = panel.frameRect(forContentRect: NSRect(origin: .zero, size: Self.compactSize))
        resize(to: compactFrame.height)
        update(state: .idle, elapsed: nil)
    }

    /// Applies only to manual starts in this window. Changing this never starts a
    /// recording or changes the automatic detector's scope.
    var manualSource: String? { sourcePicker.selectedItem?.representedObject as? String }

    func refreshManualSources() {
        guard usesMeetFlow else { return }
        refreshAccess()
        let summary = Config.summary()
        notesStatus = summary.enabled
            ? (summary.language ?? "English") + " Codex notes"
            : "Local transcript only"
        showOutput(auto: Config.meetingWatchSettings().enabled)
        let previous = manualSource
        let enabled = Set(Config.autoRecord().callApps)
        sourcePicker.removeAllItems()
        sourcePicker.addItem(withTitle: "Detect call")
        for (title, family) in MeetFlowProfile.sources where enabled.contains(family) {
            let name = family == GoogleMeetMonitor.bundleID ? "Google Meet / Chrome" : title
            sourcePicker.addItem(withTitle: name)
            sourcePicker.lastItem?.representedObject = family
            if family == previous { sourcePicker.selectItem(withTitle: name) }
        }
        if previous != manualSource { showRecordingHint(nil) }
        updateSourceHelp()
    }

    private func showOutput(auto: Bool) {
        let text = (auto ? "Ask before recording" : "Meeting prompts off") + "   ·   " + notesStatus
        if outputDetail.stringValue != text { outputDetail.stringValue = text }
    }

    func setActiveSource(_ family: String?, automatic: Bool, status: String? = nil) {
        guard usesMeetFlow else { return }
        let app = MeetFlowProfile.sources.first { $0.1 == family }?.0 ?? "Call"
        let name = family == GoogleMeetMonitor.bundleID ? "Chrome" : app
        let label = name + "  ·  " + (status ?? (automatic ? "Auto-stop on" : "Checking for call end"))
        if activeSource.stringValue != label { activeSource.stringValue = label }
    }

    func refreshAccess() {
        guard usesMeetFlow else { return }
        let mic = SetupPermissions.microphone()
        let granted = mic == .granted
        idleAction = granted ? "Record now" : (mic == .notAsked ? "Allow microphone" : "Open microphone settings")
        if !isCapturing { toggleButton.title = idleAction }
        let heard = SetupPermissions.rememberedSystemAudio(heardAt: SetupState.systemAudioHeardAt()) == .heard
        if !granted {
            audioAccess.stringValue = "Allow microphone access first. This won’t start recording."
        } else if !heard {
            audioAccess.stringValue = "Microphone ready  ·  Join a call with computer audio."
        } else {
            audioAccess.stringValue = "Microphone ready  ·  System sound tested"
        }
        audioAccess.textColor = granted && heard ? .secondaryLabelColor : .labelColor
        growToFitContent()
    }

    private func updateSourceHelp() {
        if manualSource == GoogleMeetMonitor.bundleID {
            sourceHelp.stringValue = "All audible Chrome tabs are included. Keep the Meet tab visible for auto-stop and snapshots until “Meet tab linked” appears."
        } else if manualSource != nil {
            sourceHelp.stringValue = "Records your mic and this app. Auto-stop starts when call audio connects."
        } else if sourcePicker.itemArray.contains(where: {
            ($0.representedObject as? String) == GoogleMeetMonitor.bundleID
        }) {
            sourceHelp.stringValue = "For a floating call, select Google Meet / Chrome."
        } else {
            sourceHelp.stringValue = "Join a call or choose an app to record manually."
        }
        growToFitContent()
    }

    /// Independent of the automatic detector and its one-second status
    /// updates. A failed Start must remain legible even with alerts muted.
    func showRecordingHint(_ text: String?) {
        guard usesMeetFlow else { return }
        recordingHint.stringValue = text ?? ""
        recordingHint.textColor = .systemOrange
        recordingHint.isHidden = recordingHint.stringValue.isEmpty
        growToFitContent()
    }

    /// A floating Meet window may have no accessible room URL. The user
    /// must approve app-wide Chrome audio before this path can start.
    func offerManualChrome(_ start: @escaping @MainActor () -> Void) {
        guard usesMeetFlow, panel.attachedSheet == nil else { return }
        bringToFront()
        let alert = NSAlert()
        alert.messageText = "Google Meet in a floating window?"
        alert.informativeText = "MeetFlow couldn’t verify the call. You can record your microphone and all audible Chrome tabs. Get everyone’s consent and silence other tabs first. If other tabs stay audible, stop manually when you leave."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Record Chrome")
        alert.beginSheetModal(for: panel) { result in
            if result == .alertSecondButtonReturn { start() }
        }
    }

    func updateImport(_ update: MediaImportCoordinator.Update) {
        if !panel.isVisible { bringToFront() }
        importStatus.update(update)
        growToFitContent()
    }

    func updateScreen(_ status: MeetingScreen.Status?) {
        guard usesMeetFlow else { return }
        screenAvailable = status != nil
        screenRow.isHidden = !isCapturing || !screenAvailable
        defer { growToFitContent() }
        guard let status else { cancelScreenPrompt(); return }
        let count = status.count == 1 ? "1 scene" : "\(status.count) scenes"
        removeScenes.isHidden = status.count == 0
        screenLabel.textColor = .secondaryLabelColor
        screenLabel.toolTip = nil
        screenAction.toolTip = nil
        switch status.mode {
        case .automatic(let phase):
            screenAction.title = status.count == 0 ? "Turn off" : "Finish"
            screenAction.toolTip = "Stop checking for shares for this meeting. Keep any selected scenes."
            let suffix = status.count > 0 ? " · " + count : ""
            switch phase {
            case .waiting:
                screenLabel.stringValue = (status.linkedTab ? "Meet tab linked" : "Watching for shares") + suffix
            case .presenting:
                screenLabel.stringValue = (status.linkedTab ? "Meet tab · " : "Presenting · ") + count
                screenLabel.textColor = .systemBlue
            case .unavailable:
                if status.linkedTab {
                    screenLabel.stringValue = "Meet tab disconnected" + suffix
                    screenLabel.toolTip = "Return to Google Meet and click the MeetFlow extension to reconnect."
                } else {
                    screenLabel.stringValue = "Waiting for meeting window" + suffix
                    screenLabel.toolTip = "Snapshots paused. Keep the call visible. Switching away from the Meet tab can stop the recording."
                }
            case .screenPermission: screenLabel.stringValue = "Allow screen access in Setup"
            case .browserPermission: screenLabel.stringValue = "Allow Meet access in Setup"
            case .cooling:
                screenLabel.stringValue = "Slides paused while Mac cools" + suffix
                screenLabel.toolTip = "Audio recording continues. MeetFlow will resume automatic snapshots when your Mac cools."
            }
        case .ready:
            screenAction.title = status.count == 0 ? "Add screen context…" : "Add more…"
            screenLabel.stringValue = status.count == 0 ? "" : "\(count) for Codex"
        case .choosing:
            screenAction.title = "Cancel"
            screenLabel.stringValue = "Choose a meeting window"
        case .streaming:
            screenAction.title = "Finish"
            screenLabel.stringValue = "Screen on · \(count)"
            screenLabel.textColor = .systemBlue
        case .failed:
            screenAction.title = "Retry…"
            screenLabel.stringValue = "Window unavailable · \(count)"
            screenLabel.textColor = .systemOrange
        }
        screenLabel.isHidden = screenLabel.stringValue.isEmpty
    }

    func confirmScreen(_ choose: @escaping @MainActor () -> Void) {
        guard panel.attachedSheet == nil else { return }
        let alert = NSAlert()
        screenPrompt = alert
        alert.messageText = "Include scenes in this Codex recap?"
        alert.informativeText = "Choose one meeting window with everyone’s consent. Anything visible there, including other tabs you switch to, can appear in the recap.\n\nMeetFlow sends up to six still images and their text to OpenAI with the transcript. It keeps them locally until notes succeed. No video is saved.\n\nFinish keeps the scenes. Remove discards them before the call ends."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Choose window…")
        alert.beginSheetModal(for: panel) { [weak self, weak alert] result in
            guard let self, let alert, self.screenPrompt === alert else { return }
            self.screenPrompt = nil
            if result == .alertSecondButtonReturn { choose() }
        }
    }

    func cancelScreenPrompt() {
        guard let alert = screenPrompt else { return }
        screenPrompt = nil
        if panel.attachedSheet === alert.window { panel.endSheet(alert.window) }
    }

    func finishImport(_ result: MediaImportCoordinator.Result) {
        importStatus.finish(result)
        growToFitContent()
    }

    /// Bring the window up. orderFront rather than makeKey: at login this
    /// runs unattended, and a window that grabs the keyboard while you're
    /// typing is its own kind of rude. Clicking the Dock icon activates the
    /// app anyway, which brings it properly forward.
    func show() {
        panel.orderFront(nil)
    }

    /// Bring the window up in front of everything, for someone who has just
    /// asked for it by name — the menu item, a second launch, a notification.
    ///
    /// `show` is not enough on its own: ordering a window front while the app
    /// is in the background moves it only within amanu's own layer, so a
    /// window that was merely behind Safari stays behind Safari and the menu
    /// item reads as having done nothing at all.
    func bringToFront() {
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    /// What the window has in it, for the suite that builds it in both
    /// languages and looks for a sentence left behind in one of them.
    var view: NSView? { panel.contentView }

    /// The rows themselves, for a test that measures where they ended up.
    var rowsView: NSStackView { rows }

    var isVisible: Bool { panel.isVisible }

    var wantsAudioLevels: Bool { panel.isVisible && !panel.isMiniaturized }

    func updateAudioLevels(mic: Float?, system: Float?) {
        audioMeters.update(mic: mic, system: system)
    }

    func hide() {
        panel.orderOut(nil)
    }

    func update(state: MenuBarController.State, elapsed: String?) {
        let recording = state != .idle
        if usesMeetFlow {
            sourcePicker.isEnabled = !recording
            sourcePicker.isHidden = recording
            activeSource.isHidden = !recording
            sourceHelp.isHidden = recording
            audioAccess.isHidden = recording
            audioMeters.isHidden = !recording
            pauseButton.isHidden = !recording
            toggleButton.bezelColor = recording ? .systemRed : .controlAccentColor
            isCapturing = recording
            screenRow.isHidden = !recording || !screenAvailable
            screenAction.isEnabled = state == .recording
            liveCheckbox.title = "Live transcript"
            liveCheckbox.isHidden = !recording
            liveSection.isHidden = !Platform.supportsLocalModels || (!recording && liveReveal.isHidden)
        }
        icon.image = FeatherIcon.image(
            size: 18,
            color: FeatherIcon.color(recording: recording, paused: state == .paused)
        )
        switch state {
        case .idle:
            stateLabel.stringValue = usesMeetFlow ? "Not recording" : localised("ready", "готов")
            stateLabel.textColor = .labelColor
            toggleButton.title = localised("Start recording", "Начать запись")
            pauseButton.title = localised("Pause", "Пауза")
            pauseButton.isEnabled = false
        case .recording:
            stateLabel.stringValue =
                localised("● recording · ", "● запись · ") + (elapsed ?? "0:00")
            stateLabel.textColor = .systemRed
            toggleButton.title = localised("Stop recording", "Остановить запись")
            pauseButton.title = localised("Pause", "Пауза")
            pauseButton.isEnabled = true
        case .paused:
            stateLabel.stringValue =
                localised("❙❙ paused · ", "❙❙ пауза · ") + (elapsed ?? "0:00")
            stateLabel.textColor = .systemOrange
            toggleButton.title = localised("Stop recording", "Остановить запись")
            pauseButton.title = localised("Resume", "Продолжить")
            pauseButton.isEnabled = true
        }
        if usesMeetFlow {
            if !recording { toggleButton.title = idleAction }
            icon.image = NSImage(systemSymbolName: recording ? "record.circle.fill" : "waveform", accessibilityDescription: nil)
            icon.contentTintColor = recording ? .systemRed : .controlAccentColor
            growToFitContent()
        }
        audioMeters.setActive(state == .recording)
    }

    func updateTranscription(_ text: String?) {
        transcriptionLabel.stringValue = text ?? ""
        transcriptionLabel.isHidden = text?.isEmpty != false
        growToFitContent()
    }

    /// The config file's problem in one line, or nil when it has none.
    func updateConfigProblem(_ headline: String?) {
        configProblemLabel.stringValue = headline ?? ""
        configProblemLabel.toolTip = headline
        configProblemLabel.isHidden = headline == nil
        growToFitContent()
    }

    func updateAutoRecord(enabled: Bool, decision: String?) {
        autoRecordCheckbox.state = enabled ? .on : .off
        if usesMeetFlow { showOutput(auto: enabled) }
        decisionLabel.stringValue = decision ?? ""
        decisionLabel.isHidden = !enabled || decision == nil
        growToFitContent()
    }

    func updateLive(_ snapshot: LiveTranscriptionCoordinator.Snapshot) {
        if snapshot.isRecording {
            liveCheckbox.state = snapshot.isEnabled ? .on : .off
        }
        liveStatus.stringValue = switch snapshot.status {
        case .idle: ""
        case .paused: localised("off", "выключена")
        case .loading: localised("loading model…", "загружаю модель…")
        case .live: localised("on this Mac", "на этом маке")
        case .modelMissing: localised("model not downloaded", "модель не скачана")
        case .overloaded:
            localised("stopped — Mac couldn't keep up", "остановлена — мак не успевает")
        case .error(let message): localised("stopped — ", "остановлена — ") + message
        }

        let rendered = NSMutableAttributedString()
        if usesMeetFlow {
            liveNeedsDownload = snapshot.status == .modelMissing
            liveModel.isHidden = true
            liveModel.isEnabled = true
            liveHelp.isHidden = true
            switch snapshot.status {
            case .modelMissing, .error, .overloaded:
                liveStatus.stringValue = liveNeedsDownload ? "Needs model" : "Stopped"
                liveModel.title = liveNeedsDownload ? "Download" : "Retry"
                liveModel.isHidden = !snapshot.isRecording || !snapshot.isEnabled
                liveHelp.stringValue = liveNeedsDownload
                    ? "Live captions need a separate download (about 600 MB). Your final transcript still runs after the call."
                    : "Live captions stopped. Your final transcript still runs after the call."
                liveHelp.isHidden = !snapshot.isRecording
            case .loading, .live:
                let loading = snapshot.status == .loading
                liveStatus.stringValue = loading ? "Loading…" : (snapshot.entries.isEmpty ? "Waiting for speech" : "On this Mac")
                if snapshot.entries.isEmpty {
                    rendered.append(NSAttributedString(
                        string: loading ? "Loading the local live model…" : "Listening for speech. Captions will appear here.",
                        attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor]))
                }
            case .idle:
                liveStatus.stringValue = snapshot.entries.isEmpty ? "" : "Last live transcript"
            case .paused: break
            }
        }
        for entry in snapshot.entries {
            switch entry {
            case .resumed:
                rendered.append(NSAttributedString(
                    string: localised(
                        "\n— live transcript resumed —\n\n",
                        "\n— расшифровка продолжена —\n\n"),
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 11),
                        .foregroundColor: NSColor.secondaryLabelColor,
                    ]))
            case .speech(let block):
                rendered.append(NSAttributedString(
                    string: "\(block.speaker.label)  ",
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                        .foregroundColor: NSColor.labelColor,
                    ]))
                rendered.append(NSAttributedString(
                    string: block.text + "\n\n",
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 12),
                        .foregroundColor: block.isProvisional
                            ? NSColor.secondaryLabelColor : NSColor.labelColor,
                    ]))
            }
        }

        let documentHeight = liveText.layoutManager?.usedRect(
            for: liveText.textContainer!).height ?? 0
        let visibleBottom = liveScroll.contentView.bounds.maxY
        let wasAtBottom = documentHeight - visibleBottom < 24
        liveText.textStorage?.setAttributedString(rendered)
        if wasAtBottom { liveText.scrollToEndOfDocument(nil) }
        if snapshot.isRecording { liveRevealedAfterStop = false }
        let visibility = Self.liveTextVisibility(
            for: snapshot, revealed: liveRevealedAfterStop)
        if !snapshot.isRecording { liveFolded = false }
        let duringCall = usesMeetFlow && snapshot.isRecording
        showLiveText(visibility.showsTranscript && !(duringCall && liveFolded))
        liveReveal.isHidden = duringCall ? !visibility.showsTranscript : !visibility.showsRevealLink
        if usesMeetFlow {
            liveSection.isHidden = !Platform.supportsLocalModels || (!isCapturing && liveReveal.isHidden)
        }
        growToFitContent()
    }

    var wantsLive: Bool { isCapturing && liveCheckbox.state == .on }

    func updateLiveDownload(_ progress: Double?) {
        guard wantsLive, liveNeedsDownload else { return }
        liveModel.isEnabled = progress == nil
        liveModel.title = progress == nil ? "Retry" : "Downloading"
        if let progress, progress.isFinite {
            liveStatus.stringValue = "\(Int(min(1, max(0, progress)) * 100))%"
        } else if progress == nil {
            liveStatus.stringValue = "Download failed"
            liveHelp.stringValue = "Check your connection and retry. Your final transcript still runs after the call."
        }
    }

    struct LiveTextVisibility: Equatable, Sendable {
        var showsTranscript: Bool
        var showsRevealLink: Bool
    }

    /// An empty bordered box under a failed or idle live section is just a
    /// hole in the window: while recording, show it once there is text or
    /// text is on its way. The end of the recording folds it away again — the
    /// meeting is over, and a status window has no reason to stay tall for a
    /// transcript nobody is reading any more — but the text is still there
    /// behind a link until the next recording clears it.
    nonisolated static func liveTextVisibility(
        for snapshot: LiveTranscriptionCoordinator.Snapshot,
        revealed: Bool
    ) -> LiveTextVisibility {
        let hasText = !snapshot.entries.isEmpty
        let expecting = snapshot.status == .loading || snapshot.status == .live
        guard !snapshot.isRecording else {
            return LiveTextVisibility(
                showsTranscript: hasText || expecting, showsRevealLink: false)
        }
        return LiveTextVisibility(
            showsTranscript: hasText && revealed, showsRevealLink: hasText)
    }

    /// Grow only on the way in, and only from a compact window: someone who
    /// has dragged this taller keeps their size, and the height they get back
    /// when live stops is the one the window had before it expanded.
    private func showLiveText(_ visible: Bool) {
        guard visible != liveTextVisible else { return }
        liveTextVisible = visible
        liveScroll.isHidden = !visible
        liveSection.setContentHuggingPriority(visible ? .defaultLow : .required, for: .vertical)
        setRevealTitle(showing: visible)

        if visible {
            panel.minSize = NSSize(width: Self.compactSize.width, height: 320)
            guard panel.frame.height < Self.expandedHeight else { return }
            heightBeforeLive = panel.frame.height
            resize(to: Self.expandedHeight)
        } else {
            panel.minSize = Self.compactSize
            guard let restored = heightBeforeLive else { return }
            heightBeforeLive = nil
            guard panel.frame.height > restored else { return }
            resize(to: restored)
        }
    }

    /// The shortest window that holds what is in it now.
    ///
    /// Measured rather than assumed, because the constants above know nothing
    /// about the rows that come and go, and the window kept being asked for a
    /// frame shorter than its own content: 210 points of window for the 234
    /// points of rows there are once both one-line statuses are on screen.
    /// What comes of asking is the live transcript's checkbox drawn across
    /// the Manage recordings button.
    private var fittingHeight: CGFloat {
        rows.layoutSubtreeIfNeeded()
        return panel.frameRect(
            forContentRect: NSRect(origin: .zero, size: rows.fittingSize)).height
    }

    /// Grow to whatever a row that has just appeared needs. Only grow: the
    /// window shrinks when the live transcript folds away, which has a height
    /// to give back, and not every time a one-line status comes and goes.
    private func growToFitContent() {
        guard panel.frame.height < fittingHeight else { return }
        resize(to: fittingHeight)
    }

    /// Keep the title bar where it is: a window that grows downward off the
    /// screen edge is how a status window ends up half-visible.
    private func resize(to height: CGFloat) {
        let height = max(height, fittingHeight)
        guard height != panel.frame.height else { return }
        var frame = panel.frame
        frame.origin.y += frame.height - height
        frame.size.height = height
        if usesMeetFlow, let visible = panel.screen?.visibleFrame, height <= visible.height {
            frame.origin.y = max(visible.minY, min(visible.maxY - height, frame.origin.y))
        }
        panel.setFrame(frame, display: true, animate: panel.isVisible)
    }

    /// Both halves are short on purpose. "Показать расшифровку" beside the
    /// Russian checkbox comes to 293 points of the 288 the row has, and a
    /// truncated link is worse than a shorter word.
    private func setRevealTitle(showing visible: Bool) {
        if usesMeetFlow {
            liveReveal.title = visible ? "Hide" : "Open"
            liveReveal.toolTip = visible ? "Hide live transcript" : "Open live transcript"
            return
        }
        liveReveal.attributedTitle = NSAttributedString(
            string: visible
                ? localised("Hide", "Скрыть")
                : localised("Show transcript", "Показать"),
            attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.linkColor,
            ])
    }

    func updateLivePreference(enabled: Bool) {
        liveCheckbox.state = enabled ? .on : .off
    }

    @objc private func toggleClicked() { onToggle?() }
    @objc private func settingsClicked() { onShowSettings?() }
    @objc private func screenClicked() { onScreenContext?() }
    @objc private func discardClicked() { onDiscardScenes?() }
    @objc private func sourceChanged() {
        showRecordingHint(nil)
        updateSourceHelp()
    }
    @objc private func pauseClicked() { onTogglePause?() }
    @objc private func autoRecordClicked() { onToggleAutoRecord?() }
    @objc private func liveClicked() { onToggleLive?(liveCheckbox.state == .on) }
    @objc private func prepareLiveClicked() {
        guard wantsLive, !liveModel.isHidden, liveModel.isEnabled else { return }
        onPrepareLive?(liveNeedsDownload)
    }
    @objc private func liveRevealClicked() {
        if usesMeetFlow && isCapturing {
            liveFolded = liveTextVisible
            showLiveText(!liveFolded)
            return
        }
        liveRevealedAfterStop.toggle()
        showLiveText(liveRevealedAfterStop)
    }
    @objc private func openFolderClicked() { onOpenFolder?() }
    @objc private func showRecordingsClicked() { onShowRecordings?() }
    @objc private func chooseImportClicked() { onChooseImport?() }
}
