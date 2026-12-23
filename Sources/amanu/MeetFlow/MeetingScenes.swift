import CryptoKit
import Foundation

struct MeetingScene: Codable, Sendable, Equatable {
    let seconds: Int
    let text: String
    let jpeg: Data
    var automatic: Bool?
}

/// Only an authorized manual or automatic session writes this sidecar. The manifest
/// binds that authorization to the exact bytes approved for this recap.
enum MeetingScenes {
    static let filename = ".meetflow-scenes.json"
    static let key = "meetflow_scenes_sha256"
    private static let maxBytes = 4_000_000

    private static func valid(_ scenes: [MeetingScene]) -> Bool {
        (1...6).contains(scenes.count) && scenes.allSatisfy {
            $0.seconds >= 0 && $0.seconds <= 86_400 && $0.text.count <= 600
                && $0.jpeg.count <= 450_000 && $0.jpeg.starts(with: [0xff, 0xd8])
                && $0.jpeg.suffix(2).elementsEqual([0xff, 0xd9])
        }
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func save(_ scenes: [MeetingScene], in dir: URL) throws {
        let scenes = authorized(scenes)
        guard Home.current.usesMeetFlow, PostProcessor.Policy.configured(for: dir).summary,
              valid(scenes) else { throw CocoaError(.fileWriteNoPermission) }
        let data = try JSONEncoder().encode(scenes.sorted { $0.seconds < $1.seconds })
        guard data.count <= maxBytes else { throw CocoaError(.fileWriteOutOfSpace) }
        let file = dir.appendingPathComponent(filename)
        try data.write(to: file, options: .withoutOverwriting)
        do {
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            try SessionState.amend(dir, with: [key: digest(data)])
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    static func forSummary(in dir: URL) -> [MeetingScene] {
        let file = dir.appendingPathComponent(filename)
        guard Home.current.usesMeetFlow, PostProcessor.Policy.configured(for: dir).summary,
              let expected = SessionState.value(dir, key) as? String,
              let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
              attrs[.type] as? FileAttributeType == .typeRegular,
              let size = attrs[.size] as? Int, (1...maxBytes).contains(size),
              let data = try? Data(contentsOf: file), data.count == size, digest(data) == expected,
              let scenes = try? JSONDecoder().decode([MeetingScene].self, from: data),
              valid(scenes) else { return [] }
        return authorized(scenes)
    }

    private static func authorized(_ scenes: [MeetingScene]) -> [MeetingScene] {
        if Config.autoScenesEnabled() { return scenes }
        return scenes.filter { $0.automatic != true }
    }

    static func remove(in dir: URL) {
        guard SessionState.value(dir, key) is String else { return }
        let file = dir.appendingPathComponent(filename)
        if (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            try? FileManager.default.removeItem(at: file)
        }
        try? SessionState.amend(dir, with: [key: nil])
    }
}
