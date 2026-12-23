import CoreGraphics
import Testing

@testable import amanu

struct ShareEvidenceTests {
    @Test("A named presenter or viewer banner is evidence of a remote share", arguments: [
        "Alice is presenting", " Alice Wong (Presentation) ", "Sam (Guest) is presenting to everyone",
        "Jon Li (presenting)", "Zoë García is sharing her screen", "Alice is sharing a window.",
        "John is currently sharing his entire screen", "You are viewing Alex’s screen",
        "You're viewing Alex's shared screen", "Viewing Priya's screen View Options",
        "David O'Neill is now sharing content", "张三 正在共享屏幕", "您正在观看小李的屏幕"
    ])
    func present(_ label: String) {
        #expect(ShareEvidence.classify([label]) == .remote)
    }

    @Test("Sharing controls, requests, old notifications and chat do not start sampling", arguments: [
        "Present now", "Share Screen", "Request to share", "Presentation", "Presenter view",
        "You can now share your screen", "Anyone can present", "Allow Alice to share her screen?",
        "Alice stopped presenting", "Alice is no longer presenting", "Alice was sharing her screen",
        "Alice will be presenting", "Alice is presenting tomorrow", "Alice is presenting?",
        "Maya: Alice is presenting", "Bob said Alice is presenting", "Is Alice presenting?",
        "Alice\nis presenting", "Alice's screen", "Alice's presentation", "开始共享屏幕", "小李已停止共享屏幕"
    ])
    func reject(_ label: String) {
        #expect(ShareEvidence.classify([label]) == .none)
    }

    @Test("Local share evidence overrides even a remote presenter badge", arguments: [
        "You are presenting", "You’re sharing your screen", "Your screen is being shared",
        "Stop presenting", "Stop Share", "您正在共享屏幕", "停止共享"
    ])
    func local(_ label: String) {
        #expect(ShareEvidence.classify(["Alice is presenting", label]) == .local)
        #expect(ShareEvidence.classify([label, "Bob (Presentation)"]) == .local)
    }

    @Test("Only tightly spaced OCR fragments in the same row form a badge")
    func fragments() {
        let name = ("Alice", CGRect(x: 40, y: 10, width: 36, height: 15))
        let rest = ("is presenting", CGRect(x: 83, y: 12, width: 85, height: 13))
        #expect(ShareEvidence.classify(ShareEvidence.rows([rest, name])) == .remote)
        let distant = (rest.0, rest.1.offsetBy(dx: 100, dy: 0))
        let below = (rest.0, rest.1.offsetBy(dx: 0, dy: 20))
        #expect(ShareEvidence.classify(ShareEvidence.rows([name, distant])) == .none)
        #expect(ShareEvidence.classify(ShareEvidence.rows([name, below])) == .none)
        #expect(ShareEvidence.classify(["Alice", "is presenting"]) == .none)
    }
}
