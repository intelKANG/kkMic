import Foundation
import CoreAudio
import AudioToolbox

public struct KKAudioInputDevice: Equatable, Identifiable, Sendable {
    public let deviceID: AudioDeviceID
    public let uid: String
    public let name: String
    public let transportType: UInt32
    public let inputChannels: Int

    public var id: String { uid }

    public var displayName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var isBuiltIn: Bool {
        transportType == kAudioDeviceTransportTypeBuiltIn ||
        uid.localizedCaseInsensitiveContains("BuiltInMicrophone")
    }

    public init(
        deviceID: AudioDeviceID = 0,
        uid: String,
        name: String,
        transportType: UInt32 = 0,
        inputChannels: Int = 1
    ) {
        self.deviceID = deviceID
        self.uid = uid
        self.name = name
        self.transportType = transportType
        self.inputChannels = inputChannels
    }
}

/// Lists physical macOS input devices and resolves the active Mac microphone selection.
/// Excludes kkMic, legacy KKvoice/MiRemote/vRemote drivers, BlackHole, and other virtual/aggregate
/// loopback devices so the app never creates an audio feedback loop into kkMic.
public enum KKInputDeviceCatalog {
    public static let userDefaultsKey = "macMicrophoneUID"
    public static let systemDefaultUID = ""
    public static let systemDefaultTitle = "系统默认"

    public static func isExcludedVirtualDevice(uid: String, name: String, transportType: UInt32 = 0) -> Bool {
        let trimmedUID = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedUID.isEmpty || trimmedName.isEmpty { return true }
        if transportType == kAudioDeviceTransportTypeVirtual ||
           transportType == kAudioDeviceTransportTypeAggregate {
            return true
        }
        let excludedTokens = [
            "kkmic",
            "kkvoice",    // Legacy KKvoiceMi2ch_UID / KKvoice Mic driver
            "miremote",   // Legacy MiRemoteV2ch_UID driver
            "vremote",    // Legacy vRemoteDr2ch_UID driver
            "blackhole",
            "soundflower",
            "loopback",
            "cadefaultdeviceaggregate"
        ]
        for token in excludedTokens {
            if trimmedUID.localizedCaseInsensitiveContains(token) ||
               trimmedName.localizedCaseInsensitiveContains(token) {
                return true
            }
        }
        return false
    }

    /// Lists all currently connected physical input devices (excluding virtual/loopback devices).
    public static func listPhysicalDevices() throws -> [KKAudioInputDevice] {
        try KKCoreAudioHelpers.allDeviceIDs(operationPrefix: "input").compactMap { id in
            let channels = (try? KKCoreAudioHelpers.channelCount(id, scope: kAudioDevicePropertyScopeInput, operationPrefix: "input")) ?? 0
            guard channels > 0,
                  let uid = try? KKCoreAudioHelpers.stringProperty(id, kAudioDevicePropertyDeviceUID, operation: "read input device property"),
                  let name = try? KKCoreAudioHelpers.stringProperty(id, kAudioObjectPropertyName, operation: "read input device property") else {
                return nil
            }
            let transport = KKCoreAudioHelpers.transportType(id)
            guard !isExcludedVirtualDevice(uid: uid, name: name, transportType: transport) else {
                return nil
            }
            return KKAudioInputDevice(
                deviceID: id,
                uid: uid,
                name: name,
                transportType: transport,
                inputChannels: Int(channels)
            )
        }
    }

    /// Returns the UID of the current macOS system default input device, if any.
    public static func systemDefaultInputDeviceUID() -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        guard status == noErr, deviceID != kAudioObjectUnknown else { return nil }
        return try? KKCoreAudioHelpers.stringProperty(deviceID, kAudioDevicePropertyDeviceUID, operation: "read input device property")
    }

    /// Resolves the Mac microphone to use for a session.
    /// - Parameters:
    ///   - selectedUID: User-selected UID (`""` = 系统默认).
    ///   - available: Physical input devices (virtual devices already filtered or filtered here).
    ///   - systemDefaultUID: Current macOS system default input UID.
    /// - Returns: The resolved physical input device, or `nil` if no physical input exists.
    public static func resolve(
        selectedUID: String,
        available: [KKAudioInputDevice],
        systemDefaultUID: String?
    ) -> KKAudioInputDevice? {
        let physical = available.filter {
            !isExcludedVirtualDevice(uid: $0.uid, name: $0.name, transportType: $0.transportType)
        }
        guard !physical.isEmpty else { return nil }

        let trimmedSelection = selectedUID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSelection.isEmpty {
            if let explicit = physical.first(where: { $0.uid == trimmedSelection }) {
                return explicit
            }
        }

        // System default: use the system default input if it is a physical device in our catalog.
        if let rawDefault = systemDefaultUID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawDefault.isEmpty,
           let defaultDevice = physical.first(where: { $0.uid == rawDefault }) {
            return defaultDevice
        }

        // If the system default IS a virtual device (e.g. kkMic / BlackHole) or unavailable,
        // fall back to the built-in microphone first, then the first physical input device.
        if let builtIn = physical.first(where: \.isBuiltIn) {
            return builtIn
        }
        return physical.first
    }

    internal static func resolveAudioDeviceID(forUID uid: String) throws -> AudioDeviceID {
        let trimmed = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw KKCoreAudioError.missingDevice(uid) }
        let matches = try KKCoreAudioHelpers.allDeviceIDs(operationPrefix: "input").filter { id in
            let channels = (try? KKCoreAudioHelpers.channelCount(id, scope: kAudioDevicePropertyScopeInput, operationPrefix: "input")) ?? 0
            guard channels > 0,
                  let devUID = try? KKCoreAudioHelpers.stringProperty(id, kAudioDevicePropertyDeviceUID, operation: "read input device property"),
                  devUID == trimmed else { return false }
            let name = (try? KKCoreAudioHelpers.stringProperty(id, kAudioObjectPropertyName, operation: "read input device property")) ?? ""
            let transport = KKCoreAudioHelpers.transportType(id)
            return !isExcludedVirtualDevice(uid: devUID, name: name, transportType: transport)
        }
        guard !matches.isEmpty else { throw KKCoreAudioError.missingDevice(uid) }
        guard matches.count == 1, let first = matches.first else {
            throw KKCoreAudioError.duplicateDeviceUID(uid)
        }
        return first
    }
}
