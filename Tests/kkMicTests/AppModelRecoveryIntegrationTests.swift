import Foundation
import RemoteAudio
import XCTest
@testable import kkMic

@MainActor
final class AppModelRecoveryIntegrationTests: XCTestCase {
    private final class MockRemoteAudioOutput: RemoteAudioOutput {
        func start(deviceUID: String, sampleRate: Int, channels: Int, render: @escaping (Int) -> [Float]) throws {}
        func stop() {}
    }

    private final class AtomicCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var count: Int = 0

        func increment() {
            lock.lock()
            count += 1
            lock.unlock()
        }

        var value: Int {
            lock.lock()
            defer { lock.unlock() }
            return count
        }
    }

    private func makeInstalledProfileXML() -> Data {
        let plist: [[String: Any]] = [
            [
                "_dataType": "SPConfigurationProfileDataType",
                "_items": [
                    [
                        "_name": "spconfigprofile_section_device",
                        "_items": [
                            [
                                "_name": "kkMic Bluetooth Logging",
                                "_items": [
                                    [
                                        "_name": "com.apple.system.logging",
                                        "spconfigprofile_payload_data": [
                                            "Subsystems": [
                                                "com.apple.bluetooth": [
                                                    "DEFAULT-OPTIONS": [
                                                        "Enable-Private-Data": true,
                                                        "Level": ["Enable": "Debug"]
                                                    ]
                                                ]
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
        return (try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)) ?? Data()
    }

    private func makeNotInstalledProfileXML() -> Data {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <array>
            <dict>
                <key>_dataType</key>
                <string>SPConfigurationProfileDataType</string>
                <key>_items</key>
                <array/>
            </dict>
        </array>
        </plist>
        """
        return Data(xml.utf8)
    }

    private func makeHarness(
        profileInstalled: Bool = false,
        initialTime: TimeInterval = 100.0
    ) -> (
        model: AppModel,
        commands: () -> [[String: Any]],
        profileChecks: () -> Int,
        advanceClock: (TimeInterval) -> Void,
        cleanup: () -> Void
    ) {
        let suiteName = "local.kkvoice.recovery.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let updater = AppUpdater(
            userDefaults: defaults,
            currentVersionProvider: { "1.1.3" },
            enablePeriodicTimer: false
        )

        var recordedCommands: [[String: Any]] = []
        var now = initialTime
        let profileCheckCounter = AtomicCounter()
        let xmlData = profileInstalled ? makeInstalledProfileXML() : makeNotInstalledProfileXML()

        let profileService = BluetoothLoggingProfileService(
            profileURLProvider: { nil },
            commandRunner: { _, _, _, _ in
                profileCheckCounter.increment()
                return BluetoothLoggingProfileCommandResult(exitCode: 0, stdout: xmlData)
            },
            urlOpener: { _ in true }
        )

        let recovery = BTLEServerLogRecovery(
            executableURL: URL(fileURLWithPath: "/bin/sleep"),
            argumentsBuilder: { _ in ["60"] },
            callbackQueue: .main,
            forceKillDelaySeconds: 0.05
        )

        let model = AppModel(
            autoRefreshDevices: false,
            updater: updater,
            audioOutput: MockRemoteAudioOutput(),
            commandSender: { recordedCommands.append($0) },
            shortcutSender: {},
            targetCapturingCheck: { false },
            bluetoothProfileService: profileService,
            btleLogRecovery: recovery,
            btleDefaults: defaults,
            clock: { now }
        )
        model.configureForVoiceTesting()

        let cleanup = {
            model.shutdown()
            defaults.removePersistentDomain(forName: suiteName)
        }
        return (
            model,
            { recordedCommands },
            { profileCheckCounter.value },
            { delta in now += delta },
            cleanup
        )
    }

    // MARK: - 1. IPC Metadata Parsing & Batch Badges

    func testIPCMetadataParsingAndBatchBadges() {
        let h = makeHarness()
        defer { h.cleanup() }
        let model = h.model

        let peripheralID = UUID()

        model.handleHelperMessage([
            "type": "ble_connected",
            "name": "Chromecast Remote",
            "peripheralUuid": peripheralID.uuidString
        ])
        XCTAssertEqual(model.connectedPeripheralUUID, peripheralID)
        XCTAssertEqual(model.remoteProductName, "Chromecast Remote")

        model.handleHelperMessage([
            "type": "hid_connected",
            "vendorId": 0x18D1,
            "productId": 0x9450,
            "versionNumber": 0x011B,
            "product": "HID_MOUSE",
            "manufacturer": "zhuhai_jieli",
            "modelFamily": "g9n9n",
            "variant": "g9n9n_jieli_011b",
            "requiresBtleLogRecovery": true
        ])
        XCTAssertEqual(model.remoteVendorID, 0x18D1)
        XCTAssertEqual(model.remoteProductID, 0x9450)
        XCTAssertEqual(model.remoteHIDVersion, 0x011B)
        XCTAssertEqual(model.remoteManufacturer, "zhuhai_jieli")
        XCTAssertEqual(model.remoteModelFamily, "g9n9n")
        XCTAssertEqual(model.remoteVariant, "g9n9n_jieli_011b")
        XCTAssertTrue(model.remoteRequiresBtleLogRecovery)
        XCTAssertEqual(model.remoteBatchBadgeText, "G9N9N · 0x011B")
        XCTAssertEqual(model.resolvedBtleReportLayout, .consumerReport2)

        // device_info updates firmware/model/variant for G9N9N FW 26.7
        model.handleHelperMessage([
            "type": "device_info",
            "modelFamily": "g9n9n",
            "variant": "g9n9n_short_26_7",
            "manufacturer": "Google Inc.",
            "modelNumber": "A0",
            "firmwareRevision": "26.7",
            "hardwareRevision": "PVT/MP",
            "hidVersion": 0x0110,
            "requiresBtleLogRecovery": true
        ])
        XCTAssertEqual(model.remoteModelNumber, "A0")
        XCTAssertEqual(model.remoteFirmwareRevision, "26.7")
        XCTAssertEqual(model.remoteHardwareRevision, "PVT/MP")
        XCTAssertEqual(model.remoteHIDVersion, 0x0110)
        XCTAssertEqual(model.remoteBatchBadgeText, "G9N9N · FW 26.7")
        XCTAssertEqual(model.resolvedBtleReportLayout, .indexedReport1)
        XCTAssertTrue(model.remoteRequiresBtleLogRecovery)

        // device_ready updates metadata for G9N9N FW 26.2 native
        model.handleHelperMessage([
            "type": "device_ready",
            "peripheralUuid": peripheralID.uuidString,
            "modelFamily": "g9n9n",
            "variant": "g9n9n_native_26_2",
            "firmwareRevision": "26.2",
            "requiresBtleLogRecovery": false
        ])
        XCTAssertEqual(model.remoteBatchBadgeText, "G9N9N · FW 26.2")
        XCTAssertEqual(model.resolvedBtleReportLayout, .indexedReport1)
        XCTAssertFalse(model.remoteRequiresBtleLogRecovery)

        // Other families
        model.handleHelperMessage([
            "type": "device_info",
            "modelFamily": "gy3le",
            "variant": "gy3le_streamer",
            "requiresBtleLogRecovery": false
        ])
        XCTAssertEqual(model.remoteBatchBadgeText, "GY3LE · Streamer")

        model.handleHelperMessage([
            "type": "device_info",
            "modelFamily": "android_tv_g10",
            "variant": "android_tv_generic"
        ])
        XCTAssertEqual(model.remoteBatchBadgeText, "Remote G10")

        model.handleHelperMessage([
            "type": "device_info",
            "modelFamily": "android_tv_g20s",
            "variant": "android_tv_generic"
        ])
        XCTAssertEqual(model.remoteBatchBadgeText, "G20S PRO")

        model.handleHelperMessage([
            "type": "device_info",
            "modelFamily": "android_tv_ur02",
            "variant": "android_tv_generic"
        ])
        XCTAssertEqual(model.remoteBatchBadgeText, "UR02")

        model.handleHelperMessage([
            "type": "device_info",
            "modelFamily": "android_tv_atvv",
            "variant": "android_tv_generic"
        ])
        XCTAssertEqual(model.remoteBatchBadgeText, "Android TV · ATVV")
    }

    func testDisconnectMetadataCleanupSemantics() {
        let h = makeHarness()
        defer { h.cleanup() }
        let model = h.model

        let uuid = UUID()
        model.handleHelperMessage([
            "type": "ble_connected",
            "name": "Chromecast Remote",
            "peripheralUuid": uuid.uuidString
        ])
        model.handleHelperMessage([
            "type": "hid_connected",
            "modelFamily": "g9n9n",
            "variant": "g9n9n_native_26_2",
            "requiresBtleLogRecovery": false
        ])
        model.handleButtonDown("03", source: .hid)
        XCTAssertTrue(model.nativeSingleKeyHIDConfirmed)

        // HID disconnects while BLE is still connected -> preserve connectedPeripheralUUID, clear HID metadata
        model.handleHelperMessage(["type": "hid_disconnected"])
        XCTAssertEqual(model.connectedPeripheralUUID, uuid)
        XCTAssertFalse(model.nativeSingleKeyHIDConfirmed)
        XCTAssertNil(model.remoteVariant)

        // BLE disconnects -> clear connectedPeripheralUUID
        model.handleHelperMessage(["type": "ble_disconnected"])
        XCTAssertNil(model.connectedPeripheralUUID)
        XCTAssertNil(model.remoteBatchBadgeText)

        // Reconnect and exit helper -> clears everything
        model.handleHelperMessage([
            "type": "ble_connected",
            "name": "Chromecast Remote",
            "peripheralUuid": uuid.uuidString
        ])
        model.handleHelperMessage(["type": "helper_process_exited"])
        XCTAssertNil(model.connectedPeripheralUUID)
        XCTAssertFalse(model.nativeSingleKeyHIDConfirmed)
        XCTAssertEqual(model.btleLogRecoveryState, .disabled)
    }

    // MARK: - 2. Cross-Source 150ms Deduplication & Wake-Up

    func testCrossSource150msDedupAndRepeatedTapAfterWindow() {
        let h = makeHarness()
        defer { h.cleanup() }
        let model = h.model

        // Voice channel ready so scan_remote wake-up is not emitted during dedup test
        model.handleHelperMessage(["type": "hid_connected", "modelFamily": "g9n9n", "variant": "g9n9n_short_26_7", "requiresBtleLogRecovery": true])
        model.handleHelperMessage(["type": "device_ready"])

        let postKeyCount: () -> Int = {
            h.commands().filter { ($0["type"] as? String) == "post_key" }.count
        }

        // First press from HID at t=100.000
        model.handleButtonDown("03", source: .hid)
        XCTAssertEqual(postKeyCount(), 1)

        // Duplicate down from btleLog at t=100.050 (+50ms < 150ms) -> suppressed
        h.advanceClock(0.050)
        model.handleButtonDown("03", source: .btleLog)
        XCTAssertEqual(postKeyCount(), 1, "Cross-source duplicate within 150ms must not double-fire")

        // Release from btleLog at t=100.080 -> allowed (distinct isDown == false)
        h.advanceClock(0.030)
        model.handleButtonUp("03", source: .btleLog)
        XCTAssertNil(model.lastPressedButtonID)

        // Duplicate release from HID at t=100.100 (+20ms < 150ms) -> suppressed cleanly
        h.advanceClock(0.020)
        model.handleButtonUp("03", source: .hid)

        // Legitimate second tap after >150ms (t=100.300, +250ms after first down) -> fires!
        h.advanceClock(0.200)
        model.handleButtonDown("03", source: .btleLog)
        XCTAssertEqual(postKeyCount(), 2, "Legitimate tap after >150ms must fire")

        // Duplicate from HID within 150ms of btleLog down (+40ms) -> suppressed
        h.advanceClock(0.040)
        model.handleButtonDown("03", source: .hid)
        XCTAssertEqual(postKeyCount(), 2)

        // Independent button ("04") within 150ms -> fires!
        h.advanceClock(0.010)
        model.handleButtonDown("04", source: .hid)
        XCTAssertEqual(postKeyCount(), 3)
    }

    func testBtleLogButtonKicksScanRemoteWhenVoiceChannelNotReady() {
        let h = makeHarness()
        defer { h.cleanup() }
        let model = h.model

        XCTAssertTrue(model.isSessionActive)
        XCTAssertFalse(model.voiceChannelReady)

        model.handleButtonDown("03", source: .btleLog)
        let scanCommands = h.commands().filter { ($0["type"] as? String) == "scan_remote" }
        XCTAssertEqual(scanCommands.count, 1)
    }

    // MARK: - 3. Opt-in Default OFF, Native Isolation & Uninstall Cleanup

    func testOptInDefaultOffAndUninstallKeyPresence() {
        let h = makeHarness(profileInstalled: true)
        defer { h.cleanup() }
        let model = h.model

        XCTAssertFalse(model.btleLogRecoveryEnabled, "BTLE log recovery must default to OFF")
        XCTAssertEqual(model.btleLogRecoveryState, .disabled)
        XCTAssertTrue(
            AppModel.uninstallKnownPreferenceKeys.contains("btleLogButtonRecoveryEnabled"),
            "Uninstall cleanup must include btleLogButtonRecoveryEnabled"
        )
        XCTAssertTrue(
            LegacyPreferencesMigrator.keysToMigrate.contains("btleLogButtonRecoveryEnabled"),
            "Legacy preferences migrator must include btleLogButtonRecoveryEnabled"
        )

        // Even with remote connected, staying opted-out keeps recovery disabled
        model.handleHelperMessage([
            "type": "ble_connected",
            "name": "Chromecast Remote",
            "peripheralUuid": UUID().uuidString
        ])
        model.handleHelperMessage([
            "type": "hid_connected",
            "modelFamily": "g9n9n",
            "variant": "g9n9n_jieli_011b",
            "requiresBtleLogRecovery": true
        ])
        XCTAssertEqual(model.btleLogRecoveryState, .disabled)
    }

    func testNativeIsolationDisablesBtleLogRecoveryOnNativeSingleKeyHID() async {
        let h = makeHarness(profileInstalled: true)
        defer { h.cleanup() }
        let model = h.model

        let uuid = UUID()
        model.handleHelperMessage([
            "type": "ble_connected",
            "name": "Chromecast Remote",
            "peripheralUuid": uuid.uuidString
        ])
        model.handleHelperMessage([
            "type": "hid_connected",
            "modelFamily": "g9n9n",
            "variant": "g9n9n_native_26_2",
            "requiresBtleLogRecovery": false
        ])

        model.setBtleLogRecoveryEnabled(true)
        await model.refreshBluetoothLoggingProfileStatusAsync()
        XCTAssertEqual(model.btleProfileStatus, .installed)

        // Voice key ("09") should NOT confirm native single-key HID
        model.handleButtonDown("09", source: .hid)
        XCTAssertFalse(model.nativeSingleKeyHIDConfirmed)

        // Non-voice HID single key confirms native HID and stops recovery
        model.handleButtonDown("03", source: .hid)
        XCTAssertTrue(model.nativeSingleKeyHIDConfirmed)
        XCTAssertEqual(model.btleLogRecoveryState, .disabled)
    }

    func testShortReportBatchDoesNotTriggerNativeIsolationOnHIDEvent() {
        let h = makeHarness(profileInstalled: true)
        defer { h.cleanup() }
        let model = h.model

        model.handleHelperMessage([
            "type": "hid_connected",
            "modelFamily": "g9n9n",
            "variant": "g9n9n_short_26_7",
            "requiresBtleLogRecovery": true
        ])

        // Even if a 2-key chord reaches HID on FW 26.7, nativeSingleKeyHIDConfirmed stays false
        model.handleButtonDown("03", source: .hid)
        XCTAssertFalse(model.nativeSingleKeyHIDConfirmed)
    }

    func testRedactedLatchAndUnattributedThrottle() async {
        let h = makeHarness(profileInstalled: false, initialTime: 500.0)
        defer { h.cleanup() }
        let model = h.model

        model.setBtleLogRecoveryEnabled(true)
        await model.refreshBluetoothLoggingProfileStatusAsync()
        XCTAssertEqual(model.btleProfileStatus, .notInstalled)
        XCTAssertEqual(model.btleLogRecoveryState, .waitingForProfile)

        let baselineChecks = h.profileChecks()

        // Attributed redaction latches and pauses recovery
        model.handleBtleRedactedObserved(attributed: true)
        XCTAssertTrue(model.btlePrivateDataRedacted)
        XCTAssertEqual(model.btleLogRecoveryState, .pausedPrivateDataRedacted)

        // Recheck clears the latch
        model.recheckAfterPrivateDataRedaction()
        XCTAssertFalse(model.btlePrivateDataRedacted)

        // Wait a tick for async recheck task
        try? await Task.sleep(nanoseconds: 50_000_000)
        let afterRecheck = h.profileChecks()
        XCTAssertGreaterThan(afterRecheck, baselineChecks)

        // Unattributed redaction triggers throttled (10s) refresh
        model.handleBtleRedactedObserved(attributed: false)
        try? await Task.sleep(nanoseconds: 50_000_000)
        let afterFirstUnattributed = h.profileChecks()
        XCTAssertEqual(afterFirstUnattributed, afterRecheck + 1)

        // Within 10s -> throttled (no extra check)
        h.advanceClock(5.0)
        model.handleBtleRedactedObserved(attributed: false)
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(h.profileChecks(), afterFirstUnattributed)

        // Past 10s -> triggers refresh again
        h.advanceClock(6.0)
        model.handleBtleRedactedObserved(attributed: false)
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(h.profileChecks(), afterFirstUnattributed + 1)
    }
}
