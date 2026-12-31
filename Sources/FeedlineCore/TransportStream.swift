import Foundation

/// A small MPEG-TS writer for one H.264 and one AAC stream. It never holds data back: every call
/// returns complete 188-byte packets that can go out straight away.
public struct TransportStream {
    public static let packetSize = 188
    static let videoPID: UInt16 = 0x100
    static let audioPID: UInt16 = 0x101
    static let pmtPID: UInt16 = 0x1000

    /// One 1024-sample AAC-LC frame of stereo silence at 48 kHz.
    public static let silentAAC: [UInt8] = [0x21, 0x10, 0x04, 0x60, 0x8C, 0x1C]

    private var counters: [UInt16: UInt8] = [:]
    private let pat: [UInt8]
    private let pmt: [UInt8]

    public init() {
        pat = Self.section([0x00, 0xB0, 0x0D, 0x00, 0x01, 0xC1, 0x00, 0x00, 0x00, 0x01,
                            0xE0 | UInt8(Self.pmtPID >> 8), UInt8(Self.pmtPID & 0xFF)])
        let video = Self.videoPID, audio = Self.audioPID
        pmt = Self.section([0x02, 0xB0, 0x17, 0x00, 0x01, 0xC1, 0x00, 0x00,
                            0xE0 | UInt8(video >> 8), UInt8(video & 0xFF), 0xF0, 0x00,
                            0x1B, 0xE0 | UInt8(video >> 8), UInt8(video & 0xFF), 0xF0, 0x00,
                            0x0F, 0xE0 | UInt8(audio >> 8), UInt8(audio & 0xFF), 0xF0, 0x00])
    }

    public mutating func tables(into out: inout [UInt8]) {
        write(pid: 0, payload: [0] + pat, pcr: nil, randomAccess: false, padWithFF: true, into: &out)
        write(pid: Self.pmtPID, payload: [0] + pmt, pcr: nil, randomAccess: false, padWithFF: true, into: &out)
    }

    /// `pts` runs at 90 kHz and `pcr` at 27 MHz.
    public mutating func video(_ accessUnit: [UInt8], pts: UInt64, pcr: UInt64, isKey: Bool, into out: inout [UInt8]) {
        var pes: [UInt8] = [0, 0, 1, 0xE0, 0, 0, 0x84, 0x80, 5]
        pes.reserveCapacity(accessUnit.count + 14)
        pes += Self.timestamp(pts)
        pes += accessUnit
        write(pid: Self.videoPID, payload: pes, pcr: pcr, randomAccess: isKey, padWithFF: false, into: &out)
    }

    public mutating func audio(_ frame: [UInt8], pts: UInt64, into out: inout [UInt8]) {
        let adts = Self.adtsHeader(payload: frame.count) + frame
        let length = adts.count + 8
        let pes: [UInt8] = [0, 0, 1, 0xC0, UInt8(length >> 8), UInt8(length & 0xFF), 0x84, 0x80, 5]
            + Self.timestamp(pts) + adts
        write(pid: Self.audioPID, payload: pes, pcr: nil, randomAccess: true, padWithFF: false, into: &out)
    }

    private mutating func write(pid: UInt16, payload: [UInt8], pcr: UInt64?, randomAccess: Bool,
                                padWithFF: Bool, into out: inout [UInt8]) {
        var offset = 0
        var first = true
        while offset < payload.count {
            var adaptation: [UInt8] = []
            if first && (pcr != nil || randomAccess) {
                adaptation = [(randomAccess ? 0x40 : 0) | (pcr != nil ? 0x10 : 0)]
                if let pcr {
                    let base = (pcr / 300) & 0x1_FFFF_FFFF, ext = pcr % 300
                    adaptation += [UInt8(truncatingIfNeeded: base >> 25), UInt8(truncatingIfNeeded: base >> 17),
                                   UInt8(truncatingIfNeeded: base >> 9), UInt8(truncatingIfNeeded: base >> 1),
                                   UInt8(base & 1) << 7 | 0x7E | UInt8(ext >> 8), UInt8(ext & 0xFF)]
                }
            }
            let left = payload.count - offset
            var hasAdaptation = !adaptation.isEmpty
            var room = 184 - (hasAdaptation ? adaptation.count + 1 : 0)
            var trailing = 0
            if left < room {
                if padWithFF {
                    trailing = room - left
                } else if hasAdaptation {
                    adaptation += [UInt8](repeating: 0xFF, count: room - left)
                } else {
                    hasAdaptation = true
                    let stuffing = room - left - 1
                    if stuffing > 0 { adaptation = [0] + [UInt8](repeating: 0xFF, count: stuffing - 1) }
                }
                room = left
            }
            let counter = counters[pid, default: 0]
            counters[pid] = (counter + 1) & 0x0F
            out += [0x47, (first ? 0x40 : 0) | UInt8(pid >> 8), UInt8(pid & 0xFF), (hasAdaptation ? 0x30 : 0x10) | counter]
            if hasAdaptation {
                out.append(UInt8(adaptation.count))
                out += adaptation
            }
            out += payload[offset..<offset + room]
            if trailing > 0 { out += [UInt8](repeating: 0xFF, count: trailing) }
            offset += room
            first = false
        }
    }

    private static func timestamp(_ pts: UInt64) -> [UInt8] {
        let t = pts & 0x1_FFFF_FFFF
        return [0x21 | UInt8(t >> 29) & 0x0E, UInt8(truncatingIfNeeded: t >> 22),
                UInt8(truncatingIfNeeded: t >> 14) | 1, UInt8(truncatingIfNeeded: t >> 7),
                UInt8(truncatingIfNeeded: t << 1) | 1]
    }

    private static func adtsHeader(payload: Int) -> [UInt8] {
        let length = payload + 7
        return [0xFF, 0xF1, 0x4C, 0x80 | UInt8(length >> 11), UInt8((length >> 3) & 0xFF),
                UInt8((length & 7) << 5) | 0x1F, 0xFC]
    }

    private static func section(_ bytes: [UInt8]) -> [UInt8] {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in bytes {
            crc ^= UInt32(byte) << 24
            for _ in 0..<8 { crc = crc & 0x8000_0000 != 0 ? crc << 1 ^ 0x04C1_1DB7 : crc << 1 }
        }
        return bytes + [UInt8(crc >> 24), UInt8(crc >> 16 & 0xFF), UInt8(crc >> 8 & 0xFF), UInt8(crc & 0xFF)]
    }
}
