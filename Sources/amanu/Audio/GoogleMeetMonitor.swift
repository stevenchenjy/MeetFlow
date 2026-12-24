import AppKit
import ApplicationServices
import Foundation
import os

/// Chrome's audio object represents a browser, not a tab. Before accepting
/// that object, require both a Meet room and a leave button in that room.
/// No accessibility prompt, AppleScript, URL logging, tab titles or page text.
enum GoogleMeetMonitor {
    static let bundleID = "com.google.Chrome"

    enum Status {
        case needsAccessibility
        case unverified
        case inCall
    }

    static func isRoom(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "meet.google.com",
              url.port == nil || url.port == 443,
              url.user == nil, url.password == nil else { return false }
        return url.path.range(of: #"^/[a-z]{3}-[a-z]{4}-[a-z]{3}/?$"#,
                              options: .regularExpression) != nil
    }

    static func isLeaveButton(_ name: String) -> Bool {
        // Meet may append a keyboard shortcut to the accessible label.
        let label = name.prefix { $0 != "(" && $0 != "（" }
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch label {
        case "leave call", "leave the call", "leave meeting", "leave the meeting", "hang up",
             "离开通话", "退出通话", "结束通话", "挂断", "离开会议", "退出会议",
             "離開通話", "退出通話", "結束通話", "掛斷", "離開會議", "退出會議":
            return true
        default:
            return false
        }
    }

    /// The one-second recording loop runs on the main thread. AX calls are
    /// inter-process and can stall, so only return a recent completed result.
    /// No browser document or AX object is retained across scans.
    private struct ScanState {
        var pid: pid_t?
        var generation = 0
        var checking = false
        var checkedAt = Date.distantPast
        // Retain just the verified room code in memory. Only the process-local
        // hash reaches the meeting detector. The optional native bridge requests
        // the exact code only for an approved recording, never the page URL.
        var room: String?
    }
    private static let state = OSAllocatedUnfairLock(initialState: ScanState())

    static func invalidate() {
        state.withLock { snapshot in
            if snapshot.pid != nil {
                snapshot = ScanState(generation: snapshot.generation + 1)
            }
        }
    }

    static func observation() -> (status: Status, room: Int?) {
        guard MeetAccessibility.check() else {
            invalidate()
            return (.needsAccessibility, nil)
        }
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .first?.processIdentifier else {
            invalidate()
            return (.unverified, nil)
        }
        let now = Date()
        return state.withLock { snapshot in
            if snapshot.pid != pid {
                snapshot = ScanState(pid: pid, generation: snapshot.generation + 1)
            }
            let age = now.timeIntervalSince(snapshot.checkedAt)
            if !snapshot.checking && (age >= 0.4 || age < 0) {
                snapshot.checking = true
                let generation = snapshot.generation
                DispatchQueue.global(qos: .utility).async {
                    let verified = scan(pid: pid)
                    state.withLock { result in
                        guard generation == result.generation else { return }
                        result.checking = false
                        result.checkedAt = now
                        result.room = verified
                    }
                }
            }
            guard let room = snapshot.room, (0...2).contains(age) else { return (.unverified, nil) }
            return (.inCall, room.hashValue)
        }
    }

    static func verifiedCode(matching identity: Int) -> String? {
        state.withLock { snapshot in
            guard let room = snapshot.room, room.hashValue == identity,
                  (0...2).contains(Date().timeIntervalSince(snapshot.checkedAt)) else { return nil }
            return room
        }
    }

    private static func scan(pid: pid_t) -> String? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        return confirmedCode(
            windows: elements(app, kAXWindowsAttribute, limit: 12),
            roleOf: { element in
                AXUIElementSetMessagingTimeout(element, 0.12)
                return attribute(element, kAXRoleAttribute) as? String
            },
            urlOf: documentURL,
            isLeave: { button in
                for key in [kAXDescriptionAttribute, kAXTitleAttribute, kAXHelpAttribute] {
                    if let name = attribute(button, key) as? String, isLeaveButton(name) {
                        return true
                    }
                }
                return false
            },
            children: { elements($0, kAXChildrenAttribute, limit: $1) })
    }

    /// Keep the tree walk independent from the accessibility API so tests
    /// can cover tabs, iframes and pre-join screens without touching Chrome.
    static func confirmsCall<Node>(
        windows: [Node], roleOf: (Node) -> String?, urlOf: (Node) -> URL?,
        isLeave: (Node) -> Bool, children: (Node, Int) -> [Node]
    ) -> Bool {
        confirmedRoom(windows: windows, roleOf: roleOf, urlOf: urlOf, isLeave: isLeave,
                      children: children) != nil
    }

    static func confirmedRoom<Node>(
        windows: [Node], roleOf: (Node) -> String?, urlOf: (Node) -> URL?,
        isLeave: (Node) -> Bool, children: (Node, Int) -> [Node]
    ) -> Int? {
        confirmedCode(windows: windows, roleOf: roleOf, urlOf: urlOf, isLeave: isLeave,
                      children: children)?.hashValue
    }

    private static func confirmedCode<Node>(
        windows: [Node], roleOf: (Node) -> String?, urlOf: (Node) -> URL?,
        isLeave: (Node) -> Bool, children: (Node, Int) -> [Node]
    ) -> String? {
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(650))
        // Search breadth first. A non-Meet page is a leaf. Never descend
        // into its content or use a button from one tab to validate another.
        var queue = windows.map { (element: $0, room: String?.none) }
        var index = 0
        while index < queue.count && index < 1400 && ContinuousClock.now < deadline {
            let item = queue[index]
            index += 1
            let element = item.element
            guard let role = roleOf(element) else { continue }
            var room = item.room
            if role == "AXWebArea" {
                guard room == nil, let url = urlOf(element), isRoom(url) else { continue }
                room = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            } else if role == kAXButtonRole || role == kAXMenuButtonRole {
                if let room, isLeave(element) { return room }
                continue
            } else if (room == nil && role == kAXToolbarRole)
                        || [kAXStaticTextRole, kAXTextFieldRole, kAXTextAreaRole,
                            kAXImageRole, kAXMenuBarRole].contains(role) {
                continue
            }
            let remaining = 1400 - queue.count
            if remaining > 0 {
                queue.append(contentsOf: children(element, min(128, remaining))
                    .map { ($0, room) })
            }
        }
        return nil
    }

    private static func documentURL(_ element: AXUIElement) -> URL? {
        let value = attribute(element, kAXURLAttribute)
        if let url = value as? URL { return url }
        if let text = value as? String { return URL(string: text) }
        return nil
    }

    private static func elements(_ element: AXUIElement, _ key: String, limit: Int) -> [AXUIElement] {
        var array: CFArray?
        guard AXUIElementCopyAttributeValues(element, key as CFString, 0, limit, &array) == .success
        else { return [] }
        return array as? [AXUIElement] ?? []
    }

    private static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success
        else { return nil }
        return value
    }
}
