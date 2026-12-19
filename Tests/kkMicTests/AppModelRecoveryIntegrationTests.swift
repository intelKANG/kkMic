import Foundation
import RemoteAudio
import SnapNote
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
                                "spconfigprofile_profile_identifier": BluetoothLoggingProfileService.profilePayloadIdentifier,
                                "_items": [
                                    [
                                        "_name": "com.apple.system.logging",
                                        "spconfigprofile_payload_identifier": "local.kkvoice.bluetooth-logging.payload",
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

    func testNoteActionFencesRecordingAndUpdatesUntilMatchingReply() throws {
        let h = makeHarness()
        defer { h.cleanup() }
        let model = h.model
        model.quickNoteProvider = .appleNotes
        model.createSnapNote()
        XCTAssertTrue(model.isSnapNoteBusy)
        XCTAssertEqual(model.updater.canPresentOrAutoInstall?(), false)
        model.createSnapNote()
        let sent = h.commands().filter { $0["target"] as? String == "appleNotesNewNote" }
        XCTAssertEqual(sent.count, 1)
        let id = try XCTUnwrap(sent.first?["actionId"] as? String)
        model.handleHelperMessage(["type": "action_done", "actionId": UUID().uuidString])
        XCTAssertTrue(model.isSnapNoteBusy)
        model.handleHelperMessage(["type": "action_error", "actionId": id])
        XCTAssertFalse(model.isSnapNoteBusy)
        XCTAssertEqual(model.updater.canPresentOrAutoInstall?(), true)
        model.createSnapNote()
        XCTAssertTrue(model.isSnapNoteBusy)
        model.handleHelperMessage(["type": "helper_process_exited"])
        XCTAssertFalse(model.isSnapNoteBusy)
    }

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

    func testBtleLogRecoveryCardVisibilityOnlyWhenShortReportRemoteConnected() {
        let h = makeHarness(profileInstalled: true)
        defer { h.cleanup() }
        let model = h.model

        // Session active, waiting for remote (not connected) -> hidden
        XCTAssertFalse(model.shouldShowBtleLogRecoveryCard)

        // Standby -> hidden
        model.handleHelperMessage(["type": "remote_standby"])
        XCTAssertFalse(model.shouldShowBtleLogRecoveryCard)

        // Native remote connected (G9N9N FW 26.2) -> hidden
        let nativeUUID = UUID()
        model.handleHelperMessage([
            "type": "ble_connected",
            "name": "Chromecast Remote",
            "peripheralUuid": nativeUUID.uuidString
        ])
        model.handleHelperMessage([
            "type": "hid_connected",
            "modelFamily": "g9n9n",
            "variant": "g9n9n_native_26_2",
            "requiresBtleLogRecovery": false
        ])
        model.handleHelperMessage([
            "type": "device_ready",
            "modelFamily": "g9n9n",
            "variant": "g9n9n_native_26_2",
            "requiresBtleLogRecovery": false
        ])
        XCTAssertFalse(model.shouldShowBtleLogRecoveryCard)

        // GY3LE Streamer connected -> hidden
        model.handleHelperMessage([
            "type": "device_info",
            "modelFamily": "gy3le",
            "variant": "gy3le_streamer",
            "requiresBtleLogRecovery": false
        ])
        XCTAssertFalse(model.shouldShowBtleLogRecoveryCard)

        // Short-report 0x011B connected -> visible
        model.handleHelperMessage([
            "type": "hid_connected",
            "vendorId": 0x18D1,
            "productId": 0x9450,
            "versionNumber": 0x011B,
            "modelFamily": "g9n9n",
            "variant": "g9n9n_jieli_011b",
            "requiresBtleLogRecovery": true
        ])
        XCTAssertTrue(model.shouldShowBtleLogRecoveryCard)

        // Short-report FW 26.7 connected -> visible
        model.handleHelperMessage([
            "type": "device_info",
            "modelFamily": "g9n9n",
            "variant": "g9n9n_short_26_7",
            "firmwareRevision": "26.7",
            "requiresBtleLogRecovery": true
        ])
        XCTAssertTrue(model.shouldShowBtleLogRecoveryCard)

        // Disconnect HID + BLE -> hidden again
        model.handleHelperMessage(["type": "hid_disconnected"])
        model.handleHelperMessage(["type": "ble_disconnected"])
        XCTAssertFalse(model.shouldShowBtleLogRecoveryCard)

        // Reconnect short-report remote, then helper exits / disconnect -> hidden
        model.handleHelperMessage([
            "type": "hid_connected",
            "modelFamily": "g9n9n",
            "variant": "g9n9n_short_26_0",
            "requiresBtleLogRecovery": true
        ])
        XCTAssertTrue(model.shouldShowBtleLogRecoveryCard)
        model.handleHelperMessage(["type": "helper_process_exited"])
        XCTAssertFalse(model.shouldShowBtleLogRecoveryCard)
    }

    func testRemoveBluetoothLoggingProfileDisablesRecoveryAndUpdatesOwnProfileStatus() async {
        let suiteName = "local.kkvoice.remove-profile.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let updater = AppUpdater(
            userDefaults: defaults,
            currentVersionProvider: { "1.2.0" },
            enablePeriodicTimer: false
        )

        let privilegedRemovalCalls = AtomicCounter()
        let installedXML = makeInstalledProfileXML()
        let emptyXML = makeNotInstalledProfileXML()

        let profileService = BluetoothLoggingProfileService(
            profileURLProvider: { nil },
            commandRunner: { _, _, _, _ in
                let data = (privilegedRemovalCalls.value == 0) ? installedXML : emptyXML
                return BluetoothLoggingProfileCommandResult(exitCode: 0, stdout: data)
            },
            urlOpener: { _ in true },
            privilegedCommandRunner: { command in
                XCTAssertTrue(command.contains("local.kkvoice.bluetooth-logging"))
                privilegedRemovalCalls.increment()
            }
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
            commandSender: { _ in },
            shortcutSender: {},
            targetCapturingCheck: { false },
            bluetoothProfileService: profileService,
            btleLogRecovery: recovery,
            btleDefaults: defaults
        )
        defer { model.shutdown() }

        model.setBtleLogRecoveryEnabled(true)
        await model.refreshBluetoothLoggingProfileStatusAsync()
        XCTAssertTrue(model.btleLogRecoveryEnabled)
        XCTAssertTrue(model.isKkMicBtleProfileInstalled)
        XCTAssertEqual(model.btleProfileStatus, .installed)

        await model.removeBluetoothLoggingProfileAsync()
        XCTAssertEqual(privilegedRemovalCalls.value, 1)
        XCTAssertFalse(model.btleLogRecoveryEnabled)
        XCTAssertFalse(model.isKkMicBtleProfileInstalled)
        XCTAssertEqual(model.ownBtleProfileStatus, .notInstalled)
        XCTAssertEqual(model.btleProfileStatus, .notInstalled)
        XCTAssertNil(model.btleProfileActionError)
    }

    func testDualRemotesConnectedSimultaneouslyAutoSwitchAndIsolateProfilesAndBtleTargets() async {
        let suiteName = "local.kkvoice.dual-remote.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let updater = AppUpdater(
            userDefaults: defaults,
            currentVersionProvider: { "1.2.0" },
            enablePeriodicTimer: false
        )
        var recordedCommands: [[String: Any]] = []
        let installedXML = makeInstalledProfileXML()
        let profileService = BluetoothLoggingProfileService(
            profileURLProvider: { nil },
            commandRunner: { _, _, _, _ in
                BluetoothLoggingProfileCommandResult(exitCode: 0, stdout: installedXML)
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
            mappingDefaults: defaults
        )
        model.configureForVoiceTesting()
        defer { model.shutdown() }

        model.isSessionActive = true
        model.setBtleLogRecoveryEnabled(true)
        await model.refreshBluetoothLoggingProfileStatusAsync()

        let uuidA = UUID(uuidString: "42A28F52-48BA-2379-FDBF-0FA6B612ED58")! // Standard 0x0110
        let uuidB = UUID(uuidString: "690F292C-5D2F-EACA-C5A0-667766094BA7")! // JieLi 0x011B

        // Connect Remote A (0x0110)
        model.handleHelperMessage([
            "type": "ble_connected",
            "name": "Chromecast Remote",
            "peripheralUuid": uuidA.uuidString
        ])
        model.handleHelperMessage([
            "type": "hid_connected",
            "peripheralUuid": uuidA.uuidString,
            "modelFamily": "g9n9n",
            "variant": "g9n9n_0110",
            "versionNumber": 0x0110,
            "requiresBtleLogRecovery": false
        ])
        model.handleHelperMessage([
            "type": "device_ready",
            "peripheralUuid": uuidA.uuidString,
            "modelFamily": "g9n9n",
            "variant": "g9n9n_0110",
            "hidVersion": 0x0110,
            "requiresBtleLogRecovery": false
        ])
        model.handleHelperMessage([
            "type": "battery_level",
            "peripheralUuid": uuidA.uuidString,
            "level": 95
        ])

        // Connect Remote B (0x011B) simultaneously
        model.handleHelperMessage([
            "type": "ble_connected",
            "name": "Chromecast Remote",
            "peripheralUuid": uuidB.uuidString
        ])
        model.handleHelperMessage([
            "type": "hid_connected",
            "peripheralUuid": uuidB.uuidString,
            "modelFamily": "g9n9n",
            "variant": "g9n9n_jieli_011b",
            "versionNumber": 0x011B,
            "requiresBtleLogRecovery": true
        ])
        model.handleHelperMessage([
            "type": "device_ready",
            "peripheralUuid": uuidB.uuidString,
            "modelFamily": "g9n9n",
            "variant": "g9n9n_jieli_011b",
            "hidVersion": 0x011B,
            "requiresBtleLogRecovery": true
        ])
        model.handleHelperMessage([
            "type": "battery_level",
            "peripheralUuid": uuidB.uuidString,
            "level": 82
        ])

        // Both remotes tracked; Remote A remains active (was ready first), BTLE card shown because Remote B is connected
        XCTAssertEqual(model.connectedRemotes.count, 2)
        XCTAssertEqual(model.connectedPeripheralUUID, uuidA)
        XCTAssertEqual(model.activeMappingProfile, .standard)
        XCTAssertEqual(model.remoteBatteryLevel, 95)
        XCTAssertTrue(model.shouldShowBtleLogRecoveryCard)

        // Verify per-profile voice key gate command sent to helper
        let lastGate = recordedCommands.last { ($0["type"] as? String) == "set_voice_key_enabled" }
        XCTAssertEqual(lastGate?["standardEnabled"] as? Bool, true)
        XCTAssertEqual(lastGate?["jieli011bEnabled"] as? Bool, false)

        // Native HID button on Remote A confirms native HID on A ONLY — BTLE recovery stays active for Remote B!
        model.handleButtonDown("03", source: .hid, peripheralUUID: uuidA)
        model.handleButtonUp("03", source: .hid, peripheralUUID: uuidA)
        XCTAssertTrue(model.nativeSingleKeyHIDConfirmed)
        XCTAssertEqual(recovery.state, .active)

        // Button press on Remote B auto-switches active remote & profile to .jieli011B
        model.handleHelperMessage([
            "type": "button_down",
            "buttonId": "01",
            "source": "btle_log",
            "peripheralUuid": uuidB.uuidString
        ])
        model.handleHelperMessage([
            "type": "button_up",
            "buttonId": "01",
            "source": "btle_log",
            "peripheralUuid": uuidB.uuidString
        ])
        XCTAssertEqual(model.connectedPeripheralUUID, uuidB)
        XCTAssertEqual(model.activeMappingProfile, .jieli011B)
        XCTAssertEqual(model.remoteBatteryLevel, 82)
        XCTAssertFalse(model.nativeSingleKeyHIDConfirmed)

        // Physical voice key (09, source=atvv) on Remote B dispatches sendEnter ("return") without starting voice
        recordedCommands.removeAll()
        model.handleHelperMessage([
            "type": "button_down",
            "buttonId": "09",
            "source": "atvv",
            "peripheralUuid": uuidB.uuidString
        ])
        model.handleHelperMessage([
            "type": "button_up",
            "buttonId": "09",
            "source": "atvv",
            "peripheralUuid": uuidB.uuidString
        ])
        XCTAssertTrue(recordedCommands.contains {
            ($0["type"] as? String) == "post_key" && ($0["target"] as? String) == "return"
        })
        XCTAssertFalse(recordedCommands.contains { ($0["type"] as? String) == "ensure_capture" })

        // Voice press on Remote A auto-switches back to Remote A (.standard) and sends ensure_capture with uuidA
        recordedCommands.removeAll()
        model.handleHelperMessage([
            "type": "voice_press",
            "reason": 3,
            "peripheralUuid": uuidA.uuidString
        ])
        XCTAssertEqual(model.connectedPeripheralUUID, uuidA)
        XCTAssertEqual(model.activeMappingProfile, .standard)
        XCTAssertEqual(model.remoteBatteryLevel, 95)
        let ensureCapture = recordedCommands.last { ($0["type"] as? String) == "ensure_capture" }
        XCTAssertEqual(ensureCapture?["peripheralUuid"] as? String, uuidA.uuidString)

        // End voice session cleanly
        model.handleHelperMessage([
            "type": "voice_release",
            "reason": 0,
            "peripheralUuid": uuidA.uuidString
        ])

        // Disconnect Remote B -> Remote A remains connected, BTLE card hides
        model.handleHelperMessage(["type": "hid_disconnected", "peripheralUuid": uuidB.uuidString])
        model.handleHelperMessage(["type": "ble_disconnected", "peripheralUuid": uuidB.uuidString])
        XCTAssertEqual(model.connectedRemotes.count, 1)
        XCTAssertEqual(model.connectedPeripheralUUID, uuidA)
        XCTAssertTrue(model.isRemoteConnected)
        XCTAssertFalse(model.shouldShowBtleLogRecoveryCard)
    }

    private final class MemoryKeychainBackend: SnapNoteKeychainBackend, @unchecked Sendable {
        private let lock = NSLock()
        private var storage: [String: Data] = [:]
        private(set) var writeCount: Int = 0

        func exists(service: String, account: String) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return storage["\(service):\(account)"] != nil
        }

        func read(service: String, account: String) throws -> Data? {
            lock.lock()
            defer { lock.unlock() }
            return storage["\(service):\(account)"]
        }

        func write(service: String, account: String, value: Data) throws {
            lock.lock()
            writeCount += 1
            storage["\(service):\(account)"] = value
            lock.unlock()
        }

        func delete(service: String, account: String) throws {
            lock.lock()
            storage.removeValue(forKey: "\(service):\(account)")
            lock.unlock()
        }
    }

    func testMultiRemoteRecordingGuardsAndHIDDisconnectCancellation() {
        let h = makeHarness()
        defer { h.cleanup() }
        let model = h.model

        let uuidA = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let uuidB = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!

        // Connect two standard remotes (A and B)
        for uuid in [uuidA, uuidB] {
            model.handleHelperMessage(["type": "ble_connected", "peripheralUuid": uuid.uuidString, "name": "Remote"])
            model.handleHelperMessage(["type": "hid_connected", "peripheralUuid": uuid.uuidString, "modelFamily": "g9n9n", "variant": "g9n9n_0110"])
            model.handleHelperMessage(["type": "device_ready", "peripheralUuid": uuid.uuidString, "modelFamily": "g9n9n", "variant": "g9n9n_0110"])
        }
        XCTAssertEqual(model.connectedPeripheralUUID, uuidA)

        // Start voice on Remote A -> phase enters .starting (before first audio_frame)
        model.handleHelperMessage(["type": "voice_press", "reason": 3, "peripheralUuid": uuidA.uuidString])
        if case .starting = model.voicePhase {
            // Expected
        } else {
            XCTFail("Expected .starting voicePhase, got \(model.voicePhase)")
        }

        // 1. selectActiveRemote must be blocked during .starting
        model.selectActiveRemote(uuidB)
        XCTAssertEqual(model.connectedPeripheralUUID, uuidA, "selectActiveRemote must not switch remotes during .starting")

        // 2. applyMappings must throw .recordingInProgress during .starting
        XCTAssertThrowsError(try model.applyMappings(.defaults)) { error in
            XCTAssertEqual(error as? MappingError, .recordingInProgress)
        }

        // 3. Non-active remote voice_press & voice_release must be ignored while A is starting/recording
        model.handleHelperMessage(["type": "voice_press", "reason": 3, "peripheralUuid": uuidB.uuidString])
        model.handleHelperMessage(["type": "voice_release", "shortTap": true, "peripheralUuid": uuidB.uuidString])
        XCTAssertEqual(model.connectedPeripheralUUID, uuidA)
        if case .starting = model.voicePhase {
            // Still starting on A
        } else {
            XCTFail("Non-active remote voice events must not disrupt active .starting session, got \(model.voicePhase)")
        }

        // Transition to .recording with a real audio_frame
        let pcm = Data(repeating: 0x01, count: 640)
        model.handleHelperMessage([
            "type": "audio_frame",
            "sampleRate": 16_000,
            "_pcmData": pcm
        ])
        XCTAssertTrue(model.isRecording)

        // Non-active remote voice_press during .recording must also be ignored
        model.handleHelperMessage(["type": "voice_press", "reason": 3, "peripheralUuid": uuidB.uuidString])
        XCTAssertTrue(model.isRecording)
        XCTAssertEqual(model.connectedPeripheralUUID, uuidA)

        // 4. hid_disconnected for recording Remote A while Remote B remains connected:
        //    must cancel active recording and cleanly switch to Remote B!
        model.handleHelperMessage(["type": "hid_disconnected", "peripheralUuid": uuidA.uuidString])
        XCTAssertFalse(model.isRecording, "Active recording must be cancelled when recording remote disconnects")
        if case .idle = model.voicePhase {
            // Expected
        } else {
            XCTFail("Expected .idle voicePhase after recording remote disconnected, got \(model.voicePhase)")
        }
        XCTAssertEqual(model.connectedPeripheralUUID, uuidB)
        XCTAssertTrue(model.isRemoteConnected)
    }

    func testDeviceErrorDeterministicallyFailsOverToNextReadyRemote() {
        let h = makeHarness()
        defer { h.cleanup() }
        let model = h.model

        let uuidA = UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!
        let uuidB = UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")!
        let uuidC = UUID(uuidString: "CCCCCCCC-CCCC-CCCC-CCCC-CCCCCCCCCCCC")!

        for uuid in [uuidA, uuidB, uuidC] {
            model.handleHelperMessage(["type": "ble_connected", "peripheralUuid": uuid.uuidString])
            model.handleHelperMessage(["type": "hid_connected", "peripheralUuid": uuid.uuidString])
            model.handleHelperMessage(["type": "device_ready", "peripheralUuid": uuid.uuidString])
        }
        XCTAssertEqual(model.connectedPeripheralUUID, uuidA)

        // device_error on A must deterministically fail over to B (first ready in remoteOrder)
        model.handleHelperMessage(["type": "device_error", "peripheralUuid": uuidA.uuidString, "message": "oops"])
        XCTAssertEqual(model.connectedPeripheralUUID, uuidB)
        XCTAssertTrue(model.voiceChannelReady)
        XCTAssertEqual(model.connectionPhase, .voiceReady)
    }

    func testSaveQuickNoteConfigurationDoesNotWriteKeychainOnValidationFailure() {
        let suiteName = "local.kkvoice.snapnote.validation.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let updater = AppUpdater(
            userDefaults: defaults,
            currentVersionProvider: { "1.2.0" },
            enablePeriodicTimer: false
        )
        let keychain = MemoryKeychainBackend()
        let tokenStore = SnapNoteTokenStore(backend: keychain)
        let model = AppModel(
            autoRefreshDevices: false,
            updater: updater,
            audioOutput: MockRemoteAudioOutput(),
            commandSender: { _ in },
            shortcutSender: {},
            targetCapturingCheck: { false },
            btleDefaults: defaults,
            mappingDefaults: defaults,
            snapTokenStore: tokenStore
        )
        defer { model.shutdown() }

        // 1. Missing/invalid shortcut must fail BEFORE writing token to Keychain
        let missingShortcutOK = model.saveQuickNoteConfiguration(
            provider: .snapNote,
            tagName: "Quick",
            token: "super-secret-token",
            shortcutEncoded: nil,
            mcpEndpoint: "http://127.0.0.1:31090/snapnote/data-source/mcp",
            mcpPort: "31090"
        )
        XCTAssertFalse(missingShortcutOK)
        XCTAssertEqual(keychain.writeCount, 0, "Keychain must NOT be written when shortcut validation fails")
        XCTAssertFalse(model.hasSnapNoteToken)

        // 2. Invalid port must fail BEFORE writing token to Keychain
        let badPortOK = model.saveQuickNoteConfiguration(
            provider: .snapNote,
            tagName: "Quick",
            token: "super-secret-token",
            shortcutEncoded: "shortcut:command+option:N",
            mcpEndpoint: "http://127.0.0.1:31090/snapnote/data-source/mcp",
            mcpPort: "99999"
        )
        XCTAssertFalse(badPortOK)
        XCTAssertEqual(keychain.writeCount, 0, "Keychain must NOT be written when port validation fails")

        // 3. Invalid URL must fail BEFORE writing token to Keychain
        let badURLOK = model.saveQuickNoteConfiguration(
            provider: .snapNote,
            tagName: "Quick",
            token: "super-secret-token",
            shortcutEncoded: "shortcut:command+option:N",
            mcpEndpoint: "ftp://invalid-scheme",
            mcpPort: nil
        )
        XCTAssertFalse(badURLOK)
        XCTAssertEqual(keychain.writeCount, 0, "Keychain must NOT be written when URL validation fails")

        // 4. Valid configuration saves token once and updates state
        let validOK = model.saveQuickNoteConfiguration(
            provider: .snapNote,
            tagName: "Quick",
            token: "super-secret-token",
            shortcutEncoded: "shortcut:command+option:N",
            mcpEndpoint: "http://127.0.0.1:31090/snapnote/data-source/mcp",
            mcpPort: "31090"
        )
        XCTAssertTrue(validOK)
        XCTAssertEqual(keychain.writeCount, 1)
        XCTAssertTrue(model.hasSnapNoteToken)
    }
}
