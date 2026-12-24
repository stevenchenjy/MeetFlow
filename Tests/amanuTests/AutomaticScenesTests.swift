import CoreGraphics
import Foundation
import Testing
@testable import amanu

struct AutomaticScenesTests {
    private let chrome = GoogleMeetMonitor.bundleID
    private let zoom = "us.zoom."
    private let original = ShareWindow.Identity(window: 9, pid: 20, room: "room-a")
    private let changed = ShareWindow.Identity(window: 9, pid: 20, room: "room-b")

    @Test("Idle checks back off while active shares stay inside the nine-second stability window")
    func cadence() {
        typealias Pace = AutomaticScenes.Pace
        let regular = Pace(thermal: .nominal, lowPower: false)
        #expect(regular.interval(after: .presenting) == .seconds(3))
        #expect(regular.interval(after: .waiting) == .seconds(6))
        #expect(regular.interval(after: .screenPermission) == .seconds(15))
        for reduced in [Pace(thermal: .nominal, lowPower: true), Pace(thermal: .serious, lowPower: false)] {
            #expect(reduced.interval(after: .presenting) == .seconds(6))
            #expect(reduced.interval(after: .waiting) == .seconds(12))
            #expect(reduced.interval(after: .unavailable) == .seconds(12))
        }
    }

    @Test("Critical heat skips capture, then resumes with two fresh samples and keeps earlier highlights")
    func cooling() async throws {
        let hot = AutomaticScenes.Pace(thermal: .critical, lowPower: true)
        let skipped = await hot.observe(chrome, pinned: original) { _, _ in
            Issue.record("Capture must not run during critical thermal pressure")
            return .waiting
        }
        let context = try #require(CGContext(
            data: nil, width: 640, height: 480, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 30, y: 20, width: 520, height: 220))
        let one = ShareWindow.Observation.presentation(original, try #require(context.makeImage()))
        context.fill(CGRect(x: 30, y: 270, width: 520, height: 180))
        let two = ShareWindow.Observation.presentation(original, try #require(context.makeImage()))
        var sampler = AutomaticScenes()
        let first: (CGImage) -> String? = { _ in "Quarterly revenue 2026" }
        let second: (CGImage) -> String? = { _ in "Next quarter forecast 2027" }
        _ = sampler.update(one, seconds: 0, recognize: first)
        #expect(sampler.update(one, seconds: 6, recognize: first).1?.count == 1)
        _ = sampler.update(two, seconds: 12, recognize: second)
        let pause = sampler.update(skipped, seconds: 15)
        #expect(pause.0 == .cooling && pause.1 == nil)
        #expect(sampler.pinned == original)
        let resumed = await AutomaticScenes.Pace.reduced.observe(chrome, pinned: original) { _, _ in two }
        #expect(sampler.update(resumed, seconds: 21, recognize: second).1 == nil)
        let selected = sampler.update(resumed, seconds: 27, recognize: second).1
        #expect(selected?.map(\.seconds) == [0, 21])
    }

    @Test("The audio family, main window size and meeting title must agree")
    func candidates() {
        func accepts(_ family: String, _ bundle: String, _ title: String, width: Int = 1024) -> Bool {
            ShareWindow.Window(id: 4, pid: 20, bundle: bundle, title: title,
                       frame: CGRect(x: 12, y: 12, width: width, height: 720)).belongs(to: family)
        }
        #expect(accepts(zoom, "us.zoom.xos", "Zoom Meeting"))
        #expect(accepts(zoom, "us.zoom.ZoomMeeting", "Zoom Meeting"))
        #expect(!accepts(zoom, "us.zoom.ZoomMeeting", "Zoom Meeting Chat"))
        #expect(!accepts(zoom, "us.zoom.ZoomMeeting", "Zoom Workplace"))
        #expect(!accepts(zoom, "us.zoom.ZoomMeetingOther", "Zoom Meeting"))
        #expect(!accepts(zoom, "us.zoom.xos", "Zoom Workplace"))
        #expect(!accepts(zoom, "us.zoom.xos", "Zoom Meeting Chat"))
        #expect(!accepts(zoom, "us.zoom.ZoomPhone", "Zoom Meeting"))
        #expect(!accepts(zoom, chrome, "Zoom Meeting"))
        #expect(!accepts(chrome, chrome + ".helper", "Meet"))
        #expect(!accepts(chrome, chrome, "Meet", width: 200))
        let lark = "com.larksuite.macos.lark"
        #expect(accepts(lark, lark, "Lark Meeting"))
        #expect(!accepts(lark, lark, "Lark"))
        #expect(!accepts(lark, lark + "other", "Lark Meeting"))
        #expect(accepts("com.tencent.meeting", "com.tencent.meeting", "腾讯会议"))
        #expect(accepts("com.tencent.tencentmeeting", "com.tencent.tencentmeeting", "VooV Meeting"))
    }

    @Test("Local shares, other rooms, absent status and stale windows are excluded")
    func changes() {
        #expect(ShareWindow.eligible(before: original, after: original, signals: [.remote]))
        #expect(!ShareWindow.eligible(before: original, after: changed, signals: [.remote]))
        #expect(!ShareWindow.eligible(before: original, after: original, signals: [.none]))
        #expect(!ShareWindow.eligible(before: original, after: original, signals: [.remote, .local]))
    }

    @Test("An interruption resets stability and only an authorized room supplies slides")
    func stable() throws {
        let context = try #require(CGContext(
            data: nil, width: 640, height: 480, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 30, y: 20, width: 520, height: 220))
        let slide = try #require(context.makeImage())
        var sampler = AutomaticScenes()
        let share = ShareWindow.Observation.presentation(original, slide)
        let read: (CGImage) -> String? = { _ in "Quarterly revenue 2026" }
        let opening = sampler.update(share, seconds: 0, recognize: read)
        #expect(opening.0 == .presenting && opening.1 == nil)
        let noShare = sampler.update(.waiting, seconds: 3)
        #expect(noShare.0 == .waiting && noShare.1 == nil)
        let again = sampler.update(share, seconds: 6, recognize: read)
        #expect(again.1 == nil)
        let saved = sampler.update(share, seconds: 9, recognize: read)
        #expect(saved.1?.first?.automatic == true)
        #expect(saved.1?.first?.seconds == 6)
        let wrong = sampler.update(.presentation(changed, slide), seconds: 12, recognize: read)
        #expect(wrong.0 == .unavailable && wrong.1 == nil)
        #expect(sampler.pinned == original)
    }

    @Test("Revoking automatic images leaves manual approvals independent")
    func revoke() throws {
        let home = Home.consentFixture()
        let dir = try SessionFixture.make(meta: [SessionState.Key.summaryAllowed: true])
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: home.url)
        }
        try Home.$scoped.withValue(home) {
            try home.writeConfig(["summary": ["enabled": true, "auto_scenes": true]])
            let one = MeetingScene(seconds: 2, text: "manual", jpeg: Data([255,216,3,255,217]))
            var two = one
            two.automatic = true
            try MeetingScenes.save([one, two], in: dir)
            #expect(MeetingScenes.forSummary(in: dir).count == 2)
            try home.writeConfig(["summary": ["enabled": true, "auto_scenes": false]])
            #expect(MeetingScenes.forSummary(in: dir) == [one])
        }
    }

    @MainActor @Test("Opt-in starts without a picker, pauses, resumes and honors Turn off")
    func monitoring() async throws {
        let home = Home.consentFixture()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try await Home.$scoped.withValue(home) {
            let monitor = MeetingScreen(started: Date(), pacing: { .regular }, scan: { _, _ in .needsMeetAccess })
            try home.writeConfig(["summary": ["enabled": true]])
            monitor.beginAutomatic(families: [chrome])
            #expect(!monitor.monitoring)
            try home.writeConfig(["summary": ["enabled": true, "auto_scenes": true]])
            monitor.beginAutomatic(families: [chrome, zoom])
            #expect(!monitor.monitoring)
            monitor.beginAutomatic(families: [chrome])
            #expect(monitor.monitoring)
            for _ in 0..<100 {
                if monitor.status.mode == .automatic(.browserPermission) { break }
                try await Task.sleep(for: .milliseconds(25))
            }
            #expect(monitor.status.mode == .automatic(.browserPermission))
            monitor.pause()
            #expect(!monitor.monitoring)
            monitor.resumeAutomatic()
            #expect(monitor.monitoring)
            monitor.finish()
            monitor.resumeAutomatic()
            #expect(!monitor.monitoring)
            #expect(monitor.status.mode == .ready)
        }
    }
}
