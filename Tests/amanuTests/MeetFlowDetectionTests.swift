import Foundation
import Testing

@testable import amanu

struct MeetFlowDetectionTests {
    private let defaults = MicActivityMonitor.defaultCallApps
    private let chrome = GoogleMeetMonitor.bundleID
    private func app(
        _ bundle: String, input: Bool = true, output: Bool = false
    ) -> AudioProcesses.Process {
        AudioProcesses.Process(
            object: 1, pid: 101, bundleID: bundle, name: bundle,
            runningInput: input, runningOutput: output)
    }

    @Test("MeetFlow covers desktop clients and helpers", arguments: [
        "us.zoom.xos", "us.zoom.CptHost", "us.zoom.ZoomMeeting",
        "com.larksuite.macos.lark", "com.larksuite.macos.lark.helper.renderer",
        "com.tencent.meeting", "com.tencent.meeting.services.wmexternal",
        "com.tencent.tencentmeeting", "com.tencent.tencentmeeting.services.wmexternal",
    ])
    func nativeInput(bundle: String) {
        let signal = MicActivityMonitor.evaluate(processes: [app(bundle)], callApps: defaults)
        #expect(signal.active)
        #expect(signal.families.count == 1)
        #expect(signal.families.first == defaults.first { bundle.hasPrefix($0) })
        let output = app(bundle, input: false, output: true)
        #expect(!MicActivityMonitor.evaluate(processes: [output], callApps: defaults).active)
    }

    @Test("Do not start or tap similarly named apps", arguments: [
        "com.larksuite.macos.lark-notifier", "com.tencent.meetingNotes",
        "com.tencent.tencentmeetingRecorder", "com.google.Chrome.helperOther",
    ])
    func familyBoundaries(bundle: String) {
        let processes = [app(bundle)]
        #expect(!MicActivityMonitor.evaluate(
            processes: processes, callApps: defaults, meetStatus: .inCall).active)
        #expect(AudioProcesses.matching(families: defaults, in: processes).isEmpty)
    }

    @Test("Do not start from Clips or Zoom Phone, including in any-app mode", arguments: [
        "us.zoom.ZoomClips", "us.zoom.ZoomPhone", "us.zoom.ZoomPhone.helper",
    ])
    func excludedZoom(bundle: String) {
        for apps in [defaults, []] {
            #expect(!MicActivityMonitor.evaluate(processes: [app(bundle)], callApps: apps).active)
        }
    }

    @Test("Meet requires an HTTPS room URL")
    func room() {
        for url in ["https://meet.google.com/abc-defg-hij",
                    "https://meet.google.com/abc-defg-hij/?authuser=1"] {
            #expect(GoogleMeetMonitor.isRoom(URL(string: url)!))
        }
        for url in ["https://meet.google.com/", "https://meet.google.com/new",
                    "http://meet.google.com/abc-defg-hij", "https://meet.google.com.evil.test/abc-defg-hij",
                    "https://meet.google.com@elsewhere.test/abc-defg-hij",
                    "https://meet.google.com/abc-defg-hij/chat", "https://other.test/?meet.google.com"] {
            #expect(!GoogleMeetMonitor.isRoom(URL(string: url)!))
        }
    }

    @Test("Leave controls work in Chinese and English, never from pre-join controls")
    func controls() {
        for name in ["Leave call", "LEAVE THE CALL (⌘+H)", "离开通话", "掛斷", "退出会议（快捷键）"] {
            #expect(GoogleMeetMonitor.isLeaveButton(name))
        }
        for name in ["Join now", "Ask to join", "Turn on microphone", "立即加入", "Leave call settings"] {
            #expect(!GoogleMeetMonitor.isLeaveButton(name))
        }
    }

    @Test("Only inspect leave buttons in the correct top-level document")
    func roomAndButtonMustCoincide() {
        let roles = ["meet": "AXWebArea", "other": "AXWebArea", "toolbar": "AXToolbar",
                     "button": "AXButton", "join": "AXButton", "title": "AXStaticText"]
        var examined: [String] = []
        func verify(_ tree: [String: [String]]) -> Bool {
            examined = []
            return GoogleMeetMonitor.confirmsCall(
                windows: ["meet", "other"], roleOf: { roles[$0] },
                urlOf: { $0 == "meet" ? URL(string: "https://meet.google.com/abc-defg-hij")
                                      : URL(string: "https://example.com/abc-defg-hij") },
                isLeave: { examined.append($0); return $0 == "button" },
                children: { node, _ in tree[node] ?? [] })
        }
        let lobby = verify(["meet": ["title", "join"], "other": ["button"]])
        #expect(!lobby)
        #expect(examined == ["join"])
        let frame = verify(["meet": ["other"], "other": ["button"]])
        #expect(!frame)
        #expect(examined.isEmpty)
        let call = verify(["meet": ["toolbar"], "toolbar": ["button"]])
        #expect(call)
        #expect(examined == ["button"])
    }

    @Test("Chrome audio itself is not a meeting")
    func chromeRequiresVerifiedRoom() {
        let input = app(chrome + ".helper.renderer")
        for apps in [defaults, []] {
            for status in [GoogleMeetMonitor.Status.needsAccessibility, .unverified] {
                let signal = MicActivityMonitor.evaluate(
                    processes: [input], callApps: apps, meetStatus: status)
                #expect(!signal.active)
                #expect(signal.families.isEmpty)
                #expect(signal.meetStatus == status)
            }
        }
        for candidate in [app(chrome + ".beta"), app(chrome, input: false)] {
            #expect(!MicActivityMonitor.evaluate(
                processes: [candidate], callApps: defaults, meetStatus: .inCall).active)
        }
        #expect(!MicActivityMonitor.evaluate(processes: [input], callApps: defaults,
                                              ignoring: [chrome], meetStatus: .inCall).active)
        #expect(!MicActivityMonitor.evaluate(processes: [input], callApps: ["us.zoom."],
                                              meetStatus: .inCall).active)
    }

    @Test("A muted Google Meet join can use output with verified in-call controls")
    func outputOnlyMeet() {
        let audio = app(chrome + ".helper", input: false, output: true)
        let result = MicActivityMonitor.evaluate(processes: [audio], callApps: defaults, meetStatus: .inCall)
        #expect(result.active)
        #expect(result.names == ["Google Meet"])
        #expect(result.families == [chrome])
        #expect(result.allHolders.isEmpty)
        let native = MicActivityMonitor.evaluate(
            processes: [audio, app("us.zoom.xos")], callApps: defaults, meetStatus: .inCall)
        #expect(!native.active)
        #expect(native.families == ["us.zoom.", chrome])
        let helpers = MicActivityMonitor.evaluate(
            processes: [app("us.zoom.xos"), app("us.zoom.CptHost")], callApps: defaults)
        #expect(helpers.active)
        #expect(helpers.families == ["us.zoom."])
    }

    @MainActor
    @Test("Switching automatic recording off ends only automatic sessions")
    func disablingStopsAutomatic() {
        let h = AutoRecordHarness()
        h.micActive = true
        h.run(for: 30)
        #expect(h.starts == [.micActivity])
        h.controller.setEnabled(false)
        #expect(h.session == nil)
        #expect(h.stops == ["auto-record-disabled"])
        h.run(for: 60)
        #expect(h.starts.count == 1)
        h.controller.setEnabled(true)
        h.session = FakeAutoSession(startedAt: h.now, trigger: .manual)
        h.settings.enabled = false
        h.controller.tick()
        #expect(h.session?.trigger == .manual)
        #expect(h.stops.count == 1)
    }

    @MainActor
    @Test("Overlapping calls never rearm a manual stop without a real quiet interval")
    func overlapKeepsManualStop() {
        var settings = Config.AutoRecordSettings()
        settings.enabled = true
        settings.stopDelay = 15
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let zoom = app("us.zoom.ZoomMeeting")
        var clients = [zoom, app("com.larksuite.macos.lark.helper")]
        let c = AutoRecordController(
            settings: settings, calendar: nil, loadSettings: { settings },
            checkMic: { _ in MicActivityMonitor.evaluate(processes: clients, callApps: defaults) },
            now: { now })
        c.noteManualStop()
        c.tick()
        now.addTimeInterval(30)
        c.tick()
        clients = []
        c.tick()
        #expect(c.phase == .standingDown(.manualStop))
        clients = [zoom]
        now.addTimeInterval(4)
        c.tick()
        #expect(c.phase == .standingDown(.manualStop))
        clients = []
        c.tick()
        now.addTimeInterval(16)
        c.tick()
        #expect(c.phase == .watching)
    }

    @MainActor
    @Test("Changing applications resets the countdown and overlapping calls do not start")
    func onlyOneSource() {
        var settings = Config.AutoRecordSettings()
        settings.enabled = true
        settings.startDelay = 3
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let zoom = app("us.zoom.ZoomMeeting")
        let lark = app("com.larksuite.macos.lark.helper")
        var clients = [zoom]
        var starts: [[String]] = []
        let controller = AutoRecordController(
            settings: settings, calendar: nil, loadSettings: { settings },
            checkMic: { _ in
                MicActivityMonitor.evaluate(processes: clients, callApps: defaults)
            },
            now: { now })
        controller.startRecording = { _, context in starts.append(context.appFamilies); return true }
        controller.tick()
        now.addTimeInterval(3)
        clients = [lark]
        controller.tick()
        #expect(starts.isEmpty)
        now.addTimeInterval(3)
        clients = [zoom, lark]
        controller.tick()
        #expect(starts.isEmpty)
        #expect(controller.lastDecision.contains("Multiple call apps"))
        clients = [zoom]
        controller.tick()
        #expect(starts.isEmpty)
        now.addTimeInterval(3)
        controller.tick()
        #expect(starts == [["us.zoom."]])
    }

    @MainActor
    @Test("A Meet call starts after verification and stops even if another tab keeps playing")
    func startAndStop() {
        var settings = Config.AutoRecordSettings()
        settings.enabled = true
        settings.startDelay = 3
        settings.stopDelay = 15
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        var status = GoogleMeetMonitor.Status.needsAccessibility
        var session: FakeAutoSession?
        var stops: [String] = []
        let controller = AutoRecordController(
            settings: settings, calendar: nil, loadSettings: { settings },
            checkMic: { _ in
                MicActivityMonitor.evaluate(
                    processes: [app(chrome, input: false, output: true)], callApps: defaults,
                    meetStatus: status)
            },
            now: { now })
        controller.currentSession = { session }
        controller.startRecording = { trigger, context in
            #expect(context.appFamilies == [chrome])
            session = FakeAutoSession(startedAt: now, trigger: trigger)
            return true
        }
        controller.stopRecording = { stops.append($0); session = nil }
        controller.tick()
        #expect(controller.lastDecision.contains("Accessibility"))
        status = .inCall
        controller.tick()
        #expect(session == nil)
        now.addTimeInterval(3)
        controller.tick()
        #expect(session != nil)
        now.addTimeInterval(60)
        status = .unverified
        controller.tick()
        #expect(stops.isEmpty)
        now.addTimeInterval(16)
        session?.lastSystemSoundAt = now
        controller.tick()
        #expect(stops == ["call-ended"])
    }
}
