import Foundation
import Testing
@testable import amanu

@MainActor
struct MeetingWatchTests {
    private let zoom = "us.zoom."
    private let meet = GoogleMeetMonitor.bundleID
    private let lark = "com.larksuite.macos.lark"

    @MainActor private final class Rig {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        var rule = Config.AutoRecordSettings()
        var session: FakeAutoSession?
        var mic = MicActivityMonitor.Result(active: false, names: [], families: [], allHolders: [])
        var starts: [MeetingContext] = []
        var stops: [String] = []
        var offers: [String] = []
        var replies: [(Bool) -> Void] = []
        var dismissals = 0
        var canRecord = true
        var allowStart = true
        let watch = MeetingWatch()
        lazy var controller = AutoRecordController(
            settings: rule, calendar: nil, meetingWatch: watch,
            loadSettings: { [unowned self] in self.rule },
            canStartRecording: { [unowned self] in self.canRecord },
            checkMic: { [unowned self] _ in self.mic }, now: { [unowned self] in self.now })

        init() {
            rule.enabled = true
            rule.callApps = MeetFlowProfile.sources.map { $0.1 }
            rule.startDelay = 3
            rule.stopDelay = 15
            watch.ask = { [unowned self] name, reply in self.offers.append(name); self.replies.append(reply) }
            watch.dismiss = { [unowned self] in self.dismissals += 1 }
            controller.currentSession = { [unowned self] in self.session }
            controller.startRecording = { [unowned self] trigger, context in
                self.starts.append(context)
                guard self.allowStart else { return false }
                self.session = FakeAutoSession(startedAt: self.now, trigger: trigger)
                return true
            }
            controller.stopRecording = { [unowned self] reason in self.stops.append(reason); self.session = nil }
        }

        func signal(_ apps: [String], room: Int? = nil) {
            mic = .init(active: apps.count == 1, names: apps, families: apps, allHolders: [],
                        meetStatus: room == nil ? nil : .inCall, meetRoom: room)
        }

        func tick(_ seconds: TimeInterval = 0) {
            now.addTimeInterval(seconds)
            controller.tick()
        }
        func offer(_ app: String, room: Int? = nil) {
            signal([app], room: room)
            tick()
            tick(3)
        }
        func accept() throws {
            let reply = try #require(replies.last)
            reply(true)
        }

        func manual(_ family: String) {
            session = FakeAutoSession(startedAt: now, trigger: .manual)
            controller.noteManualStart(family: family)
        }
    }

    @Test("No recording until a positive answer, saved even for a short meeting")
    func startAndEnd() throws {
        let r = Rig()
        r.signal([zoom])
        r.tick()
        r.tick(2)
        #expect(r.offers.isEmpty)
        r.tick(1)
        #expect(r.offers == ["Zoom"])
        r.tick(8)
        #expect(r.starts.isEmpty)
        try r.accept()
        r.tick(1)
        #expect(r.starts.count == 1)
        #expect(r.starts.first?.appFamilies == [zoom])
        #expect(r.session?.trigger == .manual)
        #expect(!AutoRecordController.shouldDiscard(trigger: .manual, reason: "call-ended", duration: 16, settings: r.rule))
        r.signal([])
        r.tick(1)
        r.tick(14)
        #expect(r.watch.sourceStatus == "Stopping in 1s")
        #expect(r.stops.isEmpty)
        r.tick(1)
        #expect(r.stops == ["call-ended"])
        r.offer(zoom)
        #expect(r.offers == ["Zoom", "Zoom"])
        #expect(r.starts.count == 1)
    }

    @Test("Skip or no response dismisses once and requires a new meeting", arguments: [false, true])
    func declined(expire: Bool) throws {
        let r = Rig()
        r.offer(zoom)
        let stale = try #require(r.replies.first)
        if !expire { stale(false) }
        r.tick(expire ? 60 : 1)
        #expect(r.dismissals == 1)
        r.tick(600)
        r.signal([])
        r.tick()
        r.tick(10)
        r.offer(zoom)
        #expect(r.offers.count == 1)
        r.signal([])
        r.tick()
        r.tick(15)
        r.offer(zoom)
        #expect(r.offers.count == 2)
        stale(true)
        r.tick()
        #expect(r.starts.isEmpty)
    }

    @Test("A new app, another room, sleep or revoked access invalidates an invitation")
    func stale() throws {
        let r = Rig()
        r.offer(zoom)
        try r.accept()
        r.offer(lark)
        #expect(r.offers == ["Zoom", "Lark"])
        r.controller.noteSystemSleep()
        try r.accept()
        r.offer(meet, room: 42)
        try r.accept()
        r.offer(meet, room: 43)
        #expect(r.offers.suffix(2) == ["Google Meet", "Google Meet"])
        try r.accept()
        r.canRecord = false
        r.tick()
        #expect(r.starts.isEmpty)
    }

    @Test("No prompt without mic access or a single confirmed audio client")
    func ambiguous() {
        let r = Rig()
        r.canRecord = false
        r.offer(lark)
        r.canRecord = true
        r.signal([zoom, lark])
        r.tick()
        r.tick(10)
        r.signal([])
        r.mic.meetStatus = .unverified
        r.tick(10)
        r.tick(10)
        #expect(r.offers.isEmpty)
        #expect(r.starts.isEmpty)
    }

    @Test("Manually started native meetings stop after disconnect even with invitations off")
    func manual() {
        let r = Rig()
        r.rule.enabled = false
        r.signal([zoom])
        r.manual(zoom)
        r.tick(100)
        r.signal([lark])
        r.mic.outputFamilies = [zoom]
        r.tick(80)
        r.tick(80)
        #expect(r.stops.isEmpty)
        r.mic.outputFamilies = []
        r.tick()
        r.tick(13)
        r.signal([zoom])
        r.tick(1)
        r.signal([lark])
        r.tick(1)
        r.mic.available = false
        r.tick(80)
        r.mic.available = true
        r.tick(1)
        r.tick(14)
        #expect(r.stops.isEmpty)
        r.tick(1)
        #expect(r.stops == ["call-ended"])
        #expect(r.offers.isEmpty)
    }

    @Test("Recent far-side sound extends the end check and manual stop suppresses a repeat")
    func manualStop() {
        let r = Rig()
        r.signal([zoom])
        r.manual(zoom)
        r.signal([])
        r.tick()
        r.tick(10)
        r.session?.lastSystemSoundAt = r.now
        r.tick(6)
        #expect(r.stops.isEmpty)
        r.signal([zoom])
        r.tick()
        r.controller.noteManualStop()
        r.session = nil
        r.tick()
        r.tick(60)
        #expect(r.offers.isEmpty)
    }

    @Test("Every configured meeting app can prompt, start and stop within the same workflow")
    func platforms() throws {
        let r = Rig()
        for (name, family) in MeetFlowProfile.sources {
            r.offer(family, room: family == meet ? 42 : nil)
            #expect(r.offers.last == name)
            #expect(r.session == nil)
            try r.accept()
            r.tick(1)
            #expect(r.starts.last?.appFamilies == [family])
            r.signal([])
            r.tick()
            r.tick(15)
            #expect(r.session == nil)
        }
        #expect(r.offers == MeetFlowProfile.sources.map { $0.0 })
        #expect(r.stops == Array(repeating: "call-ended", count: MeetFlowProfile.sources.count))
    }

    @Test("Returning to the same verified Meet tab before the countdown ends keeps one recording")
    func backToMeet() throws {
        let r = Rig()
        r.offer(meet, room: 12)
        try r.accept()
        r.tick(1)
        r.signal([])
        r.mic.meetStatus = .unverified
        r.tick()
        r.tick(10)
        #expect(r.watch.sourceStatus == "Meet not visible · Stopping in 5s")
        #expect(r.watch.status.contains("Return to the Meet tab"))
        r.signal([meet], room: 12)
        r.tick(1)
        r.tick(20)
        #expect(r.watch.sourceStatus == "Auto-stop on")
        #expect(r.stops.isEmpty)
        #expect(r.starts.count == 1)
        #expect(r.offers.count == 1)
    }

    @Test("A linked hidden tab keeps its approved room alive only with Chrome audio")
    func tabHeartbeat() throws {
        let r = Rig()
        r.watch.linkedTabIsLive = { $0 == 12 }
        r.offer(meet, room: 12)
        try r.accept()
        r.tick(1)
        r.signal([])
        r.mic.meetStatus = .unverified
        r.tick()
        r.tick(30)
        #expect(r.stops.isEmpty)
        #expect(r.watch.sourceStatus.contains("Meet tab linked"))
        r.signal([meet], room: 14)
        r.tick()
        #expect(r.stops == ["call-ended"])
        r.signal([meet], room: 12)
        r.manual(meet)
        r.signal([])
        r.tick()
        r.tick(15)
        #expect(r.stops == ["call-ended", "call-ended"])
    }

    @Test("A verified Meet ends despite other Chrome playback, room changes stop immediately")
    func meetStops() throws {
        let r = Rig()
        r.offer(meet, room: 12)
        try r.accept()
        r.tick(1)
        r.rule.enabled = false
        r.tick()
        #expect(r.stops.isEmpty)
        r.signal([])
        r.mic.meetStatus = .unverified
        r.tick()
        r.tick(14)
        r.session?.lastSystemSoundAt = r.now
        r.tick(1)
        #expect(r.stops == ["call-ended"])
        r.signal([meet], room: 13)
        r.manual(meet)
        r.signal([meet], room: 14)
        r.tick(1)
        #expect(r.stops == ["call-ended", "call-ended"])
    }

    @Test("A manually selected floating Meet waits for Chrome audio before arming")
    func floating() {
        let r = Rig()
        r.manual(meet)
        r.tick()
        r.tick(60)
        #expect(r.stops.isEmpty)
        r.mic.meetStatus = .needsAccessibility
        r.tick(1)
        r.tick(60)
        #expect(r.watch.sourceStatus == "Auto-stop on audio disconnect")
        r.signal([])
        r.tick()
        r.tick(15)
        #expect(r.stops == ["call-ended"])
    }

    @Test("Failed starts never silently retry, and disabling prompts cancels any answer")
    func failure() throws {
        let r = Rig()
        r.allowStart = false
        r.offer(zoom)
        try r.accept()
        r.tick(1)
        r.allowStart = true
        r.tick(120)
        r.offer(lark)
        try r.accept()
        r.rule.enabled = false
        r.tick(1)
        #expect(r.offers == ["Zoom", "Lark"])
        #expect(r.starts.count == 1)
        #expect(r.session == nil)
    }

    @Test("The same Meet room keeps its ephemeral identity across URL query changes")
    func roomIdentity() {
        func key(_ path: String) -> Int? {
            GoogleMeetMonitor.confirmedRoom(
                windows: [0], roleOf: { $0 == 0 ? "AXWebArea" : "AXButton" },
                urlOf: { _ in URL(string: "https://meet.google.com/" + path) },
                isLeave: { $0 == 1 }, children: { _, _ in [1] })
        }
        #expect(key("abc-defg-hij") != nil)
        #expect(key("abc-defg-hij") == key("abc-defg-hij/?authuser=1"))
        #expect(key("abc-defg-hij") != key("abc-defg-hik"))
    }
}
