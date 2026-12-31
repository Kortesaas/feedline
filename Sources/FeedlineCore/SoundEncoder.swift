import AudioToolbox
import Foundation

/// Turns 48 kHz mono sound into stereo AAC frames of 1024 samples.
final class SoundEncoder {
    static let rate = 48_000.0, size = 1024
    typealias Generator = (_ time: UInt64, _ count: Int) -> [Float]?

    private let converter: AudioConverterRef
    private let generate: Generator
    /// An encoder puts this many samples in front of the sound. They are made up for here.
    private let delay: Int
    private var isFirst = true
    private var fed = 0, made = 0
    private var origin = 0.0
    private var input: [Float] = []

    init?(_ generate: @escaping Generator) {
        var from = AudioStreamBasicDescription(mSampleRate: Self.rate, mFormatID: kAudioFormatLinearPCM,
                                               mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 8,
                                               mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        var to = AudioStreamBasicDescription(mSampleRate: Self.rate, mFormatID: kAudioFormatMPEG4AAC, mFormatFlags: 0, mBytesPerPacket: 0,
                                             mFramesPerPacket: UInt32(Self.size), mBytesPerFrame: 0, mChannelsPerFrame: 2, mBitsPerChannel: 0, mReserved: 0)
        var made: AudioConverterRef?
        guard AudioConverterNew(&from, &to, &made) == noErr, let made else { return nil }
        var bits: UInt32 = 128_000
        AudioConverterSetProperty(made, kAudioConverterEncodeBitRate, 4, &bits)
        var prime = AudioConverterPrimeInfo(), length = UInt32(MemoryLayout<AudioConverterPrimeInfo>.size)
        let hasPrime = AudioConverterGetProperty(made, kAudioConverterPrimeInfo, &length, &prime) == noErr && prime.leadingFrames > 0
        delay = hasPrime ? Int(prime.leadingFrames) : 2112
        converter = made
        self.generate = generate
    }

    deinit { AudioConverterDispose(converter) }

    /// The next frame, which is heard from `time` on.
    func frame(at time: UInt64) -> [UInt8]? {
        // Normally the frames follow each other without a gap.
        let start = Double(time) - Double(made * Self.size) / Self.rate * 1e9
        if isFirst || abs(start - origin) > 1_000_000 { origin = start }
        isFirst = false
        made += 1

        var output = [UInt8](repeating: 0, count: 2048), packets: UInt32 = 1
        let length = output.withUnsafeMutableBytes { bytes -> Int? in
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress))
            var description = AudioStreamPacketDescription()
            let status = AudioConverterFillComplexBuffer(converter, { _, count, list, _, owner in
                Unmanaged<SoundEncoder>.fromOpaque(owner!).takeUnretainedValue().feed(count, list)
                return noErr
            }, Unmanaged.passUnretained(self).toOpaque(), &packets, &list, &description)
            guard status == noErr, packets == 1 else { return nil }
            return Int(list.mBuffers.mDataByteSize)
        }
        return length.map { Array(output[0..<$0]) }
    }

    private func feed(_ count: UnsafeMutablePointer<UInt32>, _ list: UnsafeMutablePointer<AudioBufferList>) {
        let wanted = min(max(Int(count.pointee), 1), 8192)
        let time = UInt64(max(0, origin + Double(fed + delay) / Self.rate * 1e9))
        fed += wanted
        let sound = generate(time, wanted) ?? []
        input = [Float](repeating: 0, count: wanted * 2)
        for index in 0..<min(sound.count, wanted) {
            input[index * 2] = sound[index]
            input[index * 2 + 1] = sound[index]
        }
        // Stays valid until the next call, because `input` isn't touched before.
        input.withUnsafeMutableBytes { bytes in
            list.pointee.mBuffers = AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress)
        }
        count.pointee = UInt32(wanted)
    }
}
