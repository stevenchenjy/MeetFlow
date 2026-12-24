import CoreGraphics
import Foundation
import ImageIO
import Testing

@testable import amanu

struct SceneSamplerTests {
    // Synthetic slides keep these tests independent of Vision's local model
    // version. The black column moves to a different week on each slide.
    private func slide(_ week: Int?) throws -> CGImage {
        let context = try #require(CGContext(
            data: nil, width: 960, height: 540, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 960, height: 540))
        if let week {
            context.setFillColor(gray: 0, alpha: 1)
            context.fill(CGRect(x: 10 + 110 * week, y: 10, width: 96, height: 370))
        }
        return try #require(context.makeImage())
    }

    @Test("Blank screens, transitions and repeat slides are filtered before OCR")
    func stableSlide() throws {
        let blank = try slide(nil), first = try slide(1), second = try slide(2)
        var sampler = SceneSampler()
        var requests = 0
        func recognize(_ frame: CGImage) -> String? {
            requests += 1
            return "Product review and sales results"
        }
        for (index, image) in [blank, blank, first, second].enumerated() {
            let scenes = sampler.sample(image, seconds: index * 3, recognize: recognize)
            #expect(scenes == nil)
        }
        #expect(requests == 0)
        let result = sampler.sample(second, seconds: 12, recognize: recognize)
        let shot = try #require(result?.first)
        #expect(shot.seconds == 9)
        #expect(shot.jpeg.count <= 450_000)
        let source = try #require(CGImageSourceCreateWithData(shot.jpeg as CFData, nil))
        #expect(CGImageSourceGetCount(source) == 1)
        #expect(CGImageSourceCreateImageAtIndex(source, 0, nil)?.width == second.width)
        let repeated = sampler.sample(second, seconds: 18, recognize: recognize)
        #expect(repeated == nil)
        #expect(requests == 1)
    }

    @Test("Two hours of simulated slides stay bounded and avoid repeating full slide OCR")
    func twoHours() throws {
        var sampler = SceneSampler()
        var requests = 0
        var peak = 0
        for minute in 0..<120 {
            try autoreleasepool {
                // Seven bars encode the minute. Every minute has a distinct slide.
                let context = try #require(CGContext(
                    data: nil, width: 480, height: 270, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
                context.setFillColor(gray: 1, alpha: 1)
                context.fill(CGRect(x: 0, y: 0, width: 480, height: 270))
                context.setFillColor(gray: 0, alpha: 1)
                for bit in 0..<7 where (minute + 1) & (1 << bit) != 0 {
                    context.fill(CGRect(x: 24 + bit * 60, y: 50, width: 46, height: 160))
                }
                let frame = try #require(context.makeImage())
                for step in stride(from: 0, to: 60, by: 3) {
                    let selected = sampler.sample(frame, seconds: 60 * minute + step) { _ in
                        requests += 1
                        return "Budget review for project \(minute)"
                    }
                    if let selected {
                        peak = max(peak, selected.count)
                        let bytes = try JSONEncoder().encode(selected).count
                        #expect(bytes <= 4_000_000)
                    }
                }
            }
        }
        #expect(peak == 6)
        #expect(requests == 120)
    }

    @Test("Six chronological scenes favor a detailed financial slide over filler")
    func bounded() throws {
        var sampler = SceneSampler()
        var scenes: [MeetingScene] = []
        for week in 0...7 {
            let image = try slide(week)
            let caption = week == 0 ? String(repeating: "Budget $3100 for 25 people. ", count: 30) : "Week \(week)"
            _ = sampler.sample(image, seconds: 30 * week) { _ in caption }
            if let changed = sampler.sample(image, seconds: 30 * week + 3, recognize: { _ in caption }) {
                scenes = changed
            }
        }
        #expect(scenes.count == 6)
        #expect(scenes.first?.seconds == 0)
        #expect(scenes.first?.text.count == 600)
        #expect(scenes.map(\.seconds) == scenes.map(\.seconds).sorted())
        #expect(scenes.last?.seconds == 210)
    }
}
