import CoreGraphics
import Foundation
import ImageIO
import Vision

/// One value per chosen window. Call serially on the capture worker.
/// The sampler retains only small fingerprints and the current highlights.
struct SceneSampler {
    private struct Candidate {
        let scene: MeetingScene
        let signature: [UInt8]
        let score: Int
    }

    private var highlights: [Candidate] = []
    private var previous: (signature: [UInt8], time: Int)?
    private var inspected: [UInt8]?
    private var inspectedAt: Int?

    mutating func endPresentation() {
        previous = nil
        inspected = nil
        inspectedAt = nil
    }

    /// A transition, black screen or repeated slide costs no Vision request.
    /// Two similar samples also suppress short animations and scrolling.
    mutating func sample(_ frame: CGImage, seconds: Int,
                         recognize: (CGImage) -> String? = Self.read) -> [MeetingScene]? {
        guard seconds >= 0, let signature = Self.thumbnail(frame) else {
            previous = nil
            return nil
        }
        let last = previous
        previous = (signature, seconds)
        guard let last, seconds > last.time, seconds - last.time <= 9,
              Self.difference(signature, last.signature) < 0.035 else { return nil }
        if let inspected, Self.difference(signature, inspected) < 0.0004 { return nil }
        if let inspectedAt, seconds - inspectedAt < 5 { return nil }
        inspected = signature
        inspectedAt = seconds
        guard !highlights.contains(where: { Self.difference(signature, $0.signature) < 0.0004 }),
              let text = recognize(frame),
              !highlights.contains(where: {
                  $0.scene.text == text && Self.difference(signature, $0.signature) < 0.12
              }),
              let jpeg = Self.encode(frame) else { return nil }
        let scene = MeetingScene(seconds: last.time, text: String(text.prefix(600)), jpeg: jpeg)
        let words = Set(text.lowercased().split(whereSeparator: \.isWhitespace))
        let figures = words.filter { $0.contains(where: \.isNumber) }.count
        let score = min(36, words.count) + min(6, figures) * 3
        highlights.append(Candidate(scene: scene, signature: signature, score: score))
        if highlights.count > 6 {
            // Prefer useful slides spread over the call to six near-identical
            // steps from a single demo. On ties, retire the older example.
            guard let index = highlights.indices.min(by: { rank($0) < rank($1) }) else { return nil }
            highlights.remove(at: index)
            if index == highlights.count { return nil }
        }
        return highlights.map(\.scene)
    }

    private func rank(_ index: Int) -> Int {
        let time = highlights[index].scene.seconds
        let gap = highlights.indices.filter { $0 != index }
            .map { abs(highlights[$0].scene.seconds - time) }.min() ?? 0
        return highlights[index].score + min(18, gap / 5)
    }

    private static func thumbnail(_ image: CGImage) -> [UInt8]? {
        let w = 160, h = 96
        guard image.width >= w, image.height >= h,
              let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                  bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0),
              let data = context.data else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let pixels = Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: w * h))
        guard let low = pixels.min(), let high = pixels.max(), high - low > 32 else { return nil }
        return pixels
    }

    private static func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        var count = 0
        for i in a.indices where abs(Int(a[i]) - Int(b[i])) > 12 { count += 1 }
        return Double(count) / Double(a.count)
    }

    private static func read(_ image: CGImage) -> String? {
        let ocr = VNRecognizeTextRequest()
        ocr.recognitionLevel = .accurate
        ocr.recognitionLanguages = ["en-US", "zh-Hans"]
        ocr.usesLanguageCorrection = false
        let faces = VNDetectFaceRectanglesRequest()
        do {
            try VNImageRequestHandler(cgImage: image).perform([ocr, faces])
        } catch { return nil }
        // Gallery filtering is heuristic. A slide can still contain video
        // thumbnails, names, notifications and other sensitive details.
        let boxes = (faces.results ?? []).map(\.boundingBox)
        guard boxes.count < 3, !boxes.contains(where: { $0.width * $0.height > 0.08 }) else { return nil }
        let lines = (ocr.results ?? []).compactMap { item -> String? in
            guard let line = item.topCandidates(1).first, line.confidence >= 0.45 else { return nil }
            return line.string
        }
        let text = String(lines.joined(separator: "\n").prefix(600))
        guard text.filter({ $0.isLetter || $0.isNumber }).count >= 12 else { return nil }
        return text
    }

    private static func encode(_ image: CGImage) -> Data? {
        for quality in [0.80, 0.58, 0.36] {
            let bytes = NSMutableData()
            guard let writer = CGImageDestinationCreateWithData(bytes, "public.jpeg" as CFString, 1, nil)
            else { return nil }
            let properties = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
            CGImageDestinationAddImage(writer, image, properties)
            if CGImageDestinationFinalize(writer), bytes.length <= 450_000 { return bytes as Data }
        }
        return nil
    }
}
