import XCTest
@testable import RemoteAudio
import VoiceSessions
@testable import kkMic

final class VoiceCoordinatorTests: XCTestCase {
    func testCancelDoesNotSubmitAndIdleCancelDoesNothing() {
        var events: [String] = []
        let coordinator = VoiceCoordinator(beginOutput: { _ in events.append("start") }, endOutput: { _ in events.append("stop"); return nil }, command: { events.append($0["type"] as? String ?? "?") }, shortcut: { events.append("shortcut") }, report: { _ in })
        coordinator.setReady(true)
        coordinator.cancelWithoutSubmitting()
        XCTAssertTrue(events.isEmpty)
        coordinator.press(.remote); coordinator.audioStarted(); coordinator.release(.remote)
        coordinator.cancelWithoutSubmitting()
        XCTAssertEqual(events, ["ensure_capture", "set_escape_cancel", "start", "shortcut", "stop_capture", "set_escape_cancel", "stop"])
        coordinator.press(.remote)
        if case .starting = coordinator.phase {} else { XCTFail("cancellation must allow a new session") }
    }
    func testRemoteToggleStartsOnlyAfterAudioReadyAndStopsOnSecondRelease() {
        var events: [String] = []
        let coordinator = VoiceCoordinator(
            beginOutput: { _ in events.append("output-start") },
            endOutput: { _ in events.append("output-stop"); return nil },
            command: { events.append($0["type"] as? String ?? "?") },
            shortcut: { events.append("shortcut") }, report: { _ in })
        coordinator.setReady(true)
        coordinator.press(.remote)
        XCTAssertEqual(events, ["ensure_capture", "set_escape_cancel", "output-start"])
        coordinator.audioStarted()
        coordinator.release(.remote)
        XCTAssertEqual(events, ["ensure_capture", "set_escape_cancel", "output-start", "shortcut"])
        coordinator.press(.remote)
        XCTAssertEqual(events.count, 4)
        coordinator.release(.remote)
        XCTAssertEqual(events, ["ensure_capture", "set_escape_cancel", "output-start", "shortcut", "stop_capture", "set_escape_cancel", "output-stop", "shortcut"])
        XCTAssertEqual(coordinator.phase, .idle)
    }
    func testKeyboardDefersBothSyntheticTogglesUntilPhysicalRelease() {
        var events: [String] = []
        let coordinator = VoiceCoordinator(
            beginOutput: { _ in events.append("start") },
            endOutput: { _ in events.append("stop"); return nil },
            command: { events.append($0["type"] as? String ?? "?") },
            shortcut: { events.append("shortcut") }, report: { _ in })
        coordinator.setReady(true)
        coordinator.press(.keyboard)
        coordinator.audioStarted()
        XCTAssertEqual(events, ["ensure_capture", "set_escape_cancel", "start"])
        coordinator.release(.keyboard)
        XCTAssertEqual(events, ["ensure_capture", "set_escape_cancel", "start", "shortcut"])
        coordinator.press(.keyboard)
        XCTAssertEqual(events, ["ensure_capture", "set_escape_cancel", "start", "shortcut", "stop_capture", "set_escape_cancel", "stop"])
        coordinator.release(.keyboard)
        XCTAssertEqual(events, ["ensure_capture", "set_escape_cancel", "start", "shortcut", "stop_capture", "set_escape_cancel", "stop", "shortcut"])
    }
    func testFailedOutputNeverSendsTriggerAndAttemptsCleanup() {
        var commands: [String] = []; var toggleCount = 0
        let coordinator = VoiceCoordinator(
            beginOutput: { _ in throw NSError(domain: "fake", code: 1) },
            endOutput: { _ in nil },
            command: { commands.append($0["type"] as? String ?? "?") },
            shortcut: { toggleCount += 1 }, report: { _ in })
        coordinator.setReady(true); coordinator.press(.remote); coordinator.audioStarted()
        XCTAssertEqual(toggleCount, 0)
        XCTAssertEqual(commands, ["ensure_capture", "set_escape_cancel", "stop_capture", "set_escape_cancel"])
        XCTAssertEqual(coordinator.phase, .idle)
    }
}

extension VoiceCoordinatorTests {
    func testPhysicalPassthroughNeverInjectsOnTwoShortToggles() {
        var events: [String] = []
        let c = VoiceCoordinator(beginOutput: { _ in events.append("start") }, endOutput: { _ in events.append("stop"); return nil }, command: { events.append($0["type"] as? String ?? "?") }, shortcut: { events.append("shortcut") }, report: { _ in })
        XCTAssertTrue(c.setKeyboardPassThrough(true)); c.setReady(true)
        c.press(.keyboard); c.press(.keyboard); c.audioStarted(); c.release(.keyboard)
        XCTAssertEqual(events, ["ensure_capture", "set_escape_cancel", "start"])
        XCTAssertEqual(c.phase, .recording({ if case .recording(let id) = c.phase { return id }; return UUID() }()))
        c.press(.keyboard); c.release(.keyboard)
        XCTAssertEqual(events, ["ensure_capture", "set_escape_cancel", "start", "stop_capture", "set_escape_cancel", "stop"])
        XCTAssertEqual(c.phase, .idle)
    }
    func testPassthroughCrossSourceAndCancel() {
        var events: [String] = []
        let c = VoiceCoordinator(beginOutput: { _ in events.append("start") }, endOutput: { _ in events.append("stop"); return nil }, command: { events.append($0["type"] as? String ?? "?") }, shortcut: { events.append("shortcut") }, report: { _ in })
        XCTAssertTrue(c.setKeyboardPassThrough(true)); c.setReady(true)
        // Physical starts; remote stops and must send exactly one target toggle.
        c.press(.keyboard); c.audioStarted(); c.release(.keyboard)
        c.press(.remote); c.release(.remote)
        XCTAssertEqual(events.filter { $0 == "shortcut" }.count, 1)
        // Remote starts and sends target toggle after capture ready; physical stops without another.
        c.press(.remote); c.audioStarted(); c.release(.remote)
        c.press(.keyboard); c.release(.keyboard)
        XCTAssertEqual(events.filter { $0 == "shortcut" }.count, 2)
        // Physical start, then explicit cancel: exactly one closing toggle.
        c.press(.keyboard); c.audioStarted(); c.release(.keyboard); c.cancel()
        XCTAssertEqual(events.filter { $0 == "shortcut" }.count, 3)
    }
    func testPassthroughStartFailureAndUnavailableNeverSynthesizesToggle() {
        var events: [String] = []; var reports: [String] = []
        let c = VoiceCoordinator(beginOutput: { _ in throw NSError(domain: "fake", code: 1) }, endOutput: { _ in nil }, command: { events.append($0["type"] as? String ?? "?") }, shortcut: { events.append("shortcut") }, report: { reports.append($0) })
        XCTAssertTrue(c.setKeyboardPassThrough(true)); c.setReady(true)
        c.press(.keyboard); c.release(.keyboard); c.audioStarted()
        XCTAssertFalse(events.contains("shortcut")); XCTAssertEqual(c.phase, .idle)
        XCTAssertTrue(reports.contains { $0.contains("输入软件状态") })
        c.setReady(false)
        c.press(.keyboard); c.release(.keyboard)
        c.setReady(true); c.press(.remote)
        XCTAssertEqual(c.phase, .idle, "a passed-through event while unavailable requires acknowledgement")
        XCTAssertTrue(c.acknowledgeInputSoftwareStopped())
    }
    func testInterruptedPhysicalReleaseDoesNotFlushPendingToggle() {
        var events: [String] = []
        let c = VoiceCoordinator(beginOutput: { _ in events.append("start") }, endOutput: { _ in events.append("stop"); return nil }, command: { events.append($0["type"] as? String ?? "?") }, shortcut: { events.append("shortcut") }, report: { _ in })
        c.setReady(true); c.press(.keyboard); c.audioStarted()
        c.keyboardInterrupted()
        XCTAssertFalse(events.contains("shortcut"), "interrupted is not a real release")
        XCTAssertEqual(c.phase, .idle)
        XCTAssertTrue(c.acknowledgeInputSoftwareStopped())
    }
    func testKeyboardModeCannotChangeWhilePressedOrRecording() {
        let c = VoiceCoordinator(beginOutput: { _ in }, endOutput: { _ in nil }, command: { _ in }, shortcut: {}, report: { _ in })
        c.setReady(true); c.press(.keyboard)
        XCTAssertFalse(c.setKeyboardPassThrough(true))
        c.audioStarted(); c.release(.keyboard)
        XCTAssertFalse(c.setKeyboardPassThrough(true))
        c.press(.keyboard); c.release(.keyboard)
        XCTAssertTrue(c.setKeyboardPassThrough(true))
    }
    func testKeyboardStartsMacMicFallbackWhenRemoteNotReadyAndFinishesWithoutHotSwap() {
        var events: [String] = []
        var reports: [String] = []
        let c = VoiceCoordinator(
            beginOutput: { _ in events.append("mac-start") },
            endOutput: { _ in events.append("mac-stop"); return nil },
            command: { events.append($0["type"] as? String ?? "?") },
            shortcut: { events.append("shortcut") },
            report: { reports.append($0) },
            allowKeyboardFallbackWhenNotReady: true
        )
        // Remote is NOT ready; remote button press is still rejected.
        c.press(.remote)
        XCTAssertEqual(c.phase, .idle)
        XCTAssertEqual(reports.last, "未连接遥控器")

        // Keyboard wake press starts local Mac-mic fallback immediately without ensure_capture.
        c.press(.keyboard)
        XCTAssertTrue(c.isUsingLocalFallback)
        XCTAssertEqual(events, ["set_escape_cancel", "mac-start"])
        if case .recording = c.phase {} else { XCTFail("Mac mic session should enter recording immediately") }
        XCTAssertEqual(reports.last, "等待释放唤醒键")

        // Releasing physical wake key sends the start shortcut and reports 收音中.
        c.release(.keyboard)
        XCTAssertEqual(events, ["set_escape_cancel", "mac-start", "shortcut"])
        XCTAssertEqual(reports.last, "收音中")

        // Mid-session BLE disconnect or scan failure must NOT abort the active Mac-mic session.
        c.setReady(false)
        if case .recording = c.phase {} else { XCTFail("BLE disconnect must not abort active Mac-mic session") }

        // Mid-session remote becoming ready must NOT hot-swap the active Mac-mic session.
        c.setReady(true)
        XCTAssertTrue(c.isUsingLocalFallback)

        // Second keyboard wake press/release stops the Mac-mic session without sending stop_capture.
        c.press(.keyboard)
        XCTAssertEqual(events, ["set_escape_cancel", "mac-start", "shortcut", "set_escape_cancel", "mac-stop"])
        c.release(.keyboard)
        XCTAssertEqual(events, ["set_escape_cancel", "mac-start", "shortcut", "set_escape_cancel", "mac-stop", "shortcut"])
        XCTAssertEqual(c.phase, .idle)

        // Next session re-decides: since remote is now ready, it uses the remote path (ensure_capture).
        events.removeAll()
        c.press(.keyboard)
        XCTAssertFalse(c.isUsingLocalFallback)
        XCTAssertEqual(events, ["ensure_capture", "set_escape_cancel", "mac-start"])
    }

    func testRemoteStartSkipsDuplicateToggleWhenTargetAlreadyCapturingAndStopsNormally() {
        var events: [String] = []
        var alreadyCapturing = true
        let c = VoiceCoordinator(
            beginOutput: { _ in events.append("output-start") },
            endOutput: { _ in events.append("output-stop"); return nil },
            command: { events.append($0["type"] as? String ?? "?") },
            shortcut: { events.append("shortcut") },
            report: { _ in },
            isTargetAlreadyCapturing: { alreadyCapturing }
        )
        c.setReady(true)
        // Target voice input app is already capturing when remote voice button is pressed:
        // must open remote capture WITHOUT sending a toggle shortcut that would close the input app.
        c.press(.remote)
        c.audioStarted()
        c.release(.remote)
        XCTAssertEqual(events, ["ensure_capture", "set_escape_cancel", "output-start"])

        // Second remote press/release stops capture AND sends the closing toggle shortcut.
        alreadyCapturing = false
        c.press(.remote)
        c.release(.remote)
        XCTAssertEqual(
            events,
            ["ensure_capture", "set_escape_cancel", "output-start", "stop_capture", "set_escape_cancel", "output-stop", "shortcut"]
        )
        XCTAssertEqual(c.phase, .idle)
    }

    func testAudioFailedBeforeAudioStartedOrWhileKeyboardHeldSendsZeroShortcutsAndLeavesNeedsRecoveryFalse() {
        var events: [String] = []
        var reports: [String] = []
        let c = VoiceCoordinator(
            beginOutput: { _ in events.append("output-start") },
            endOutput: { _ in events.append("output-stop"); return nil },
            command: { events.append($0["type"] as? String ?? "?") },
            shortcut: { events.append("shortcut") },
            report: { reports.append($0) }
        )
        c.setReady(true)

        // 1. Remote startup failure before audioStarted() -> 0 shortcuts, needsRecovery == false.
        c.press(.remote)
        c.release(.remote)
        c.audioFailed("麦克风开启失败")
        XCTAssertFalse(events.contains("shortcut"))
        XCTAssertFalse(c.needsRecovery)
        XCTAssertEqual(c.phase, .idle)
        XCTAssertEqual(reports.last, "麦克风开启失败")

        // Next press succeeds without recovery lockout.
        events.removeAll()
        c.press(.remote)
        c.audioStarted()
        c.release(.remote)
        XCTAssertEqual(events, ["ensure_capture", "set_escape_cancel", "output-start", "shortcut"])

        // 2. Mid-recording failure -> sends symmetric closing shortcut with needsRecovery == false.
        c.audioFailed("麦克风开启失败（12）")
        XCTAssertEqual(
            events,
            ["ensure_capture", "set_escape_cancel", "output-start", "shortcut", "stop_capture", "set_escape_cancel", "output-stop", "shortcut"]
        )
        XCTAssertFalse(c.needsRecovery)
        XCTAssertEqual(c.phase, .idle)

        // 3. Keyboard wake held when failure arrives -> 0 shortcuts even after releasing key.
        events.removeAll()
        c.press(.keyboard)
        c.audioStarted()
        c.audioFailed("麦克风开启失败")
        c.release(.keyboard)
        XCTAssertFalse(events.contains("shortcut"))
        XCTAssertFalse(c.needsRecovery)
        XCTAssertEqual(c.phase, .idle)

        // 4. Stale mic_open_error arriving while 2nd keyboard stop key is still held must NOT swallow deferred closing toggle.
        events.removeAll()
        c.press(.keyboard)
        c.audioStarted()
        c.release(.keyboard)
        XCTAssertEqual(events.filter { $0 == "shortcut" }.count, 1)
        c.press(.keyboard) // Ends capture immediately and defers closing toggle until key release
        c.audioFailed("麦克风开启失败") // Late pipe error after session ended
        c.release(.keyboard)
        XCTAssertEqual(events.filter { $0 == "shortcut" }.count, 2)
        XCTAssertFalse(c.needsRecovery)
        XCTAssertEqual(c.phase, .idle)
    }
}

private final class TestRemoteAudioOutput: RemoteAudioOutput {
    var selectedUID: String?
    var renderCallback: ((Int) -> [Float])?
    var startCount = 0
    var stopCount = 0

    func start(
        deviceUID: String,
        sampleRate: Int,
        channels: Int,
        render: @escaping (Int) -> [Float]
    ) throws {
        selectedUID = deviceUID
        renderCallback = render
        startCount += 1
    }

    func stop() {
        stopCount += 1
        renderCallback = nil
        selectedUID = nil
    }
}

@MainActor
extension VoiceCoordinatorTests {
    private func makeTestAppModel(
        coldStartWakeTimeout: TimeInterval = 3.5,
        targetCapturing: @escaping () -> Bool = { false }
    ) -> (
        model: AppModel,
        output: TestRemoteAudioOutput,
        commands: () -> [[String: Any]],
        shortcutCount: () -> Int,
        cleanup: () -> Void
    ) {
        let suiteName = "local.kkmic.voicetests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let updater = AppUpdater(
            userDefaults: defaults,
            currentVersionProvider: { "1.1.2" },
            enablePeriodicTimer: false
        )
        let output = TestRemoteAudioOutput()
        var recordedCommands: [[String: Any]] = []
        var shortcuts = 0
        let isolatedDoctor = WeTypeConfigDoctor(
            settingsDataProvider: { nil },
            isWeTypeRunning: { false },
            audioDeviceNameResolver: { _ in nil }
        )
        let savedTriggerMode = UserDefaults.standard.string(forKey: AppModel.inputShortcutTriggerModeKey)
        UserDefaults.standard.set("auto", forKey: AppModel.inputShortcutTriggerModeKey)
        let model = AppModel(
            autoRefreshDevices: false,
            updater: updater,
            audioOutput: output,
            commandSender: { recordedCommands.append($0) },
            shortcutSender: { shortcuts += 1 },
            heldShortcutPoster: { _, _, _ in },
            weTypeDoctor: isolatedDoctor,
            targetCapturingCheck: targetCapturing,
            coldStartWakeTimeout: coldStartWakeTimeout
        )
        model.configureForVoiceTesting()
        let cleanup = {
            model.disconnect()
            if let savedTriggerMode {
                UserDefaults.standard.set(savedTriggerMode, forKey: AppModel.inputShortcutTriggerModeKey)
            } else {
                UserDefaults.standard.removeObject(forKey: AppModel.inputShortcutTriggerModeKey)
            }
            defaults.removePersistentDomain(forName: suiteName)
        }
        return (model, output, { recordedCommands }, { shortcuts }, cleanup)
    }

    private var samplePCMFrameBase64: String {
        // Two non-zero 16-bit LE samples (0x1000, 0x2000).
        Data([0x00, 0x10, 0x00, 0x20]).base64EncodedString()
    }

    func testAppModelFirstFrameReadinessAndShortTapBeforeFirstFrame() {
        let h = makeTestAppModel()
        defer { h.cleanup() }
        let model = h.model

        model.handleHelperMessage(["type": "hid_connected"])
        model.handleHelperMessage(["type": "device_ready"])

        // Short-tap: voice_press -> voice_release (~100ms) -> audio_start BEFORE any audio_frame.
        model.handleHelperMessage(["type": "voice_press", "reason": 3])
        model.handleHelperMessage(["type": "voice_release", "reason": 0])
        model.handleHelperMessage(["type": "audio_reopen_requested"])
        model.handleHelperMessage(["type": "audio_start"])

        // audio_start alone and empty audio_frame must NOT trigger Vokie shortcut.
        model.handleHelperMessage(["type": "audio_frame", "sampleRate": 16_000, "pcmBase64": ""])
        XCTAssertEqual(h.shortcutCount(), 0)
        XCTAssertFalse(model.isRecording)
        if case .starting = model.voicePhase {} else {
            XCTFail("Session should remain in .starting until first non-empty audio_frame")
        }

        // First real audio_frame buffers PCM first, then transitions to .recording and fires shortcut once.
        model.handleHelperMessage([
            "type": "audio_frame",
            "sequence": 1,
            "sampleRate": 16_000,
            "pcmBase64": samplePCMFrameBase64
        ])
        XCTAssertEqual(h.shortcutCount(), 1)
        XCTAssertTrue(model.isRecording)
        XCTAssertEqual(model.recordingFrames, 1)
        let rendered = h.output.renderCallback?(6) ?? []
        XCTAssertTrue(rendered.contains(where: { abs($0) > 0.01 }), "Real PCM must already be buffered when Vokie opens")

        // Subsequent audio_frame and mid-session audio_start must NOT re-trigger shortcut.
        model.handleHelperMessage(["type": "audio_start"])
        model.handleHelperMessage([
            "type": "audio_frame",
            "sequence": 2,
            "sampleRate": 16_000,
            "pcmBase64": samplePCMFrameBase64
        ])
        XCTAssertEqual(h.shortcutCount(), 1)

        // Second tap stops recording cleanly and sends closing shortcut.
        model.handleHelperMessage(["type": "voice_press", "reason": 3])
        model.handleHelperMessage(["type": "voice_release", "reason": 0])
        XCTAssertEqual(h.shortcutCount(), 2)
        XCTAssertFalse(model.isRecording)
        XCTAssertEqual(model.voicePhase, .idle)
        XCTAssertEqual(h.output.stopCount, 1)
    }

    func testAppModelMicOpenErrorBeforeAndDuringRecordingNeverBricksCoordinator() {
        let h = makeTestAppModel()
        defer { h.cleanup() }
        let model = h.model

        model.handleHelperMessage(["type": "hid_connected"])
        model.handleHelperMessage(["type": "device_ready"])

        // 1. mic_open_error before first audio_frame -> 0 shortcuts, needsRecovery == false.
        model.handleHelperMessage(["type": "voice_press", "reason": 3])
        model.handleHelperMessage(["type": "voice_release", "reason": 0])
        model.handleHelperMessage(["type": "audio_start"])
        model.handleHelperMessage(["type": "mic_open_error", "code": 0])

        XCTAssertEqual(h.shortcutCount(), 0)
        XCTAssertFalse(model.isRecording)
        XCTAssertFalse(model.voiceNeedsRecovery)
        XCTAssertEqual(model.voicePhase, .idle)
        XCTAssertEqual(model.statusText, "麦克风开启失败（0）")

        // 2. Next press succeeds immediately without manual recovery, then mid-recording mic_open_error closes Vokie.
        model.handleHelperMessage(["type": "voice_press", "reason": 3])
        model.handleHelperMessage(["type": "voice_release", "reason": 0])
        model.handleHelperMessage([
            "type": "audio_frame",
            "sequence": 1,
            "sampleRate": 16_000,
            "pcmBase64": samplePCMFrameBase64
        ])
        XCTAssertEqual(h.shortcutCount(), 1)
        XCTAssertTrue(model.isRecording)

        model.handleHelperMessage(["type": "mic_open_error", "code": 12])
        XCTAssertEqual(h.shortcutCount(), 2, "Mid-recording failure must send closing toggle to stop Vokie")
        XCTAssertFalse(model.isRecording)
        XCTAssertFalse(model.voiceNeedsRecovery)
        XCTAssertEqual(model.voicePhase, .idle)
    }

    func testColdStartHID09WakeAutoStartsAbsorbsEchoAndStopsOnSecondTap() {
        let h = makeTestAppModel()
        defer { h.cleanup() }
        let model = h.model

        // Sleeping remote wakes HID first; BLE voice channel is NOT ready yet.
        model.handleHelperMessage(["type": "hid_connected"])
        XCTAssertFalse(model.voiceChannelReady)

        model.handleHelperMessage(["type": "button_down", "buttonId": "09"])
        model.handleHelperMessage(["type": "button_up", "buttonId": "09"])
        XCTAssertTrue(model.pendingColdStartVoiceWake)
        XCTAssertEqual(model.statusText, "正在唤醒遥控器收音…")
        XCTAssertEqual(h.shortcutCount(), 0)

        // Transient scanning / BLE retry + pre-ready 0x08 voice_press while HID stays connected must preserve reservation AND released state.
        model.handleHelperMessage(["type": "scanning"])
        model.handleHelperMessage(["type": "ble_disconnected"])
        model.handleHelperMessage(["type": "voice_press", "reason": 8])
        XCTAssertTrue(model.pendingColdStartVoiceWake)
        XCTAssertEqual(model.statusText, "正在唤醒遥控器收音…")

        // BLE ATVV finishes negotiating -> auto-starts remote capture.
        model.handleHelperMessage(["type": "device_ready"])
        XCTAssertFalse(model.pendingColdStartVoiceWake)
        if case .starting = model.voicePhase {} else {
            XCTFail("device_ready must fulfill cold-start wake reservation into .starting")
        }

        // Buffered BLE voice_press/voice_release echo from the pre-ready press (< 350ms) must be absorbed.
        model.handleHelperMessage(["type": "voice_press", "reason": 8])
        model.handleHelperMessage(["type": "voice_release", "reason": 0])
        if case .starting = model.voicePhase {} else {
            XCTFail("Cold-start BLE echo must not cancel the auto-started session")
        }

        // First audio_frame arrives -> recording starts and opens Vokie.
        model.handleHelperMessage([
            "type": "audio_frame",
            "sequence": 1,
            "sampleRate": 16_000,
            "pcmBase64": samplePCMFrameBase64
        ])
        XCTAssertTrue(model.isRecording)
        XCTAssertEqual(h.shortcutCount(), 1)

        // Genuine 2nd physical press (HID 09 down + BLE voice_press/release) clears echo guard and stops recording!
        model.handleHelperMessage(["type": "button_down", "buttonId": "09"])
        model.handleHelperMessage(["type": "voice_press", "reason": 3])
        model.handleHelperMessage(["type": "button_up", "buttonId": "09"])
        model.handleHelperMessage(["type": "voice_release", "reason": 0])
        XCTAssertFalse(model.isRecording)
        XCTAssertEqual(model.voicePhase, .idle)
        XCTAssertEqual(h.shortcutCount(), 2)
    }

    func testColdStartHID09HeldAcrossDeviceReadyAndAlreadyReadyNeverDoubleTriggers() {
        let h = makeTestAppModel()
        defer { h.cleanup() }
        let model = h.model

        // 1. Hold 09 across device_ready, release < 0.5s after device_ready -> stays recording and 2nd tap stops.
        model.handleHelperMessage(["type": "hid_connected"])
        model.handleHelperMessage(["type": "button_down", "buttonId": "09"])
        model.handleHelperMessage(["type": "device_ready"])
        model.handleHelperMessage([
            "type": "audio_frame",
            "sequence": 1,
            "sampleRate": 16_000,
            "pcmBase64": samplePCMFrameBase64
        ])
        XCTAssertTrue(model.isRecording)
        model.handleHelperMessage(["type": "button_up", "buttonId": "09"])
        XCTAssertTrue(model.isRecording)

        // Stop session via 2nd tap.
        model.handleHelperMessage(["type": "button_down", "buttonId": "09"])
        model.handleHelperMessage(["type": "voice_press", "reason": 3])
        model.handleHelperMessage(["type": "button_up", "buttonId": "09"])
        model.handleHelperMessage(["type": "voice_release", "reason": 0])
        XCTAssertEqual(model.voicePhase, .idle)
        XCTAssertEqual(h.shortcutCount(), 2)

        // 2. When voiceChannelReady is ALREADY true, HID 09 + BLE voice_press must NEVER double-trigger!
        let ensureCountBefore = h.commands().filter { $0["type"] as? String == "ensure_capture" }.count
        model.handleHelperMessage(["type": "button_down", "buttonId": "09"])
        model.handleHelperMessage(["type": "voice_press", "reason": 3])
        model.handleHelperMessage(["type": "button_up", "buttonId": "09"])
        model.handleHelperMessage(["type": "voice_release", "reason": 0])
        model.handleHelperMessage([
            "type": "audio_frame",
            "sequence": 1,
            "sampleRate": 16_000,
            "pcmBase64": samplePCMFrameBase64
        ])
        let ensureCountAfter = h.commands().filter { $0["type"] as? String == "ensure_capture" }.count
        XCTAssertEqual(ensureCountAfter - ensureCountBefore, 1)
        XCTAssertTrue(model.isRecording, "Already-connected remote must start recording, not double-toggle off")
        XCTAssertEqual(h.shortcutCount(), 3)
    }

    func testColdStartWakeTimeoutAndCancellationViaBack0BAndEscape() {
        let h = makeTestAppModel(coldStartWakeTimeout: 0.08)
        defer { h.cleanup() }
        let model = h.model
        model.handleHelperMessage(["type": "hid_connected"])

        // 1. Cancellation via remote Back button ("0B" -> cancelRecording).
        model.handleHelperMessage(["type": "button_down", "buttonId": "09"])
        model.handleHelperMessage(["type": "button_up", "buttonId": "09"])
        XCTAssertTrue(model.pendingColdStartVoiceWake)
        model.handleHelperMessage(["type": "button_down", "buttonId": "0B"])
        model.handleHelperMessage(["type": "button_up", "buttonId": "0B"])
        XCTAssertFalse(model.pendingColdStartVoiceWake)
        XCTAssertEqual(model.statusText, "已取消收音")

        // 2. Cancellation via keyboard Escape (keyboard_cancel_session).
        model.handleHelperMessage(["type": "button_down", "buttonId": "09"])
        model.handleHelperMessage(["type": "button_up", "buttonId": "09"])
        XCTAssertTrue(model.pendingColdStartVoiceWake)
        model.handleHelperMessage(["type": "keyboard_cancel_session"])
        XCTAssertFalse(model.pendingColdStartVoiceWake)
        XCTAssertEqual(model.statusText, "已取消收音")

        // 3. Expiry after coldStartWakeTimeout when device_ready never arrives.
        model.handleHelperMessage(["type": "button_down", "buttonId": "09"])
        model.handleHelperMessage(["type": "button_up", "buttonId": "09"])
        XCTAssertTrue(model.pendingColdStartVoiceWake)
        let exp = expectation(description: "Cold-start wake reservation expires")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
            exp.fulfill()
        }
        wait(for: [exp], timeout: 1.0)
        XCTAssertFalse(model.pendingColdStartVoiceWake)
        XCTAssertEqual(model.statusText, "遥控器语音通道连接超时，请再按一次语音键")

        // Late device_ready after expiry must NOT auto-start recording.
        model.handleHelperMessage(["type": "device_ready"])
        XCTAssertEqual(model.voicePhase, .idle)
        XCTAssertEqual(h.shortcutCount(), 0)
    }

    func testBundleVersionBumpedTo1_2_0Build14InBothInfoPlists() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let appPlist = NSDictionary(
            contentsOf: repoRoot.appendingPathComponent("Native/Info.plist")
        ) as? [String: Any]
        let helperPlist = NSDictionary(
            contentsOf: repoRoot.appendingPathComponent("Native/Helper/Info.plist")
        ) as? [String: Any]
        XCTAssertEqual(appPlist?["CFBundleIdentifier"] as? String, "local.kkvoice.app")
        XCTAssertEqual(appPlist?["CFBundleName"] as? String, "kkMic")
        XCTAssertEqual(appPlist?["CFBundleDisplayName"] as? String, "kkMic")
        XCTAssertEqual(appPlist?["CFBundleShortVersionString"] as? String, "1.2.0")
        XCTAssertEqual(appPlist?["CFBundleVersion"] as? String, "14")
        XCTAssertEqual(helperPlist?["CFBundleIdentifier"] as? String, "local.kkvoice.remote-helper")
        XCTAssertEqual(helperPlist?["CFBundleName"] as? String, "kkMic Remote Helper")
        XCTAssertEqual(helperPlist?["CFBundleShortVersionString"] as? String, "1.2.0")
        XCTAssertEqual(helperPlist?["CFBundleVersion"] as? String, "14")
    }

    func testAccessibilityAndInputMonitoringPermissionRecoveryAndPrompt() {
        let h = makeTestAppModel()
        defer { h.cleanup() }
        let model = h.model

        let expectedPermName = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
            ? "设备控制和数据访问"
            : "辅助功能"
        XCTAssertEqual(AppModel.accessibilityPermissionName, expectedPermName)
        XCTAssertEqual(model.permissionTitle(for: "accessibility"), "需要\(expectedPermName)权限")
        XCTAssertEqual(
            model.permissionDescription(for: "accessibility"),
            "在「隐私与安全性 › \(expectedPermName)」中允许 kkMic Remote Helper（带 Helper 后缀）"
        )

        // Prompting accessibility sends prompt_accessibility command to Helper.
        model.requestHelperAccessibilityPrompt()
        XCTAssertEqual(h.commands().last?["type"] as? String, "prompt_accessibility")

        // Remote connects, then accessibility permission error arrives.
        model.handleHelperMessage(["type": "hid_connected"])
        model.handleHelperMessage(["type": "device_ready"])
        XCTAssertEqual(model.connectionPhase, .voiceReady)

        model.handleHelperMessage([
            "type": "permission_required",
            "permission": "accessibility",
            "source": "keyboard-trigger"
        ])
        XCTAssertEqual(model.requiredPermission, "accessibility")
        XCTAssertEqual(model.activePermissionIssue, "accessibility")
        XCTAssertEqual(model.connectionPhase, .permissionRequired("accessibility"))

        // Returning to app triggers reloadHelperConfiguration ("configure") automatically.
        let countBeforeActive = h.commands().count
        model.refreshPermissionStateOnAppActive()
        XCTAssertGreaterThan(h.commands().count, countBeforeActive)
        XCTAssertEqual(h.commands().last?["type"] as? String, "configure")

        // Helper reports keyboard_trigger_ready -> clears permission error and restores .voiceReady.
        model.handleHelperMessage([
            "type": "keyboard_trigger_ready",
            "key": "LeftControl",
            "captureCancelOnly": false
        ])
        XCTAssertNil(model.requiredPermission)
        XCTAssertNil(model.activePermissionIssue)
        XCTAssertEqual(model.connectionPhase, .voiceReady)

        // Input monitoring error -> returning to app sends configure -> hid_connected clears error.
        model.handleHelperMessage([
            "type": "permission_required",
            "permission": "input-monitoring"
        ])
        XCTAssertEqual(model.requiredPermission, "input-monitoring")
        XCTAssertEqual(model.connectionPhase, .permissionRequired("input-monitoring"))

        let countBeforeInputActive = h.commands().count
        model.refreshPermissionStateOnAppActive()
        XCTAssertGreaterThan(h.commands().count, countBeforeInputActive)
        XCTAssertEqual(h.commands().last?["type"] as? String, "configure")

        model.handleHelperMessage(["type": "hid_connected"])
        XCTAssertNil(model.requiredPermission)
        XCTAssertNotEqual(model.connectionPhase, .permissionRequired("input-monitoring"))
    }

    @MainActor
    func testReconcileDriverStatusClearsStaleContradictoryMessages() {
        let model = AppModel(autoRefreshDevices: false)
        model.availableDevices = []
        model.isDriverInstalling = false
        model.driverInstallMessage = "kkMic 已就绪"
        model.statusText = "kkMic 已安装"

        model.reconcileDriverStatusAfterDeviceRefresh()
        XCTAssertNil(model.driverInstallMessage)
        XCTAssertEqual(model.statusText, "需要安装 kkMic 虚拟麦克风驱动")

        // When CoreAudio later reports kkMic available, stale waiting/error status clears cleanly.
        model.driverInstallError = "旧错误"
        model.driverInstallMessage = "驱动文件已写入，正在等待系统音频服务恢复…"
        model.statusText = "正在等待虚拟麦克风就绪…"
        model.availableDevices = [
            KKAudioOutputDevice(uid: DriverInstaller.deviceUID, name: DriverInstaller.deviceName, transportType: 0)
        ]

        model.reconcileDriverStatusAfterDeviceRefresh()
        XCTAssertNil(model.driverInstallError)
        XCTAssertNil(model.driverInstallMessage)
        XCTAssertEqual(model.statusText, "未连接")
    }
}
