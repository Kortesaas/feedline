import CoreVideo
import CX264
import Foundation

public struct EncodedFrame {
    public let accessUnit: [UInt8]
    public let isKey: Bool
    public let time: UInt64
    /// When the source picture was made, if the source says so.
    public let sourceTime: UInt64?

    public init(accessUnit: [UInt8], isKey: Bool, time: UInt64, sourceTime: UInt64? = nil) {
        self.accessUnit = accessUnit
        self.isKey = isKey
        self.time = time
        self.sourceTime = sourceTime
    }
}

/// x264, restricted to what the Streaming Bridge was seen to decode cleanly over SRT:
/// Main profile, CABAC, one slice per frame, one reference frame, no deblocking.
///
/// CAVLC streams, High profile streams and everything tried from Apple's hardware encoder came
/// out of the bridge broken, although other decoders play them.
public final class VideoEncoder {
    public struct Settings: Equatable, Sendable {
        public var format = VideoFormat.p60
        public var bitrate = 30_000_000

        public init(format: VideoFormat = .p60, bitrate: Int = 30_000_000) {
            self.format = format
            self.bitrate = bitrate
        }
    }

    public struct Failure: LocalizedError {
        public var errorDescription: String? { "The video encoder could not start" }
    }

    private struct Job {
        let buffer: CVPixelBuffer
        let time: UInt64
        let sourceTime: UInt64?
    }

    private let encoder: OpaquePointer
    private let output: (EncodedFrame) -> Void
    private let queue = DispatchQueue(label: "Encoder", qos: .userInteractive)
    private let lock = NSLock()
    private var waiting: Job?
    private var isBusy = false
    private var count: Int64 = 0

    public init(_ settings: Settings, output: @escaping (EncodedFrame) -> Void) throws {
        self.output = output
        var p = x264_param_t()
        guard x264_param_default_preset(&p, "ultrafast", "zerolatency") == 0 else { throw Failure() }
        let format = settings.format
        p.i_width = Int32(format.width)
        p.i_height = Int32(format.height)
        p.i_csp = Int32(X264_CSP_NV12)
        p.i_fps_num = UInt32(format.rateNumerator)
        p.i_fps_den = UInt32(format.rateDenominator)
        p.i_timebase_num = p.i_fps_den
        p.i_timebase_den = p.i_fps_num
        p.b_vfr_input = 0
        p.i_level_idc = 42
        p.i_log_level = Int32(X264_LOG_ERROR)

        // More threads would mean several slices, which the bridge gets wrong, or whole frames of delay.
        p.i_threads = 1
        p.b_sliced_threads = 0
        p.i_slice_count = 1
        p.i_frame_reference = 1
        p.b_cabac = 1
        p.i_keyint_max = Int32(format.framesPerSecond.rounded())
        p.i_scenecut_threshold = 0

        // The buffer holds 50 ms, so no single frame gets large enough to arrive late.
        let kilobits = Int32(settings.bitrate / 1000)
        p.rc.i_rc_method = Int32(X264_RC_ABR)
        p.rc.i_bitrate = kilobits
        p.rc.i_vbv_max_bitrate = kilobits
        p.rc.i_vbv_buffer_size = kilobits / 20

        p.vui.i_colorprim = 1
        p.vui.i_transfer = 1
        p.vui.i_colmatrix = 1
        p.vui.b_fullrange = 0
        p.b_annexb = 1
        p.b_repeat_headers = 1
        guard x264_param_apply_profile(&p, "main") == 0, let encoder = x264_open(&p) else { throw Failure() }
        self.encoder = encoder
    }

    deinit { x264_encoder_close(encoder) }

    /// Returns at once. If the encoder falls behind, the newest picture replaces the one that is waiting.
    public func encode(_ buffer: CVPixelBuffer, time: UInt64, sourceTime: UInt64? = nil) {
        let start = lock.withLock { () -> Bool in
            waiting = Job(buffer: buffer, time: time, sourceTime: sourceTime)
            defer { isBusy = true }
            return !isBusy
        }
        if start { queue.async { self.work() } }
    }

    /// Waits for pictures that are still being encoded.
    public func finish() { queue.sync {} }

    private func work() {
        while let job = next() {
            if let frame = encode(job) { output(frame) }
        }
    }

    private func next() -> Job? {
        lock.withLock {
            defer { waiting = nil }
            if waiting == nil { isBusy = false }
            return waiting
        }
    }

    private func encode(_ job: Job) -> EncodedFrame? {
        guard CVPixelBufferLockBaseAddress(job.buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(job.buffer, .readOnly) }

        var picture = x264_picture_t(), result = x264_picture_t()
        x264_picture_init(&picture)
        picture.i_pts = count
        count += 1
        picture.img.i_csp = Int32(X264_CSP_NV12)
        picture.img.i_plane = 2
        picture.img.plane.0 = CVPixelBufferGetBaseAddressOfPlane(job.buffer, 0)?.assumingMemoryBound(to: UInt8.self)
        picture.img.plane.1 = CVPixelBufferGetBaseAddressOfPlane(job.buffer, 1)?.assumingMemoryBound(to: UInt8.self)
        picture.img.i_stride.0 = Int32(CVPixelBufferGetBytesPerRowOfPlane(job.buffer, 0))
        picture.img.i_stride.1 = Int32(CVPixelBufferGetBytesPerRowOfPlane(job.buffer, 1))

        var units: UnsafeMutablePointer<x264_nal_t>?
        var unitCount: Int32 = 0
        let size = x264_encoder_encode(encoder, &units, &unitCount, &picture, &result)
        guard size > 0, let units else { return nil }

        var accessUnit = H264.accessUnitDelimiter
        accessUnit.reserveCapacity(Int(size) + 16)
        for unit in UnsafeBufferPointer(start: units, count: Int(unitCount)) where unit.i_type != Int32(NAL_SEI.rawValue) {
            accessUnit += UnsafeBufferPointer(start: unit.p_payload, count: Int(unit.i_payload))
        }
        return EncodedFrame(accessUnit: accessUnit, isKey: result.b_keyframe != 0, time: job.time, sourceTime: job.sourceTime)
    }
}
