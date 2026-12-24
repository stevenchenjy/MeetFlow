import Darwin
import Foundation
import ImageIO

/// A short-lived grant for a single approved Google Meet recording. The native
/// messaging host can supply a slide but can never grant access or start a call.
struct MeetTabBridge: Sendable {
    let room: String
    let session = UUID().uuidString
    let directory: URL
    var active: URL { directory.appendingPathComponent("active.json") }
    var latest: URL { directory.appendingPathComponent("latest.json") }

    static func manifest(in home: Home) -> URL {
        home.url.appendingPathComponent(
            "Library/Application Support/Google/Chrome/NativeMessagingHosts/local.meetflow.slides.json")
    }

    init?(room: String, home: Home = .current) {
        guard home.usesMeetFlow, room.utf8.count == 12,
              room.range(of: #"^[a-z]{3}-[a-z]{4}-[a-z]{3}$"#, options: .regularExpression) != nil,
              Self.check(Self.manifest(in: home), type: .typeRegular) else { return nil }
        self.room = room
        directory = home.configDirectory.appendingPathComponent("chrome-bridge", isDirectory: true)
        guard Self.check(home.url.appendingPathComponent(".config"), type: .typeDirectory),
              Self.check(home.configDirectory, type: .typeDirectory) else { return nil }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
        } catch {
            guard Self.check(directory, type: .typeDirectory, permissions: 0o700) else { return nil }
        }
        guard privateDirectory else { return nil }
    }

    private static func check(_ url: URL, type: FileAttributeType, permissions: Int? = nil) -> Bool {
        guard let info = try? FileManager.default.attributesOfItem(atPath: url.path),
              info[.type] as? FileAttributeType == type,
              (info[.ownerAccountID] as? NSNumber)?.uint32Value == getuid() else { return false }
        return permissions == nil || (info[.posixPermissions] as? NSNumber)?.intValue == permissions
    }

    private var privateDirectory: Bool {
        Self.check(directory, type: .typeDirectory, permissions: 0o700)
    }

    private struct Grant: Codable {
        var version: Int
        var session: String
        var room: String
        var expires: Double
        var pace: String
    }

    /// Install an already private file in a single rename. A crashed process
    /// cannot renew the grant. A new session has a different random token.
    func renew(_ pace: AutomaticScenes.Pace, now: Date = Date()) -> Bool {
        guard privateDirectory else { return false }
        let grant = Grant(version: 1, session: session, room: room,
                          expires: now.timeIntervalSince1970 + 8,
                          pace: pace == .paused ? "paused" : (pace == .reduced ? "reduced" : "regular"))
        let temporary = directory.appendingPathComponent("." + UUID().uuidString)
        do {
            let bytes = try JSONEncoder().encode(grant)
            try bytes.write(to: temporary, options: .withoutOverwriting)
            defer { try? FileManager.default.removeItem(at: temporary) }
            guard chmod(temporary.path, 0o600) == 0 else { return false }
            return rename(temporary.path, active.path) == 0
        } catch { return false }
    }

    func revoke() {
        guard privateDirectory, let data = Self.read(active, limit: 1024),
              let grant = try? JSONDecoder().decode(Grant.self, from: data),
              grant.session == session else { return }
        unlink(active.path)
        unlink(latest.path)
    }

    private static func read(_ file: URL, limit: Int) -> Data? {
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
              info.st_nlink == 1, info.st_mode & 0o777 == 0o600,
              info.st_size > 0, info.st_size <= limit else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard let bytes = try? handle.read(upToCount: limit + 1),
              bytes.count == info.st_size else { return nil }
        return bytes
    }

    struct Packet: Decodable, Sendable {
        let version: Int
        let session: String
        let room: String
        let at: Double
        let presenting: Bool
        let jpeg: Data?

        func fresh(_ now: Date) -> Bool { (0...6).contains(now.timeIntervalSince1970 - at) }

        func observation() -> ShareWindow.Observation {
            guard presenting, let jpeg else { return .waiting }
            guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
                  CGImageSourceGetType(source) as String? == "public.jpeg",
                  CGImageSourceGetCount(source) == 1,
                  let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = info[kCGImagePropertyPixelWidth] as? Int, (160...1440).contains(width),
                  let height = info[kCGImagePropertyPixelHeight] as? Int, (96...900).contains(height),
                  let frame = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  frame.width == width, frame.height == height else { return .waiting }
            // Zero IDs cannot match any real ScreenCaptureKit window.
            return .presentation(.init(window: 0, pid: 0, room: room), frame)
        }
    }

    func receive(now: Date = Date()) -> Packet? {
        guard privateDirectory, let data = Self.read(latest, limit: 610_000),
              let packet = try? JSONDecoder().decode(Packet.self, from: data),
              packet.version == 1, packet.room == room, packet.session == session,
              packet.fresh(now) else { return nil }
        if let jpeg = packet.jpeg {
            guard packet.presenting, (4...450_000).contains(jpeg.count),
                  jpeg.starts(with: [0xff, 0xd8]), jpeg.suffix(2).elementsEqual([0xff, 0xd9])
            else { return nil }
        }
        return packet
    }
}
