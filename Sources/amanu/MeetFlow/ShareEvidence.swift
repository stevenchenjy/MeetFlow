import CoreGraphics
import Foundation
import Vision

/// A positive signal must describe someone else's *current* share. A share
/// button, a participant's name and a slide full of text are insufficient.
/// Only call detect on a meeting window that was verified independently.
enum ShareEvidence {
    enum Verdict: Sendable, Equatable { case remote, local, none }

    // Bounded display names, including apostrophes, hyphens and guest labels.
    private static let person = #"(?!you\b|your\b|i\b|me\b|we\b|nobody\b|no one\b|who\b)(?:[\p{L}\p{N}][\p{L}\p{M}\p{N}.'-]{0,23} ){0,4}[\p{L}\p{N}][\p{L}\p{M}\p{N}.'-]{0,23}(?: \((?:guest|external)\))?"#
    private static let share = #"(?:(?:his|her|their|the|a|an) )?(?:entire )?(?:screen|window|tab|content|whiteboard|presentation)"#
    private static let local = [
        #"^(?:you are|you're|youre) (?:currently )?(?:presenting|sharing)(?: .*)?$"#,
        #"^(?:your (?:entire )?screen is being shared|stop (?:sharing|presenting|share)|you are viewing your (?:own )?screen)$"#,
        #"^(?:你|您|我)正在(?:共享|分享|演示|共用)|^停止(?:共享|分享|演示|共用)$"#
    ]
    private static let remote = [
        #"^(?:you are |you're |youre )?(?:now )?viewing "# + person + #"'s (?:shared )?(?:screen|window|whiteboard|presentation)(?: view options)?$"#,
        "^" + person + #" is (?:now |currently )?(?:presenting(?: to everyone)?|sharing "# + share + #"(?: with (?:you|everyone))?)$"#,
        "^" + person + #" \((?:presenting|presentation|sharing screen)\)$"#,
        #"^(?!(?:你|您|我)正在)[\p{L}\p{N}.'-]{1,32}正在(?:共享|分享|演示|共用)(?:他的|她的|自己的|其)?(?:屏幕|螢幕|画面|畫面|窗口|視窗|桌面)$"#,
        #"^(?:你|您)正在(?:观看|查看|檢視|觀看)[\p{L}\p{N}.'-]{1,32}(?:共享)?的(?:屏幕|螢幕|画面|畫面|桌面)$"#
    ]

    static func classify(_ labels: [String]) -> Verdict {
        var found = false
        for label in labels {
            guard (2...128).contains(label.count), !label.contains(where: \.isNewline) else { continue }
            let lower = label.lowercased()
            // Most accessibility nodes are unrelated controls. Skip the
            // pattern checks for them within the window probe's time budget.
            guard lower.contains("present") || lower.contains("shar") || lower.contains("viewing")
                || lower.contains("正在") || lower.contains("停止") else { continue }
            let normalized = lower.replacingOccurrences(of: "’", with: "'")
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
                .trimmingCharacters(in: CharacterSet(charactersIn: ".。"))
            let text = normalized.contains("正在") ? normalized.replacingOccurrences(of: " ", with: "") : normalized
            func matches(_ pattern: String) -> Bool {
                text.range(of: pattern, options: .regularExpression) != nil
            }
            // A local indicator takes precedence over stale remote labels.
            if local.contains(where: matches) { return .local }
            if !found && !matches(#"\b(?:said|says|asks?|asked|whether|if|think|thought|when|tomorrow|yesterday|why|not)\b"#)
                && remote.contains(where: matches) { found = true }
        }
        return found ? .remote : .none
    }

    /// Read banners only. The centre of the slide and most of the chat
    /// area are intentionally excluded. Both crops stay on this worker.
    static func detect(in image: CGImage) -> Verdict {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        guard width >= 320, height >= 180 else { return .none }
        var labels: [String] = []
        for rect in [CGRect(x: 0, y: 0, width: width, height: height * 0.24),
                     CGRect(x: 0, y: height * 0.86, width: width, height: height * 0.14)] {
            guard let strip = image.cropping(to: rect.integral) else { return .none }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["en-US", "zh-Hans"]
            request.usesLanguageCorrection = false
            do { try VNImageRequestHandler(cgImage: strip).perform([request]) }
            catch { return .none }
            let words = (request.results ?? []).compactMap { item -> (String, CGRect)? in
                guard let best = item.topCandidates(1).first, best.confidence >= 0.5 else { return nil }
                return (best.string, VNImageRectForNormalizedRect(item.boundingBox, strip.width, strip.height))
            }
            labels += rows(words)
        }
        return classify(labels)
    }

    /// Vision can split a banner at a bold presenter name. Join neighbours
    /// within one line only. Never stitch unrelated AX nodes together.
    static func rows(_ words: [(String, CGRect)]) -> [String] {
        var fragments = words.sorted { $0.1.minX < $1.1.minX }
        var lines: [String] = []
        while !fragments.isEmpty {
            var (text, box) = fragments.removeFirst()
            while let i = fragments.firstIndex(where: { fragment in
                let other = fragment.1
                let gap = other.minX - box.maxX
                let scale = min(box.height, other.height)
                return abs(box.midY - other.midY) < scale * 0.45 && gap >= -2 && gap < scale * 1.5
            }) {
                let fragment = fragments.remove(at: i)
                text += " " + fragment.0
                box = fragment.1
            }
            lines.append(text)
        }
        return lines
    }
}
