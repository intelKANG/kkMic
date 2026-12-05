import CoreGraphics
import Foundation
import RemoteAudio
import VoiceSessions
import XCTest
@testable import kkMic

@MainActor
final class JieLi011BMappingsAndActionsTests: XCTestCase {
    private final class MockRemoteAudioOutput: RemoteAudioOutput {
        func start(deviceUID: String, sampleRate: Int, channels: Int, render: @escaping (Int) -> [Float]) throws {}
        func stop() {}
    }

    private var savedInputShortcutKey: String?
    private var savedTriggerModeKey: String?
    private var savedLanguageOverride: AppLanguage?

    override func setUp() {
        super.setUp()
        savedInputShortcutKey = UserDefaults.standard.string(forKey: "inputShortcutKey")
        savedTriggerModeKey = UserDefaults.standard.string(forKey: AppModel.inputShortcutTriggerModeKey)
        savedLanguageOverride = L10n.overrideLanguageForTesting
        L10n.overrideLanguageForTesting = nil
    }

    override func tearDown() {
        L10n.overrideLanguageForTesting = savedLanguageOverride
        if let savedInputShortcutKey {
            UserDefaults.standard.set(savedInputShortcutKey, forKey: "inputShortcutKey")
        } else {
            UserDefaults.standard.removeObject(forKey: "inputShortcutKey")
        }
        if let savedTriggerModeKey {
            UserDefaults.standard.set(savedTriggerModeKey, forKey: AppModel.inputShortcutTriggerModeKey)
        } else {
            UserDefaults.standard.removeObject(forKey: AppModel.inputShortcutTriggerModeKey)
        }
        super.tearDown()
    }

    // MARK: - Helpers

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

    private func makeMMKVData(activeEntries: [[UInt8]]) -> Data {
        let activePayload = activeEntries.flatMap { $0 }
        let actualSize = UInt32(activePayload.count)
        let header: [UInt8] = [
            UInt8(actualSize & 0xFF),
            UInt8((actualSize >> 8) & 0xFF),
            UInt8((actualSize >> 16) & 0xFF),
            UInt8((actualSize >> 24) & 0xFF)
        ]
        return Data(header + activePayload)
    }

    private func makeHarness(
        mmkvData: Data? = nil,
        isWeTypeRunning: Bool = false,
        initialTime: TimeInterval = 500.0
    ) -> (
        model: AppModel,
        commands: () -> [[String: Any]],
        clearCommands: () -> Void,
        toggleCount: () -> Int,
        advanceClock: (TimeInterval) -> Void,
        cleanup: () -> Void
    ) {
        let suiteName = "local.kkmic.jieli011b.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let updater = AppUpdater(
            userDefaults: defaults,
            currentVersionProvider: { "1.1.3" },
            enablePeriodicTimer: false
        )
        var recordedCommands: [[String: Any]] = []
        var toggles = 0
        var now = initialTime

        let doctor = WeTypeConfigDoctor(
            settingsDataProvider: { mmkvData },
            isWeTypeRunning: { isWeTypeRunning },
            audioDeviceNameResolver: { _ in nil }
        )

        let model = AppModel(
            autoRefreshDevices: false,
            updater: updater,
            audioOutput: MockRemoteAudioOutput(),
            commandSender: { recordedCommands.append($0) },
            shortcutSender: { toggles += 1 },
            heldShortcutPoster: { _, _, _ in },
            weTypeDoctor: doctor,
            targetCapturingCheck: { false },
            delayedPreWakeDelay: 0,
            btleDefaults: defaults,
            mappingDefaults: defaults,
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
            { recordedCommands.removeAll() },
            { toggles },
            { delta in now += delta },
            cleanup
        )
    }

    private func voiceKeyGateValues(in commands: [[String: Any]]) -> [Bool] {
        commands.compactMap { cmd -> Bool? in
            guard (cmd["type"] as? String) == "set_voice_key_enabled" else { return nil }
            return cmd["enabled"] as? Bool
        }
    }

    // MARK: - 1. 0x011B Profile Switching, Gate Emission & Isolation from 0x0110 / Disconnect

    func testConnectingJieLi011BSwitchesProfileEmitsGateAndLeavesStandardUntouched() throws {
        let h = makeHarness()
        defer { h.cleanup() }
        let model = h.model

        // Baseline standard profile with a user customization on YouTube ("0E").
        XCTAssertEqual(model.activeMappingProfile, .standard)
        XCTAssertEqual(model.mappings.buttons["07"], .init(target: "sendEnter"))
        XCTAssertEqual(model.mappings.buttons["09"], .init(target: "toggleVoiceRecording"))
        XCTAssertEqual(model.primaryVoiceButtonID, "09")
        XCTAssertTrue(model.isPhysicalVoiceKeyMappedToVoice)

        var standardCustomized = model.mappings
        standardCustomized.buttons["0E"] = .init(target: "openURL:https://example.com")
        try model.applyMappings(standardCustomized)
        h.clearCommands()

        // Connect 0x0110 -> stays .standard, emits set_voice_key_enabled: true.
        model.handleHelperMessage(["type": "hid_connected", "versionNumber": 0x0110, "variant": "g9n9n_standard_0110"])
        model.handleHelperMessage(["type": "device_ready", "hidVersion": 0x0110, "variant": "g9n9n_standard_0110"])
        XCTAssertEqual(model.activeMappingProfile, .standard)
        XCTAssertEqual(model.mappings.buttons["07"], .init(target: "sendEnter"))
        XCTAssertEqual(model.mappings.buttons["09"], .init(target: "toggleVoiceRecording"))
        XCTAssertEqual(model.mappings.buttons["0E"], .init(target: "openURL:https://example.com"))
        XCTAssertEqual(model.primaryVoiceButtonID, "09")
        XCTAssertTrue(model.isPhysicalVoiceKeyMappedToVoice)
        XCTAssertEqual(voiceKeyGateValues(in: h.commands()).last, true)

        // Disconnect 0x0110, then connect 0x011B -> switches to .jieli011B and emits set_voice_key_enabled: false.
        model.handleHelperMessage(["type": "hid_disconnected"])
        h.clearCommands()

        model.handleHelperMessage(["type": "hid_connected", "versionNumber": 0x011B, "variant": "g9n9n_jieli_011b"])
        model.handleHelperMessage(["type": "device_ready", "hidVersion": 0x011B, "variant": "g9n9n_jieli_011b"])

        XCTAssertEqual(model.activeMappingProfile, .jieli011B)
        XCTAssertTrue(model.isJieLi011BRemote)
        XCTAssertEqual(model.mappings.buttons["07"], .init(target: "toggleVoiceRecording"))
        XCTAssertEqual(model.mappings.buttons["09"], .init(target: "sendEnter"))
        XCTAssertEqual(model.mappings.buttons["0E"], .init(target: "openURL:https://example.com"))
        XCTAssertEqual(model.primaryVoiceButtonID, "07")
        XCTAssertFalse(model.isPhysicalVoiceKeyMappedToVoice)
        XCTAssertFalse(voiceKeyGateValues(in: h.commands()).isEmpty)
        XCTAssertEqual(voiceKeyGateValues(in: h.commands()).last, false)

        // Edit 0x011B profile only and disconnect -> .standard must remain untouched.
        var jieliEdited = model.mappings
        jieliEdited.buttons["0F"] = .init(target: "focusInput")
        try model.applyMappings(jieliEdited)
        h.clearCommands()

        model.handleHelperMessage(["type": "hid_disconnected"])
        XCTAssertEqual(model.activeMappingProfile, .standard)
        XCTAssertEqual(model.mappings.buttons["07"], .init(target: "sendEnter"))
        XCTAssertEqual(model.mappings.buttons["09"], .init(target: "toggleVoiceRecording"))
        XCTAssertEqual(model.mappings.buttons["0E"], .init(target: "openURL:https://example.com"))
        XCTAssertEqual(model.mappings.buttons["0F"], ButtonAction.none)
        XCTAssertEqual(model.primaryVoiceButtonID, "09")
        XCTAssertTrue(model.isPhysicalVoiceKeyMappedToVoice)
        XCTAssertEqual(voiceKeyGateValues(in: h.commands()).last, true)

        // Reconnect 0x0110 -> still .standard with untouched mappings.
        model.handleHelperMessage(["type": "hid_connected", "versionNumber": 0x0110, "variant": "g9n9n_standard_0110"])
        model.handleHelperMessage(["type": "device_ready", "hidVersion": 0x0110, "variant": "g9n9n_standard_0110"])
        XCTAssertEqual(model.activeMappingProfile, .standard)
        XCTAssertEqual(model.mappings.buttons["07"], .init(target: "sendEnter"))
        XCTAssertEqual(model.mappings.buttons["09"], .init(target: "toggleVoiceRecording"))
        XCTAssertEqual(model.mappings.buttons["0F"], ButtonAction.none)
    }

    // MARK: - 2. 0x011B Select ("07") Voice Toggle vs App Switcher Commit

    func testJieLi011BSelectButtonCommitsAppSwitcherAndTogglesVoiceWhenIdle() {
        UserDefaults.standard.set("LeftCommand", forKey: "inputShortcutKey")
        UserDefaults.standard.set("toggle", forKey: AppModel.inputShortcutTriggerModeKey)

        let h = makeHarness()
        defer { h.cleanup() }
        let model = h.model

        model.handleHelperMessage(["type": "hid_connected", "versionNumber": 0x011B, "variant": "g9n9n_jieli_011b"])
        model.handleHelperMessage(["type": "device_ready", "hidVersion": 0x011B, "variant": "g9n9n_jieli_011b"])
        XCTAssertEqual(model.mappings.buttons["07"], .init(target: "toggleVoiceRecording"))
        h.clearCommands()

        // Activate App Switcher via Left ("05"), then tap Select ("07") -> must commit switcher, NOT start voice.
        model.handleHelperMessage(["type": "button_down", "buttonId": "05"])
        model.handleHelperMessage(["type": "button_up", "buttonId": "05"])
        XCTAssertEqual(h.commands().last?["target"] as? String, "appSwitcherLeft")

        model.handleHelperMessage(["type": "button_down", "buttonId": "07"])
        model.handleHelperMessage(["type": "button_up", "buttonId": "07"])
        XCTAssertEqual(h.commands().last?["type"] as? String, "app_switcher_commit")
        XCTAssertEqual(model.voicePhase, .idle)
        XCTAssertEqual(h.toggleCount(), 0)

        // When switcher is inactive, tapping "07" starts voice recording and a second tap stops it cleanly.
        h.clearCommands()
        model.handleHelperMessage(["type": "button_down", "buttonId": "07"])
        model.handleHelperMessage(["type": "button_up", "buttonId": "07"])
        if case .starting = model.voicePhase {} else {
            XCTFail("Expected .starting after tapping 07 when idle, got \(model.voicePhase)")
        }
        XCTAssertTrue(h.commands().contains(where: { ($0["type"] as? String) == "ensure_capture" }))

        model.handleHelperMessage(["type": "audio_start", "reason": 0, "delayedHostOpen": true])
        XCTAssertTrue(model.isRecording)
        XCTAssertEqual(h.toggleCount(), 1)

        model.handleHelperMessage(["type": "button_down", "buttonId": "07"])
        model.handleHelperMessage(["type": "button_up", "buttonId": "07"])
        XCTAssertEqual(model.voicePhase, .idle)
        XCTAssertFalse(model.isRecording)
        XCTAssertEqual(h.toggleCount(), 2)
    }

    // MARK: - 3. 0x011B Physical Voice Key ("09") Dispatches sendEnter Instead of Voice Capture

    func testJieLi011BPhysicalVoiceKeyDispatchesSendEnterWithoutStartingVoice() {
        UserDefaults.standard.set("LeftCommand", forKey: "inputShortcutKey")
        UserDefaults.standard.set("toggle", forKey: AppModel.inputShortcutTriggerModeKey)

        let h = makeHarness()
        defer { h.cleanup() }
        let model = h.model

        model.handleHelperMessage(["type": "hid_connected", "versionNumber": 0x011B, "variant": "g9n9n_jieli_011b"])
        model.handleHelperMessage(["type": "device_ready", "hidVersion": 0x011B, "variant": "g9n9n_jieli_011b"])
        XCTAssertFalse(model.isPhysicalVoiceKeyMappedToVoice)
        XCTAssertEqual(model.mappings.buttons["09"], .init(target: "sendEnter"))
        h.clearCommands()

        // Path A: voice_press / voice_release while "09" is mapped to sendEnter -> dispatches Return, no voice start.
        model.handleHelperMessage(["type": "voice_press", "reason": 3])
        model.handleHelperMessage(["type": "voice_release", "shortTap": true])

        let voicePressPostKeys = h.commands().filter { ($0["type"] as? String) == "post_key" }
        XCTAssertEqual(voicePressPostKeys.map { $0["target"] as? String }, ["return"])
        XCTAssertFalse(h.commands().contains(where: { ($0["type"] as? String) == "ensure_capture" }))
        XCTAssertEqual(model.voicePhase, .idle)
        XCTAssertEqual(h.toggleCount(), 0)

        // Path B: button_down("09", source: "atvv") / button_up("09", source: "atvv") -> dispatches Return, no voice start.
        h.advanceClock(1.0)
        h.clearCommands()
        model.handleHelperMessage(["type": "button_down", "buttonId": "09", "source": "atvv"])
        model.handleHelperMessage(["type": "button_up", "buttonId": "09", "source": "atvv"])

        let atvvPostKeys = h.commands().filter { ($0["type"] as? String) == "post_key" }
        XCTAssertEqual(atvvPostKeys.map { $0["target"] as? String }, ["return"])
        XCTAssertFalse(h.commands().contains(where: { ($0["type"] as? String) == "ensure_capture" }))
        XCTAssertEqual(model.voicePhase, .idle)
        XCTAssertEqual(h.toggleCount(), 0)
    }

    // MARK: - 4. Validation & Routing of All New Actions

    func testAllNewActionsValidateAndRouteCorrectly() {
        let directPostKeyTargets = [
            "focusInput",
            "appSwitcherLeft",
            "appSwitcherRight",
            "missionControl",
            "notificationCenter",
            "playPause",
            "nextTrack",
            "previousTrack",
            "brightnessUp",
            "brightnessDown",
            "scrollUp",
            "scrollDown",
            "contextMenu",
            "commandReturn",
            "shiftReturn",
            "commandX",
            "commandShiftZ",
            "commandBackspace",
            "commandF",
            "commandR",
            "commandM",
            "forwardDelete",
            "nextTab",
            "previousTab",
            "spaceLeft",
            "spaceRight",
            "screenshot",
            "openAppFocus:com.anthropic.claudefordesktop",
            "openURL:https://example.com"
        ]

        var sent: [[String: Any]] = []
        var statusMessages: [String] = []
        let dispatcher = ButtonActionDispatcher(
            mappings: .defaults,
            send: { sent.append($0) },
            cancelVoice: {},
            status: { statusMessages.append($0) }
        )

        for target in directPostKeyTargets {
            let action = ButtonAction(target: target)
            XCTAssertTrue(ActionCatalog.isValid(action), "Expected valid target: \(target)")

            sent.removeAll()
            dispatcher.reset()
            dispatcher.mappings.buttons["0E"] = action
            dispatcher.down("0E")
            dispatcher.up("0E")

            XCTAssertEqual(sent.count, 1, "Expected 1 command for \(target)")
            XCTAssertEqual(sent.first?["type"] as? String, "post_key", "Expected post_key for \(target)")
            XCTAssertEqual(sent.first?["target"] as? String, target, "Expected target \(target)")
            if target == "appSwitcherLeft" || target == "appSwitcherRight" {
                XCTAssertTrue(dispatcher.switcherActive, "Expected switcherActive after \(target)")
            } else {
                XCTAssertFalse(dispatcher.switcherActive, "Expected switcherActive == false after \(target)")
            }
        }
        XCTAssertTrue(statusMessages.isEmpty)

        // pasteText validation & routing -> post_key with target "typeTextOnly" and text.
        let pasteAction = ButtonAction(target: "pasteText", text: "Hello kkMic")
        XCTAssertTrue(ActionCatalog.isValid(pasteAction))
        XCTAssertFalse(ActionCatalog.isValid(ButtonAction(target: "pasteText", text: nil)))
        XCTAssertFalse(ActionCatalog.isValid(ButtonAction(target: "pasteText", text: "")))
        XCTAssertFalse(ActionCatalog.isValid(ButtonAction(target: "pasteText", text: "line1\nline2")))

        sent.removeAll()
        dispatcher.reset()
        dispatcher.mappings.buttons["0E"] = pasteAction
        dispatcher.down("0E")
        dispatcher.up("0E")
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.first?["type"] as? String, "post_key")
        XCTAssertEqual(sent.first?["target"] as? String, "typeTextOnly")
        XCTAssertEqual(sent.first?["text"] as? String, "Hello kkMic")

        // passthrough:space validation & routing -> down / up / disconnect release.
        let passthroughAction = ButtonAction(target: "passthrough:space")
        XCTAssertTrue(ActionCatalog.isValid(passthroughAction))

        sent.removeAll()
        dispatcher.reset()
        dispatcher.mappings.buttons["0F"] = passthroughAction
        dispatcher.down("0F")
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.last?["type"] as? String, "post_key_down")
        XCTAssertEqual(sent.last?["target"] as? String, "space")

        dispatcher.up("0F")
        XCTAssertEqual(sent.count, 2)
        XCTAssertEqual(sent.last?["type"] as? String, "post_key_up")
        XCTAssertEqual(sent.last?["target"] as? String, "space")

        // Held passthrough must release cleanly on device disconnect.
        sent.removeAll()
        dispatcher.down("0F")
        XCTAssertEqual(sent.last?["type"] as? String, "post_key_down")
        XCTAssertEqual(sent.last?["target"] as? String, "space")

        dispatcher.deviceDisconnected()
        XCTAssertEqual(sent.count, 2)
        XCTAssertEqual(sent.last?["type"] as? String, "post_key_up")
        XCTAssertEqual(sent.last?["target"] as? String, "space")

        // Reject malformed openAppFocus / openURL targets.
        XCTAssertFalse(ActionCatalog.isValid(ButtonAction(target: "openAppFocus:com.bad;shell")))
        XCTAssertFalse(ActionCatalog.isValid(ButtonAction(target: "openAppFocus:")))
        XCTAssertFalse(ActionCatalog.isValid(ButtonAction(target: "openURL:https://example.com/has space")))
        XCTAssertFalse(ActionCatalog.isValid(ButtonAction(target: "openURL:not-a-scheme")))
        XCTAssertFalse(ActionCatalog.isValid(ButtonAction(target: "openURL:9http://bad")))
    }

    // MARK: - 5. Live-Style WeTypeConfigDoctor Omitted voiceShortcutGlobalEnabled

    func testLiveStyleWeTypeDoctorOmittedGlobalShortcutProducesZeroWarnings() throws {
        // Real WeType installs omit voiceShortcutGlobalEnabled when global shortcut remains at its default-ON state.
        let liveStyleMMKV = makeMMKVData(activeEntries: [
            encodeBoolEntry(key: "voicePTTHotKey", value: true),
            encodeBoolEntry(key: "voiceToggleHotKey", value: false),
            encodeStringEntry(key: "voicePTTShortcut_keyCodes", value: "[55]"),
            encodeStringEntry(key: "voice.input.preferredDeviceUID.v2", value: DriverInstaller.deviceUID)
        ])

        let doctor = WeTypeConfigDoctor(
            settingsDataProvider: { liveStyleMMKV },
            isWeTypeRunning: { true },
            audioDeviceNameResolver: { uid in
                uid == DriverInstaller.deviceUID ? "kkMic" : nil
            }
        )

        let leftCommand = try XCTUnwrap(ShortcutDefinition(keyName: "LeftCommand"))
        let diagnosis = doctor.diagnose(
            expectedMicUID: DriverInstaller.deviceUID,
            inputDefinition: leftCommand
        )

        XCTAssertEqual(diagnosis.detectedMode, .holdToTalk)
        XCTAssertTrue(diagnosis.warnings.isEmpty, "Omitted voiceShortcutGlobalEnabled must default to ON with 0 warnings, got: \(diagnosis.warnings)")
    }
}
