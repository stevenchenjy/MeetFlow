// Test adapter for a temporary profile. The production grant, packet validation,
// slide selector, JPEG encoder and Vision reader come from Sources/amanu.
import CoreGraphics
import Foundation

struct Home: Sendable {
    let url: URL
    let usesMeetFlow = true
    var configDirectory: URL { url.appendingPathComponent(".config/meetflow") }
    static var current: Home {
        let path = ProcessInfo.processInfo.environment["MEETFLOW_DATA_HOME"] ?? ""
        let url = URL(fileURLWithPath: path)
        precondition(url.lastPathComponent.hasPrefix("meetflow-tabcheck-"))
        return Home(url: url)
    }
}

enum ShareWindow {
    struct Identity: Equatable, Sendable {
        let window: CGWindowID
        let pid: pid_t
        let room: String?
    }
    enum Observation: Sendable {
        case needsScreenAccess, needsMeetAccess, unavailable, waiting, cooling
        case presentation(Identity, CGImage)
    }
}

struct MeetingScene: Codable, Sendable, Equatable {
    let seconds: Int
    let text: String
    let jpeg: Data
    var automatic: Bool?
}

@main enum TabRecapProbe {
    static func send(_ status: String) {
        FileHandle.standardOutput.write(Data((status + "\n").utf8))
    }

    static func main() throws {
        guard let link = MeetTabBridge(room: "abc-defg-hij"), link.renew(.regular) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        defer { link.revoke() }
        let timer = DispatchSource.makeTimerSource(queue: .global())
        timer.schedule(deadline: .now() + 2, repeating: 2)
        timer.setEventHandler { _ = link.renew(.regular) }
        timer.resume()
        defer { timer.cancel() }
        send("ready")

        // Admission happens as packets arrive. Defer slow OCR until the test
        // browser closes to keep its native messaging deadline independent.
        var frames: [MeetTabBridge.Packet] = []
        while let action = readLine() {
            if action == "finish" { break }
            guard action == "sample", frames.count < 4,
                  let frame = link.receive(), frame.presenting, frame.jpeg != nil,
                  frame.at > (frames.last?.at ?? 0) else {
                send("retry")
                continue
            }
            frames.append(frame)
            send("accepted")
        }
        timer.cancel()
        link.revoke()
        guard frames.count == 4 else { throw CocoaError(.fileReadCorruptFile) }
        var sampler = AutomaticScenes()
        var scenes: [MeetingScene] = []
        // Offsets belong to the 19-second fictional audio fixture.
        for (frame, second) in zip(frames, [3, 6, 11, 14]) {
            let result = autoreleasepool { sampler.update(frame.observation(), seconds: second) }
            if let selected = result.1 { scenes = selected }
        }
        let data = try JSONEncoder().encode(scenes)
        try data.write(to: Home.current.url.appendingPathComponent("selected.json"),
                       options: .withoutOverwriting)
        send("selected")
    }
}
