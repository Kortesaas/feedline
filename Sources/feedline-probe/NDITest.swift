import CSystem
import FeedlineCore
import Foundation

/// An NDI sender with a white flash and a beep at the same moment, once a second.
final class NDITest {
    private struct Settings { var name: UnsafePointer<CChar>?, groups: UnsafePointer<CChar>?, clocksVideo: Bool, clocksAudio: Bool }
    private typealias Create = @convention(c) (UnsafeRawPointer) -> UnsafeMutableRawPointer?
    private typealias SendVideo = @convention(c) (UnsafeMutableRawPointer, UnsafePointer<ndi_video>) -> Void
    private typealias SendAudio = @convention(c) (UnsafeMutableRawPointer, UnsafePointer<ndi_audio>) -> Void
    static let name = "Feedline Test"
    private var running = true
    private(set) var flashes: [UInt64] = []

    /// `speed` lets the sender's sound clock run a little wrong, `rate` is its sample rate.
    init?(rate: Double = 48_000, speed: Double = 1, volume: Float = 0.5) {
        guard let library = NDIRuntime.library else { return nil }
        func load<T>(_ name: String, _ type: T.Type) -> T? { dlsym(library, name).map { unsafeBitCast($0, to: type) } }
        guard let create = load("NDIlib_send_create", Create.self), let sendVideo = load("NDIlib_send_send_video_v2", SendVideo.self),
              let sendAudio = load("NDIlib_send_send_audio_v2", SendAudio.self),
              let made = Self.name.withCString({ name -> UnsafeMutableRawPointer? in
                  var settings = Settings(name: name, groups: nil, clocksVideo: false, clocksAudio: false)
                  return create(&settings)
              }) else { return nil }
        nonisolated(unsafe) let sender = made
        let thread = Thread {
            let width = 1280, height = 720
            let dark = [UInt8](repeating: 24, count: width * height * 4), bright = [UInt8](repeating: 235, count: width * height * 4)
            var next = HostTime.now, picture = 0, sample = 0
            let own = rate * speed
            while self.running {
                HostTime.sleep(until: next)
                autoreleasepool {
                    let isBright = picture % 60 < 6
                    if picture % 60 == 0 { self.flashes.append(HostTime.now) }
                    var pixels = isBright ? bright : dark
                    pixels.withUnsafeMutableBufferPointer { pixels in
                        var video = ndi_video(width: Int32(width), height: Int32(height), fourcc: 0x5852_4742, rate_numerator: 60, rate_denominator: 1, aspect: 16 / 9,
                                              frame_format: 1, timecode: Int64.max, data: pixels.baseAddress, stride: Int32(width * 4), metadata: nil, timestamp: 0)
                        sendVideo(sender, &video)
                    }
                    // As many samples as belong to the time of this picture on the sender's clock.
                    let until = Int(Double(picture + 1) * own / 60), count = until - sample
                    var sound = [Float](repeating: 0, count: count * 2)
                    for index in 0..<count {
                        let moment = Double(sample + index).truncatingRemainder(dividingBy: own) / own
                        guard moment < 0.1 else { continue }
                        sound[index] = Float(sin(moment * 1000 * 2 * .pi)) * volume
                        sound[count + index] = sound[index] / 2
                    }
                    sample = until
                    sound.withUnsafeMutableBufferPointer { sound in
                        var audio = ndi_audio(rate: Int32(rate), channels: 2, samples: Int32(count), timecode: Int64.max, data: sound.baseAddress, stride: Int32(count * 4), metadata: nil, timestamp: 0)
                        sendAudio(sender, &audio)
                    }
                }
                picture += 1
                next += 16_666_667
            }
        }
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    func stop() { running = false }
}
