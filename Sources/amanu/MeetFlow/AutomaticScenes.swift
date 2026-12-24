import CoreGraphics
import Foundation

/// One worker, one call. Each observation requires fresh evidence and each
/// scene needs two stable samples. Losing the signal resets the comparison.
struct AutomaticScenes {
    typealias Scan = @Sendable (String, ShareWindow.Identity?) async -> ShareWindow.Observation
    enum State: Equatable, Sendable {
        case waiting, presenting, unavailable, screenPermission, browserPermission, cooling
    }

    /// A fallback check can require a screenshot and two Vision requests
    /// even on a call without slides. Only active shares need rapid polling.
    enum Pace: Sendable {
        case regular, reduced, paused

        init(thermal: ProcessInfo.ThermalState, lowPower: Bool) {
            if thermal == .critical { self = .paused }
            else if thermal == .serious || lowPower { self = .reduced }
            else { self = .regular }
        }

        static var current: Self {
            let mac = ProcessInfo.processInfo
            return Self(thermal: mac.thermalState, lowPower: mac.isLowPowerModeEnabled)
        }

        func interval(after state: State) -> Duration {
            switch state {
            case .presenting: return .seconds(self == .regular ? 3 : 6)
            case .waiting, .unavailable: return .seconds(self == .regular ? 6 : 12)
            case .screenPermission, .browserPermission: return .seconds(15)
            case .cooling: return .seconds(6)
            }
        }

        func observe(_ family: String, pinned: ShareWindow.Identity?, scan: Scan) async -> ShareWindow.Observation {
            guard self != .paused else { return .cooling }
            return await scan(family, pinned)
        }
    }
    private(set) var pinned: ShareWindow.Identity?
    private var sampler = SceneSampler()

    init(pinned: ShareWindow.Identity? = nil) { self.pinned = pinned }

    mutating func update(_ observation: ShareWindow.Observation, seconds: Int,
                         recognize: ((CGImage) -> String?)? = nil) -> (State, [MeetingScene]?) {
        if case .presentation(let identity, let image) = observation,
           pinned == nil || pinned == identity {
            pinned = identity
            let scenes: [MeetingScene]?
            if let recognize {
                scenes = sampler.sample(image, seconds: seconds, recognize: recognize)
            } else {
                scenes = sampler.sample(image, seconds: seconds)
            }
            return (.presenting, scenes?.map { scene in
                var tagged = scene
                tagged.automatic = true
                return tagged
            })
        }
        sampler.endPresentation()
        switch observation {
        case .cooling: return (.cooling, nil)
        case .needsScreenAccess: return (.screenPermission, nil)
        case .needsMeetAccess: return (.browserPermission, nil)
        case .waiting: return (.waiting, nil)
        case .unavailable, .presentation: return (.unavailable, nil)
        }
    }
}
