import AudioToolbox
import Foundation
import Testing
@testable import FeedlineCore

@Suite struct SyncTests {
    /// Decodes AAC frames, 1024 samples of the left channel for each.
    private func decode(_ frames: [[UInt8]]) throws -> [Float] {
        final class Feeder {
            var frames: [[UInt8]], next = 0
            var bytes: UnsafeMutablePointer<UInt8> = .allocate(capacity: 4096)
            var description = UnsafeMutablePointer<AudioStreamPacketDescription>.allocate(capacity: 1)
            init(_ frames: [[UInt8]]) { self.frames = frames }
            deinit { bytes.deallocate(); description.deallocate() }
        }
        var from = AudioStreamBasicDescription(mSampleRate: 48000, mFormatID: kAudioFormatMPEG4AAC, mFormatFlags: 0, mBytesPerPacket: 0, mFramesPerPacket: 1024, mBytesPerFrame: 0, mChannelsPerFrame: 2, mBitsPerChannel: 0, mReserved: 0)
        var to = AudioStreamBasicDescription(mSampleRate: 48000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        var made: AudioConverterRef?
        #expect(AudioConverterNew(&from, &to, &made) == noErr)
        let converter = try #require(made)
        defer { AudioConverterDispose(converter) }
        // Nothing may be trimmed, so that every frame stays in its place.
        var prime = AudioConverterPrimeInfo(leadingFrames: 0, trailingFrames: 0)
        AudioConverterSetProperty(converter, kAudioConverterPrimeInfo, UInt32(MemoryLayout<AudioConverterPrimeInfo>.size), &prime)
        let feeder = Feeder(frames)
        var output = [Float](repeating: 0, count: frames.count * 2048), count = UInt32(frames.count * 1024)
        output.withUnsafeMutableBytes { bytes in
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress))
            _ = AudioConverterFillComplexBuffer(converter, { _, count, list, description, owner in
                let feeder = Unmanaged<Feeder>.fromOpaque(owner!).takeUnretainedValue()
                guard feeder.next < feeder.frames.count else { count.pointee = 0; return noErr }
                let frame = feeder.frames[feeder.next]
                feeder.next += 1
                feeder.bytes.update(from: frame, count: frame.count)
                list.pointee.mBuffers = AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(frame.count), mData: feeder.bytes)
                feeder.description.pointee = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(frame.count))
                description?.pointee = feeder.description
                count.pointee = 1
                return noErr
            }, Unmanaged.passUnretained(feeder).toOpaque(), &count, &list, nil)
        }
        #expect(Int(count) >= (frames.count - 3) * 1024)
        return stride(from: 0, to: Int(count) * 2, by: 2).map { output[$0] }
    }

    @Test func beepIsAtTheFullSecond() throws {
        let pattern = SyncPattern()
        let encoder = try #require(SoundEncoder { pattern.sound(at: $0, count: $1) })
        let start: UInt64 = 50_300_000_000
        let frames = try (0..<150).map { index in
            try #require(encoder.frame(at: start + UInt64(Double(index * 1024) / 48000 * 1e9)))
        }
        let sound = try decode(frames)
        var beeps: [Double] = [], quiet = 10_000
        for (index, value) in sound.enumerated() {
            if abs(value) > 0.1 {
                if quiet > 4800 { beeps.append(50.3 + Double(index) / 48000) }
                quiet = 0
            } else { quiet += 1 }
        }
        #expect(beeps.count >= 3)
        for beep in beeps { #expect(abs(beep - beep.rounded()) < 0.003, "\(beep)") }
    }

    @Test func flashIsAtTheFullSecond() {
        // At 60 pictures a second the first bright one is never further away than half a picture.
        for phase in stride(from: UInt64(0), to: 16_666_667, by: 1_000_000) {
            let first = (0..<120).map { 7_500_000_000 + phase + UInt64($0) * 16_666_667 }.first { SyncPattern.isFlashing(at: $0) }!
            #expect(abs(Double(first) - 8e9) < 8.7e6)
        }
    }
}
