import Foundation

/// A source choice applies only to manual starts from the window. The watcher,
/// external commands and cold-path retries never inherit that choice.
enum ManualRecording {
    enum Plan: Equatable {
        case start(family: String, name: String)
        case verifyChrome
        case confirmChrome
        case blocked(String)
    }

    static func plan(
        selected: String?, allowed: [String],
        retry: Bool = false, detect: () -> MicActivityMonitor.Result
    ) -> Plan {
        func source(_ family: String) -> Plan {
            guard allowed.contains(family),
                  let entry = MeetFlowProfile.sources.first(where: { $0.1 == family }) else {
                return .blocked("This app is unavailable. Choose another app under Audio source.")
            }
            let name = family == GoogleMeetMonitor.bundleID ? "Google Chrome" : entry.0
            return .start(family: family, name: name)
        }
        if let selected { return source(selected) }
        let result = detect()
        // A second observation can only confirm the browser that was originally
        // detected. Never let a different call take over a delayed click.
        if retry, result.families != [GoogleMeetMonitor.bundleID], !result.families.isEmpty {
            return .blocked("The call changed. Choose the app you want to record and try again.")
        }
        if result.families.count > 1 {
            return .blocked("Multiple meeting apps are active. Choose one in Audio source and try again.")
        }
        if let family = result.families.first { return source(family) }
        if allowed.contains(GoogleMeetMonitor.bundleID) {
            if result.meetStatus == .unverified && !retry { return .verifyChrome }
            if result.meetStatus == .needsAccessibility || result.meetStatus == .unverified {
                return .confirmChrome
            }
        }
        return .blocked("No call detected. Join the meeting, choose its app in Audio source and press Record now.")
    }

    static func message(for error: Error, app: String?) -> String {
        guard let failure = error as? RecordingSession.StartFailure else {
            return "Recording could not start. Check the recordings folder and free storage."
        }
        switch failure {
        case .systemAudio(SystemAudioRecorder.RecorderError.missingTarget):
            return "No audio connection to \(app ?? "the selected app"). Join the call with computer audio and retry."
        case .systemAudio(SystemAudioRecorder.RecorderError.ambiguousTarget):
            return "Choose one meeting app in Audio source and retry."
        case .systemAudio:
            return "System audio could not start. In Setup, click Play test tone and allow system audio for MeetFlow."
        case .microphone:
            return "Microphone unavailable. Check access in Setup and reconnect your microphone."
        }
    }
}
