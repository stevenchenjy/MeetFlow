import AppKit
import ApplicationServices
import Combine
import SwiftUI

enum MeetAccessibility {
    // Monitoring checks access silently. Only an explicit button may prompt.
    static func check(prompt: Bool = false) -> Bool {
        var options: [String: Any] = [:]
        // Use the AX option strings directly. kAXTrustedCheckOptionPrompt
        // imports as mutable global state in Swift 6, and the Chrome-only
        // option is missing from SDKs before 27.3.
        if prompt { options["AXTrustedCheckOptionPrompt"] = true }
        if #available(macOS 27.3, *) {
            options["AXTrustedCheckOptionTargetBundleIdentifier"] = GoogleMeetMonitor.bundleID
        }
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }
}

// Use the property wrapper directly on Command Line Tools without SwiftUIMacros.
private typealias FormState<Value> = SwiftUI.State<Value>
private typealias FormObservation<Value: ObservableObject> = SwiftUI.ObservedObject<Value>

/// Changes to this draft stay local to the current window until Save.
@MainActor
final class WorkflowRecordingMode: ObservableObject {
    @Published var automatic = Config.autoRecord().enabled
    @Published var notes = Config.summary().enabled
    @Published var autoScenes = Config.autoScenesEnabled()

    func requestAutomatic() { automatic = true }

    // No other preferences are written, including the saved application list.
    func saveSwitches(screenAccess: Bool = false) -> Bool {
        let includeScenes = notes && autoScenes
        guard !includeScenes || screenAccess else { return false }
        var changes: [(Config.Key, Any?)] = []
        if automatic != Config.autoRecord().enabled { changes.append((.autoRecordEnabled, automatic)) }
        let changedNotes = notes != Config.summary().enabled
        if changedNotes { changes.append((.summaryEnabled, notes)) }
        // Persist both choices together. Turning notes back on must never
        // revive an earlier screen-sharing decision.
        if changedNotes || includeScenes != Config.autoScenesEnabled() {
            changes.append((.summaryAutoScenes, includeScenes))
        }
        return changes.isEmpty || Config.update(changes: changes)
    }
}

@MainActor
final class WorkflowWindow: NSObject, NSWindowDelegate {
    static let size = NSSize(width: 550, height: 630)
    private let panel = NSWindow(
        contentRect: NSRect(origin: .zero, size: WorkflowWindow.size),
        styleMask: [.titled, .closable, .miniaturizable, .resizable],
        backing: .buffered, defer: false)
    var isRecording: () -> Bool = { false }
    var finished: () -> Void = {}
    private var draft: WorkflowRecordingMode?

    override init() {
        super.init()
        panel.title = "MeetFlow Setup"
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.contentMinSize = NSSize(width: Self.size.width, height: 430)
        panel.center()
    }

    func show(requestAutomatic: Bool = false) {
        if let draft {
            // A menu request must not rebuild the form and discard other edits.
            if requestAutomatic { draft.requestAutomatic() }
        } else {
            let draft = WorkflowRecordingMode()
            if requestAutomatic { draft.requestAutomatic() }
            self.draft = draft
            panel.contentView = Self.host(WorkflowView(
                isRecording: isRecording,
                close: { [weak self] in self?.panel.close() },
                mode: draft
            ))
        }
        if panel.isMiniaturized { panel.deminiaturize(nil) }
        panel.makeKeyAndOrderFront(nil)
    }

    static func host(_ view: WorkflowView) -> NSHostingView<WorkflowView> {
        let host = NSHostingView(rootView: view)
        // AppKit owns this window's minimum size. SwiftUI's zero-width probe
        // can otherwise give each word of a wrapping hint its own line.
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: size)
        return host
    }

    func windowWillClose(_ notification: Notification) {
        draft = nil
        if SetupState.isPending { SetupState.markCompleted() }
        finished()
    }
}

@MainActor
struct WorkflowView: View {
    var isRecording: () -> Bool
    var close: () -> Void
    @FormState private var microphone = SetupPermissions.microphone()
    @FormState private var systemOK = SetupPermissions.rememberedSystemAudio(heardAt: SetupState.systemAudioHeardAt()) == .heard
    @FormState private var accessibility = MeetAccessibility.check()
    @FormState private var screenAccess = CGPreflightScreenCaptureAccess()
    @FormState private var requestedScreen = false
    @FormState private var modelReady = WhisperModelStore().bytesOnDisk == WhisperModelStore.defaultManifest.expectedBytes
    @FormObservation private var mode: WorkflowRecordingMode
    @FormState private var busy = false
    @FormState private var note = ""
    @FormState private var login = LoginItem.status()
    private let apps = Config.autoRecord().callApps

    init(isRecording: @escaping () -> Bool, close: @escaping () -> Void,
         mode: WorkflowRecordingMode = WorkflowRecordingMode()) {
        self.isRecording = isRecording
        self.close = close
        self._mode = FormObservation(wrappedValue: mode)
    }

    private var meetSelected: Bool { apps.contains(GoogleMeetMonitor.bundleID) }

    private var guidance: String {
        if !note.isEmpty { return note }
        if mode.notes && mode.autoScenes && !screenAccess {
            return requestedScreen
                ? "Enable MeetFlow under Screen Recording. Relaunch if macOS asks, then return to Setup."
                : "Allow screen recording before saving, or turn off screen capture."
        }
        if microphone != .granted { return "Allow microphone access to record your voice." }
        if !systemOK && mode.automatic { return "Play the test tone before enabling automatic recording." }
        if (mode.automatic || (mode.notes && mode.autoScenes)) && meetSelected && !accessibility {
            return "For automatic detection in Google Meet, click Request access."
        }
        return mode.automatic ? "Save to start watching for calls." : "Choose Record now in the main window to start manually."
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "waveform.circle.fill").font(.system(size: 30)).foregroundStyle(.teal)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Meeting capture").font(.title3.bold())
                    detail("Whisper on this Mac · Automatic language detection")
                }
                Spacer()
                if !modelReady { Button("Download 550 MB") { download() }.disabled(busy) }
            }
            card {
                HStack {
                    status("Microphone", ok: microphone == .granted, pending: "Needs access")
                    Spacer()
                    Button(microphone == .notAsked ? "Allow microphone" : "Settings") {
                        if microphone == .notAsked {
                            Task {
                                microphone = await SetupPermissions.requestMicrophone()
                                if !busy { note = "" }
                            }
                        } else { SetupPermissions.openSettings(.microphone) }
                    }
                }
                Divider()
                HStack {
                    status("System audio", ok: systemOK, pending: "Untested")
                    Spacer()
                    Button("Settings") { SetupPermissions.openSettings(.systemAudio) }
                    Button("Play test tone") { testAudio() }.disabled(busy)
                }
                detail("Pause playback first. The test briefly records system sound and deletes the file. Manual starts can skip it.")
                if meetSelected {
                    Divider()
                    HStack {
                        status("Google Meet", ok: accessibility, pending: "Manual only")
                        Spacer()
                        if !accessibility {
                            Button("Request access") {
                                accessibility = MeetAccessibility.check(prompt: true)
                                note = ""
                            }
                        }
                        Button("Settings") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                    detail("Automatic calls and screen shares need Accessibility and a visible Meet tab, even for shares during manual recordings. Other Chrome tabs may be audible.")
                }
            }
            card {
                Toggle("Record meetings automatically", isOn: $mode.automatic)
                    .font(.headline).toggleStyle(.switch)
                detail("Get consent first. Your mic can still record when muted in a call.")
                Divider()
                Toggle("Generate English notes with Codex", isOn: $mode.notes)
                    .font(.headline).toggleStyle(.switch)
                detail("Sends transcripts and meeting details to OpenAI. Audio stays on this Mac.")
                if mode.notes {
                    Divider()
                    Toggle("Capture shared screens automatically", isOn: $mode.autoScenes)
                        .font(.headline).toggleStyle(.switch)
                    detail("Checks the meeting window on this Mac. After the call, Codex receives up to six stills and their text. Other window content may appear. Get consent first.")
                    if mode.autoScenes && !screenAccess {
                        HStack {
                            Button("Allow screen recording") {
                                requestedScreen = true
                                _ = CGRequestScreenCaptureAccess()
                                screenAccess = CGPreflightScreenCaptureAccess()
                                note = ""
                            }
                            Button("Settings") { SetupPermissions.openSettings(.systemAudio) }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 2)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.vertical) { options }.padding(.horizontal, -20)
            HStack(spacing: 8) {
                if busy { ProgressView().controlSize(.small) }
                Text(guidance).font(.callout).foregroundStyle(note.isEmpty ? Color.secondary : Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if login != .unavailable {
                    Button(login == .enabled ? "Disable launch at login" : "Open at login") {
                        do {
                            login = try login == .enabled ? LoginItem.unregister() : LoginItem.register()
                            if login == .needsApproval { LoginItem.openSettings() }
                        } catch { note = "Check MeetFlow in Login Items in System Settings." }
                    }.controlSize(.small).help("Applies immediately")
                }
                Spacer()
                Button("Cancel") { close() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.keyboardShortcut(.defaultAction).disabled(busy)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 15)
        .onChange(of: mode.automatic) { _, _ in if !busy { note = "" } }
        .onChange(of: mode.notes) { _, enabled in
            if !enabled { mode.autoScenes = false }
            if !busy { note = "" }
        }
        .onChange(of: mode.autoScenes) { _, _ in if !busy { note = "" } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            microphone = SetupPermissions.microphone()
            accessibility = MeetAccessibility.check()
            screenAccess = CGPreflightScreenCaptureAccess()
            if !busy { note = "" }
            login = LoginItem.status()
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14).padding(.vertical, 11)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(nsColor: .separatorColor), lineWidth: 0.5))
    }

    private func detail(_ message: String) -> some View {
        Text(message).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func status(_ label: String, ok: Bool, pending: String) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.headline)
            Label(ok ? "Ready" : pending, systemImage: ok ? "checkmark.circle.fill" : "exclamationmark.circle")
                .font(.callout.weight(.medium)).foregroundStyle(ok ? Color.teal : Color.orange)
        }
    }

    private func save() {
        guard !isRecording() else { note = "Stop the current recording before saving."; return }
        microphone = SetupPermissions.microphone()
        accessibility = MeetAccessibility.check()
        screenAccess = CGPreflightScreenCaptureAccess()
        if mode.notes && mode.autoScenes {
            guard screenAccess else { note = "Allow screen recording first. If already enabled, relaunch MeetFlow."; return }
            guard apps != [GoogleMeetMonitor.bundleID] || accessibility else {
                note = "Request Accessibility access to detect screen shares in Google Meet."; return
            }
        }
        if mode.automatic {
            let selected = Config.autoRecord().callApps
            guard MeetFlowProfile.sources.contains(where: { selected.contains($0.1) }) else {
                note = "No supported meeting apps in config.json. Check your saved app list."; return
            }
            guard microphone == .granted else { note = "Allow microphone access before saving."; return }
            guard systemOK else { note = "Click Play test tone before saving."; return }
            guard selected != [GoogleMeetMonitor.bundleID] || accessibility else {
                note = "Request access for Google Meet or turn off automatic recording."; return
            }
        }
        guard mode.saveSwitches(screenAccess: screenAccess) else { note = "Could not save. Check the configuration file and permissions."; return }
        close()
    }

    private func testAudio() {
        guard !isRecording() else { note = "Stop recording before testing audio."; return }
        busy = true
        note = "Checking system audio…"
        Task {
            let result = await SetupPermissions.testSystemAudio()
            systemOK = result == .heard
            if systemOK { SetupState.rememberSystemAudioHeard() }
            note = systemOK ? "" : "No tone detected. Allow system audio, relaunch MeetFlow and click Play test tone again."
            busy = false
        }
    }

    private func download() {
        busy = true
        note = "Preparing Whisper…"
        Task {
            do {
                _ = try await WhisperModelStore().download()
                modelReady = true
                note = "Whisper is ready."
            } catch { note = "Could not download or verify Whisper. Check your connection." }
            busy = false
        }
    }
}
