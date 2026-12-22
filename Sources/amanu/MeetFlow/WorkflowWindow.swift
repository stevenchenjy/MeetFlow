import AppKit
import ApplicationServices
import SwiftUI


// Use the property wrapper directly on Command Line Tools without SwiftUIMacros.
private typealias FormState<Value> = SwiftUI.State<Value>
@MainActor
final class WorkflowWindow: NSObject, NSWindowDelegate {
    private let panel = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 640, height: 735),
        styleMask: [.titled, .closable, .miniaturizable, .resizable],
        backing: .buffered, defer: false)
    var isRecording: () -> Bool = { false }
    var finished: () -> Void = {}

    override init() {
        super.init()
        panel.title = "MeetFlow · Meeting workflow"
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.minSize = NSSize(width: 545, height: 480)
        panel.center()
    }

    func show() {
        if !panel.isVisible {
            panel.contentView = NSHostingView(rootView: WorkflowView(
                isRecording: isRecording,
                close: { [weak self] in self?.panel.close() }
            ))
        }
        panel.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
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
    @FormState private var accessibility = AXIsProcessTrusted()
    @FormState private var modelReady = WhisperModelStore().bytesOnDisk == WhisperModelStore.defaultManifest.expectedBytes
    @FormState private var sources = Set(Config.autoRecord().callApps)
    @FormState private var automatic = Config.autoRecord().enabled
    @FormState private var noteLanguage = Config.summary().language ?? "English"
    @FormState private var summary = Config.summary().enabled
    @FormState private var split = Config.transcriptionLocalDiarization()
    @FormState private var language = Config.transcriptionLanguageMode() == "fixed" ? Config.transcriptionLanguage() ?? "en" : "auto"
    @FormState private var busy = false
    @FormState private var note = ""
    @FormState private var login = LoginItem.status()
    private var hasSelection: Bool { MeetFlowProfile.sources.contains { sources.contains($0.1) } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: "waveform.circle.fill").font(.system(size: 43)).foregroundStyle(.teal)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Meeting workflow").font(.title2.bold())
                    Text("Two audio tracks · Local transcription · Meeting notes").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Recordings", systemImage: "folder") {
                    NSWorkspace.shared.open(Config.resolveRoot(cliOverride: nil))
                }
            }.padding(.horizontal, 22).padding(.vertical, 16)
            Divider()
            Form {
                Section("Audio access") {
                    HStack {
                        status("Microphone", ok: microphone == .granted)
                        Spacer()
                        Button(microphone == .notAsked ? "Allow" : "Settings") {
                            if microphone == .notAsked {
                                Task { microphone = await SetupPermissions.requestMicrophone() }
                            } else { SetupPermissions.openSettings(.microphone) }
                        }
                    }
                    HStack {
                        status("System audio", ok: systemOK)
                        Spacer()
                        Button("Play test tone") { testAudio() }.disabled(busy)
                        Button("Settings") { SetupPermissions.openSettings(.systemAudio) }
                    }
                    Text("Pause other audio first. The test briefly captures system sound and then deletes the test file.")
                        .font(.callout).foregroundStyle(.secondary)
                }

                Section("Meeting apps") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading, spacing: 9) {
                        ForEach(MeetFlowProfile.sources, id: \.1) { title, bundle in
                            Toggle(title, isOn: Binding(
                                get: { sources.contains(bundle) },
                                set: { if $0 { sources.insert(bundle) } else { sources.remove(bundle) } }
                            )).toggleStyle(.checkbox)
                        }
                    }.padding(.vertical, 4)
                    if sources.contains(GoogleMeetMonitor.bundleID) {
                        HStack {
                            status("Meet accessibility", ok: accessibility)
                            Spacer()
                            Button("Accessibility settings") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                        }
                        if !accessibility {
                            Text("If MeetFlow is missing, use + to add this app in Accessibility, then relaunch it.")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        Text("Keep Meet visible in a separate Chrome window. Audio from other tabs may be recorded.").font(.callout).foregroundStyle(.secondary)
                    }
                    Toggle("Start and stop recording automatically", isOn: $automatic)
                    Text("Get consent before recording. Muting the call may leave the local microphone recording.")
                        .font(.callout).foregroundStyle(.secondary)
                }

                Section("After the meeting") {
                    HStack {
                        status("Whisper · large-v3-turbo", ok: modelReady)
                        Spacer()
                        if !modelReady { Button("Download 550 MB") { download() }.disabled(busy) }
                    }
                    Picker("Spoken language", selection: $language) {
                        Text("Detect automatically").tag("auto")
                        Text("English").tag("en")
                        Text("Chinese").tag("zh")
                    }
                    Toggle("Separate remote speakers (extra model download)", isOn: $split)
                    Toggle("Generate notes with Codex", isOn: $summary)
                    if summary {
                        Picker("Notes language", selection: $noteLanguage) {
                            Text("English").tag("English")
                            Text("Simplified Chinese").tag("Simplified Chinese")
                        }
                    }
                    Text("When enabled, new transcripts and meeting context go to OpenAI using your ChatGPT account. Audio stays on this Mac.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Section("Startup") {
                    HStack {
                        Text(login == .enabled ? "Opens at login" : "Starts manually")
                        Spacer()
                        Button(login == .enabled ? "Disable login item" : "Open at login") {
                            do {
                                login = try login == .enabled ? LoginItem.unregister() : LoginItem.register()
                                if login == .needsApproval { LoginItem.openSettings() }
                            } catch { note = "Check MeetFlow in Login Items in System Settings." }
                        }.disabled(login == .unavailable)
                    }
                }
            }.formStyle(.grouped)
            Divider()
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Text(note.isEmpty ? "Recording and cloud notes are independent." : note)
                    .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Cancel") { close() }.keyboardShortcut(.cancelAction)
                Button("Save workflow") { save() }.keyboardShortcut(.defaultAction).disabled(busy)
            }.padding(16)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            microphone = SetupPermissions.microphone()
            accessibility = AXIsProcessTrusted()
            login = LoginItem.status()
        }
    }

    private func status(_ label: String, ok: Bool) -> some View {
        Label(label + (ok ? " · Ready" : " · Check"), systemImage: ok ? "checkmark.circle.fill" : "circle.dotted")
            .foregroundStyle(ok ? Color.teal : Color.primary)
    }

    private func save() {
        guard hasSelection else { note = "Select at least one meeting app."; return }
        guard !isRecording() else { note = "Stop the current recording before applying changes."; return }
        guard !automatic || microphone == .granted && systemOK else {
            note = "Check microphone access and play the test tone first."; return
        }
        let apps = MeetFlowProfile.sources.compactMap { sources.contains($0.1) ? $0.1 : nil }
        guard Config.update(changes: [
            (.autoRecordEnabled, automatic), (.autoRecordApps, apps),
            (.summaryEnabled, summary), (.summaryLanguage, noteLanguage), (.transcriptionLocalDiarization, split),
            (.transcriptionLanguageMode, language == "auto" ? "auto" : "fixed"),
            (.transcriptionLanguage, language == "auto" ? nil : language)
        ]) else { note = "Could not save. Check the configuration file and permissions."; return }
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
            note = systemOK ? "Test tone detected." : "No tone detected. Allow system audio and relaunch MeetFlow."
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
