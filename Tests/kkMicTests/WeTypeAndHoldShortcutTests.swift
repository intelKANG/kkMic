import CoreGraphics
import Foundation
import RemoteAudio
import VoiceSessions
import XCTest
@testable import kkMic

@MainActor
final class WeTypeAndHoldShortcutTests: XCTestCase {
    private final class MockRemoteAudioOutput: RemoteAudioOutput {
        func start(deviceUID: String, sampleRate: Int, channels: Int, render: @escaping (Int) -> [Float]) throws {}
        func stop() {}
    }

    private struct PostedKeyEvent: Equatable {
        let keyCode: CGKeyCode
        let isDown: Bool
        let flags: CGEventFlags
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

    // MARK: - Test Harness

    private func sampleAudioFrameMessage() -> [String: Any] {
        let pcm = Data(repeating: 0x11, count: 640)
        return [
            "type": "audio_frame",
            "sampleRate": 16_000,
            "pcmBase64": pcm.base64EncodedString()
        ]
    }

    private func makeAppModelHarness(
        initialTime: TimeInterval = 100.0
    ) -> (
        model: AppModel,
        commands: () -> [[String: Any]],
        postedEvents: () -> [PostedKeyEvent],
        toggleCount: () -> Int,
        advanceClock: (TimeInterval) -> Void,
        cleanup: () -> Void
    ) {
        let suiteName = "local.kkvoice.wetype.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let updater = AppUpdater(
            userDefaults: defaults,
            currentVersionProvider: { "1.2.0" },
            enablePeriodicTimer: false
        )
        var recordedCommands: [[String: Any]] = []
        var recordedKeyEvents: [PostedKeyEvent] = []
        var toggles = 0
        var now = initialTime

        let model = AppModel(
            autoRefreshDevices: false,
            updater: updater,
            audioOutput: MockRemoteAudioOutput(),
            commandSender: { recordedCommands.append($0) },
            shortcutSender: { toggles += 1 },
            heldShortcutPoster: { keyCode, isDown, flags in
                recordedKeyEvents.append(PostedKeyEvent(keyCode: keyCode, isDown: isDown, flags: flags))
            },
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
            { recordedKeyEvents },
            { toggles },
            { delta in now += delta },
            cleanup
        )
    }

    // MARK: - 1. InputShortcut Choices

    func testInputShortcutChoicesContainLeftAndRightCommandAndPreserveCoreIndices() {
        let choices = InputShortcut.choices
        XCTAssertEqual(choices[0].helperKey, "Fn")
        XCTAssertEqual(choices[1].helperKey, "LeftControl")
        XCTAssertEqual(choices[2].helperKey, "RightControl")

        let rightOptionIndex = choices.firstIndex(where: { $0.helperKey == "RightOption" })
        let leftCommandIndex = choices.firstIndex(where: { $0.helperKey == "LeftCommand" })
        let rightCommandIndex = choices.firstIndex(where: { $0.helperKey == "RightCommand" })

        XCTAssertNotNil(rightOptionIndex)
        XCTAssertEqual(leftCommandIndex, rightOptionIndex.map { $0 + 1 })
        XCTAssertEqual(rightCommandIndex, rightOptionIndex.map { $0 + 2 })

        let leftCommand = choices[leftCommandIndex!]
        let rightCommand = choices[rightCommandIndex!]
        XCTAssertEqual(leftCommand.shortcut, SystemShortcut(modifiers: [.leftCommand], key: nil))
        XCTAssertEqual(rightCommand.shortcut, SystemShortcut(modifiers: [.rightCommand], key: nil))

        L10n.overrideLanguageForTesting = .zhHans
        XCTAssertEqual(leftCommand.name, "左 Command")
        XCTAssertEqual(rightCommand.name, "右 Command")

        L10n.overrideLanguageForTesting = .en
        XCTAssertEqual(leftCommand.name, "Left Command")
        XCTAssertEqual(rightCommand.name, "Right Command")
    }

    // MARK: - 2. Shortcut Delivery Mode Resolution & Persistence

    func testShortcutTriggerModeDefaultsToTogglePersistsHoldAndMigratesLegacyAuto() {
        XCTAssertTrue(AppModel.uninstallKnownPreferenceKeys.contains(AppModel.inputShortcutTriggerModeKey))
        XCTAssertTrue(LegacyPreferencesMigrator.keysToMigrate.contains(AppModel.inputShortcutTriggerModeKey))

        XCTAssertEqual(InputShortcutTriggerMode.fromStored(nil), .toggle)
        XCTAssertEqual(InputShortcutTriggerMode.fromStored("auto"), .toggle)
        XCTAssertEqual(InputShortcutTriggerMode.fromStored("toggle"), .toggle)
        XCTAssertEqual(InputShortcutTriggerMode.fromStored("hold"), .hold)

        // 1. Default (unset) -> .toggle
        UserDefaults.standard.removeObject(forKey: AppModel.inputShortcutTriggerModeKey)
        let defaultHarness = makeAppModelHarness()
        defer { defaultHarness.cleanup() }
        XCTAssertEqual(defaultHarness.model.shortcutTriggerMode, .toggle)
        XCTAssertEqual(defaultHarness.model.effectiveShortcutDeliveryMode, .toggle)

        // Explicit .hold persists and switches effective delivery mode.
        defaultHarness.model.setShortcutTriggerMode(.hold)
        XCTAssertEqual(defaultHarness.model.effectiveShortcutDeliveryMode, .hold)
        XCTAssertEqual(UserDefaults.standard.string(forKey: AppModel.inputShortcutTriggerModeKey), "hold")

        defaultHarness.model.setShortcutTriggerMode(.toggle)
        XCTAssertEqual(defaultHarness.model.effectiveShortcutDeliveryMode, .toggle)
        XCTAssertEqual(UserDefaults.standard.string(forKey: AppModel.inputShortcutTriggerModeKey), "toggle")

        // 2. Legacy stored "auto" migrates cleanly to .toggle
        UserDefaults.standard.set("auto", forKey: AppModel.inputShortcutTriggerModeKey)
        let legacyAutoHarness = makeAppModelHarness()
        defer { legacyAutoHarness.cleanup() }
        XCTAssertEqual(legacyAutoHarness.model.shortcutTriggerMode, .toggle)
        XCTAssertEqual(legacyAutoHarness.model.effectiveShortcutDeliveryMode, .toggle)

        // 3. Stored "hold" restores as .hold
        UserDefaults.standard.set("hold", forKey: AppModel.inputShortcutTriggerModeKey)
        let holdHarness = makeAppModelHarness()
        defer { holdHarness.cleanup() }
        XCTAssertEqual(holdHarness.model.shortcutTriggerMode, .hold)
        XCTAssertEqual(holdHarness.model.effectiveShortcutDeliveryMode, .hold)
    }

    // MARK: - 3. AppModel Hold-Down / Release & heldModifierKey Enrichment

    func testAppModelHoldsLeftCommandAndReleasesOnStopCancelDisconnectAndHelperExit() {
        UserDefaults.standard.set("LeftCommand", forKey: "inputShortcutKey")
        UserDefaults.standard.set("hold", forKey: AppModel.inputShortcutTriggerModeKey)

        let h = makeAppModelHarness()
        defer { h.cleanup() }
        let model = h.model

        XCTAssertEqual(model.effectiveShortcutDeliveryMode, .hold)
        model.handleHelperMessage(["type": "device_ready"])

        // Cycle 1: Start via voice_press + audio_frame, verify heldModifierKey and LeftCommand keyDown, then stop via second tap.
        model.handleHelperMessage(["type": "voice_press"])
        let escapeEnableCmd = h.commands().last(where: {
            ($0["type"] as? String) == "set_escape_cancel" && ($0["enabled"] as? Bool) == true
        })
        XCTAssertEqual(escapeEnableCmd?["heldModifierKey"] as? String, "LeftCommand")
        XCTAssertTrue(h.postedEvents().isEmpty, "Shortcut must not press down before first audio_frame")

        model.handleHelperMessage(sampleAudioFrameMessage())
        XCTAssertEqual(h.postedEvents().count, 1)
        XCTAssertEqual(h.postedEvents().last?.keyCode, SystemShortcut.Modifier.leftCommand.keyCode)
        XCTAssertEqual(h.postedEvents().last?.isDown, true)
        XCTAssertEqual(h.toggleCount(), 0)

        // Short release latches hands-free; LeftCommand stays held down.
        model.handleHelperMessage(["type": "voice_release", "shortTap": true])
        XCTAssertEqual(h.postedEvents().count, 1)
        XCTAssertTrue(model.isRecording)

        // Second tap stops and releases LeftCommand.
        model.handleHelperMessage(["type": "voice_press"])
        model.handleHelperMessage(["type": "voice_release", "shortTap": true])
        XCTAssertEqual(h.postedEvents().count, 2)
        XCTAssertEqual(h.postedEvents().last?.keyCode, SystemShortcut.Modifier.leftCommand.keyCode)
        XCTAssertEqual(h.postedEvents().last?.isDown, false)
        XCTAssertEqual(model.voicePhase, .idle)

        // Cycle 2: keyboard_cancel_session releases held LeftCommand immediately.
        model.handleHelperMessage(["type": "voice_press"])
        model.handleHelperMessage(sampleAudioFrameMessage())
        XCTAssertEqual(h.postedEvents().count, 3)
        XCTAssertEqual(h.postedEvents().last?.isDown, true)
        model.handleHelperMessage(["type": "keyboard_cancel_session"])
        XCTAssertEqual(h.postedEvents().count, 4)
        XCTAssertEqual(h.postedEvents().last?.keyCode, SystemShortcut.Modifier.leftCommand.keyCode)
        XCTAssertEqual(h.postedEvents().last?.isDown, false)
        XCTAssertEqual(model.voicePhase, .idle)

        // Cycle 3: helper_process_exited releases held LeftCommand unconditionally.
        model.handleHelperMessage(["type": "voice_press"])
        model.handleHelperMessage(sampleAudioFrameMessage())
        XCTAssertEqual(h.postedEvents().count, 5)
        XCTAssertEqual(h.postedEvents().last?.isDown, true)
        model.handleHelperMessage(["type": "helper_process_exited"])
        XCTAssertEqual(h.postedEvents().count, 6)
        XCTAssertEqual(h.postedEvents().last?.keyCode, SystemShortcut.Modifier.leftCommand.keyCode)
        XCTAssertEqual(h.postedEvents().last?.isDown, false)
        XCTAssertEqual(model.voicePhase, .idle)

        // Cycle 4: disconnect() releases held LeftCommand unconditionally.
        model.configureForVoiceTesting()
        model.handleHelperMessage(["type": "device_ready"])
        model.handleHelperMessage(["type": "voice_press"])
        model.handleHelperMessage(sampleAudioFrameMessage())
        XCTAssertEqual(h.postedEvents().count, 7)
        XCTAssertEqual(h.postedEvents().last?.isDown, true)
        model.disconnect()
        XCTAssertEqual(h.postedEvents().count, 8)
        XCTAssertEqual(h.postedEvents().last?.keyCode, SystemShortcut.Modifier.leftCommand.keyCode)
        XCTAssertEqual(h.postedEvents().last?.isDown, false)
    }

    func testSetEscapeCancelOmitsHeldModifierKeyForNonModifierOrToggleMode() {
        UserDefaults.standard.set("F8", forKey: "inputShortcutKey")
        UserDefaults.standard.set("hold", forKey: AppModel.inputShortcutTriggerModeKey)

        let h = makeAppModelHarness()
        defer { h.cleanup() }
        h.model.handleHelperMessage(["type": "device_ready"])
        h.model.handleHelperMessage(["type": "voice_press"])

        let escapeEnableCmd = h.commands().last(where: {
            ($0["type"] as? String) == "set_escape_cancel" && ($0["enabled"] as? Bool) == true
        })
        XCTAssertNotNil(escapeEnableCmd)
        XCTAssertNil(escapeEnableCmd?["heldModifierKey"])
    }

    // MARK: - 5. shortTap vs Long-Press Release

    func testShortTapReleaseKeepsHandsFreeActiveWhereasLongReleaseStopsAndReleasesHeldKey() {
        UserDefaults.standard.set("LeftCommand", forKey: "inputShortcutKey")
        UserDefaults.standard.set("hold", forKey: AppModel.inputShortcutTriggerModeKey)

        let h = makeAppModelHarness(initialTime: 200.0)
        defer { h.cleanup() }
        let model = h.model
        model.handleHelperMessage(["type": "device_ready"])

        // Press at t=200.0, audio starts, advance clock past 0.5s (t=200.7), then send shortTap: true.
        // shortTap: true must latch hands-free rather than treating the delayed release as a long press.
        model.handleHelperMessage(["type": "voice_press"])
        model.handleHelperMessage(sampleAudioFrameMessage())
        XCTAssertEqual(h.postedEvents().count, 1)
        XCTAssertEqual(h.postedEvents().last?.isDown, true)

        h.advanceClock(0.7)
        model.handleHelperMessage(["type": "voice_release", "shortTap": true])
        XCTAssertTrue(model.isRecording, "shortTap: true must keep hands-free recording active")
        XCTAssertEqual(h.postedEvents().count, 1, "LeftCommand must remain held down")

        // Second tap with shortTap: true stops and releases.
        model.handleHelperMessage(["type": "voice_press"])
        model.handleHelperMessage(["type": "voice_release", "shortTap": true])
        XCTAssertEqual(model.voicePhase, .idle)
        XCTAssertEqual(h.postedEvents().count, 2)
        XCTAssertEqual(h.postedEvents().last?.isDown, false)

        // Now test normal voice_release (no shortTap) after >= 0.5s -> stops and releases held key.
        model.handleHelperMessage(["type": "voice_press"])
        model.handleHelperMessage(sampleAudioFrameMessage())
        XCTAssertEqual(h.postedEvents().count, 3)
        XCTAssertEqual(h.postedEvents().last?.isDown, true)

        h.advanceClock(0.6)
        model.handleHelperMessage(["type": "voice_release"])
        XCTAssertEqual(model.voicePhase, .idle)
        XCTAssertEqual(h.postedEvents().count, 4)
        XCTAssertEqual(h.postedEvents().last?.isDown, false)
    }

    // MARK: - 6. Parallel Early Wake on 0x011B & Mapped Voice Toggle

    func testJieLi011BParallelEarlyWakeOnAudioStartInToggleMode() throws {
        UserDefaults.standard.set("LeftCommand", forKey: "inputShortcutKey")
        UserDefaults.standard.set("toggle", forKey: AppModel.inputShortcutTriggerModeKey)

        let h = makeAppModelHarness()
        defer { h.cleanup() }
        let model = h.model

        XCTAssertEqual(model.effectiveShortcutDeliveryMode, .toggle)
        model.handleHelperMessage([
            "type": "hid_connected",
            "vendorId": 0x18D1,
            "productId": 0x9450,
            "versionNumber": 0x011B,
            "variant": "g9n9n_jieli_011b"
        ])
        model.handleHelperMessage(["type": "device_ready", "hidVersion": 0x011B, "variant": "g9n9n_jieli_011b"])

        // 0x011B defaults map "07" -> toggleVoiceRecording and "09" -> sendEnter.
        XCTAssertEqual(model.activeMappingProfile, .jieli011B)
        XCTAssertEqual(model.mappings.buttons["07"], ButtonAction(target: "toggleVoiceRecording"))
        XCTAssertEqual(model.mappings.buttons["09"], ButtonAction(target: "sendEnter"))
        XCTAssertFalse(model.isPhysicalVoiceKeyMappedToVoice)

        // Explicitly opt back into physical "09" voice key to exercise the 0x011B stale-timeout flow.
        var voiceKeyMappings = model.mappings
        voiceKeyMappings.buttons["09"] = ButtonAction(target: "toggleVoiceRecording")
        try model.applyMappings(voiceKeyMappings)
        XCTAssertTrue(model.isPhysicalVoiceKeyMappedToVoice)

        // Cycle 1: 0x011B single-tap must NOT wake prematurely on audio_start(reason=3 or reason=0)
        // before the firmware's 1.33s timeout (audio_stop_ignored_stale_button_timeout).
        model.handleHelperMessage(["type": "voice_press", "reason": 3])
        XCTAssertEqual(h.toggleCount(), 0)
        model.handleHelperMessage(["type": "audio_start", "reason": 3, "delayedHostOpen": true])
        XCTAssertEqual(h.toggleCount(), 0, "0x011B audio_start(reason=3) must not wake dictation app 1.5s early")
        XCTAssertFalse(model.isRecording)
        model.handleHelperMessage(["type": "audio_start", "reason": 0, "delayedHostOpen": true])
        XCTAssertEqual(h.toggleCount(), 0, "Early host ack during 04 03 wait must not wake prematurely")
        XCTAssertFalse(model.isRecording)

        // Short-tap release latches hands-free while still waiting for hardware open.
        model.handleHelperMessage(["type": "voice_release", "shortTap": true])
        XCTAssertEqual(h.toggleCount(), 0)
        XCTAssertFalse(model.isRecording)

        // Firmware timeout fires -> synchronized pre-wake triggers right before real audio arrives.
        model.handleHelperMessage(["type": "audio_stop_ignored_stale_button_timeout"])
        XCTAssertEqual(h.toggleCount(), 1, "0x011B stale-timeout reopen must pre-wake dictation app")
        XCTAssertTrue(model.isRecording)
        XCTAssertEqual(model.recordingFrames, 0)

        // First real audio_frame arrives -> must NOT double-fire shortcut, updates recordingFrames.
        model.handleHelperMessage(sampleAudioFrameMessage())
        XCTAssertEqual(h.toggleCount(), 1)
        XCTAssertEqual(model.recordingFrames, 1)

        // Second tap sends closing toggle.
        model.handleHelperMessage(["type": "voice_press", "reason": 3])
        model.handleHelperMessage(["type": "voice_release", "shortTap": true])
        XCTAssertEqual(h.toggleCount(), 2)
        XCTAssertEqual(model.voicePhase, .idle)

        // Cycle 2: 0x011B Hold-to-Talk -> real audio_frame arrives directly (~0.35s) and wakes immediately.
        model.handleHelperMessage(["type": "voice_press", "reason": 3])
        model.handleHelperMessage(["type": "audio_start", "reason": 3, "delayedHostOpen": true])
        XCTAssertEqual(h.toggleCount(), 2)
        XCTAssertFalse(model.isRecording)
        model.handleHelperMessage(sampleAudioFrameMessage())
        XCTAssertEqual(h.toggleCount(), 3, "Hold-to-Talk first audio_frame must wake dictation app immediately")
        XCTAssertTrue(model.isRecording)
        XCTAssertEqual(model.recordingFrames, 1)
        h.advanceClock(0.6)
        model.handleHelperMessage(["type": "voice_release"])
        XCTAssertEqual(h.toggleCount(), 4)
        XCTAssertEqual(model.voicePhase, .idle)

        // Cycle 3: mic_open_error after synchronized pre-wake must cleanly close dictation app without bricking recovery.
        model.handleHelperMessage(["type": "voice_press", "reason": 3])
        model.handleHelperMessage(["type": "audio_start", "reason": 3, "delayedHostOpen": true])
        model.handleHelperMessage(["type": "audio_stop_ignored_stale_button_timeout"])
        XCTAssertEqual(h.toggleCount(), 5)
        model.handleHelperMessage(["type": "mic_open_error", "code": 0])
        XCTAssertEqual(h.toggleCount(), 6, "mic_open_error after synchronized pre-wake must close dictation app cleanly")
        XCTAssertEqual(model.voicePhase, .idle)
        XCTAssertFalse(model.voiceNeedsRecovery)
    }

    func testMappedToggleVoiceRecordingButtonStartsAndStopsHandsFree() throws {
        let savedMappingsData = UserDefaults.standard.data(forKey: "remoteButtonMappings.v1")
        defer {
            if let savedMappingsData {
                UserDefaults.standard.set(savedMappingsData, forKey: "remoteButtonMappings.v1")
            } else {
                UserDefaults.standard.removeObject(forKey: "remoteButtonMappings.v1")
            }
        }
        UserDefaults.standard.set("LeftCommand", forKey: "inputShortcutKey")
        UserDefaults.standard.set("toggle", forKey: AppModel.inputShortcutTriggerModeKey)

        let h = makeAppModelHarness()
        defer { h.cleanup() }
        let model = h.model

        var customMappings = ButtonMappings.defaults
        customMappings.buttons["11"] = ButtonAction(target: "toggleVoiceRecording")
        XCTAssertTrue(ActionCatalog.isValid(ButtonAction(target: "toggleVoiceRecording")))
        try model.applyMappings(customMappings)

        model.handleHelperMessage(["type": "hid_connected", "versionNumber": 0x011B, "variant": "g9n9n_jieli_011b"])
        model.handleHelperMessage(["type": "device_ready", "hidVersion": 0x011B, "variant": "g9n9n_jieli_011b"])

        // 1st tap of Input ("11") starts hands-free and early-wakes on host MIC_OPEN audio_start(reason=0).
        model.handleHelperMessage(["type": "button_down", "buttonId": "11"])
        model.handleHelperMessage(["type": "button_up", "buttonId": "11"])
        if case .starting = model.voicePhase {} else {
            XCTFail("Expected .starting after mapped toggleVoiceRecording tap")
        }
        model.handleHelperMessage(["type": "audio_start", "reason": 0, "delayedHostOpen": true])
        XCTAssertEqual(h.toggleCount(), 1)
        XCTAssertTrue(model.isRecording)

        // 2nd tap of Input ("11") stops recording cleanly and sends closing toggle.
        model.handleHelperMessage(["type": "button_down", "buttonId": "11"])
        model.handleHelperMessage(["type": "button_up", "buttonId": "11"])
        XCTAssertEqual(h.toggleCount(), 2)
        XCTAssertEqual(model.voicePhase, .idle)
    }

    func testDelayedHostOpenColdWakeAudioStartReasonZeroEarlyWakesInToggleMode() {
        UserDefaults.standard.set("LeftCommand", forKey: "inputShortcutKey")
        UserDefaults.standard.set("toggle", forKey: AppModel.inputShortcutTriggerModeKey)

        let h = makeAppModelHarness()
        defer { h.cleanup() }
        let model = h.model

        // Simulate waking 0x011B from standby: voice_press before device_ready -> cold start wake -> audio_start(reason=0).
        model.handleHelperMessage(["type": "voice_press", "reason": 3])
        XCTAssertTrue(model.pendingColdStartVoiceWake)
        model.handleHelperMessage(["type": "device_ready", "hidVersion": 0x011B, "variant": "g9n9n_jieli_011b"])
        XCTAssertEqual(h.toggleCount(), 0)

        model.handleHelperMessage(["type": "audio_start", "reason": 0, "delayedHostOpen": true])
        XCTAssertEqual(h.toggleCount(), 1, "0x011B cold-wake audio_start(reason=0) must wake dictation app immediately")
        XCTAssertTrue(model.isRecording)
        XCTAssertEqual(model.recordingFrames, 0)
    }
}
