import CoreGraphics
import Foundation

/// One worker, one call. Each observation requires fresh evidence and each
/// scene needs two stable samples. Losing the signal resets the comparison.
struct AutomaticScenes {
    typealias Scan = @Sendable (String, ShareWindow.Identity?) async -> ShareWindow.Observation
    enum State: Equatable, Sendable {
        case waiting, presenting, unavailable, screenPermission, browserPermission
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
        case .needsScreenAccess: return (.screenPermission, nil)
        case .needsMeetAccess: return (.browserPermission, nil)
        case .waiting: return (.waiting, nil)
        case .unavailable, .presentation: return (.unavailable, nil)
        }
    }
}
