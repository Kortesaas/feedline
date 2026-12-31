import CoreMedia
import Foundation
@preconcurrency import ScreenCaptureKit

/// Captures a display or a single window.
public final class ScreenSource: VideoSource, @unchecked Sendable {
    private let work = DispatchQueue(label: "Feedline screen", qos: .userInteractive)
    private var stream: SCStream?
    private var receiver: Receiver?
    private var extraDisplay: ExtraDisplay?
    private var startedAt: UInt64?
    private var isStopped = false

    public override var isLive: Bool {
        didSet {
            guard oldValue != isLive else { return }
            work.async { self.stream?.updateConfiguration(self.configuration()) { _ in } }
        }
    }

    public override func refresh() {
        work.async {
            guard self.stream == nil, !self.isStopped, CGPreflightScreenCaptureAccess() else { return }
            // macOS sometimes never answers, so an old attempt doesn't block a new one for ever.
            let now = HostTime.now
            if let started = self.startedAt, now < started + 15_000_000_000 { return }
            self.startedAt = now
            Task { await self.connect(now) }
        }
    }

    public override func reconnect() {
        work.async {
            if self.stream != nil { self.disconnect() }
            self.startedAt = nil
            self.refresh()
        }
    }

    public override func stop() {
        work.async {
            self.isStopped = true
            self.disconnect()
            self.extraDisplay = nil
        }
    }

    private func connect(_ attempt: UInt64) async {
        if kind == .extraDisplay && work.sync(execute: { extraDisplay }) == nil {
            let display = await MainActor.run { ExtraDisplay() }
            work.sync { extraDisplay = display }
            try? await Task.sleep(for: .milliseconds(500))
        }
        let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        work.async {
            guard self.startedAt == attempt else { return }
            self.startedAt = nil
            guard self.stream == nil, !self.isStopped, let content, let filter = self.filter(content) else { return }
            let receiver = Receiver(source: self)
            let stream = SCStream(filter: filter, configuration: self.configuration(), delegate: receiver)
            do { try stream.addStreamOutput(receiver, type: .screen, sampleHandlerQueue: self.work) } catch { return }
            self.stream = stream
            self.receiver = receiver
            stream.startCapture { error in
                if error != nil { self.work.async { if self.stream === stream { self.disconnect() } } }
            }
        }
    }

    fileprivate func disconnect() {
        Log.source.notice("Screen capture ended")
        stream?.stopCapture { _ in }
        stream = nil
        receiver = nil
        publish(nil)
    }

    fileprivate func ended(_ stream: SCStream) {
        work.async { if self.stream === stream { self.disconnect() } }
    }

    private func filter(_ content: SCShareableContent) -> SCContentFilter? {
        switch kind {
        case .display(let id):
            guard let display = content.displays.first(where: { $0.displayID == id }) else { return nil }
            return SCContentFilter(display: display, excludingWindows: [])
        case .extraDisplay:
            guard let id = extraDisplay?.id, let display = content.displays.first(where: { $0.displayID == id }) else { return nil }
            return SCContentFilter(display: display, excludingWindows: [])
        case .window(let bundle, let title):
            let windows = content.windows.filter { $0.owningApplication?.bundleIdentifier == bundle && $0.windowLayer == 0 && $0.frame.width > 100 }
            let largest = windows.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
            guard let window = windows.first(where: { $0.title == title }) ?? largest else { return nil }
            return SCContentFilter(desktopIndependentWindow: window)
        default: return nil
        }
    }

    private func configuration() -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.width = 1920
        configuration.height = 1080
        configuration.scalesToFit = true
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.colorSpaceName = CGColorSpace.sRGB
        configuration.showsCursor = true
        configuration.queueDepth = 4
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: isLive ? 120 : 10)
        return configuration
    }

    private final class Receiver: NSObject, SCStreamOutput, SCStreamDelegate {
        weak var source: ScreenSource?
        init(source: ScreenSource) { self.source = source }

        func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
            guard type == .screen, let buffer = sample.imageBuffer,
                  let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
                  let status = info[.status] as? Int, status == SCFrameStatus.complete.rawValue else { return }
            // The display time can lie a little ahead.
            let now = HostTime.now
            let shown = min((info[.displayTime] as? UInt64).map(HostTime.nanoseconds) ?? now, now)
            if let frame = GPU.frame(buffer, time: shown) { source?.publish(frame) }
        }

        func stream(_ stream: SCStream, didStopWithError error: Error) { source?.ended(stream) }
    }
}
