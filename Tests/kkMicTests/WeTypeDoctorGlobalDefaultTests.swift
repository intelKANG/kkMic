import Foundation
import VoiceSessions
import XCTest
@testable import kkMic

final class WeTypeDoctorGlobalDefaultTests: XCTestCase {
    // MARK: - MMKV Fixture Helpers

    private func encodeVarint(_ value: Int) -> [UInt8] {
        var n = UInt64(value)
        var bytes: [UInt8] = []
        repeat {
            var byte = UInt8(n & 0x7F)
            n >>= 7
            if n != 0 {
                byte |= 0x80
            }
            bytes.append(byte)
        } while n != 0
        return bytes
    }

    private func encodeBoolEntry(key: String, value: Bool) -> [UInt8] {
        let keyBytes = Array(key.utf8)
        return encodeVarint(keyBytes.count) + keyBytes + [0x01, value ? 0x01 : 0x00]
    }

    private func encodeStringEntry(key: String, value: String) -> [UInt8] {
        let keyBytes = Array(key.utf8)
        let strBytes = Array(value.utf8)
        let inner = encodeVarint(strBytes.count) + strBytes
        return encodeVarint(keyBytes.count) + keyBytes + encodeVarint(inner.count) + inner
    }

    private func makeMMKVData(activeEntries: [[UInt8]], staleTailEntries: [[UInt8]] = []) -> Data {
        let activePayload = activeEntries.flatMap { $0 }
        let staleTail = staleTailEntries.flatMap { $0 }
        let actualSize = UInt32(activePayload.count)
        let header: [UInt8] = [
            UInt8(actualSize & 0xFF),
            UInt8((actualSize >> 8) & 0xFF),
            UInt8((actualSize >> 16) & 0xFF),
            UInt8((actualSize >> 24) & 0xFF)
        ]
        return Data(header + activePayload + staleTail)
    }

    private func baseEntries() -> [[UInt8]] {
        [
            encodeBoolEntry(key: "voicePTTHotKey", value: true),
            encodeStringEntry(key: "voicePTTShortcut_keyCodes", value: "[55]"),
            encodeStringEntry(key: "voice.input.preferredDeviceUID.v2", value: "kkMic2ch_UID")
        ]
    }

    private func makeDoctor(data: Data) -> WeTypeConfigDoctor {
        WeTypeConfigDoctor(
            settingsDataProvider: { data },
            isWeTypeRunning: { true },
            audioDeviceNameResolver: { _ in nil }
        )
    }

    // MARK: - Global Shortcut Default & Explicit Cases

    func testOmittedGlobalShortcutDefaultsToEnabledWithNoWarnings() throws {
        let data = makeMMKVData(activeEntries: baseEntries())
        let snapshot = WeTypeConfigDoctor.parseMMKVSettings(data)
        XCTAssertNil(snapshot.globalShortcutEnabled)

        let leftCmdDef = try XCTUnwrap(ShortcutDefinition(keyName: "LeftCommand"))
        let diag = makeDoctor(data: data).diagnose(
            expectedMicUID: DriverInstaller.deviceUID,
            inputDefinition: leftCmdDef
        )
        XCTAssertEqual(diag.detectedMode, .holdToTalk)
        XCTAssertTrue(diag.warnings.isEmpty)
    }

    func testExplicitCamelCaseGlobalShortcutDisabledWarns() throws {
        let data = makeMMKVData(
            activeEntries: baseEntries() + [
                encodeBoolEntry(key: "voiceShortcutGlobalEnabled", value: false)
            ]
        )
        let snapshot = WeTypeConfigDoctor.parseMMKVSettings(data)
        XCTAssertEqual(snapshot.globalShortcutEnabled, false)

        let leftCmdDef = try XCTUnwrap(ShortcutDefinition(keyName: "LeftCommand"))
        let diag = makeDoctor(data: data).diagnose(
            expectedMicUID: DriverInstaller.deviceUID,
            inputDefinition: leftCmdDef
        )
        XCTAssertEqual(diag.warnings, [.globalShortcutDisabled])
    }

    func testSnakeCaseGlobalShortcutDisabledWarns() throws {
        let data = makeMMKVData(
            activeEntries: baseEntries() + [
                encodeBoolEntry(key: "voice_shortcut_global_enabled", value: false)
            ]
        )
        let snapshot = WeTypeConfigDoctor.parseMMKVSettings(data)
        XCTAssertEqual(snapshot.globalShortcutEnabled, false)

        let leftCmdDef = try XCTUnwrap(ShortcutDefinition(keyName: "LeftCommand"))
        let diag = makeDoctor(data: data).diagnose(
            expectedMicUID: DriverInstaller.deviceUID,
            inputDefinition: leftCmdDef
        )
        XCTAssertEqual(diag.warnings, [.globalShortcutDisabled])
    }

    func testExplicitCamelCaseGlobalShortcutEnabledProducesNoWarnings() throws {
        let data = makeMMKVData(
            activeEntries: baseEntries() + [
                encodeBoolEntry(key: "voiceShortcutGlobalEnabled", value: true)
            ]
        )
        let snapshot = WeTypeConfigDoctor.parseMMKVSettings(data)
        XCTAssertEqual(snapshot.globalShortcutEnabled, true)

        let leftCmdDef = try XCTUnwrap(ShortcutDefinition(keyName: "LeftCommand"))
        let diag = makeDoctor(data: data).diagnose(
            expectedMicUID: DriverInstaller.deviceUID,
            inputDefinition: leftCmdDef
        )
        XCTAssertTrue(diag.warnings.isEmpty)
    }
}
