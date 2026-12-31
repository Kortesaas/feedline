import AVFoundation
import Foundation

/// Cameras, capture cards and virtual cameras.
public final class CameraSource: VideoSource {
    private let work = DispatchQueue(label: "Feedline camera", qos: .userInteractive)
    private var session: AVCaptureSession?
    private var receiver: Receiver?

    public override func refresh() {
        work.async {
            guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized, case .camera(let id) = self.kind else { return }
            let device = AVCaptureDevice(uniqueID: id)
            if self.session != nil {
                if device?.isConnected != true || self.session?.isRunning != true || (self.hasPicture && self.quiet > 3) { self.disconnect() }
                return
            }
            if let device { self.connect(device) }
        }
    }

    public override func reconnect() {
        work.async { if self.session != nil { self.disconnect() } }
        refresh()
    }

    public override func stop() { work.async { self.disconnect() } }

    private func disconnect() {
        session?.stopRunning()
        session = nil
        receiver = nil
        publish(nil)
    }

    private func connect(_ device: AVCaptureDevice) {
        guard let input = try? AVCaptureDeviceInput(device: device) else { return }
        let session = AVCaptureSession()
        let output = AVCaptureVideoDataOutput()
        let receiver = Receiver(source: self)
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                kCVPixelBufferMetalCompatibilityKey as String: true]
        output.setSampleBufferDelegate(receiver, queue: work)
        guard session.canAddInput(input), session.canAddOutput(output) else { return }
        session.beginConfiguration()
        session.addInput(input)
        session.addOutput(output)
        if let format = Self.bestFormat(device), (try? device.lockForConfiguration()) != nil {
            device.activeFormat = format.0
            device.activeVideoMinFrameDuration = format.1.minFrameDuration
            device.unlockForConfiguration()
        }
        session.commitConfiguration()
        self.session = session
        self.receiver = receiver
        session.startRunning()
    }

    /// Prefers 1080 lines at the highest rate up to 60, because extra lines only cost time.
    private static func bestFormat(_ device: AVCaptureDevice) -> (AVCaptureDevice.Format, AVFrameRateRange)? {
        func score(_ format: AVCaptureDevice.Format, _ range: AVFrameRateRange) -> Double {
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return min(range.maxFrameRate, 60) * 10 - Double(abs(size.height - 1080)) - (range.maxFrameRate > 61 ? 5 : 0)
        }
        return device.formats.flatMap { format in format.videoSupportedFrameRateRanges.map { (format, $0) } }
            .max { score($0.0, $0.1) < score($1.0, $1.1) }
    }

    private final class Receiver: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
        weak var source: CameraSource?
        init(source: CameraSource) { self.source = source }

        func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
            guard let buffer = sample.imageBuffer, let frame = GPU.frame(buffer, time: HostTime.now) else { return }
            source?.publish(frame)
        }
    }

    public static func devices() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
                                         mediaType: .video, position: .unspecified).devices
    }
}
