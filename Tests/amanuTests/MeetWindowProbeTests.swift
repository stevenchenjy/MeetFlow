import Foundation
import Testing

@testable import amanu

struct MeetWindowProbeTests {
    private struct Node {
        let role: String
        var label: String = ""
        var children: [Node] = []
    }
    private let frame = CGRect(x: -890, y: 100, width: 800, height: 560)
    private let room = "https://meet.google.com/abc-defg-hij?authuser=2"
    private let leave = Node(role: "AXButton", label: "Leave call")
    private let presenting = Node(role: "AXGroup", label: "Alice is presenting")

    private func check(_ nodes: [Node], finalURL: String? = nil, viewport: CGRect? = nil,
                       finalViewport: CGRect? = nil) -> MeetWindowProbe.Match? {
        var reads = 0
        return MeetWindowProbe.inspect(
            window: Node(role: "AXWindow", children: nodes), frame: frame,
            deadline: ContinuousClock.now.advanced(by: .seconds(5)), role: { $0.role },
            url: { node in
                reads += 1
                if reads > 1, let finalURL { return URL(string: finalURL) }
                return URL(string: node.label)
            }, bounds: { _ in
                if reads > 1, let finalViewport { return finalViewport }
                return viewport ?? frame
            }, labels: { [$0.label] }, children: { $0.children })
    }

    @Test("Only a visible Meet page with a leave control inside its own document qualifies")
    func document() {
        let toolbar = Node(role: "AXToolbar", children: [leave])
        let valid = Node(role: "AXWebArea", label: room, children: [toolbar, presenting])
        let outside = Node(role: "AXWebArea", label: "https://example.org", children: [valid])
        #expect(check([valid]) == MeetWindowProbe.Match(room: "abc-defg-hij", evidence: .remote, viewport: frame))
        #expect(check([outside]) == nil)
        #expect(check([valid, outside]) == nil)
        #expect(check([valid, valid]) == nil)
        #expect(check([leave, Node(role: "AXWebArea", label: room)]) == nil)
        #expect(check([Node(role: "AXWebArea", label: room, children: [valid])]) == nil)
        #expect(check([valid], finalURL: "https://meet.google.com/zzz-zzzz-zzz") == nil)
        #expect(check([valid], finalURL: "https://example.org") == nil)
    }

    @Test("A grouped tab needs a single visible room and controls inside its document")
    func groupedTabs() {
        let tab = Node(role: "AXRadioButton", label: "Other tab is presenting", children: [leave])
        let control = Node(role: "AXButton", label: "Sam is presenting")
        let valid = Node(role: "AXWebArea", label: room, children: [control, leave])
        let unrelated = Node(role: "AXWebArea", label: "https://example.org", children: [control, leave])
        func group(_ nodes: [Node]) -> Node { Node(role: "AXTabGroup", children: [tab] + nodes) }
        #expect(check([group([valid])])?.evidence == .remote)
        #expect(check([group([Node(role: "AXWebArea", label: room, children: [leave])])])?.evidence == ShareEvidence.Verdict.none)
        #expect(check([group([Node(role: "AXWebArea", label: room)])]) == nil)
        #expect(check([group([unrelated])]) == nil)
        #expect(check([valid, group([unrelated])]) == nil)
        #expect(check([group([valid])], finalViewport: frame.insetBy(dx: 0, dy: 4)) == nil)
    }

    @Test("Browser controls are cropped out in image pixels on a second display")
    func viewportCrop() {
        let pixels = CGSize(width: 1200, height: 840)
        let page = CGRect(x: -889, y: 181, width: 798, height: 478)
        #expect(ShareWindow.cropRect(viewport: page, frame: frame, pixels: pixels)
            == CGRect(x: 2, y: 122, width: 1196, height: 716))
        #expect(ShareWindow.cropRect(viewport: .zero, frame: frame, pixels: pixels) == nil)
        #expect(ShareWindow.cropRect(viewport: frame.offsetBy(dx: 8, dy: 0), frame: frame, pixels: pixels) == nil)
    }

    @Test("Chat, text and embedded documents do not provide presentation status")
    func presentationSources() {
        let chat = Node(role: "AXGroup", label: "In-call messages", children: [presenting])
        let text = Node(role: "AXStaticText", label: presenting.label)
        let embedded = Node(role: "AXWebArea", label: room, children: [presenting])
        let page = Node(role: "AXWebArea", label: room, children: [leave, chat, text, embedded])
        #expect(check([page]) == MeetWindowProbe.Match(room: "abc-defg-hij", evidence: .none, viewport: frame))
        let local = Node(role: "AXButton", label: "Stop presenting")
        let combined = Node(role: "AXWebArea", label: room, children: [leave, local, presenting])
        #expect(check([combined]) == MeetWindowProbe.Match(room: "abc-defg-hij", evidence: .local, viewport: frame))
    }

    @Test("Allow frame rounding on a second display but reject unrelated or off-viewport pages")
    func geometry() {
        #expect(MeetWindowProbe.aligned(frame, with: frame.offsetBy(dx: 1.5, dy: -1)))
        #expect(!MeetWindowProbe.aligned(frame, with: frame.offsetBy(dx: 8, dy: 0)))
        #expect(!MeetWindowProbe.aligned(frame, with: frame.insetBy(dx: 0, dy: 4)))
        let valid = Node(role: "AXWebArea", label: room, children: [leave])
        #expect(check([valid], viewport: frame.offsetBy(dx: 0, dy: frame.height)) == nil)
        #expect(check([valid], viewport: CGRect(x: -850, y: 200, width: 240, height: 120)) == nil)
    }
}
