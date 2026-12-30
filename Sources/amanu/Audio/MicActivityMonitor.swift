import Foundation

/// Answers "is there evidence of a call right now?" — the signal that
/// starts and ends an automatic recording.
///
/// It asks Core Audio which *processes* are running input rather than whether
/// the device is busy. That distinction is the whole design: our own capture
/// holds the input device too, and a monitor that couldn't tell the difference
/// would see its own recording as evidence of an ongoing meeting and never
/// stop (mygranola did exactly that before the per-process check — three
/// back-to-back recordings, about fifteen hours overnight, until the hard
/// duration cap ended them).
///
/// Attribution is deliberately by whitelist, not blacklist. "Some app opened
/// the mic" fires for dictation, Voice Memos, a browser tab checking levels —
/// and every false positive is a recording of something that isn't a meeting.
/// A missed meeting costs one click; a false one costs an unwanted recording of
/// whatever was in the room.
enum MicActivityMonitor {

    /// Never a meeting, whatever the config says. Dictation tools hold the mic
    /// for exactly as long as you speak, which is indistinguishable from a call
    /// by any timing rule.
    private static let alwaysIgnored: Set<String> = [
        "com.apple.VoiceMemos",
        "com.apple.assistantd",
        "com.apple.Siri",
        "com.apple.speech.SpeechRecognitionCore.speechrecognitiond",
        "com.apple.SpeechRecognitionCore.speechrecognitiond",
        "com.prakashjoshipax.VoiceInk",
    ]

    /// Match the installed applications, including their audio helpers.
    /// Additional hosts can be enabled explicitly in the settings.
    static let defaultCallApps = [
        "us.zoom.",
        "com.larksuite.macos.lark",
        "com.tencent.meeting",
        "com.tencent.tencentmeeting",
        GoogleMeetMonitor.bundleID,
    ]

    static func excludedZoomProcess(_ bundleID: String) -> Bool {
        ["us.zoom.ZoomClips", "us.zoom.ZoomPhone"].contains {
            bundleID == $0 || bundleID.hasPrefix($0 + ".")
        }
    }

    static func isStableChrome(_ bundleID: String) -> Bool {
        let chrome = GoogleMeetMonitor.bundleID
        return bundleID == chrome || bundleID == chrome + ".helper"
            || bundleID.hasPrefix(chrome + ".helper.")
    }

    private static func chrome(_ process: AudioProcesses.Process) -> Bool {
        process.bundleID.hasPrefix(GoogleMeetMonitor.bundleID)
            || (process.bundleID.isEmpty && process.name.hasPrefix("Google Chrome"))
    }

    private static func eligible(
        _ process: AudioProcesses.Process, apps: [String], ignoring: [String]
    ) -> Bool {
        guard process.runningInput || (chrome(process) && process.runningOutput),
              !alwaysIgnored.contains(process.bundleID), !excludedZoomProcess(process.bundleID),
              !ignoring.contains(process.bundleID), !ignoring.contains(process.name)
        else { return false }
        if chrome(process) {
            // A stable Chrome window cannot verify a Beta/Canary session.
            guard isStableChrome(process.bundleID),
                  !ignoring.contains(GoogleMeetMonitor.bundleID) else { return false }
        }
        return apps.isEmpty || AudioProcesses.belongs(process, to: apps)
    }

    /// Ephemeral identifiers only. A browser process can host many tabs.
    /// This can corroborate continuity after approval, never authorize a call.
    struct ChromeInput: Hashable {
        let pid: Int32
        let object: UInt32
    }

    struct Result {
        /// Native input, or Chrome audio in a verified Meet call.
        var active: Bool
        /// Human-readable names of those processes, for the menu and the log.
        var names: [String]
        /// Bundle-id families of those processes — what the system-audio tap
        /// is pointed at, so the far-end track carries the call and not the
        /// music playing next to it.
        var families: [String]
        /// Everything holding the mic, including what we filtered out. Useful
        /// when explaining "why isn't it recording" without a debugger.
        var allHolders: [String]
        /// Only set when a permitted Chrome audio client is active.
        var meetStatus: GoogleMeetMonitor.Status?
        var meetRoom: Int?
        var available = true
        // An output stream alone never triggers an invitation. It can keep
        // a call alive while its microphone is muted or disconnected.
        var outputFamilies: Set<String> = []
        var singleChromeInput: ChromeInput?
    }

    /// - Parameters:
    ///   - callApps: bundle-id prefixes or app names that count as a meeting. Empty means
    ///     any process counts (minus the ignore lists) — the old, jumpier
    ///     behaviour, kept because it's the right answer for someone whose call
    ///     app isn't in any list.
    ///   - ignoring: extra bundle ids or process names to never count.
    static func check(callApps: [String], ignoring: [String] = []) -> Result {
        guard let processes = AudioProcesses.all() else {
            // No per-process view: we cannot separate our own capture from
            // anyone else's, and a monitor that mistakes itself for a meeting
            // is worse than no monitor. Auto-record simply stays off.
            GoogleMeetMonitor.invalidate()
            return Result(active: false, names: [], families: [], allHolders: [], available: false)
        }

        let needsMeet = processes.contains {
            chrome($0) && eligible($0, apps: callApps, ignoring: ignoring)
        }
        if !needsMeet { GoogleMeetMonitor.invalidate() }
        let meet = needsMeet ? GoogleMeetMonitor.observation() : nil
        var result = evaluate(processes: processes, callApps: callApps, ignoring: ignoring,
                              meetStatus: meet?.status ?? .unverified)
        result.meetRoom = meet?.room
        return result
    }

    /// The judgement itself, over a given list of processes — the same rule,
    /// without asking the system, so it can be tested.
    static func evaluate(
        processes: [AudioProcesses.Process],
        callApps: [String],
        ignoring: [String] = [],
        meetStatus: GoogleMeetMonitor.Status = .unverified
    ) -> Result {
        var names: [String] = []
        var families: [String] = []
        var browser: GoogleMeetMonitor.Status?
        var chromeInputs = Set<ChromeInput>()
        for holder in processes where eligible(holder, apps: callApps, ignoring: ignoring) {
            if chrome(holder) {
                browser = meetStatus
                if holder.runningInput, holder.pid > 0, holder.object != 0 {
                    chromeInputs.insert(ChromeInput(pid: holder.pid, object: holder.object))
                }
                continue
            }
            names.append(holder.name)
            if let family = AudioProcesses.family(of: holder, knownApps: callApps),
               !families.contains(family) {
                families.append(family)
            }
        }
        // Keep both identities when calls overlap. The automatic trigger
        // waits for a unique source and manual start can explain the conflict.
        if browser == .inCall {
            names.append("Google Meet")
            families.append(GoogleMeetMonitor.bundleID)
        }
        return Result(
            active: families.count == 1,
            names: names,
            families: families,
            allHolders: processes.filter(\.runningInput).map(\.name),
            meetStatus: browser,
            outputFamilies: Set(AudioProcesses.matching(families: callApps, in: processes)
                .filter(\.runningOutput).compactMap { AudioProcesses.family(of: $0, knownApps: callApps) }),
            singleChromeInput: chromeInputs.count == 1 ? chromeInputs.first : nil)
    }
}
