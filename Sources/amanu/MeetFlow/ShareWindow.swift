import CoreGraphics
import Foundation
import ScreenCaptureKit
import os

/// A poll is confined to the one audio client the user is recording. Window
/// titles and room identifiers are never logged or included in the recap.
enum ShareWindow {
    struct Identity: Equatable, Sendable {
        let window: CGWindowID
        let pid: pid_t
        let room: String?
    }

    struct Window {
        let id: CGWindowID
        let pid: pid_t
        let bundle: String
        let title: String
        let frame: CGRect

        func belongs(to family: String) -> Bool {
            guard frame.width >= 480, frame.height >= 270, pid > 0, id != 0 else { return false }
            if family == GoogleMeetMonitor.bundleID { return bundle == family }
            let title = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !title.isEmpty, !["settings", "preferences", "meeting chat", "meeting history",
                "schedule meeting", "meeting details", "会议设置", "会议列表", "会议详情", "会议聊天"]
                .contains(where: { title.contains($0) }) else { return false }
            let names: [String]
            switch family {
            case "us.zoom.":
                guard ["us.zoom.xos", "us.zoom.CptHost", "us.zoom.ZoomMeeting"].contains(bundle) else { return false }
                names = ["zoom meeting", "zoom webinar", "zoom 会议", "zoom会议", "zoom 网络研讨会"]
            case "com.larksuite.macos.lark":
                guard bundle == family || bundle.hasPrefix(family + ".") else { return false }
                names = ["lark meeting", "lark video meeting", "lark call", "lark vc", "飞书会议", "视频会议"]
            case "com.tencent.meeting", "com.tencent.tencentmeeting":
                guard bundle == family || bundle.hasPrefix(family + ".") else { return false }
                names = ["tencent meeting", "voov meeting", "腾讯会议", "騰訊會議"]
            default: return false
            }
            return names.contains { title == $0 || title.hasPrefix($0 + " ") || title.hasPrefix($0 + "-")
                || title.hasSuffix(" - " + $0) || title.hasPrefix($0 + "（") || title.hasPrefix($0 + "(") }
        }
    }

    enum Observation: Sendable {
        case needsScreenAccess, needsMeetAccess, unavailable, waiting, cooling
        case presentation(Identity, CGImage)
    }

    /// A local share, any ambiguity or a change during the snapshot always wins.
    static func eligible(before: Identity, after: Identity,
                         signals: [ShareEvidence.Verdict]) -> Bool {
        before == after && !signals.contains(.local) && signals.contains(.remote)
    }

    private struct Target {
        let identity: Identity
        let window: SCWindow
        let evidence: ShareEvidence.Verdict
        let viewport: CGRect?
    }

    // AX and SCWindow use screen points. Round inward in the actual captured
    // pixels so no browser tab strip or address bar reaches OCR or the recap.
    static func cropRect(viewport: CGRect, frame: CGRect, pixels: CGSize) -> CGRect? {
        guard !frame.isEmpty, !viewport.isEmpty, frame.contains(viewport),
              pixels.width > 0, pixels.height > 0 else { return nil }
        let sx = pixels.width / frame.width
        let sy = pixels.height / frame.height
        let x = ceil((viewport.minX - frame.minX) * sx)
        let y = ceil((viewport.minY - frame.minY) * sy)
        let right = floor((viewport.maxX - frame.minX) * sx)
        let bottom = floor((viewport.maxY - frame.minY) * sy)
        guard right > x, bottom > y else { return nil }
        return CGRect(x: x, y: y, width: right - x, height: bottom - y)
    }

    private static func target(_ family: String) async throws -> Target? {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let chrome = family == GoogleMeetMonitor.bundleID
        var match: Target?
        for item in content.windows {
            try Task.checkCancellation()
            guard item.isOnScreen, item.windowLayer == 0, let app = item.owningApplication else { continue }
            let window = Window(id: item.windowID, pid: app.processID, bundle: app.bundleIdentifier,
                                title: chrome ? "" : item.title ?? "", frame: item.frame)
            guard window.belongs(to: family) else { continue }
            let room: String?
            let evidence: ShareEvidence.Verdict
            let viewport: CGRect?
            if chrome {
                guard let valid = MeetWindowProbe.match(pid: app.processID, frame: item.frame) else { continue }
                room = valid.room
                evidence = valid.evidence
                viewport = valid.viewport
            } else {
                room = nil
                evidence = ShareEvidence.classify([window.title])
                viewport = nil
            }
            guard match == nil else { MeetWindowProbe.log.debug("Multiple matching windows"); return nil }
            match = Target(identity: Identity(window: item.windowID, pid: app.processID, room: room),
                           window: item, evidence: evidence, viewport: viewport)
        }
        return match
    }

    static func observe(_ family: String, pinned: Identity?) async -> Observation {
        guard CGPreflightScreenCaptureAccess() else { return .needsScreenAccess }
        if family == GoogleMeetMonitor.bundleID && !MeetAccessibility.check() { return .needsMeetAccess }
        do {
            guard let initial = try await target(family), pinned == nil || pinned == initial.identity
            else { MeetWindowProbe.log.debug("No matching capture target"); return .unavailable }
            guard initial.evidence != .local else { return .waiting }
            try Task.checkCancellation()
            guard AutomaticScenes.Pace.current != .paused else { return .cooling }
            guard Config.autoScenesEnabled(), CGPreflightScreenCaptureAccess() else { return .needsScreenAccess }
            let filter = SCContentFilter(desktopIndependentWindow: initial.window)
            let size = filter.contentRect.size
            guard size.width >= 480, size.height >= 270
            else { MeetWindowProbe.log.debug("ScreenCaptureKit content too small"); return .unavailable }
            let scale = min(1440 / size.width, 900 / size.height, max(1, CGFloat(filter.pointPixelScale)))
            let config = SCStreamConfiguration()
            config.width = Int(size.width * scale)
            config.height = Int(size.height * scale)
            config.showsCursor = false
            config.capturesAudio = false
            config.includeChildWindows = false
            config.ignoreShadowsSingleWindow = true
            config.preservesAspectRatio = true
            let captured = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            try Task.checkCancellation()
            guard let final = try await target(family), final.identity == initial.identity,
                  final.window.frame == initial.window.frame, final.viewport == initial.viewport
            else { MeetWindowProbe.log.debug("Capture target changed"); return .unavailable }
            let image: CGImage
            if family == GoogleMeetMonitor.bundleID {
                let pixels = CGSize(width: captured.width, height: captured.height)
                guard let viewport = final.viewport,
                      let crop = cropRect(viewport: viewport, frame: final.window.frame, pixels: pixels),
                      let page = captured.cropping(to: crop)
                else { MeetWindowProbe.log.debug("Meet viewport crop failed"); return .unavailable }
                image = page
            } else {
                image = captured
            }
            // Only status strips are read for non-presenting calls. Never pass
            // an ordinary call frame to the slide sampler or the recap.
            try Task.checkCancellation()
            guard AutomaticScenes.Pace.current != .paused else { return .cooling }
            let badge = autoreleasepool { ShareEvidence.detect(in: image) }
            guard eligible(before: initial.identity, after: final.identity,
                           signals: [initial.evidence, final.evidence, badge]) else { return .waiting }
            return .presentation(final.identity, image)
        } catch {
            if !Task.isCancelled { MeetWindowProbe.log.debug("ScreenCaptureKit request failed") }
            return .unavailable
        }
    }
}
