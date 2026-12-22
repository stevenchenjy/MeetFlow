import CoreGraphics
import Foundation
import os.lock

@MainActor
protocol MeetingFrameSource: AnyObject {
    func choose(onFrame: @escaping @Sendable (CGImage) -> Void,
                onState: @escaping @MainActor (WindowFrames.State) -> Void)
    func stop()
}
extension WindowFrames: MeetingFrameSource {}

/// One instance per opted-in recording. No screen permission or selection
/// survives a pause, stop, removal or switch to a different call.
@MainActor
final class MeetingScreen {
    enum Mode: Equatable { case ready, choosing, streaming, failed }
    struct Status: Equatable {
        var mode: Mode = .ready
        var count = 0
    }

    private let source: any MeetingFrameSource
    private let started: Date
    private var token: UUID?
    private var scenes: [MeetingScene] = []
    private(set) var status = Status()
    var changed: (Status) -> Void = { _ in }

    init(started: Date, source: any MeetingFrameSource = WindowFrames()) {
        self.started = started
        self.source = source
    }

    func choose() {
        guard token == nil else { return }
        let id = UUID()
        token = id
        status.mode = .choosing
        changed(status)
        let earlier = scenes
        let sampler = OSAllocatedUnfairLock(initialState: SceneSampler())
        source.choose(onFrame: { [weak self, started] frame in
            let seconds = max(0, Int(Date().timeIntervalSince(started)))
            guard let fresh = sampler.withLock({ $0.sample(frame, seconds: seconds) }) else { return }
            Task { @MainActor [weak self] in
                guard let self, self.token == id, self.status.mode == .streaming else { return }
                self.scenes = Array((earlier + fresh).suffix(6))
                self.status.count = self.scenes.count
                self.changed(self.status)
            }
        }, onState: { [weak self] state in
            guard let self, token == id else { return }
            switch state {
            case .streaming: status.mode = .streaming
            case .ended, .cancelled, .failed:
                token = nil
                status.mode = state == .failed ? .failed : .ready
            }
            changed(status)
        })
    }

    func finish(discard: Bool = false) {
        token = nil
        source.stop()
        if discard { scenes = [] }
        status = Status(count: scenes.count)
        changed(status)
    }

    func takeScenes() -> [MeetingScene] {
        let result = scenes
        finish(discard: true)
        return result
    }
}
