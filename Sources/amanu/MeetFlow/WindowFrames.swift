import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit

/// The system chooser grants access to one window for this recording only.
/// Never enumerate other windows, request full-screen permission, or substitute
/// a display when a shared window disappears.
@MainActor
final class WindowFrames {
    enum State { case streaming, cancelled, ended, failed }

    private var choice: WindowChoice?

    deinit {
        if let choice { Task { @MainActor in choice.finish(nil) } }
    }

    func choose(onFrame: @escaping @Sendable (CGImage) -> Void,
                onState: @escaping @MainActor (State) -> Void) {
        stop()
        let next = WindowChoice(onFrame: onFrame, onState: onState)
        choice = next
        next.present()
    }

    func stop() {
        choice?.finish(nil)
        choice = nil
    }
}

/// Each presentation has a distinct observer. A late picker result or an
/// asynchronous stream-start completion cannot reactivate a cancelled choice.
@MainActor
private final class WindowChoice: NSObject, SCContentSharingPickerObserver, SCStreamDelegate {
    private static weak var current: WindowChoice?
    private var report: (@MainActor (WindowFrames.State) -> Void)?
    private let output: WindowSamples
    private var capture: SCStream?
    private var starting = false
    private let picker = SCContentSharingPicker.shared

    init(onFrame: @escaping @Sendable (CGImage) -> Void,
         onState: @escaping @MainActor (WindowFrames.State) -> Void) {
        report = onState
        output = WindowSamples(onFrame)
        super.init()
        output.owner = self
    }

    func present() {
        Self.current?.finish(.ended)
        Self.current = self
        var options = SCContentSharingPickerConfiguration()
        options.allowedPickerModes = .singleWindow
        options.allowsChangingSelectedContent = false
        if let bundle = Bundle.main.bundleIdentifier { options.excludedBundleIDs = [bundle] }
        picker.defaultConfiguration = options
        picker.maximumStreamCount = 1
        picker.add(self)
        picker.isActive = true
        picker.present(using: .window)
    }

    func finish(_ state: WindowFrames.State?) {
        guard let callback = report else { return }
        report = nil
        output.cancel()
        picker.remove(self)
        if Self.current === self {
            Self.current = nil
            picker.isActive = false
        }
        if let capture {
            try? capture.removeStreamOutput(output, type: .screen)
            stopStream()
        }
        if let state { callback(state) }
    }

    private func stopStream() {
        capture?.stopCapture(completionHandler: nil)
        if !starting { capture = nil }
    }

    // The picker owns this Objective-C object. Transfer its read-only selection
    // directly to the main actor without inspecting it on the callback queue.
    private struct Selection: @unchecked Sendable {
        let filter: SCContentFilter
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker,
                                          didUpdateWith filter: SCContentFilter,
                                          for stream: SCStream?) {
        let selection = Selection(filter: filter)
        let isNew = stream == nil
        Task { @MainActor [weak self] in
            guard let self, report != nil else { return }
            // Any attempt to replace a live selection needs a fresh opt-in.
            guard isNew, capture == nil else { finish(.ended); return }
            start(selection.filter)
        }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor [weak self] in self?.finish(.cancelled) }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor [weak self] in self?.finish(.failed) }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        output.cancel()
        Task { @MainActor [weak self] in self?.finish(.ended) }
    }

    nonisolated func streamDidBecomeInactive(_ stream: SCStream) {
        output.cancel()
        Task { @MainActor [weak self] in self?.finish(.ended) }
    }

    private func start(_ filter: SCContentFilter) {
        guard filter.style == .window else { finish(.failed); return }
        if #available(macOS 15.2, *), filter.includedWindows.count != 1 {
            finish(.failed)
            return
        }
        let bounds = filter.contentRect.size
        guard bounds.width.isFinite, bounds.height.isFinite, bounds.width > 1, bounds.height > 1
        else { finish(.failed); return }
        let ratio = min(1440 / bounds.width, 900 / bounds.height, max(1, CGFloat(filter.pointPixelScale)))
        let config = SCStreamConfiguration()
        config.width = max(2, Int(bounds.width * ratio))
        config.height = max(2, Int(bounds.height * ratio))
        config.scalesToFit = true
        config.preservesAspectRatio = true
        config.capturesAudio = false
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        config.includeChildWindows = false
        config.pixelFormat = kCVPixelFormatType_32BGRA
        // Let changes reach the cache before the next 3-second observation.
        config.minimumFrameInterval = CMTime(seconds: 1, preferredTimescale: 600)
        config.queueDepth = 3
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        do {
            try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: output.queue)
        } catch {
            finish(.failed)
            return
        }
        capture = stream
        starting = true
        // Retain this attempt only through startup, so stop() still wins even
        // when macOS acknowledges startCapture after we asked it to stop.
        stream.startCapture { @Sendable [self] error in
            let failed = error != nil
            Task { @MainActor in
                starting = false
                guard report != nil else { stopStream(); return }
                guard !failed else { finish(.failed); return }
                guard output.start() else { finish(.ended); return }
                report?(.streaming)
            }
        }
    }
}

/// Both the timer and ScreenCaptureKit's output use the same serial worker.
/// The timer's thread-safe cancellation flag also invalidates queued work.
/// Static slides may emit no new frames; repeat the last frame so the scene
/// sampler can establish stability without retaining a surface from the stream.
private final class WindowSamples: NSObject, SCStreamOutput, @unchecked Sendable {
    @MainActor weak var owner: WindowChoice?
    let queue = DispatchQueue(label: "local.meetflow.window-samples", qos: .utility)
    private let timer: DispatchSourceTimer
    private let receive: @Sendable (CGImage) -> Void
    private var latest: CGImage?
    private let analysis = DispatchQueue(label: "local.meetflow.window-analysis", qos: .utility)
    private let available = DispatchSemaphore(value: 1)

    init(_ receive: @escaping @Sendable (CGImage) -> Void) {
        self.receive = receive
        timer = DispatchSource.makeTimerSource(queue: queue)
        super.init()
        timer.setEventHandler { [weak self] in
            guard let self, !timer.isCancelled, let latest, available.wait(timeout: .now()) == .success
            else { return }
            // Vision may need to load its model. Never backlog screenshots
            // or block ScreenCaptureKit's callback queue while it does.
            analysis.async { [self] in
                defer { available.signal() }
                if !timer.isCancelled { receive(latest) }
            }
        }
        timer.activate()
    }

    func start() -> Bool {
        guard !timer.isCancelled else { return false }
        timer.schedule(deadline: .now() + .milliseconds(250), repeating: .seconds(3))
        return true
    }

    func cancel() {
        timer.cancel()
        queue.async { [weak self] in self?.latest = nil }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !timer.isCancelled, type == .screen else { return }
        guard let info = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = info.first?[.status] as? Int, let status = SCFrameStatus(rawValue: raw)
        else { latest = nil; return }
        if status == .idle { return }
        if status == .stopped {
            cancel()
            Task { @MainActor [weak self] in self?.owner?.finish(.ended) }
            return
        }
        guard status == .complete || status == .started,
              let buffer = sample.imageBuffer, CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess
        else { latest = nil; return }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        guard let address = CVPixelBufferGetBaseAddress(buffer),
              let provider = CGDataProvider(data: Data(bytes: address, count: stride * height) as CFData)
        else { latest = nil; return }
        latest = CGImage(width: CVPixelBufferGetWidth(buffer), height: height, bitsPerComponent: 8,
                         bitsPerPixel: 32, bytesPerRow: stride, space: CGColorSpaceCreateDeviceRGB(),
                         bitmapInfo: [.byteOrder32Little, CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)],
                         provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
