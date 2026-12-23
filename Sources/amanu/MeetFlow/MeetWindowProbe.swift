import AppKit
import ApplicationServices
import os

/// Validate the exact window from ScreenCaptureKit on a worker, independently
/// of the cached audio detector. Never retain a browser element between scans.
enum MeetWindowProbe {
    // Static diagnostics only. No AX values, window identifiers or URLs.
    static let log = Logger(subsystem: "local.meetflow.mac", category: "SceneProbe")

    struct Match: Sendable, Equatable {
        let room: String
        let evidence: ShareEvidence.Verdict
        let viewport: CGRect
    }

    static func match(pid: pid_t, frame: CGRect) -> Match? {
        guard pid > 0, let browser = NSRunningApplication(processIdentifier: pid),
              browser.bundleIdentifier == GoogleMeetMonitor.bundleID, !browser.isHidden
        else { log.debug("AX browser not visible"); return nil }
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(900))
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        guard let window = window(in: app, frame: frame, until: deadline)
        else { log.debug("AX window geometry unmatched or ambiguous"); return nil }
        let result = inspect(window: window, frame: frame, deadline: deadline, role: { node in
            AXUIElementSetMessagingTimeout(node, 0.08)
            return attribute(node, kAXRoleAttribute) as? String
        }, url: { node in
            let raw = attribute(node, kAXURLAttribute)
            if let text = raw as? String { return URL(string: text) }
            return raw as? URL
        }, bounds: bounds, labels: { node in
            var values: CFArray?
            let keys = [kAXDescriptionAttribute, kAXTitleAttribute, kAXHelpAttribute] as CFArray
            guard AXUIElementCopyMultipleAttributeValues(node, keys, [], &values) == .success
            else { return [] }
            return (values as? [Any] ?? []).compactMap { $0 as? String }
        }, children: { node in
            elements(node, kAXChildrenAttribute, limit: 128)
        })
        guard let result else { return nil }
        guard !browser.isHidden, ContinuousClock.now < deadline,
              let current = self.window(in: app, frame: frame, until: deadline),
              CFEqual(current, window), ContinuousClock.now < deadline
        else { log.debug("AX window changed or validation timed out"); return nil }
        return result
    }

    /// Reject tiled, stacked or same-sized windows at the same coordinates.
    /// There is no safe way to tell them apart using the title alone.
    static func aligned(_ frame: CGRect, with candidate: CGRect) -> Bool {
        frame.width > 0 && frame.height > 0 &&
        abs(frame.minX - candidate.minX) <= 2 && abs(frame.minY - candidate.minY) <= 2 &&
        abs(frame.width - candidate.width) <= 2 && abs(frame.height - candidate.height) <= 2
    }

    private static func window(in app: AXUIElement, frame: CGRect, until deadline: ContinuousClock.Instant) -> AXUIElement? {
        guard let windows = elements(app, kAXWindowsAttribute, limit: 24) else { return nil }
        var chosen: AXUIElement?
        for window in windows {
            guard ContinuousClock.now < deadline else { return nil }
            AXUIElementSetMessagingTimeout(window, 0.08)
            guard let rect = bounds(window) else { return nil }
            guard aligned(frame, with: rect) else { continue }
            guard chosen == nil, (attribute(window, kAXMinimizedAttribute) as? Bool) == false
            else { return nil }
            chosen = window
        }
        return chosen
    }

    /// Walk Chrome's own hierarchy first. A second page (including a different
    /// tab or side panel) invalidates the window. Traverse just the confirmed
    /// room for controls. Never accept a leave button from an embedded frame.
    static func inspect<Node>(
        window: Node, frame: CGRect, deadline: ContinuousClock.Instant,
        role: (Node) -> String?, url: (Node) -> URL?, bounds: (Node) -> CGRect?,
        labels: (Node) -> [String], children: (Node) -> [Node]?
    ) -> Match? {
        func page(_ node: Node) -> (room: String, viewport: CGRect)? {
            guard let location = url(node), GoogleMeetMonitor.isRoom(location),
                  let rect = bounds(node), frame.contains(CGPoint(x: rect.midX, y: rect.midY)),
                  rect.intersection(frame).width >= frame.width * 0.75,
                  rect.intersection(frame).height >= frame.height * 0.50 else { return nil }
            return (location.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")), rect.intersection(frame))
        }
        let skip = [kAXMenuBarRole, kAXTextFieldRole, kAXTextAreaRole, kAXImageRole,
                    kAXStaticTextRole, "AXLink", kAXListRole, kAXTableRole, kAXMenuRole, kAXTabGroupRole]
        var queue = [window]
        var index = 0
        var root: (node: Node, room: String, viewport: CGRect)?
        while index < queue.count {
            guard ContinuousClock.now < deadline else { log.debug("AX browser scan timed out"); return nil }
            let node = queue[index]
            index += 1
            guard let kind = role(node) else { log.debug("AX browser role unavailable"); return nil }
            if kind == "AXWebArea" {
                guard root == nil else { log.debug("AX multiple documents"); return nil }
                guard let current = page(node) else { log.debug("AX document URL or viewport rejected"); return nil }
                root = (node, current.room, current.viewport)
                continue
            }
            // A tab group may wrap the active document. Never read tab
            // labels or treat a tab-strip button as a meeting control.
            if (skip.contains(kind) && kind != kAXTabGroupRole) || kind == kAXRadioButtonRole
                || kind == kAXToolbarRole || kind == kAXButtonRole || kind == kAXMenuButtonRole { continue }
            guard let next = children(node), queue.count + next.count <= 320
            else { log.debug("AX browser children unavailable or over limit"); return nil }
            queue += next
        }
        guard let root, let body = children(root.node) else { log.debug("AX document unavailable"); return nil }
        queue = body
        index = 0
        var leave = false
        var evidence = ShareEvidence.Verdict.none
        while index < queue.count {
            guard ContinuousClock.now < deadline else { log.debug("AX controls scan timed out"); return nil }
            let node = queue[index]
            index += 1
            guard let kind = role(node), kind != "AXWebArea", !skip.contains(kind) else { continue }
            let button = kind == kAXButtonRole || kind == kAXMenuButtonRole
            if button || kind == kAXGroupRole || kind == "AXStatus" {
                let names = labels(node).filter { !$0.isEmpty && $0.utf8.count <= 256 }
                if button && names.contains(where: GoogleMeetMonitor.isLeaveButton) { leave = true }
                if names.contains(where: { label in
                    ["chat", "in-call messages", "transcript", "captions", "聊天", "字幕"]
                        .contains(where: { label.localizedCaseInsensitiveContains($0) })
                }) { continue }
                if evidence != .local {
                    let verdict = ShareEvidence.classify(names)
                    if verdict != .none { evidence = verdict }
                }
            }
            if button { continue }
            guard let next = children(node), queue.count + next.count <= 1200 else { continue }
            queue += next
        }
        guard leave else { log.debug("AX leave control missing"); return nil }
        guard let current = page(root.node), current.room == root.room, current.viewport == root.viewport,
              ContinuousClock.now < deadline else { log.debug("AX document changed or timed out"); return nil }
        return Match(room: root.room, evidence: evidence, viewport: root.viewport)
    }

    private static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value
    }

    private static func bounds(_ element: AXUIElement) -> CGRect? {
        guard let origin = attribute(element, kAXPositionAttribute), CFGetTypeID(origin) == AXValueGetTypeID(),
              let size = attribute(element, kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID()
        else { return nil }
        var point = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(origin as! AXValue, .cgPoint, &point),
              AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { return nil }
        return CGRect(origin: point, size: dimensions)
    }

    private static func elements(_ node: AXUIElement, _ key: String, limit: Int) -> [AXUIElement]? {
        var array: CFArray?
        let result = AXUIElementCopyAttributeValues(node, key as CFString, 0, limit + 1, &array)
        if result == .attributeUnsupported || result == .noValue { return [] }
        // Some leaf controls reject index 0 on an empty array. Treat them
        // as leaves only if AX separately confirms a count of zero.
        if result == .illegalArgument {
            var count: CFIndex = 0
            if AXUIElementGetAttributeValueCount(node, key as CFString, &count) == .success, count == 0 { return [] }
        }
        guard result == .success, let values = array as? [AXUIElement], values.count <= limit else { return nil }
        return values
    }
}
