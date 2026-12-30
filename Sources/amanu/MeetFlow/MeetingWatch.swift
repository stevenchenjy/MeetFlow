import Foundation

/// One invitation per call. No audio is acquired by this class. A button click
/// can only approve the source that is still present on the next observation.
@MainActor
final class MeetingWatch {
    typealias Signal = MicActivityMonitor.Result
    typealias Settings = Config.AutoRecordSettings
    var ask: ((String, @escaping (Bool) -> Void) -> Void)?
    var dismiss: (() -> Void)?
    var approvalLost: (() -> Void)?
    var verifiedTab: ((Int) -> Void)?
    var linkedTabIsLive: ((Int) -> Bool)?
    private(set) var status = "Watching for meetings"
    private(set) var sourceStatus = "Checking for call end"

    enum Action: Equatable { case none, start(String, String), stop, lostMeet }

    private struct Call: Hashable {
        let family: String
        let room: Int?
        init(_ family: String, _ mic: Signal?) {
            self.family = family
            room = family == GoogleMeetMonitor.bundleID ? mic?.meetRoom : nil
        }
    }
    private struct Invitation {
        let id = UUID()
        let call: Call
        let shown: Date
        var approved: Bool?
        var recheckingSince: Date?
    }
    private var candidate: (call: Call, since: Date)?
    private var invitation: Invitation?
    private var handled = Set<Call>()
    private var absentSince: [Call: Date] = [:]
    private var recording: Call?
    var recordedFamily: String? { recording?.family }
    private var linked = false
    private var verified = false
    private var missingSince: Date?
    // A Chrome input belongs to the browser, so it can only buy a short
    // recovery interval. Only the room or its live tab can renew that interval.
    private var chromeInput: MicActivityMonitor.ChromeInput?
    private var hiddenSince: Date?
    private static let hiddenGrace: TimeInterval = 60
    private static let approvalGrace: TimeInterval = 4

    func cancelInvitation() {
        candidate = nil
        guard invitation != nil else { return }
        invitation = nil
        dismiss?()
    }

    func reset() {
        handled.removeAll()
        absentSince.removeAll()
        end()
    }

    func begin(_ family: String, mic: Signal? = nil) {
        cancelInvitation()
        let call = Call(family, mic)
        recording = call
        verified = mic?.families.contains(family) == true
        hiddenSince = nil
        chromeInput = verified && call.room != nil ? mic?.singleChromeInput : nil
        if verified, let room = call.room { verifiedTab?(room) }
        linked = verified || mic?.outputFamilies.contains(family) == true
            || (family == GoogleMeetMonitor.bundleID && mic?.meetStatus != nil)
        missingSince = nil
        sourceStatus = verified ? "Auto-stop on" : "Checking for call end"
        handled.insert(call)
        absentSince[call] = nil
    }

    func end(rearm: Bool = false) {
        cancelInvitation()
        chromeInput = nil
        hiddenSince = nil
        // Verified Meet rooms rearm only after the audio gap tracked in poll.
        // Losing a Leave control can otherwise pop the prompt on every tab switch.
        if rearm, let recording, recording.room == nil {
            handled.remove(recording)
            absentSince[recording] = nil
        }
        recording = nil
        missingSince = nil
    }

    /// Ignore a brief audio route change. An unknown Core Audio read cannot
    /// confirm either a new meeting or the end of an existing one.
    func poll(_ mic: Signal, settings: Settings, now: Date,
              session: AutoRecordedSession?, mayAsk: Bool) -> Action {
        guard mic.available else {
            cancelInvitation()
            absentSince.removeAll()
            chromeInput = nil
            missingSince = nil
            sourceStatus = "Checking for call end"
            status = "Waiting for call audio"
            return .none
        }
        let present = Set(mic.families.map { Call($0, mic) })
        for call in handled {
            // While Chrome still has audio a missing AX room is ambiguous.
            // Keep the choice even after Skip, manual stop or a lost link.
            let hiddenMeet = call.room != nil && mic.meetStatus != nil && mic.meetRoom == nil
            if present.contains(call) || hiddenMeet || (recording == call && call.room == nil) {
                absentSince[call] = nil
            } else if now.timeIntervalSince(absentSince[call, default: now]) >= settings.stopDelay {
                handled.remove(call)
                absentSince[call] = nil
            } else if absentSince[call] == nil {
                absentSince[call] = now
            }
        }

        if let session {
            cancelInvitation()
            return monitor(mic, session: session, now: now, delay: settings.stopDelay)
        }
        if recording != nil { end() }
        // Keep the same panel during a brief AX miss. A click still needs
        // fresh confirmation of that exact room before acquiring any audio.
        if let offered = invitation, offered.call.room != nil, offered.approved != false,
           settings.enabled, mayAsk, settings.callApps.contains(offered.call.family),
           now.timeIntervalSince(offered.shown) < 60 {
            if let since = offered.recheckingSince, now.timeIntervalSince(since) >= Self.approvalGrace {
                cancelInvitation()
                if offered.approved == true { approvalLost?() }
            } else if present.isEmpty, mic.meetStatus == .unverified {
                invitation?.recheckingSince = offered.recheckingSince ?? now
                status = "Checking the Meet room"
                return .none
            } else {
                invitation?.recheckingSince = nil
            }
        }
        guard settings.enabled, mayAsk, mic.active, present.count == 1,
              let call = present.first, settings.callApps.contains(call.family),
              let name = MeetFlowProfile.sources.first(where: { $0.1 == call.family })?.0 else {
            cancelInvitation()
            if !settings.enabled { status = "Meeting prompts off" }
            else if !mayAsk { status = "Allow microphone access in Setup" }
            else if present.count > 1 { status = "Multiple calls detected. Choose an audio source." }
            else if mic.meetStatus == .needsAccessibility { status = "Allow Accessibility for Google Meet in Setup" }
            else { status = "Watching for meetings" }
            return .none
        }
        if let offered = invitation {
            if offered.call != call {
                cancelInvitation()
            } else if now.timeIntervalSince(offered.shown) >= 60 || offered.approved == false {
                cancelInvitation()
                status = "Meeting skipped"
                return .none
            } else if offered.approved == true {
                cancelInvitation()
                status = "Starting recording"
                return .start(call.family, name)
            } else {
                return .none
            }
        }
        guard !handled.contains(call) else {
            status = "Use Record now to record this call"
            return .none
        }
        if candidate?.call != call { candidate = (call, now) }
        guard let candidate, now.timeIntervalSince(candidate.since) >= settings.startDelay else {
            status = "Checking for a meeting"
            return .none
        }
        let offer = Invitation(call: call, shown: now)
        invitation = offer
        handled.insert(call)
        self.candidate = nil
        status = "Waiting for your choice"
        ask?(name) { [weak self] record in
            guard let self, self.invitation?.id == offer.id, self.invitation?.approved == nil else { return }
            self.invitation?.approved = record
        }
        return .none
    }

    private func monitor(_ mic: Signal, session: AutoRecordedSession,
                         now: Date, delay: TimeInterval) -> Action {
        guard var call = recording else { return .none }
        let browser = call.family == GoogleMeetMonitor.bundleID
        let confirmed = mic.families.contains(call.family)
        if browser, confirmed {
            if let room = call.room, let current = mic.meetRoom, current != room {
                // Never carry an approval into another verified Meet room.
                return .stop
            }
            if call.room == nil {
                call = Call(call.family, mic)
                recording = call
                handled.insert(call)
            }
            if let room = call.room, mic.meetRoom == room { verifiedTab?(room) }
        }
        verified = verified || confirmed
        let hasAudio = browser ? mic.meetStatus != nil : mic.outputFamilies.contains(call.family)
        linked = linked || confirmed || hasAudio
        guard linked else {
            sourceStatus = "No call signal · Stop manually"
            status = sourceStatus
            return .none
        }
        // Unverified, manually selected Chrome (including a floating call)
        // can only be tracked by audio. For a verified room the Leave control
        // is stronger evidence than music coming from another browser tab.
        let followRoom = browser && verified
        // No new input can inherit approval while the tab is hidden. Even
        // a recent heartbeat might predate a device change or a hang-up.
        if followRoom, let room = call.room {
            if confirmed {
                hiddenSince = nil
                chromeInput = mic.singleChromeInput
            } else {
                if mic.meetStatus != .unverified || mic.singleChromeInput != chromeInput {
                    chromeInput = nil
                }
                if mic.meetStatus == .unverified, linkedTabIsLive?(room) == true {
                    hiddenSince = nil
                    missingSince = nil
                    sourceStatus = "Meet tab linked · Auto-stop on"
                    status = "Meeting in progress"
                    return .none
                }
                if chromeInput != nil {
                    let since = hiddenSince ?? now
                    hiddenSince = since
                    // Include the usual countdown in the one-minute cap.
                    let grace = max(0, Self.hiddenGrace - delay)
                    if now.timeIntervalSince(since) < grace {
                        missingSince = nil
                        sourceStatus = "Meet hidden · Call audio connected"
                        status = "Return to Meet to confirm the call"
                        return .none
                    }
                    missingSince = since.addingTimeInterval(grace)
                }
            }
        }
        if confirmed || (!followRoom && hasAudio) {
            missingSince = nil
            sourceStatus = browser && !verified ? "Auto-stop on audio disconnect" : "Auto-stop on"
            status = "Meeting in progress"
            return .none
        }
        if missingSince == nil { missingSince = now }
        var since = missingSince ?? now
        if !followRoom, let sound = session.lastSystemSoundAt { since = max(since, sound) }
        let elapsed = max(0, now.timeIntervalSince(since))
        if elapsed >= delay { return followRoom && hasAudio ? .lostMeet : .stop }
        let countdown = "Stopping in \(Int(ceil(delay - elapsed)))s"
        sourceStatus = followRoom ? "Meet not visible · " + countdown : countdown
        status = followRoom ? "Still on the call? Return to the Meet tab." : sourceStatus
        return .none
    }
}
