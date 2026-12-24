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
    enum Mode: Equatable { case ready, choosing, streaming, failed, automatic(AutomaticScenes.State) }
    struct Status: Equatable {
        var mode: Mode = .ready
        var count = 0
    }

    private let source: any MeetingFrameSource
    private let started: Date
    private var token: UUID?
    private var loop: Task<Void, Never>?
    private var automaticFamily: String?
    private var pinned: ShareWindow.Identity?
    private let scan: AutomaticScenes.Scan
    private let pacing: @Sendable () -> AutomaticScenes.Pace
    var monitoring: Bool { loop != nil }
    private var scenes: [MeetingScene] = []
    private(set) var status = Status()
    var changed: (Status) -> Void = { _ in }

    init(started: Date, source: any MeetingFrameSource = WindowFrames(),
         pacing: @escaping @Sendable () -> AutomaticScenes.Pace = { .current },
         scan: @escaping AutomaticScenes.Scan = { await ShareWindow.observe($0, pinned: $1) }) {
        self.pacing = pacing
        self.scan = scan
        self.started = started
        self.source = source
    }

    deinit { loop?.cancel() }

    /// The opt-in is sampled once when audio starts. Enabling the preference
    /// later cannot expand a meeting that has already started.
    func beginAutomatic(families: [String]) {
        guard token == nil, families.count == 1, let family = families.first,
              MeetFlowProfile.sources.contains(where: { $0.1 == family }),
              Config.autoScenesEnabled() else { return }
        automaticFamily = family
        resumeAutomatic()
    }

    func resumeAutomatic() {
        guard token == nil, let family = automaticFamily, Config.autoScenesEnabled() else { return }
        let id = UUID()
        token = id
        let earlier = scenes
        let allowed = Home.current
        loop = Task.detached(priority: .utility) { [weak self, started, pinned, scan, pacing] in
            await Home.$scoped.withValue(allowed) {
                var sampler = AutomaticScenes(pinned: pinned)
                while !Task.isCancelled, Config.autoScenesEnabled() {
                    let clock = ContinuousClock.now
                    let pace = pacing()
                    // Release the full frame and transient OCR objects before
                    // publishing or sleeping. Keep only the selected JPEGs.
                    let mode: AutomaticScenes.State
                    let selected: [MeetingScene]?
                    do {
                        let frame = await pace.observe(family, pinned: sampler.pinned, scan: scan)
                        guard !Task.isCancelled, Config.autoScenesEnabled() else { break }
                        let elapsed = max(0, Int(Date().timeIntervalSince(started)))
                        (mode, selected) = autoreleasepool {
                            sampler.update(pacing() == .paused ? .cooling : frame, seconds: elapsed)
                        }
                    }
                    guard !Task.isCancelled else { return }
                    let result = selected.map { Array((earlier + $0).suffix(6)) }
                    await self?.publish(mode, result, pinned: sampler.pinned, id: id)
                    do {
                        try await Task.sleep(until: max(clock.advanced(by: pace.interval(after: mode)),
                                                        .now.advanced(by: .seconds(1))), clock: .continuous)
                    } catch { return }
                }
                await self?.revoke(id)
            }
        }
        status.mode = .automatic(.waiting)
        changed(status)
    }

    private func publish(_ mode: AutomaticScenes.State, _ result: [MeetingScene]?,
                         pinned identity: ShareWindow.Identity?, id: UUID) {
        guard id == token, Config.autoScenesEnabled() else { return }
        pinned = identity
        if let result { scenes = result }
        let next = Status(mode: .automatic(mode), count: scenes.count)
        if next != status { status = next; changed(status) }
    }

    private func revoke(_ id: UUID) {
        guard token == id else { return }
        scenes.removeAll { $0.automatic == true }
        finish()
    }

    func pause() {
        let family = automaticFamily
        finish()
        automaticFamily = family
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
        loop?.cancel()
        loop = nil
        automaticFamily = nil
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
