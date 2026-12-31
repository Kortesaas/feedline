import CoreAudio
import Foundation

/// Something on this Mac that sound can be played on.
public struct SoundDevice: Identifiable, Hashable, Sendable {
    /// Stays the same when the device is unplugged and comes back.
    public let id: String
    public let name: String
    public init(id: String, name: String) { self.id = id; self.name = name }

    /// Stands for whatever is chosen in the system settings.
    public static let system = "system"

    static func list() -> [SoundDevice] {
        var place = address(kAudioHardwarePropertyDevices), length: UInt32 = 0
        let object = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(object, &place, 0, nil, &length) == noErr, length > 0 else { return [] }
        var devices = [AudioObjectID](repeating: 0, count: Int(length) / 4)
        guard AudioObjectGetPropertyData(object, &place, 0, nil, &length, &devices) == noErr else { return [] }
        return devices.prefix(Int(length) / 4).compactMap { device in
            guard hasOutput(device), number(device, kAudioDevicePropertyIsHidden) != 1,
                  let id = text(device, kAudioDevicePropertyDeviceUID), let name = text(device, kAudioObjectPropertyName) else { return nil }
            return SoundDevice(id: id, name: name)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The number macOS uses at the moment, or nil while the device isn't there.
    static func find(_ id: String) -> AudioObjectID? {
        let object = AudioObjectID(kAudioObjectSystemObject)
        if id == system { return number(object, kAudioHardwarePropertyDefaultOutputDevice).flatMap { $0 == 0 ? nil : $0 } }
        var place = address(kAudioHardwarePropertyTranslateUIDToDevice), uid = id as CFString, device: AudioObjectID = 0, length: UInt32 = 4
        let status = withUnsafeMutablePointer(to: &uid) { AudioObjectGetPropertyData(object, &place, UInt32(MemoryLayout<CFString>.size), $0, &length, &device) }
        return status == noErr && device != 0 && number(device, kAudioDevicePropertyDeviceIsAlive) != 0 ? device : nil
    }

    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func hasOutput(_ device: AudioObjectID) -> Bool {
        var place = address(kAudioDevicePropertyStreams, kAudioDevicePropertyScopeOutput), length: UInt32 = 0
        return AudioObjectGetPropertyDataSize(device, &place, 0, nil, &length) == noErr && length > 0
    }

    private static func number(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var place = address(selector), value: UInt32 = 0, length: UInt32 = 4
        return AudioObjectGetPropertyData(object, &place, 0, nil, &length, &value) == noErr ? value : nil
    }

    private static func text(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var place = address(selector), value: Unmanaged<CFString>?, length = UInt32(MemoryLayout<CFString?>.size)
        guard AudioObjectGetPropertyData(object, &place, 0, nil, &length, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }
}
