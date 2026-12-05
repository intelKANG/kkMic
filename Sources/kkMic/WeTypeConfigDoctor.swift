import AppKit
import CoreAudio
import Foundation
import VoiceSessions

/// Parsed read-only snapshot of relevant keys from WeType's MMKV settings file.
struct WeTypeSettingsSnapshot: Equatable, Sendable {
    var voiceToggleEnabled: Bool?
    var voicePTTEnabled: Bool?
    var globalShortcutEnabled: Bool?
    var toggleKeyCodes: [Int]?
    var pttKeyCodes: [Int]?
    var preferredMicUID: String?
}

enum WeTypeDetectedMode: String, Equatable, Sendable {
    case holdToTalk
    case toggle
    case both
    case unknown
}

enum WeTypeWarning: Equatable, Identifiable, Sendable {
    case wrongMicrophone(selectedUID: String, displayName: String)
    case globalShortcutDisabled
    case shortcutKeyMismatch(expectedKeyName: String)

    var id: String {
        switch self {
        case .wrongMicrophone(let uid, _):
            return "wrongMicrophone:\(uid)"
        case .globalShortcutDisabled:
            return "globalShortcutDisabled"
        case .shortcutKeyMismatch(let expected):
            return "shortcutKeyMismatch:\(expected)"
        }
    }

    var message: String {
        switch self {
        case .wrongMicrophone(_, let displayName):
            return L10n.f(
                "当前麦克风为「%@」，请改为「kkMic」或「自动检测」",
                "Microphone is set to \"%@\". Switch it to \"kkMic\" or \"Auto Detect\".",
                displayName
            )
        case .globalShortcutDisabled:
            return L10n.t(
                "未开启「快捷键全局生效」（微信输入法 → 语音输入）",
                "Enable \"Global Shortcut\" in WeType → Voice Input so shortcuts work everywhere."
            )
        case .shortcutKeyMismatch(let expectedKeyName):
            return L10n.f(
                "语音快捷键与当前「%@」不一致，请保持一致",
                "Voice shortcut does not match \"%@\". Set both to the same key.",
                expectedKeyName
            )
        }
    }
}

struct WeTypeDiagnostic: Equatable, Sendable {
    let isWeTypeRunning: Bool
    let detectedMode: WeTypeDetectedMode
    let preferredMicUID: String?
    let preferredMicDisplayName: String?
    let warnings: [WeTypeWarning]
}

/// Strictly read-only diagnostic inspector for WeType's local MMKV settings.
struct WeTypeConfigDoctor {
    static let defaultSettingsURL: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/WeType/mmkv/wetype.settings", isDirectory: false)

    private static let keyVoiceToggle = "voiceToggleHotKey"
    private static let keyVoicePTT = "voicePTTHotKey"
    private static let keyGlobalShortcut = "voiceShortcutGlobalEnabled"
    private static let keyGlobalShortcutSnake = "voice_shortcut_global_enabled"
    private static let keyToggleKeyCodes = "voiceToggleShortcut_keyCodes"
    private static let keyPTTKeyCodes = "voicePTTShortcut_keyCodes"
    private static let keyPreferredMicUID = "voice.input.preferredDeviceUID.v2"

    private let settingsDataProvider: () -> Data?
    private let isWeTypeRunningProvider: () -> Bool
    private let audioDeviceNameResolver: (String) -> String?

    init(
        settingsDataProvider: @escaping () -> Data? = WeTypeConfigDoctor.defaultSettingsDataProvider,
        isWeTypeRunning: @escaping () -> Bool = WeTypeConfigDoctor.defaultIsWeTypeRunning,
        audioDeviceNameResolver: @escaping (String) -> String? = WeTypeConfigDoctor.defaultAudioDeviceNameResolver
    ) {
        self.settingsDataProvider = settingsDataProvider
        self.isWeTypeRunningProvider = isWeTypeRunning
        self.audioDeviceNameResolver = audioDeviceNameResolver
    }

    static func defaultSettingsDataProvider() -> Data? {
        try? Data(contentsOf: defaultSettingsURL)
    }

    static func defaultIsWeTypeRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains { app in
            guard let bundleID = app.bundleIdentifier?.lowercased() else { return false }
            return bundleID == "com.tencent.inputmethod.wetype"
                || bundleID.hasPrefix("com.tencent.inputmethod.wetype.")
        }
    }

    static func defaultAudioDeviceNameResolver(_ uid: String) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size
        ) == noErr, size > 0 else {
            return nil
        }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.stride
        guard count > 0 else { return nil }
        var deviceIDs = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceIDs
        ) == noErr else {
            return nil
        }
        for deviceID in deviceIDs {
            guard let deviceUID = coreAudioStringProperty(deviceID, selector: kAudioDevicePropertyDeviceUID),
                  deviceUID == uid else {
                continue
            }
            return coreAudioStringProperty(deviceID, selector: kAudioObjectPropertyName)
        }
        return nil
    }

    private static func coreAudioStringProperty(
        _ objectID: AudioObjectID,
        selector: AudioObjectPropertySelector
    ) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &value) == noErr else {
            return nil
        }
        return value?.takeRetainedValue() as String?
    }

    /// Parses only the active MMKV region `data[4 ..< min(data.count, 4 + Int(actualSize))]`.
    /// Bytes beyond `4 + actualSize` are never read because MMKV leaves stale pages unzeroed.
    static func parseMMKVSettings(_ data: Data) -> WeTypeSettingsSnapshot {
        guard data.count >= 4 else { return WeTypeSettingsSnapshot() }
        let start = data.startIndex
        let actualSize: UInt32 =
            UInt32(data[start])
            | (UInt32(data[start + 1]) << 8)
            | (UInt32(data[start + 2]) << 16)
            | (UInt32(data[start + 3]) << 24)
        let availableAfterHeader = UInt64(data.count - 4)
        let activeLength = Int(min(UInt64(actualSize), availableAfterHeader))
        guard activeLength > 0 else { return WeTypeSettingsSnapshot() }

        let payload = Array(data[(start + 4)..<(start + 4 + activeLength)])
        return WeTypeSettingsSnapshot(
            voiceToggleEnabled: lastBoolValue(forKey: keyVoiceToggle, in: payload),
            voicePTTEnabled: lastBoolValue(forKey: keyVoicePTT, in: payload),
            globalShortcutEnabled: lastBoolValue(forKey: keyGlobalShortcut, in: payload)
                ?? lastBoolValue(forKey: keyGlobalShortcutSnake, in: payload),
            toggleKeyCodes: parseKeyCodes(lastStringValue(forKey: keyToggleKeyCodes, in: payload)),
            pttKeyCodes: parseKeyCodes(lastStringValue(forKey: keyPTTKeyCodes, in: payload)),
            preferredMicUID: lastStringValue(forKey: keyPreferredMicUID, in: payload)
        )
    }

    static func detectMode(from snapshot: WeTypeSettingsSnapshot) -> WeTypeDetectedMode {
        let ptt = snapshot.voicePTTEnabled == true
        let toggle = snapshot.voiceToggleEnabled == true
        switch (ptt, toggle) {
        case (true, false):
            return .holdToTalk
        case (false, true):
            return .toggle
        case (true, true):
            return .both
        case (false, false):
            return .unknown
        }
    }

    func diagnose(
        expectedMicUID: String = DriverInstaller.deviceUID,
        inputDefinition: ShortcutDefinition
    ) -> WeTypeDiagnostic {
        let running = isWeTypeRunningProvider()
        guard let rawData = settingsDataProvider() else {
            return WeTypeDiagnostic(
                isWeTypeRunning: running,
                detectedMode: .unknown,
                preferredMicUID: nil,
                preferredMicDisplayName: nil,
                warnings: []
            )
        }

        let snapshot = Self.parseMMKVSettings(rawData)
        let detectedMode = Self.detectMode(from: snapshot)
        let trimmedExpectedMic = expectedMicUID.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedExpectedMic = trimmedExpectedMic.isEmpty ? DriverInstaller.deviceUID : trimmedExpectedMic

        let preferredUID = snapshot.preferredMicUID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let nonEmptyPreferredUID = (preferredUID?.isEmpty == false) ? preferredUID : nil
        let resolvedDisplayName = nonEmptyPreferredUID.map { resolveMicDisplayName(for: $0) }

        var warnings: [WeTypeWarning] = []

        if let micUID = nonEmptyPreferredUID, micUID != normalizedExpectedMic {
            warnings.append(.wrongMicrophone(selectedUID: micUID, displayName: resolvedDisplayName ?? micUID))
        }

        if snapshot.globalShortcutEnabled == false {
            warnings.append(.globalShortcutDisabled)
        }

        if let expectedKeyCode = Self.standaloneKeyCode(for: inputDefinition) {
            let expectedName = Self.localizedKeyName(for: inputDefinition)
            if Self.hasSingleKeyMismatch(
                detectedMode: detectedMode,
                snapshot: snapshot,
                expectedKeyCode: expectedKeyCode
            ) {
                warnings.append(.shortcutKeyMismatch(expectedKeyName: expectedName))
            }
        }

        return WeTypeDiagnostic(
            isWeTypeRunning: running,
            detectedMode: detectedMode,
            preferredMicUID: nonEmptyPreferredUID,
            preferredMicDisplayName: resolvedDisplayName,
            warnings: warnings
        )
    }

    private func resolveMicDisplayName(for uid: String) -> String {
        if let resolved = audioDeviceNameResolver(uid)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !resolved.isEmpty {
            return resolved
        }
        if uid == "BuddyMic2ch_UID" {
            return "Remote Buddy Mic"
        }
        if uid == DriverInstaller.deviceUID {
            return DriverInstaller.deviceName
        }
        return uid
    }

    private static func standaloneKeyCode(for definition: ShortcutDefinition) -> Int? {
        guard definition.modifiers.isEmpty else { return nil }
        let system = definition.systemShortcut
        if let key = system.key, system.modifiers.isEmpty {
            return Int(key)
        }
        if system.key == nil, system.modifiers.count == 1 {
            return Int(system.modifiers[0].keyCode)
        }
        return nil
    }

    private static func localizedKeyName(for definition: ShortcutDefinition) -> String {
        if definition.modifiers.isEmpty,
           let choice = InputShortcut.choices.first(where: { $0.helperKey == definition.keyName }) {
            return choice.name
        }
        return definition.displayString
    }

    private static func hasSingleKeyMismatch(
        detectedMode: WeTypeDetectedMode,
        snapshot: WeTypeSettingsSnapshot,
        expectedKeyCode: Int
    ) -> Bool {
        switch detectedMode {
        case .holdToTalk:
            guard let codes = snapshot.pttKeyCodes, codes.count == 1 else { return false }
            return codes[0] != expectedKeyCode
        case .toggle:
            guard let codes = snapshot.toggleKeyCodes, codes.count == 1 else { return false }
            return codes[0] != expectedKeyCode
        case .both:
            let pttSingle = snapshot.pttKeyCodes?.count == 1 ? snapshot.pttKeyCodes?[0] : nil
            let toggleSingle = snapshot.toggleKeyCodes?.count == 1 ? snapshot.toggleKeyCodes?[0] : nil
            guard pttSingle != nil || toggleSingle != nil else { return false }
            if pttSingle == expectedKeyCode || toggleSingle == expectedKeyCode {
                return false
            }
            return true
        case .unknown:
            return false
        }
    }

    // MARK: - MMKV Append-Log Scanner

    private static func isKeyIdentifierByte(_ byte: UInt8) -> Bool {
        (byte >= 0x30 && byte <= 0x39) // 0-9
            || (byte >= 0x41 && byte <= 0x5A) // A-Z
            || (byte >= 0x61 && byte <= 0x7A) // a-z
            || byte == 0x5F // _
            || byte == 0x2E // .
    }

    private static func hasExactPrecedingKeyLength(_ keyLength: Int, before keyStart: Int, in bytes: [UInt8]) -> Bool {
        guard keyStart > 0, keyLength < 128 else { return false }
        return Int(bytes[keyStart - 1]) == keyLength
    }

    private static func findOccurrences(of keyBytes: [UInt8], in payload: [UInt8]) -> [Int] {
        guard !keyBytes.isEmpty, payload.count >= keyBytes.count else { return [] }
        var indices: [Int] = []
        let limit = payload.count - keyBytes.count
        var i = 0
        while i <= limit {
            if payload[i] == keyBytes[0] {
                var matched = true
                for j in 1..<keyBytes.count {
                    if payload[i + j] != keyBytes[j] {
                        matched = false
                        break
                    }
                }
                if matched {
                    let boundaryOK = (i == 0) || !isKeyIdentifierByte(payload[i - 1])
                    if boundaryOK {
                        indices.append(i)
                    }
                }
            }
            i += 1
        }
        return indices
    }

    private static func lastBoolValue(forKey key: String, in payload: [UInt8]) -> Bool? {
        let keyBytes = Array(key.utf8)
        var lastValue: Bool?
        for start in findOccurrences(of: keyBytes, in: payload) {
            let valueStart = start + keyBytes.count
            guard valueStart < payload.count else { continue }
            if payload[valueStart] == 0x00,
               hasExactPrecedingKeyLength(keyBytes.count, before: start, in: payload) {
                // MMKV deletion tombstone
                lastValue = nil
                continue
            }
            guard valueStart + 1 < payload.count, payload[valueStart] == 0x01 else { continue }
            let rawBool = payload[valueStart + 1]
            if rawBool == 0x00 {
                lastValue = false
            } else if rawBool == 0x01 {
                lastValue = true
            }
        }
        return lastValue
    }

    private static func lastStringValue(forKey key: String, in payload: [UInt8]) -> String? {
        let keyBytes = Array(key.utf8)
        var lastValue: String?
        for start in findOccurrences(of: keyBytes, in: payload) {
            let valueStart = start + keyBytes.count
            guard valueStart < payload.count else { continue }
            guard let (outerLen, outerBytesRead) = decodeVarint(payload, at: valueStart) else { continue }
            if outerLen == 0 {
                if hasExactPrecedingKeyLength(keyBytes.count, before: start, in: payload) {
                    // MMKV deletion tombstone
                    lastValue = nil
                }
                continue
            }
            let containerStart = valueStart + outerBytesRead
            guard containerStart <= payload.count,
                  outerLen >= 0,
                  outerLen <= payload.count - containerStart else { continue }
            let containerEnd = containerStart + outerLen
            guard let (innerLen, innerBytesRead) = decodeVarint(payload, at: containerStart) else { continue }
            guard innerBytesRead <= outerLen,
                  innerLen >= 0,
                  innerLen <= outerLen - innerBytesRead else {
                continue
            }
            let stringStart = containerStart + innerBytesRead
            let stringEnd = stringStart + innerLen
            guard stringEnd <= containerEnd else { continue }
            if let decoded = String(bytes: payload[stringStart..<stringEnd], encoding: .utf8) {
                lastValue = decoded
            }
        }
        return lastValue
    }

    private static func decodeVarint(_ bytes: [UInt8], at start: Int) -> (value: Int, bytesRead: Int)? {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        var index = start
        while index < bytes.count && shift < 64 {
            let byte = bytes[index]
            if shift == 63 && byte != 0 {
                return nil
            }
            result |= UInt64(byte & 0x7F) << shift
            index += 1
            if (byte & 0x80) == 0 {
                guard result <= UInt64(Int.max) else { return nil }
                return (Int(result), index - start)
            }
            shift += 7
        }
        return nil
    }

    private static func parseKeyCodes(_ raw: String?) -> [Int]? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode([Int].self, from: data)
    }
}
