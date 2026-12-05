import Foundation
import VoiceSessions

/// Calls are serialized on the main thread. The legacy helper does not attach
/// session IDs to its BLE notifications; stale event behavior requires device testing.
final class VoiceCoordinator {
    typealias BeginOutput = (UUID) throws -> Void
    typealias EndOutput = (UUID) -> String?
    private var session = VoiceSession()
    private var relay = ShortcutRelay()
    private let beginOutput: BeginOutput
    private let endOutput: EndOutput
    private let command: ([String: Any]) throws -> Void
    private let shortcut: () throws -> Void
    private let report: (String) -> Void
    private let deliveryModeProvider: () -> ShortcutRelay.DeliveryMode
    private let holdDown: () throws -> Void
    private let holdUp: () -> Void
    private let clock: () -> TimeInterval
    private var activeID: UUID?
    private var ready = false
    private var keyboardHeld = false
    private var keyboardPassThrough = false
    private var passedThroughWhileUnavailable = false
    private var deferredToggle: UUID?
    private var deferredHoldDown: UUID?
    private var lastRemotePressUptime: TimeInterval = 0
    private var timeoutWork: DispatchWorkItem?
    private(set) var needsRecovery = false
    var allowKeyboardFallbackWhenNotReady: Bool
    private let isTargetAlreadyCapturing: () -> Bool
    private(set) var isUsingLocalFallback = false
    private var lastSessionWasLocalFallback = false

    init(beginOutput: @escaping BeginOutput, endOutput: @escaping EndOutput,
         command: @escaping ([String: Any]) throws -> Void,
         shortcut: @escaping () throws -> Void, report: @escaping (String) -> Void,
         allowKeyboardFallbackWhenNotReady: Bool = false,
         isTargetAlreadyCapturing: @escaping () -> Bool = { false },
         deliveryModeProvider: @escaping () -> ShortcutRelay.DeliveryMode = { .toggle },
         holdDown: @escaping () throws -> Void = {},
         holdUp: @escaping () -> Void = {},
         clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.beginOutput = beginOutput; self.endOutput = endOutput
        self.command = command; self.shortcut = shortcut; self.report = report
        self.allowKeyboardFallbackWhenNotReady = allowKeyboardFallbackWhenNotReady
        self.isTargetAlreadyCapturing = isTargetAlreadyCapturing
        self.deliveryModeProvider = deliveryModeProvider
        self.holdDown = holdDown
        self.holdUp = holdUp
        self.clock = clock
    }
    var phase: VoiceSession.Phase { session.phase }
    @discardableResult func setRemoteGesture(_ gesture: VoiceSession.RemoteGesture) -> Bool {
        session.setRemoteGesture(gesture)
    }
    /// Configure only after the host has established that the physical wake
    /// key exactly matches the input application's single-key shortcut.
    /// Pass-through means the event is allowed through, not proven delivered.
    /// Configure while idle, before enabling the helper's keyboard tap.
    @discardableResult func setKeyboardPassThrough(_ enabled: Bool) -> Bool {
        guard case .idle = session.phase, !keyboardHeld, deferredToggle == nil else { return false }
        keyboardPassThrough = enabled
        return true
    }
    /// Call only after the user has checked that the input application stopped.
    @discardableResult func acknowledgeInputSoftwareStopped() -> Bool {
        guard case .idle = session.phase, !keyboardHeld, deferredToggle == nil else { return false }
        passedThroughWhileUnavailable = false
        needsRecovery = false
        return true
    }
    private var keyboardOrigin: ShortcutRelay.Origin {
        keyboardPassThrough ? .keyboardDelivered : .keyboardConsumed
    }
    func setReady(_ value: Bool) {
        ready = value
        if value {
            if case .idle = session.phase, !passedThroughWhileUnavailable { needsRecovery = false }
        } else {
            if (isUsingLocalFallback && activeID != nil) || (lastSessionWasLocalFallback && deferredToggle != nil) {
                return
            }
            deferredHoldDown = nil
            holdUp()
            cancel()
            if deferredToggle != nil {
                deferredToggle = nil
                needsRecovery = true
                report(L10n.t("唤醒键中断，请检查输入软件状态", "Trigger key interrupted — check your dictation app"))
            }
            keyboardHeld = false
        }
    }
    func press(_ source: VoiceSession.Source) {
        if source == .keyboard { keyboardHeld = true }
        let canUseLocalFallback: Bool
        if case .idle = session.phase {
            canUseLocalFallback = (!ready && source == .keyboard && allowKeyboardFallbackWhenNotReady)
        } else {
            canUseLocalFallback = isUsingLocalFallback
        }
        guard ready || canUseLocalFallback else {
            if source == .keyboard && keyboardPassThrough {
                passedThroughWhileUnavailable = true
                needsRecovery = true
                report(L10n.t("遥控器未就绪，请检查输入软件状态", "Remote not ready — check your dictation app"))
            } else { report(L10n.t("未连接遥控器", "Remote not connected")) }
            return
        }
        guard deferredToggle == nil else { report(L10n.t("等待释放唤醒键。", "Release trigger key to continue.")) ; return }
        guard !needsRecovery else { report(L10n.t("输入软件状态未确认", "Dictation app state unconfirmed")) ; return }
        let now = clock()
        if source == .remote {
            lastRemotePressUptime = now
        }
        let origin: ShortcutRelay.Origin
        if case .idle = session.phase {
            relay.deliveryMode = deliveryModeProvider()
            isUsingLocalFallback = !ready
            lastSessionWasLocalFallback = isUsingLocalFallback
            if source == .keyboard {
                origin = keyboardOrigin
            } else if isTargetAlreadyCapturing() {
                origin = .keyboardDelivered
            } else {
                origin = .remote
            }
        } else {
            origin = source == .keyboard ? keyboardOrigin : .remote
        }
        apply(relay.handle(session.press(source, at: now),
                           origin: origin))
    }
    func release(_ source: VoiceSession.Source) {
        release(source, at: clock())
    }
    func releaseShortTap(_ source: VoiceSession.Source) {
        let timestamp = (source == .remote) ? lastRemotePressUptime : clock()
        release(source, at: timestamp)
    }
    private func release(_ source: VoiceSession.Source, at time: TimeInterval) {
        if source == .keyboard { keyboardHeld = false }
        apply(relay.handle(session.release(source, at: time),
                           origin: source == .keyboard ? keyboardOrigin : .remote))
        if source == .keyboard {
            if let id = deferredToggle {
                deferredToggle = nil
                lastSessionWasLocalFallback = false
                apply([.sendToggle(id)])
            }
            if let id = deferredHoldDown {
                deferredHoldDown = nil
                apply([.holdDown(id)])
            }
            if case .recording(let id) = session.phase, activeID == id {
                let actions = relay.audioReady(id)
                apply(actions)
                if case .recording(id) = session.phase, !needsRecovery {
                    report(L10n.t("收音中", "Recording"))
                }
            }
        }
    }
    /// The helper emits an interrupted key-up when the event tap times out or
    /// restarts. It is NOT a physical release: never flush a deferred toggle.
    func keyboardInterrupted() {
        guard keyboardHeld else { return }
        keyboardHeld = false
        deferredToggle = nil
        deferredHoldDown = nil
        holdUp()
        if let id = activeID { apply(relay.failed(id)) }
        apply(relay.handle(session.cancel(), origin: .remote))
        passedThroughWhileUnavailable = true
        needsRecovery = true
        report(L10n.t("唤醒键中断，请检查输入软件状态", "Trigger key interrupted — check your dictation app"))
    }
    func audioStarted() {
        guard case .starting(let id) = session.phase, activeID == id else { return }
        timeoutWork?.cancel(); timeoutWork = nil
        _ = session.didStart(id)
        if !keyboardHeld { apply(relay.audioReady(id)) }
        guard session.phase == .recording(id), !needsRecovery else { return }
        report(keyboardHeld ? L10n.t("等待释放唤醒键", "Release trigger key") : L10n.t("收音中", "Recording"))
    }
    func cancel() { apply(relay.handle(session.cancel(), origin: .remote)) }
    func cancelWithoutSubmitting() {
        guard let id = activeID else { report(L10n.t("未在收音", "Not recording")); return }
        deferredHoldDown = nil
        apply(relay.cancelAndRelease(id))
        apply(relay.handle(session.cancel(), origin: .remote))
        passedThroughWhileUnavailable = false
        needsRecovery = false
        report(L10n.t("已取消收音", "Recording cancelled"))
    }
    func audioFailed(_ message: String) {
        deferredHoldDown = nil
        if let id = activeID {
            let hadDeferredToggle = (deferredToggle != nil)
            deferredToggle = nil
            if keyboardPassThrough {
                apply(relay.failed(id))
            } else if hadDeferredToggle {
                apply(relay.cancelAndRelease(id))
            } else if case .starting = session.phase {
                apply(relay.cancelAndRelease(id))
            }
        }
        holdUp()
        cancel()
        report(message)
    }

    private func apply(_ actions: [ShortcutRelay.Action]) {
        for action in actions {
            switch action {
            case .capture(.begin(let id)):
                do {
                    activeID = id
                    if isUsingLocalFallback {
                        try? command(["type": "set_escape_cancel", "enabled": true])
                        try beginOutput(id)
                        audioStarted()
                    } else {
                        try command(["type": "ensure_capture"])
                        try command(["type": "set_escape_cancel", "enabled": true])
                        // Authorize the helper's short START_SEARCH/AUDIO_START probe
                        // before opening CoreAudio. AudioDeviceStart can block long
                        // enough for the helper's probe deadline to expire.
                        try beginOutput(id)
                        report(L10n.t("正在启动收音…", "Starting recording…"))
                        let timeout = DispatchWorkItem { [weak self] in
                            guard let self, self.phase == .starting(id) else { return }
                            self.audioFailed(L10n.t("收音启动超时", "Recording start timed out"))
                        }
                        timeoutWork = timeout
                        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: timeout)
                    }
                } catch {
                    activeID = id
                    // The helper may already have been authorized; cancel both
                    // sides before reporting the failed start.
                    if keyboardPassThrough {
                        apply(relay.failed(id))
                    } else {
                        relay.cancelled(id)
                    }
                    apply(relay.handle(session.cancel(), origin: .remote))
                    report(error.localizedDescription)
                }
            case .capture(.end(let id)):
                guard activeID == id else { continue }
                deferredHoldDown = nil
                let wasLocalFallback = isUsingLocalFallback
                isUsingLocalFallback = false
                timeoutWork?.cancel(); timeoutWork = nil
                if !wasLocalFallback {
                    try? command(["type": "stop_capture"])
                }
                try? command(["type": "set_escape_cancel", "enabled": false])
                let releaseError = endOutput(id)
                activeID = nil
                session.didStop(id)
                holdUp()
                if let releaseError {
                    needsRecovery = true
                    report(L10n.f("音频设备释放失败：%@", "Failed to release audio device: %@", releaseError))
                } else { report(L10n.t("收音已结束。", "Recording finished.")) }
            case .sendToggle(let id):
                if keyboardHeld { deferredToggle = id; break }
                // End toggles are generated after capture teardown; starts only
                // after audioStarted and, for keyboard, physical key release.
                do { try shortcut() }
                catch {
                    apply(relay.failed(id))
                    if activeID == id { apply(relay.handle(session.cancel(), origin: .remote)) }
                    report(L10n.f("快捷键发送失败：%@", "Failed to send shortcut: %@", error.localizedDescription))
                }
            case .holdDown(let id):
                if keyboardHeld { deferredHoldDown = id; break }
                do { try holdDown() }
                catch {
                    holdUp()
                    apply(relay.failed(id))
                    if activeID == id { apply(relay.handle(session.cancel(), origin: .remote)) }
                    report(L10n.f("快捷键发送失败：%@", "Failed to send shortcut: %@", error.localizedDescription))
                }
            case .holdUp:
                deferredHoldDown = nil
                holdUp()
            case .synchronizationUncertain:
                needsRecovery = true
                report(L10n.t("输入软件状态未知，重连后再试", "Dictation app state unknown — reconnect and try again"))
            }
        }
    }
}
