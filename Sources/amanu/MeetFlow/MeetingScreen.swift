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
        var linkedTab = false
    }

    private let source: any MeetingFrameSource
    private let started: Date
    private var token: UUID?
    private var loop: Task<Void, Never>?
    private var automaticFamily: String?
    private var tabBridge: MeetTabBridge?
    private var tabRenewal: Task<Void, Never>?
    private var tabPacket: MeetTabBridge.Packet?
    private var tabOffered = false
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

    deinit {
        loop?.cancel()
        tabRenewal?.cancel()
        tabBridge?.revoke()
    }

    /// Only a verified room can receive a grant. If the companion is absent,
    /// the normal automatic capture path is unchanged.
    func offerTabLink(room: String) {
        guard !tabOffered, automaticFamily == GoogleMeetMonitor.bundleID, monitoring,
              Config.autoScenesEnabled() else { return }
        tabOffered = true
        guard let bridge = MeetTabBridge(room: room), bridge.renew(pacing()) else { return }
        tabBridge = bridge
        tabRenewal = Task { [weak self] in
            while !Task.isCancelled {
                let packet = await Task.detached(priority: .utility) { bridge.receive() }.value
                guard !Task.isCancelled, self?.updateTab(bridge, packet: packet) == true else { return }
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
    }

    private func updateTab(_ bridge: MeetTabBridge, packet: MeetTabBridge.Packet?) -> Bool {
        guard tabBridge?.session == bridge.session, let family = automaticFamily else { return false }
        guard Config.autoScenesEnabled() else {
            scenes.removeAll { $0.automatic == true }
            finish()
            return false
        }
        guard bridge.renew(pacing()) else {
            bridge.revoke()
            tabPacket = nil
            return false
        }
        tabPacket = packet
        if packet != nil, !status.linkedTab {
            // Discard any outstanding native capture and start a new sampler.
            // Earlier approved highlights survive. A lost bridge will wait
            // for reconnection and never fall back to a different window.
            loop?.cancel()
            startWorker(family: family, tabOnly: true)
        }
        return true
    }

    func hasLiveTab(identity: Int) -> Bool {
        guard let packet = freshTabPacket, packet.room.hashValue == identity else { return false }
        return Config.autoScenesEnabled()
    }

    private var freshTabPacket: MeetTabBridge.Packet? {
        guard let packet = tabPacket, packet.fresh(Date()) else { return nil }
        return packet
    }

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
        startWorker(family: family, tabOnly: false)
    }

    private func startWorker(family: String, tabOnly: Bool) {
        let id = UUID()
        token = id
        let earlier = scenes
        let allowed = Home.current
        loop = Task.detached(priority: .utility) { [weak self, started, pinned, scan, pacing] in
            await Home.$scoped.withValue(allowed) {
                var sampler = AutomaticScenes(pinned: tabOnly ? nil : pinned)
                while !Task.isCancelled, Config.autoScenesEnabled() {
                    let clock = ContinuousClock.now
                    let pace = pacing()
                    // Release the full frame and transient OCR objects before
                    // publishing or sleeping. Keep only the selected JPEGs.
                    let mode: AutomaticScenes.State
                    let selected: [MeetingScene]?
                    do {
                        let frame: ShareWindow.Observation
                        if tabOnly {
                            if pace == .paused { frame = .cooling }
                            else if let packet = await self?.freshTabPacket {
                                frame = autoreleasepool { packet.observation() }
                            } else { frame = .unavailable }
                        } else {
                            frame = await pace.observe(family, pinned: sampler.pinned, scan: scan)
                        }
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
        status.linkedTab = tabOnly
        status.mode = .automatic(.waiting)
        changed(status)
    }

    private func publish(_ mode: AutomaticScenes.State, _ result: [MeetingScene]?,
                         pinned identity: ShareWindow.Identity?, id: UUID) {
        guard id == token, Config.autoScenesEnabled() else { return }
        if !status.linkedTab { pinned = identity }
        if let result, !status.linkedTab || freshTabPacket?.presenting == true { scenes = result }
        let next = Status(mode: .automatic(mode), count: scenes.count, linkedTab: status.linkedTab)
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
        tabRenewal?.cancel()
        tabRenewal = nil
        tabBridge?.revoke()
        tabBridge = nil
        tabPacket = nil
        tabOffered = false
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
