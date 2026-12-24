import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import amanu

struct MeetTabBridgeTests {
    private let room = "abc-defg-hij"

    private func install(_ home: Home) throws {
        try home.writeConfig(["summary": ["enabled": true, "auto_scenes": true]])
        let manifest = MeetTabBridge.manifest(in: home)
        try FileManager.default.createDirectory(at: manifest.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: manifest)
    }

    private func grant(_ file: URL) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    }

    private func pulse(_ latest: URL, session: String, now: Date, overriding fields: [String: Any] = [:]) throws {
        var data: [String: Any] = ["version": 1, "session": session, "room": room,
                                   "at": now.timeIntervalSince1970, "presenting": false]
        for (key, value) in fields { data[key] = value }
        try JSONSerialization.data(withJSONObject: data).write(to: latest, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: latest.path)
    }

    @Test("Grants require a host, an exact room, private files and a fresh per-call identity")
    func grants() throws {
        let home = Home.consentFixture()
        defer { try? FileManager.default.removeItem(at: home.url) }
        #expect(MeetTabBridge(room: room, home: home) == nil)
        try install(home)
        #expect(MeetTabBridge(room: room + "?authuser=1", home: home) == nil)
        let bridge = try #require(MeetTabBridge(room: room, home: home))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(bridge.renew(.reduced, now: now))
        let contents = try grant(bridge.active)
        #expect(contents["room"] as? String == room)
        #expect(contents["session"] as? String == bridge.session)
        #expect(contents["expires"] as? Double == now.timeIntervalSince1970 + 8)
        #expect(contents["pace"] as? String == "reduced")
        let attrs = try FileManager.default.attributesOfItem(atPath: bridge.active.path)
        #expect(attrs[.posixPermissions] as? Int == 0o600)
        let next = try #require(MeetTabBridge(room: room, home: home))
        #expect(next.session != bridge.session)
        #expect(next.renew(.paused))
        bridge.revoke()
        #expect(try grant(next.active)["pace"] as? String == "paused")
        next.revoke()
        #expect(!FileManager.default.fileExists(atPath: next.active.path))
    }

    @Test("Old rooms, expired pulses, foreign sessions, malformed input and symbolic links are rejected")
    func validity() throws {
        let home = Home.consentFixture()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try install(home)
        let bridge = try #require(MeetTabBridge(room: room, home: home))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(bridge.renew(.regular, now: now))
        try pulse(bridge.latest, session: bridge.session, now: now)
        #expect(bridge.receive(now: now)?.presenting == false)
        #expect(bridge.receive(now: now.addingTimeInterval(7)) == nil)
        #expect(bridge.receive(now: now.addingTimeInterval(-1)) == nil)
        let invalid: [[String: Any]] = [
            ["version": 2], ["room": "abc-defg-hik"], ["session": UUID().uuidString],
            ["presenting": "true"], ["jpeg": "/9j/2Q=="], ["presenting": true, "jpeg": "abcd"],
            ["presenting": true, "jpeg": String(repeating: "x", count: 615_000)]
        ]
        for fields in invalid {
            try pulse(bridge.latest, session: bridge.session, now: now, overriding: fields)
            #expect(bridge.receive(now: now) == nil)
        }
        try FileManager.default.removeItem(at: bridge.latest)
        let outside = home.url.appendingPathComponent("outside.json")
        try pulse(outside, session: bridge.session, now: now)
        try FileManager.default.createSymbolicLink(at: bridge.latest, withDestinationURL: outside)
        #expect(bridge.receive(now: now) == nil)
        bridge.revoke()
        #expect(FileManager.default.fileExists(atPath: outside.path))
    }

    @Test("Only a bounded JPEG from a remote share reaches the existing two-sample selector")
    func slide() throws {
        let home = Home.consentFixture()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try install(home)
        let bridge = try #require(MeetTabBridge(room: room, home: home))
        let now = Date()
        #expect(bridge.renew(.regular, now: now))
        let ctx = try #require(CGContext(data: nil, width: 640, height: 480, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 100, y: 20, width: 250, height: 250))
        let image = try #require(ctx.makeImage())
        let encoded = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(encoded, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        #expect(CGImageDestinationFinalize(dest))
        try pulse(bridge.latest, session: bridge.session, now: now,
                  overriding: ["presenting": true, "jpeg": (encoded as Data).base64EncodedString()])
        let frame = try #require(bridge.receive(now: now)).observation()
        var sampler = AutomaticScenes()
        let first = sampler.update(frame, seconds: 1, recognize: { _ in "Synthetic project review" })
        let second = sampler.update(frame, seconds: 4, recognize: { _ in "Synthetic project review" })
        #expect(first.0 == .presenting && first.1 == nil)
        #expect(second.1?.first?.automatic == true)
        #expect(second.1?.first?.seconds == 1)
    }

    @MainActor @Test("The tab link lasts only for active, approved automatic Chrome capture")
    func workflow() async throws {
        let home = Home.consentFixture()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try install(home)
        try await Home.$scoped.withValue(home) {
            let screen = MeetingScreen(started: Date(), pacing: { .regular },
                                       scan: { _, _ in .unavailable })
            defer { screen.finish() }
            let folder = home.configDirectory.appendingPathComponent("chrome-bridge")
            let active = folder.appendingPathComponent("active.json")
            let latest = folder.appendingPathComponent("latest.json")
            screen.beginAutomatic(families: ["us.zoom."])
            screen.offerTabLink(room: room)
            #expect(!FileManager.default.fileExists(atPath: active.path))
            screen.finish()
            screen.beginAutomatic(families: [GoogleMeetMonitor.bundleID])
            screen.offerTabLink(room: room)
            let id = try #require(try grant(active)["session"] as? String)
            try pulse(latest, session: id, now: Date())
            for _ in 0..<180 {
                if screen.status.linkedTab { break }
                try await Task.sleep(for: .milliseconds(25))
            }
            #expect(screen.status.linkedTab)
            #expect(screen.hasLiveTab(identity: room.hashValue))
            #expect(!screen.hasLiveTab(identity: "other".hashValue))
            screen.pause()
            #expect(!FileManager.default.fileExists(atPath: active.path))
            #expect(!FileManager.default.fileExists(atPath: latest.path))
            #expect(!screen.hasLiveTab(identity: room.hashValue))
            screen.resumeAutomatic()
            screen.offerTabLink(room: room)
            #expect(try grant(active)["session"] as? String != id)
            screen.finish(discard: true)
            #expect(!FileManager.default.fileExists(atPath: active.path))
        }
    }
}
