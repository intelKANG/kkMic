import AppKit
import Combine
import CoreAudio
import Foundation
import RemoteAudio
import ServiceManagement
import SnapNote
import SwiftUI
import VoiceSessions

enum LegacyPreferencesMigrator {
    static let legacySuiteName = "local.kkvoice.app"
    static let migrationDoneKey = "didMigrateFromLegacyPreferences.v1"

    static let keysToMigrate: [String] = [
        "remoteButtonMappings.v1",
        "keyboardWakeKey",
        "inputShortcutKey",
        "remoteHybridGesture",
        "quickNoteProvider",
        "snapNoteNewShortcut",
        "snapNoteTagName",
        "snapNoteMCPEndpoint",
        "snapNoteMCPPort",
        "appAppearanceMode",
        "showMenuBarIcon",
        "playRecordingSounds",
        "recordingSoundTheme",
        "hasEverConnectedRemote",
        "hasSeenIMEOnboardingGuide",
        KKInputDeviceCatalog.userDefaultsKey,
        AppUpdater.autoCheckKey,
        AppUpdater.autoInstallKey
    ]

    @discardableResult
    static func migrateIfNeeded(
        fromSuiteName legacySuite: String = legacySuiteName,
        to destination: UserDefaults = .standard
    ) -> Bool {
        // Already running under the legacy bundle ID -> UserDefaults.standard reads settings directly.
        if destination === UserDefaults.standard,
           Bundle.main.bundleIdentifier == legacySuite {
            return false
        }
        guard !destination.bool(forKey: migrationDoneKey) else {
            return false
        }
        defer {
            destination.set(true, forKey: migrationDoneKey)
        }
        let legacyDomain = UserDefaults(suiteName: legacySuite)?.persistentDomain(forName: legacySuite)
            ?? destination.persistentDomain(forName: legacySuite)
        guard let legacyDomain, !legacyDomain.isEmpty else {
            return false
        }
        var copiedAny = false
        for key in keysToMigrate {
            guard destination.object(forKey: key) == nil,
                  let value = legacyDomain[key] else {
                continue
            }
            destination.set(value, forKey: key)
            copiedAny = true
        }
        return copiedAny
    }
}

enum AppAppearanceMode: String, CaseIterable, Identifiable {
    case light
    case dark
    case system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .light: return "浅色"
        case .dark: return "深色"
        case .system: return "跟随系统"
        }
    }

    var systemImage: String {
        switch self {
        case .light: return "sun.max.fill"
        case .dark: return "moon.fill"
        case .system: return "circle.lefthalf.filled"
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        case .system: return nil
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .light: return .light
        case .dark: return .dark
        case .system: return nil
        }
    }
}

enum QuickNoteProvider: String, CaseIterable, Identifiable {
    case appleNotes
    case snapNote

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appleNotes: return "Apple 备忘录"
        case .snapNote: return "闪念笔记"
        }
    }

    var systemImage: String {
        switch self {
        case .appleNotes: return "note.text"
        case .snapNote: return "bolt.horizontal.circle"
        }
    }
}

enum SidebarTab: String, CaseIterable, Identifiable {
    case connection
    case mappings
    case snapNote
    case general
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .connection: return "连接"
        case .mappings: return "按键"
        case .snapNote: return "快速笔记"
        case .general: return "通用"
        case .about: return "关于"
        }
    }

    var systemImage: String {
        switch self {
        case .connection: return "link"
        case .mappings: return "keyboard"
        case .snapNote: return "note.text"
        case .general: return "gearshape"
        case .about: return "info.circle"
        }
    }
}

typealias SidebarPage = SidebarTab

enum ConnectionPhase: Equatable {
    case disconnected
    case connecting
    case standby
    case keysConnected
    case voiceReady
    case recording
    case error(String)
    case permissionRequired(String)

    var tone: StatusTone {
        switch self {
        case .disconnected:
            return .disconnected
        case .connecting, .keysConnected:
            return .connecting
        case .standby, .voiceReady:
            return .connected
        case .recording:
            return .recording
        case .permissionRequired:
            return .warning
        case .error:
            return .error
        }
    }

    var badgeTitle: String {
        switch self {
        case .disconnected:
            return "未连接"
        case .connecting:
            return "等待连接"
        case .standby:
            return "备用麦克风就绪"
        case .keysConnected:
            return "正在连接语音"
        case .voiceReady:
            return "已连接"
        case .recording:
            return "收音中"
        case .permissionRequired:
            return "需要权限"
        case .error:
            return "连接异常"
        }
    }

    var headlineTitle: String {
        switch self {
        case .disconnected:
            return "未连接"
        case .connecting:
            return "等待遥控器连接…"
        case .standby:
            return "遥控器离线"
        case .keysConnected:
            return "正在连接语音通道…"
        case .voiceReady:
            return "已连接"
        case .recording:
            return "收音中"
        case .permissionRequired:
            return "需要权限"
        case .error:
            return "连接异常"
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var selectedTab: SidebarTab = .connection
    @Published var connectionPhase: ConnectionPhase = .disconnected
    @Published var statusText: String = "未连接"
    @Published var keyboardStatusText: String = "未连接"
    @Published var keyboardState: KeyboardListenerStatus.State = .stopped

    @Published var isSessionActive: Bool = false
    @Published var hidConnected: Bool = false
    @Published var voiceChannelReady: Bool = false
    @Published var isRemoteInStandby: Bool = false
    @Published var hasEverConnectedRemote: Bool = false
    @Published var showManualPairingGuide: Bool = false
    @Published var showIMEOnboardingGuide: Bool = false
    @Published var isRecording: Bool = false
    @Published var recordingFrames: Int = 0
    @Published var requiredPermission: String? = nil
    @Published var lastPressedButtonID: String? = nil
    @Published var remoteBatteryLevel: Int? = nil

    var isRemoteBatteryLow: Bool {
        guard let level = remoteBatteryLevel else { return false }
        return level <= 15
    }

    var remoteBatterySymbol: String {
        guard let level = remoteBatteryLevel else { return "battery.0" }
        switch level {
        case 85...100: return "battery.100"
        case 60..<85: return "battery.75"
        case 35..<60: return "battery.50"
        case 15..<35: return "battery.25"
        default: return "battery.0"
        }
    }

    @Published var availableDevices: [KKAudioOutputDevice] = []
    @Published var selectedDeviceIndex: Int = 0
    @Published var deviceLoadFailed: Bool = false
    @Published var isDriverInstalling: Bool = false
    @Published var driverInstallMessage: String? = nil
    @Published var driverInstallError: String? = nil

    @Published var availableMacMics: [KKAudioInputDevice] = []
    @Published var selectedMacMicUID: String = ""
    @Published var currentAudioSource: AudioSource? = nil

    @Published var wakeSelectionIndex: Int = KeyboardSettings.followInputSelectionIndex
    @Published var isWakeFollowingInput: Bool = true
    @Published var inputSelectionIndex: Int = 0
    @Published var voiceModeIndex: Int = 0
    @Published var customWakeTitle: String = "自定义…"
    @Published var customInputTitle: String = "自定义…"

    @Published var launchAtLogin: Bool = false
    @Published var loginItemRequiresApproval: Bool = false
    @Published var appearanceMode: AppAppearanceMode = .system
    @Published var showMenuBarIcon: Bool = true
    @Published var playRecordingSounds: Bool = true
    @Published var recordingSoundTheme: RecordingSoundTheme = .crisp

    @Published var mappings: ButtonMappings
    @Published var quickNoteProvider: QuickNoteProvider = .appleNotes
    @Published var snapNoteShortcut: String? = nil
    @Published var snapNoteTagName: String = SnapNoteCoordinator.defaultTagName
    @Published var snapNoteMCPEndpoint: String = AppModel.defaultSnapNoteEndpoint
    @Published var snapNoteMCPPort: String = String(AppModel.defaultSnapNotePort)
    @Published var hasSnapNoteToken: Bool = false
    @Published var isSnapNoteBusy: Bool = false

    let updater: AppUpdater
    private var updaterCancellable: AnyCancellable?
    private var appActiveCancellable: AnyCancellable?
    private var driverRecoveryTask: Task<Void, Never>?
    private var pendingAutoConnectAfterDriverInstall: Bool = false
    private var audioDeviceRefreshTask: Task<Void, Never>?
    private nonisolated(unsafe) var audioDeviceListenerBlock: AudioObjectPropertyListenerBlock?
    private nonisolated(unsafe) var audioDeviceListenerInstalled: Bool = false

    @Published var unsavedPage: SidebarTab? = nil
    private var unsavedSaveHandler: (() -> Bool)? = nil
    private var unsavedDiscardHandler: (() -> Void)? = nil

    var onAppearanceChanged: ((NSAppearance?) -> Void)?
    var onMenuBarIconPreferenceChanged: ((Bool) -> Void)?

    static var currentWindowAppearance: NSAppearance? {
        let mode = UserDefaults.standard.string(forKey: "appAppearanceMode")
            .flatMap(AppAppearanceMode.init(rawValue:)) ?? .system
        return mode.nsAppearance
    }

    private let bridge = RemoteBridge()
    private let snapTokenStore = SnapNoteTokenStore()
    private var snapAdapter: SnapNoteHelperActionAdapter?
    private var snapTask: Task<Void, Never>? {
        didSet { isSnapNoteBusy = (snapTask != nil) }
    }
    static let defaultSnapNoteEndpoint = "http://127.0.0.1:31090/snapnote/data-source/mcp"
    static let defaultSnapNotePort = 31090
    static let snapNoteWebsiteURL = "https://www.xingtext.com/zh/snapnote/"

    let quickNoteProviderKey = "quickNoteProvider"
    let snapShortcutKey = "snapNoteNewShortcut"
    let snapTagKey = "snapNoteTagName"
    let snapNoteMCPEndpointKey = "snapNoteMCPEndpoint"
    let snapNoteMCPPortKey = "snapNoteMCPPort"
    let showMenuBarIconKey = "showMenuBarIcon"
    let playRecordingSoundsKey = "playRecordingSounds"
    let recordingSoundThemeKey = "recordingSoundTheme"
    private var suppressNextStopSound = false
    let hasEverConnectedRemoteKey = "hasEverConnectedRemote"
    let hasSeenIMEOnboardingGuideKey = "hasSeenIMEOnboardingGuide"
    private let mappingStore = ButtonMappingStore()
    private lazy var buttonDispatcher = ButtonActionDispatcher(
        mappings: mappings,
        send: { [weak self] message in
            guard let self else { throw NSError(domain: "kkMic", code: 21) }
            try self.sendHelperCommand(message)
            if message["type"] as? String == "post_key",
               message["target"] as? String == "escape" {
                if self.pendingColdStartVoiceWake && !self.isVoiceActive() {
                    self.cancelColdStartVoiceWake(disableEscapeCancel: true)
                    self.statusText = "已取消收音"
                    self.syncVoicePhase()
                } else if self.isVoiceActive() {
                    self.cancelColdStartVoiceWake(disableEscapeCancel: true)
                    self.voice.cancelWithoutSubmitting()
                    self.syncVoicePhase()
                    self.scheduleCancelVerificationIfNeeded()
                }
            }
        },
        cancelVoice: { [weak self] in self?.cancelVoiceFromRemote() },
        status: { [weak self] text in self?.statusText = text }
    )
    private let audioRouter: AudioSourceRouter
    private let customCommandSender: (([String: Any]) throws -> Void)?
    private let customShortcutSender: (() throws -> Void)?
    private let customTargetCapturingCheck: (() -> Bool)?
    private(set) var pendingColdStartVoiceWake = false
    private var coldStartVoiceButtonHeld = false
    private var coldStartWakeTimeoutWork: DispatchWorkItem?
    private var coldStartAutoTriggeredAt: TimeInterval?
    private var ignoringColdStartEchoRelease = false
    private let coldStartWakeTimeout: TimeInterval
    private var inputAppWatchdog: Timer?
    private var inputAppObservedActive = false
    private var inputAppInactiveSamples = 0
    private let keyboardSettings = KeyboardSettings()
    private var keyboardStatus = KeyboardListenerStatus()
    private var selectedDeviceUID: String?
    private var chosenInputShortcut = ShortcutDefinition(keyName: "Fn")!.systemShortcut

    var voicePhase: VoiceSession.Phase { voice.phase }
    var voiceNeedsRecovery: Bool { voice.needsRecovery }

    private lazy var voice: VoiceCoordinator = VoiceCoordinator(
        beginOutput: { [weak self] session in
            guard let self, let uid = self.selectedDeviceUID else {
                throw NSError(domain: "kkMic", code: 10, userInfo: [NSLocalizedDescriptionKey: "未选择虚拟麦克风"])
            }
            do {
                let source = try self.audioRouter.beginSession(
                    session: session,
                    virtualDeviceUID: uid,
                    remoteReady: self.voiceChannelReady
                )
                self.currentAudioSource = source
                if case .mac = source {
                    if self.requiredPermission == "microphone" {
                        self.requiredPermission = nil
                    }
                    self.startInputAppWatchdog()
                }
            } catch let error as MacMicrophoneError {
                if error == .permissionDenied {
                    self.requiredPermission = "microphone"
                }
                throw error
            }
        },
        endOutput: { [weak self] session in
            guard let self else { return nil }
            self.stopInputAppWatchdog()
            self.currentAudioSource = nil
            return self.audioRouter.endSession(session: session)
        },
        command: { [weak self] message in
            guard let self else { throw NSError(domain: "kkMic", code: 11) }
            try self.sendHelperCommand(message)
        },
        shortcut: { [weak self] in
            guard let self else { throw NSError(domain: "kkMic", code: 12) }
            try self.sendInputShortcut()
        },
        report: { [weak self] text in
            guard let self else { return }
            self.statusText = text
            self.syncVoicePhase()
        },
        allowKeyboardFallbackWhenNotReady: true,
        isTargetAlreadyCapturing: { [weak self] in
            guard let self else { return false }
            return self.isTargetInputAppCapturing() == true
        }
    )

    var canConnect: Bool { !isSessionActive && isVirtualMicAvailable && !isDriverInstalling }
    var canDisconnect: Bool { isSessionActive }
    var canCaptureShortcut: Bool { !isRecording }
    var isControlsLocked: Bool { isRecording }
    var isVirtualMicAvailable: Bool {
        availableDevices.contains(where: { $0.uid == DriverInstaller.deviceUID })
    }
    var isRemoteConnected: Bool {
        voiceChannelReady && hidConnected
    }
    var shouldShowPairingGuide: Bool {
        if showManualPairingGuide {
            return true
        }
        return !hasEverConnectedRemote && !isRemoteConnected
    }

    var isWakeTriggerEnabled: Bool {
        keyboardSettings.wakeDefinition() != nil
    }

    var isWakeFollowUnsupported: Bool {
        isWakeFollowingInput && keyboardSettings.wakeDefinition() == nil
    }

    var inputShortcutDisplayName: String {
        let def = keyboardSettings.inputDefinition()
        if def.modifiers.isEmpty,
           let choice = InputShortcut.choices.first(where: { $0.helperKey == def.keyName }) {
            return choice.name
        }
        return def.displayString
    }

    var wakeKeyTitles: [String] {
        ["跟随语音软件快捷键", "不启用"] + InputShortcut.choices.map(\.name) + [customWakeTitle]
    }

    var inputKeyTitles: [String] {
        InputShortcut.choices.map(\.name) + [customInputTitle]
    }

    static let voiceModeTitles = [
        "按一次开始，再按一次结束",
        "短按切换，长按松开结束"
    ]

    init(
        autoRefreshDevices: Bool = true,
        updater: AppUpdater? = nil,
        audioOutput: RemoteAudioOutput? = nil,
        audioRouter customAudioRouter: AudioSourceRouter? = nil,
        commandSender: (([String: Any]) throws -> Void)? = nil,
        shortcutSender: (() throws -> Void)? = nil,
        targetCapturingCheck: (() -> Bool)? = nil,
        coldStartWakeTimeout: TimeInterval = 3.5
    ) {
        let resolvedUpdater = updater ?? AppUpdater.shared
        self.updater = resolvedUpdater
        self.customCommandSender = commandSender
        self.customShortcutSender = shortcutSender
        self.customTargetCapturingCheck = targetCapturingCheck
        self.coldStartWakeTimeout = coldStartWakeTimeout
        if let customAudioRouter {
            self.audioRouter = customAudioRouter
        } else if let audioOutput {
            self.audioRouter = AudioSourceRouter(output: audioOutput, autoRefreshDevices: false)
        } else {
            let coreOutput = KKCoreAudioOutput()
            self.audioRouter = AudioSourceRouter(output: coreOutput, autoRefreshDevices: false)
        }
        let initialMappings = mappingStore.load()
        self.mappings = initialMappings
        self.voiceModeIndex = 1
        keyboardSettings.migrateSameKeyWakeToFollowIfNeeded()
        self.isWakeFollowingInput = keyboardSettings.isWakeFollowingInput
        self.wakeSelectionIndex = keyboardSettings.wakeSelection(choices: InputShortcut.choices)
        self.inputSelectionIndex = keyboardSettings.inputSelection(choices: InputShortcut.choices)
        self.chosenInputShortcut = keyboardSettings.inputDefinition().systemShortcut
        _ = self.voice.setRemoteGesture(.hybrid)
        if keyboardSettings.wakeDefinition() == nil {
            self.keyboardState = .disabled
            self.keyboardStatusText = "未启用"
        } else {
            self.keyboardState = .stopped
            self.keyboardStatusText = "未连接"
        }
        let storedProvider = UserDefaults.standard.string(forKey: quickNoteProviderKey)
            .flatMap(QuickNoteProvider.init(rawValue:)) ?? .appleNotes
        self.quickNoteProvider = storedProvider
        self.snapNoteShortcut = UserDefaults.standard.string(forKey: snapShortcutKey)
        if let storedTag = UserDefaults.standard.string(forKey: snapTagKey),
           SnapNoteCoordinator.validTagName(storedTag) {
            self.snapNoteTagName = storedTag.trimmingCharacters(in: .whitespaces)
        } else {
            self.snapNoteTagName = SnapNoteCoordinator.defaultTagName
        }
        let storedPort = UserDefaults.standard.integer(forKey: snapNoteMCPPortKey)
        let fallbackPort = (1...65535).contains(storedPort) ? storedPort : Self.defaultSnapNotePort
        if let storedEndpoint = UserDefaults.standard.string(forKey: snapNoteMCPEndpointKey),
           let normalized = Self.normalizeMCPEndpoint(storedEndpoint, fallbackPort: fallbackPort) {
            self.snapNoteMCPEndpoint = normalized.endpoint
            self.snapNoteMCPPort = String(normalized.port)
        } else if (1...65535).contains(storedPort),
                  let withPort = Self.applyingPort(String(storedPort), to: Self.defaultSnapNoteEndpoint) {
            self.snapNoteMCPEndpoint = withPort
            self.snapNoteMCPPort = String(storedPort)
        } else {
            self.snapNoteMCPEndpoint = Self.defaultSnapNoteEndpoint
            self.snapNoteMCPPort = String(Self.defaultSnapNotePort)
        }
        self.hasSnapNoteToken = snapTokenStore.exists()

        let storedAppearance = UserDefaults.standard.string(forKey: "appAppearanceMode")
            .flatMap(AppAppearanceMode.init(rawValue:)) ?? .system
        self.appearanceMode = storedAppearance

        if UserDefaults.standard.object(forKey: showMenuBarIconKey) == nil {
            self.showMenuBarIcon = true
        } else {
            self.showMenuBarIcon = UserDefaults.standard.bool(forKey: showMenuBarIconKey)
        }
        if UserDefaults.standard.object(forKey: playRecordingSoundsKey) == nil {
            self.playRecordingSounds = true
        } else {
            self.playRecordingSounds = UserDefaults.standard.bool(forKey: playRecordingSoundsKey)
        }
        self.recordingSoundTheme = UserDefaults.standard.string(forKey: recordingSoundThemeKey)
            .flatMap(RecordingSoundTheme.init(rawValue:)) ?? .crisp
        self.hasEverConnectedRemote = UserDefaults.standard.bool(forKey: hasEverConnectedRemoteKey)

        let serviceStatus = SMAppService.mainApp.status
        self.launchAtLogin = (serviceStatus == .enabled)
        self.loginItemRequiresApproval = (serviceStatus == .requiresApproval)

        bridge.onStatus = { [weak self] text in
            self?.statusText = text
        }
        bridge.onMessage = { [weak self] message in
            self?.handleHelperMessage(message)
        }
        buttonDispatcher.createSnapNote = { [weak self] in
            self?.createSnapNote()
        }
        self.selectedMacMicUID = audioRouter.selectedMacMicUID
        audioRouter.onPermissionDenied = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.requiredPermission = "microphone"
                self.currentAudioSource = nil
                self.voice.audioFailed("需要麦克风权限")
                self.connectionPhase = .permissionRequired("microphone")
            }
        }

        self.updaterCancellable = resolvedUpdater.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        self.appActiveCancellable = NotificationCenter.default
            .publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refreshPermissionStateOnAppActive()
                }
            }
        resolvedUpdater.canPresentOrAutoInstall = { [weak self] in
            guard let self else { return true }
            return !self.isRecording
        }

        updateCustomShortcutTitles()
        if autoRefreshDevices {
            refreshDevices()
            installAudioDevicesListener()
        }
    }

    deinit {
        if audioDeviceListenerInstalled, let block = audioDeviceListenerBlock {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDevices,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                DispatchQueue.main,
                block
            )
        }
    }

    private func installAudioDevicesListener() {
        guard !audioDeviceListenerInstalled else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.scheduleDebouncedDeviceRefresh()
            }
        }
        let status = AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            DispatchQueue.main,
            block
        )
        if status == noErr {
            audioDeviceListenerBlock = block
            audioDeviceListenerInstalled = true
        }
    }

    private func scheduleDebouncedDeviceRefresh() {
        audioDeviceRefreshTask?.cancel()
        audioDeviceRefreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, let self, !self.isDriverInstalling else { return }
            self.refreshDevices()
        }
    }

    // MARK: - Unsaved Changes Guard

    func registerUnsavedChanges(
        for page: SidebarTab,
        hasChanges: Bool,
        onSave: @escaping () -> Bool,
        onDiscard: @escaping () -> Void
    ) {
        if hasChanges {
            unsavedPage = page
            unsavedSaveHandler = onSave
            unsavedDiscardHandler = onDiscard
        } else if unsavedPage == page {
            unsavedPage = nil
            unsavedSaveHandler = nil
            unsavedDiscardHandler = nil
        }
    }

    func clearUnsavedChanges(for page: SidebarTab) {
        if unsavedPage == page {
            unsavedPage = nil
            unsavedSaveHandler = nil
            unsavedDiscardHandler = nil
        }
    }

    func confirmDiscardOrSaveIfNeeded() -> Bool {
        guard unsavedPage != nil else { return true }
        let alert = NSAlert()
        alert.messageText = "有未保存的修改"
        alert.informativeText = "是否在离开当前页面前保存修改？"
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "不保存")
        alert.addButton(withTitle: "取消")
        alert.window.appearance = Self.currentWindowAppearance

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            let ok = unsavedSaveHandler?() ?? true
            if ok {
                unsavedPage = nil
                unsavedSaveHandler = nil
                unsavedDiscardHandler = nil
            }
            return ok
        case .alertSecondButtonReturn:
            unsavedDiscardHandler?()
            unsavedPage = nil
            unsavedSaveHandler = nil
            unsavedDiscardHandler = nil
            return true
        default:
            return false
        }
    }

    func requestSelectTab(_ tab: SidebarTab) {
        guard tab != selectedTab else { return }
        guard confirmDiscardOrSaveIfNeeded() else { return }
        selectedTab = tab
    }

    // MARK: - Devices & Shortcuts

    func refreshDevices() {
        do {
            // Restrict UI to known loopback devices, never speakers or the Mac mic.
            availableDevices = try KKAudioOutputDevices.list().filter {
                $0.uid == DriverInstaller.deviceUID
                    || $0.uid == "KKvoiceMi2ch_UID"
                    || $0.uid == "MiRemoteV2ch_UID"
                    || $0.uid == "vRemoteDr2ch_UID"
                    || $0.name.localizedCaseInsensitiveContains("BlackHole")
            }
            deviceLoadFailed = false
            if let index = availableDevices.firstIndex(where: { $0.uid == DriverInstaller.deviceUID }) {
                selectedDeviceIndex = index
            } else if let index = availableDevices.firstIndex(where: { $0.uid == "KKvoiceMi2ch_UID" }) {
                selectedDeviceIndex = index
            } else if let index = availableDevices.firstIndex(where: { $0.uid == "MiRemoteV2ch_UID" }) {
                selectedDeviceIndex = index
            } else if let index = availableDevices.firstIndex(where: { $0.uid == "vRemoteDr2ch_UID" }) {
                selectedDeviceIndex = index
            } else {
                selectedDeviceIndex = 0
            }
            selectedDeviceUID = availableDevices.indices.contains(selectedDeviceIndex)
                ? availableDevices[selectedDeviceIndex].uid
                : nil
        } catch {
            availableDevices = []
            selectedDeviceIndex = 0
            selectedDeviceUID = nil
            deviceLoadFailed = true
            statusText = "读取音频设备失败：\(error)"
        }
        refreshMacMics()
        reconcileDriverStatusAfterDeviceRefresh()
    }

    func reconcileDriverStatusAfterDeviceRefresh() {
        if isVirtualMicAvailable {
            driverRecoveryTask?.cancel()
            driverRecoveryTask = nil
            driverInstallError = nil
            let wasWaitingAutoConnect = pendingAutoConnectAfterDriverInstall
            pendingAutoConnectAfterDriverInstall = false

            if let msg = driverInstallMessage,
               msg.contains("正在等待") || msg.contains("已卸载") {
                driverInstallMessage = wasWaitingAutoConnect ? "kkMic 驱动已就绪" : nil
            }
            if !isSessionActive,
               statusText == "需要安装 kkMic"
                || statusText == "需要安装 kkMic 虚拟麦克风驱动"
                || statusText == "正在等待虚拟麦克风就绪…" {
                statusText = wasWaitingAutoConnect ? "kkMic 驱动已就绪" : "未连接"
            }
            if wasWaitingAutoConnect && canConnect {
                connect()
            }
        } else if !isDriverInstalling {
            if let msg = driverInstallMessage,
               msg == "kkMic 已就绪" || msg == "kkMic 驱动已就绪" {
                driverInstallMessage = nil
            }
            if statusText == "kkMic 已安装" || statusText == "kkMic 驱动已就绪" {
                statusText = "需要安装 kkMic 虚拟麦克风驱动"
            }
        }
    }

    private func startDriverRecoveryPolling() {
        driverRecoveryTask?.cancel()
        driverRecoveryTask = Task { @MainActor [weak self] in
            for _ in 0..<30 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled, let self else { return }
                if self.isDriverInstalling {
                    return
                }
                self.refreshDevices()
                if self.isVirtualMicAvailable {
                    return
                }
            }
            guard !Task.isCancelled, let self, !self.isVirtualMicAvailable else { return }
            self.driverRecoveryTask = nil
            self.pendingAutoConnectAfterDriverInstall = false
            self.driverInstallMessage = "驱动文件已写入，但系统音频服务尚未加载完成，请点击「刷新」或重启电脑"
            self.statusText = "等待系统加载虚拟麦克风"
        }
    }

    func selectVirtualDevice(at index: Int) {
        guard availableDevices.indices.contains(index) else { return }
        selectedDeviceIndex = index
        selectedDeviceUID = availableDevices[index].uid
    }

    func refreshMacMics() {
        audioRouter.refreshMacMics()
        availableMacMics = audioRouter.availableMacMics
        selectedMacMicUID = audioRouter.selectedMacMicUID
    }

    func selectSystemDefaultMacMic() {
        audioRouter.selectSystemDefaultMacMic()
        selectedMacMicUID = audioRouter.selectedMacMicUID
    }

    func selectMacMic(uid: String) {
        audioRouter.selectMacMic(uid: uid)
        selectedMacMicUID = audioRouter.selectedMacMicUID
    }

    var selectedMacMicTitle: String {
        audioRouter.selectedMacMicTitle
    }

    var activeOrStandbySource: AudioSource {
        if let currentAudioSource {
            return currentAudioSource
        }
        return audioRouter.activeOrStandbySource(remoteReady: voiceChannelReady)
    }

    func installDriver(reinstall: Bool = false, autoConnectAfterInstall: Bool = true) {
        guard !isDriverInstalling else { return }
        guard !isRecording else {
            statusText = "收音中，无法安装驱动"
            return
        }
        driverRecoveryTask?.cancel()
        driverRecoveryTask = nil
        pendingAutoConnectAfterDriverInstall = false
        isDriverInstalling = true
        driverInstallError = nil
        driverInstallMessage = reinstall ? "正在重新安装 kkMic…" : "正在安装 kkMic…"
        statusText = driverInstallMessage ?? "正在安装驱动…"

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await DriverInstaller.install()
                self.isDriverInstalling = false
                self.refreshDevices()
                if self.isVirtualMicAvailable {
                    self.driverInstallError = nil
                    self.driverInstallMessage = "kkMic 驱动已就绪"
                    self.statusText = "kkMic 驱动已就绪"
                    if autoConnectAfterInstall && self.canConnect {
                        self.connect()
                    }
                } else {
                    self.driverInstallError = nil
                    self.driverInstallMessage = "驱动文件已写入，正在等待系统音频服务恢复…"
                    self.statusText = "正在等待虚拟麦克风就绪…"
                    self.pendingAutoConnectAfterDriverInstall = autoConnectAfterInstall
                    self.startDriverRecoveryPolling()
                }
            } catch {
                self.isDriverInstalling = false
                self.driverInstallMessage = nil
                self.pendingAutoConnectAfterDriverInstall = false
                let message = error.localizedDescription
                self.driverInstallError = message
                self.statusText = message
            }
        }
    }

    func promptUninstallDialog() {
        guard !isDriverInstalling else { return }
        guard !isRecording else {
            statusText = "收音中，无法卸载"
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "卸载 kkMic 驱动或应用"
        alert.informativeText = "卸载后请在语音输入软件（豆包 / Vokie 等）中将麦克风改回「系统默认」，以免语音软件录不到声音。"
        alert.addButton(withTitle: "仅卸载驱动")
        alert.addButton(withTitle: "彻底卸载 kkMic")
        alert.addButton(withTitle: "取消")
        if alert.buttons.indices.contains(1) {
            alert.buttons[1].hasDestructiveAction = true
        }
        alert.window.appearance = Self.currentWindowAppearance

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            uninstallDriverOnly()
        case .alertSecondButtonReturn:
            uninstallAppCompletely()
        default:
            break
        }
    }

    func uninstallDriverOnly() {
        guard !isDriverInstalling else { return }
        guard !isRecording else {
            statusText = "收音中，无法卸载驱动"
            return
        }
        if isSessionActive {
            disconnect()
        }
        driverRecoveryTask?.cancel()
        driverRecoveryTask = nil
        pendingAutoConnectAfterDriverInstall = false
        isDriverInstalling = true
        driverInstallError = nil
        driverInstallMessage = "正在卸载 kkMic…"
        statusText = "正在卸载 kkMic…"

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await DriverInstaller.uninstall()
                self.refreshDevices()
                self.isDriverInstalling = false
                self.driverInstallError = nil
                self.driverInstallMessage = "已卸载驱动（请将语音软件麦克风改回系统默认）"
                self.statusText = "已卸载 kkMic"
            } catch {
                self.isDriverInstalling = false
                self.driverInstallMessage = nil
                let message = error.localizedDescription
                self.driverInstallError = message
                self.statusText = message
            }
        }
    }

    func uninstallAppCompletely() {
        guard !isDriverInstalling else { return }
        guard !isRecording else {
            statusText = "收音中，无法卸载"
            return
        }
        if isSessionActive {
            disconnect()
        }
        driverRecoveryTask?.cancel()
        driverRecoveryTask = nil
        pendingAutoConnectAfterDriverInstall = false
        isDriverInstalling = true
        driverInstallError = nil
        driverInstallMessage = "正在彻底卸载 kkMic…"
        statusText = "正在彻底卸载 kkMic…"

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await DriverInstaller.uninstall()
                try? await SMAppService.mainApp.unregister()
                try? self.snapTokenStore.delete()
                if let bundleID = Bundle.main.bundleIdentifier {
                    UserDefaults.standard.removePersistentDomain(forName: bundleID)
                }
                UserDefaults.standard.removePersistentDomain(forName: AppUpdater.expectedBundleIdentifier)
                if UserDefaults.standard.persistentDomain(forName: LegacyPreferencesMigrator.legacySuiteName) != nil {
                    UserDefaults.standard.removePersistentDomain(forName: LegacyPreferencesMigrator.legacySuiteName)
                }
                if UserDefaults.standard.persistentDomain(forName: "local.kkmic.app") != nil {
                    UserDefaults.standard.removePersistentDomain(forName: "local.kkmic.app")
                }
                let knownKeys = [
                    "keyboardWakeKey",
                    "inputShortcutKey",
                    KeyboardSettings.followMigrationDoneKey,
                    "remoteHybridGesture",
                    self.quickNoteProviderKey,
                    self.snapShortcutKey,
                    self.snapTagKey,
                    self.snapNoteMCPEndpointKey,
                    self.snapNoteMCPPortKey,
                    self.showMenuBarIconKey,
                    self.playRecordingSoundsKey,
                    self.recordingSoundThemeKey,
                    self.hasEverConnectedRemoteKey,
                    self.hasSeenIMEOnboardingGuideKey,
                    "appAppearanceMode",
                    "remoteButtonMappings.v1",
                    KKInputDeviceCatalog.userDefaultsKey,
                    AppUpdater.autoCheckKey,
                    AppUpdater.autoInstallKey,
                    LegacyPreferencesMigrator.migrationDoneKey
                ]
                for key in knownKeys {
                    UserDefaults.standard.removeObject(forKey: key)
                }
                UserDefaults.standard.synchronize()

                let bundleURL = Bundle.main.bundleURL
                if bundleURL.pathExtension.lowercased() == "app" {
                    _ = try? FileManager.default.trashItem(at: bundleURL, resultingItemURL: nil)
                }
                NSApplication.shared.terminate(nil)
            } catch {
                self.isDriverInstalling = false
                self.driverInstallMessage = nil
                let message = error.localizedDescription
                self.driverInstallError = message
                self.statusText = message
            }
        }
    }

    @discardableResult
    func checkAndPromptDriverOnLaunch() -> Bool {
        if isVirtualMicAvailable || DriverInstaller.isDeviceAvailable {
            return true
        }
        statusText = "需要安装 kkMic"
        let alert = NSAlert()
        alert.messageText = "需要安装 kkMic 才能使用"
        alert.informativeText = "点击「安装」并授权管理员权限，即可完成内置虚拟麦克风驱动安装。"
        alert.addButton(withTitle: "安装")
        alert.addButton(withTitle: "稍后")
        alert.window.appearance = Self.currentWindowAppearance
        if alert.runModal() == .alertFirstButtonReturn {
            installDriver(reinstall: false, autoConnectAfterInstall: true)
        }
        return false
    }

    func presentOnboardingGuideIfNeeded() {
        if !UserDefaults.standard.bool(forKey: hasSeenIMEOnboardingGuideKey) {
            showIMEOnboardingGuide = true
        }
    }

    func dismissIMEOnboardingGuide() {
        UserDefaults.standard.set(true, forKey: hasSeenIMEOnboardingGuideKey)
        showIMEOnboardingGuide = false
    }

    func deviceDisplayTitle(_ device: KKAudioOutputDevice) -> String {
        device.name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var emptyDevicePlaceholderTitle: String {
        deviceLoadFailed ? "读取设备失败" : "无可用虚拟麦克风"
    }

    private func promptShortcutSafely(previous: ShortcutDefinition?, globalWake: Bool) -> ShortcutDefinition? {
        guard canCaptureShortcut else { return nil }
        if isSessionActive {
            sendHelperConfigure(keyboardEnabled: false)
        }
        defer {
            if isSessionActive {
                reloadHelperConfiguration()
            }
        }
        return ShortcutPicker.prompt(previous: previous, globalWake: globalWake)
    }

    func configureForVoiceTesting(deviceUID: String = DriverInstaller.deviceUID) {
        selectedDeviceUID = deviceUID
        playRecordingSounds = false
        mappings = .defaults
        buttonDispatcher.mappings = .defaults
        _ = voice.setRemoteGesture(.hybrid)
        _ = voice.setKeyboardPassThrough(false)
        requiredPermission = nil
        isRemoteInStandby = false
        isSessionActive = true
        connectionPhase = .connecting
    }

    private func sendHelperCommand(_ message: [String: Any]) throws {
        if let customCommandSender {
            try customCommandSender(message)
        } else {
            try bridge.send(message)
        }
    }

    private func sendInputShortcut() throws {
        if let customShortcutSender {
            try customShortcutSender()
        } else {
            try SystemShortcutSender.send(chosenInputShortcut)
        }
    }

    private func isTargetInputAppCapturing() -> Bool? {
        if let customTargetCapturingCheck {
            return customTargetCapturingCheck()
        }
        guard let uid = selectedDeviceUID else { return nil }
        return InputApplicationAudioMonitor.isVokieCapturing(deviceUID: uid)
    }

    private func armColdStartVoiceWake(buttonHeld: Bool = true) {
        guard isSessionActive, !isVoiceActive(), requiredPermission == nil else { return }
        guard snapTask == nil else {
            statusText = "正在创建闪念笔记，稍后再试"
            return
        }
        let wasAlreadyPending = pendingColdStartVoiceWake
        pendingColdStartVoiceWake = true
        if buttonHeld {
            coldStartVoiceButtonHeld = true
        }
        coldStartAutoTriggeredAt = nil
        ignoringColdStartEchoRelease = false
        statusText = "正在唤醒遥控器收音…"
        if !wasAlreadyPending {
            try? sendHelperCommand(["type": "set_escape_cancel", "enabled": true])
        }
        coldStartWakeTimeoutWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.pendingColdStartVoiceWake else { return }
            self.cancelColdStartVoiceWake(disableEscapeCancel: true)
            if !self.voiceChannelReady && !self.isVoiceActive() {
                self.statusText = "遥控器语音通道连接超时，请再按一次语音键"
            }
            self.syncVoicePhase()
        }
        coldStartWakeTimeoutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + coldStartWakeTimeout, execute: work)
    }

    private func cancelColdStartVoiceWake(disableEscapeCancel: Bool = false) {
        let hadPendingWake = pendingColdStartVoiceWake
        coldStartWakeTimeoutWork?.cancel()
        coldStartWakeTimeoutWork = nil
        pendingColdStartVoiceWake = false
        coldStartVoiceButtonHeld = false
        coldStartAutoTriggeredAt = nil
        ignoringColdStartEchoRelease = false
        if disableEscapeCancel && hadPendingWake && !isVoiceActive() {
            try? sendHelperCommand(["type": "set_escape_cancel", "enabled": false])
        }
    }

    private func sendHelperConfigure(keyboardEnabled: Bool) {
        guard isSessionActive else { return }
        let wakeDefinition = keyboardSettings.wakeDefinition()
        let selectedWake = keyboardEnabled ? wakeDefinition?.keyName : nil
        let modifiers = keyboardEnabled ? (wakeDefinition?.modifiers ?? []) : []
        try? sendHelperCommand([
            "type": "configure",
            "config": [
                "hidSource": "iokit",
                "keyboardTrigger": [
                    "enabled": selectedWake != nil,
                    "key": selectedWake ?? "Fn",
                    "modifiers": modifiers,
                    "captureCancelOnly": false,
                    "passThrough": false
                ],
                "buttonMappings": [:]
            ]
        ])
    }

    func reloadHelperConfiguration() {
        chosenInputShortcut = keyboardSettings.inputDefinition().systemShortcut
        _ = voice.setRemoteGesture(.hybrid)
        let wakeDefinition = keyboardSettings.wakeDefinition()
        guard isSessionActive else {
            if wakeDefinition == nil {
                keyboardState = .disabled
                keyboardStatusText = "未启用"
            } else {
                keyboardState = .stopped
                keyboardStatusText = "未连接"
            }
            return
        }
        keyboardStatus.connecting(key: wakeDefinition?.keyName)
        keyboardState = keyboardStatus.state
        keyboardStatusText = keyboardStatus.text
        sendHelperConfigure(keyboardEnabled: true)
    }

    func selectWakeKey(at index: Int) {
        let choices = InputShortcut.choices
        if index == KeyboardSettings.customSelectionIndex(choicesCount: choices.count) {
            if let value = promptShortcutSafely(previous: keyboardSettings.wakeDefinition(), globalWake: true) {
                keyboardSettings.saveWakeDefinition(value)
            }
        } else {
            keyboardSettings.saveWake(selection: index, choices: choices)
        }
        syncWakeShortcutState(reloadHelper: true)
    }

    func promptCustomWakeShortcut() {
        guard canCaptureShortcut else { return }
        if let value = promptShortcutSafely(previous: keyboardSettings.wakeDefinition(), globalWake: true) {
            keyboardSettings.saveWakeDefinition(value)
        }
        syncWakeShortcutState(reloadHelper: true)
    }

    func selectInputKey(at index: Int) {
        let choices = InputShortcut.choices
        if index == choices.count {
            if let value = promptShortcutSafely(previous: keyboardSettings.inputDefinition(), globalWake: false) {
                keyboardSettings.saveInputDefinition(value)
            }
        } else {
            keyboardSettings.saveInput(selection: index, choices: choices)
        }
        inputSelectionIndex = keyboardSettings.inputSelection(choices: choices)
        chosenInputShortcut = keyboardSettings.inputDefinition().systemShortcut
        syncWakeShortcutState(reloadHelper: keyboardSettings.isWakeFollowingInput)
    }

    func promptCustomInputShortcut() {
        guard canCaptureShortcut else { return }
        if let value = promptShortcutSafely(previous: keyboardSettings.inputDefinition(), globalWake: false) {
            keyboardSettings.saveInputDefinition(value)
        }
        inputSelectionIndex = keyboardSettings.inputSelection(choices: InputShortcut.choices)
        chosenInputShortcut = keyboardSettings.inputDefinition().systemShortcut
        syncWakeShortcutState(reloadHelper: keyboardSettings.isWakeFollowingInput)
    }

    private func syncWakeShortcutState(reloadHelper: Bool) {
        let choices = InputShortcut.choices
        isWakeFollowingInput = keyboardSettings.isWakeFollowingInput
        wakeSelectionIndex = keyboardSettings.wakeSelection(choices: choices)
        updateCustomShortcutTitles()
        if !isSessionActive {
            if keyboardSettings.wakeDefinition() == nil {
                keyboardState = .disabled
                keyboardStatusText = "未启用"
            } else {
                keyboardState = .stopped
                keyboardStatusText = "未连接"
            }
        }
        if reloadHelper {
            reloadHelperConfiguration()
        }
    }

    func selectVoiceMode(at index: Int) {
        voiceModeIndex = 1
        UserDefaults.standard.set(true, forKey: "remoteHybridGesture")
        _ = voice.setRemoteGesture(.hybrid)
    }

    func updateCustomShortcutTitles() {
        let choices = InputShortcut.choices
        if keyboardSettings.wakeSelection(choices: choices) == KeyboardSettings.customSelectionIndex(choicesCount: choices.count),
           let definition = keyboardSettings.wakeDefinition() {
            customWakeTitle = "自定义：\(definition.displayString)"
        } else {
            customWakeTitle = "自定义…"
        }
        if keyboardSettings.inputSelection(choices: choices) == choices.count {
            customInputTitle = "自定义：\(keyboardSettings.inputDefinition().displayString)"
        } else {
            customInputTitle = "自定义…"
        }
    }

    // MARK: - Appearance, Menu Bar & Login Item

    func setAppearanceMode(_ mode: AppAppearanceMode) {
        appearanceMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: "appAppearanceMode")
        applyAppearance()
    }

    func cycleAppearanceMode() {
        let next: AppAppearanceMode
        switch appearanceMode {
        case .system: next = .light
        case .light: next = .dark
        case .dark: next = .system
        }
        setAppearanceMode(next)
    }

    func applyAppearance() {
        // Apply ONLY to the app's own windows (via onAppearanceChanged), NEVER to
        // NSApplication.shared.appearance or NSStatusBarWindow so the menu-bar
        // template icon always tints according to the wallpaper/menu bar.
        let target = appearanceMode.nsAppearance
        onAppearanceChanged?(target)
    }

    func setShowMenuBarIcon(_ enabled: Bool) {
        showMenuBarIcon = enabled
        UserDefaults.standard.set(enabled, forKey: showMenuBarIconKey)
        onMenuBarIconPreferenceChanged?(enabled)
    }

    func setPlayRecordingSounds(_ enabled: Bool) {
        playRecordingSounds = enabled
        UserDefaults.standard.set(enabled, forKey: playRecordingSoundsKey)
        if enabled {
            SoundCuePlayer.shared.play(.start, theme: recordingSoundTheme)
        }
    }

    func setRecordingSoundTheme(_ theme: RecordingSoundTheme) {
        recordingSoundTheme = theme
        UserDefaults.standard.set(theme.rawValue, forKey: recordingSoundThemeKey)
        SoundCuePlayer.shared.play(.start, theme: theme)
    }

    func previewRecordingSound() {
        SoundCuePlayer.shared.play(.start, theme: recordingSoundTheme)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            let current = SMAppService.mainApp.status
            launchAtLogin = current == .enabled
            loginItemRequiresApproval = current == .requiresApproval
            if current == .requiresApproval {
                statusText = "需在系统设置「登录项」中允许"
            }
        } catch {
            let current = SMAppService.mainApp.status
            launchAtLogin = current == .enabled
            loginItemRequiresApproval = current == .requiresApproval
            statusText = "开机启动设置失败：\(error.localizedDescription)"
        }
    }

    // MARK: - Connection & SnapNote

    func connect() {
        guard !isSessionActive else { return }
        guard isVirtualMicAvailable else {
            statusText = "需要安装 kkMic"
            return
        }
        guard !isDriverInstalling else { return }
        guard let resourceURL = Bundle.main.resourceURL else {
            statusText = "找不到应用资源。"
            return
        }
        let index = selectedDeviceIndex
        selectedDeviceUID = availableDevices.indices.contains(index) ? availableDevices[index].uid : nil
        chosenInputShortcut = keyboardSettings.inputDefinition().systemShortcut
        let wakeDefinition = keyboardSettings.wakeDefinition()
        guard voice.setRemoteGesture(.hybrid) else {
            statusText = "收音中，无法操作"
            return
        }
        // Start the remote audio route before Vokie receives its toggle. Passing
        // through the physical key can make Vokie open the input before CoreAudio
        // has attached to the virtual microphone, which yields an empty recording.
        let passThrough = false
        guard voice.setKeyboardPassThrough(passThrough) else {
            statusText = "收音中，无法操作"
            return
        }
        let selectedWake = wakeDefinition?.keyName
        let helper = resourceURL.appendingPathComponent("kkMicRemoteHelper.app/Contents/MacOS/kkMicRemoteHelper")
        do {
            requiredPermission = nil
            isRemoteInStandby = false
            keyboardStatus.connecting(key: selectedWake)
            keyboardState = keyboardStatus.state
            keyboardStatusText = keyboardStatus.text
            connectionPhase = .connecting
            try bridge.start(
                helperURL: helper,
                keyboardKey: selectedWake,
                keyboardModifiers: wakeDefinition?.modifiers ?? [],
                keyboardPassThrough: passThrough
            )
            snapAdapter = SnapNoteHelperActionAdapter(cancellationAcknowledgementSupported: true) { [weak self] message in
                DispatchQueue.main.async { [weak self] in
                    do { try self?.bridge.send(message.wireFields) }
                    catch { Task { await self?.snapAdapter?.helperDisconnected() } }
                }
            }
            isSessionActive = true
            if !hasEverConnectedRemote {
                try? bridge.send(["type": "scan_remote", "duration": 60])
            }
        } catch {
            keyboardStatus.receive(["type": "helper_process_exited"])
            if keyboardSettings.wakeDefinition() == nil {
                keyboardState = .disabled
                keyboardStatusText = "未启用"
            } else {
                keyboardState = keyboardStatus.state
                keyboardStatusText = keyboardStatus.text
            }
            isSessionActive = false
            isRemoteInStandby = false
            connectionPhase = .error(error.localizedDescription)
            bridge.stop()
            statusText = error.localizedDescription
        }
    }

    func markRemoteEverConnected() {
        if !hasEverConnectedRemote {
            hasEverConnectedRemote = true
        }
        UserDefaults.standard.set(true, forKey: hasEverConnectedRemoteKey)
        showManualPairingGuide = false
    }

    func scanRemote(duration: Int = 60, showGuide: Bool = false) {
        if showGuide {
            showManualPairingGuide = true
        }
        guard isSessionActive else {
            connect()
            return
        }
        isRemoteInStandby = false
        if !isRemoteConnected {
            connectionPhase = .connecting
            statusText = "正在搜索遥控器…"
        }
        try? sendHelperCommand(["type": "scan_remote", "duration": duration])
    }

    func disconnect() {
        stopInputAppWatchdog()
        snapTask?.cancel()
        if let adapter = snapAdapter { Task { await adapter.helperDisconnected() } }
        snapAdapter = nil
        voice.cancel()
        cancelColdStartVoiceWake(disableEscapeCancel: true)
        voice.setReady(false)
        _ = audioRouter.endSession()
        currentAudioSource = nil
        bridge.stop()
    }

    func applyMappings(_ newMappings: ButtonMappings) throws {
        try mappingStore.save(newMappings)
        mappings = newMappings
        buttonDispatcher.mappings = newMappings
    }

    func pickSnapNoteShortcut(currentEncoded: String? = nil) -> String? {
        guard canCaptureShortcut else {
            statusText = "收音中，无法修改"
            return nil
        }
        let source = currentEncoded ?? UserDefaults.standard.string(forKey: snapShortcutKey)
        let previous = source.flatMap(ShortcutDefinition.init(encoded:))
        guard let selected = promptShortcutSafely(previous: previous, globalWake: false),
              SnapNoteCoordinator.validShortcut(selected.encoded) else {
            statusText = "新建快捷键需包含修饰键"
            return nil
        }
        return selected.encoded
    }

    static func normalizeMCPEndpoint(
        _ raw: String,
        fallbackPort: Int? = nil
    ) -> (endpoint: String, port: Int, url: URL)? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil else {
            return nil
        }
        if !trimmed.lowercased().hasPrefix("http://") && !trimmed.lowercased().hasPrefix("https://") {
            trimmed = "http://" + trimmed
        }
        guard var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              !host.isEmpty else {
            return nil
        }
        let resolvedPort = components.port ?? fallbackPort ?? defaultSnapNotePort
        guard (1...65535).contains(resolvedPort) else { return nil }
        components.port = resolvedPort
        if components.path.isEmpty || components.path == "/" {
            components.path = "/snapnote/data-source/mcp"
        }
        guard let url = components.url else { return nil }
        return (endpoint: url.absoluteString, port: resolvedPort, url: url)
    }

    static func applyingPort(_ portString: String, to endpointString: String) -> String? {
        let trimmedPort = portString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let port = Int(trimmedPort), (1...65535).contains(port) else { return nil }
        var base = endpointString.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.isEmpty {
            base = defaultSnapNoteEndpoint
        } else if !base.lowercased().hasPrefix("http://") && !base.lowercased().hasPrefix("https://") {
            base = "http://" + base
        }
        guard var components = URLComponents(string: base),
              let host = components.host, !host.isEmpty else {
            return nil
        }
        components.port = port
        if components.path.isEmpty || components.path == "/" {
            components.path = "/snapnote/data-source/mcp"
        }
        return components.url?.absoluteString
    }

    static func extractPortString(from endpointString: String) -> String? {
        var candidate = endpointString.trimmingCharacters(in: .whitespacesAndNewlines)
        if !candidate.lowercased().hasPrefix("http://") && !candidate.lowercased().hasPrefix("https://") {
            candidate = "http://" + candidate
        }
        guard let components = URLComponents(string: candidate),
              let port = components.port,
              (1...65535).contains(port) else {
            return nil
        }
        return String(port)
    }

    func openSnapNoteWebsite() {
        openExternalURL(Self.snapNoteWebsiteURL)
    }

    func selectQuickNoteProvider(_ provider: QuickNoteProvider) {
        guard canCaptureShortcut else {
            statusText = "收音中，无法修改"
            return
        }
        guard quickNoteProvider != provider else { return }
        quickNoteProvider = provider
        UserDefaults.standard.set(provider.rawValue, forKey: quickNoteProviderKey)
    }

    @discardableResult
    func saveQuickNoteConfiguration(
        provider: QuickNoteProvider,
        tagName: String,
        token: String = "",
        shortcutEncoded: String? = nil,
        mcpEndpoint: String? = nil,
        mcpPort: String? = nil
    ) -> Bool {
        guard canCaptureShortcut else {
            statusText = "收音中，无法修改"
            return false
        }
        let resolvedTag = tagName.trimmingCharacters(in: .whitespaces)
        guard SnapNoteCoordinator.validTagName(resolvedTag) else {
            statusText = "标签需为 1–20 字单行文字"
            return false
        }

        switch provider {
        case .appleNotes:
            UserDefaults.standard.set(provider.rawValue, forKey: quickNoteProviderKey)
            UserDefaults.standard.set(resolvedTag, forKey: snapTagKey)
            quickNoteProvider = provider
            snapNoteTagName = resolvedTag
            statusText = "已保存"
            return true

        case .snapNote:
            let portCandidate = (mcpPort ?? snapNoteMCPPort).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let parsedPort = Int(portCandidate), (1...65535).contains(parsedPort) else {
                statusText = "端口号无效（需为 1–65535）"
                return false
            }
            let rawEndpoint = mcpEndpoint ?? snapNoteMCPEndpoint
            let endpointWithPort = Self.applyingPort(String(parsedPort), to: rawEndpoint) ?? rawEndpoint
            guard let normalized = Self.normalizeMCPEndpoint(endpointWithPort, fallbackPort: parsedPort) else {
                statusText = "MCP 地址无效，请检查格式"
                return false
            }
            do {
                if !token.isEmpty {
                    try snapTokenStore.save(token)
                    hasSnapNoteToken = true
                }
                guard let encoded = shortcutEncoded,
                      SnapNoteCoordinator.validShortcut(encoded) else {
                    statusText = "新建快捷键需包含修饰键"
                    return false
                }
                UserDefaults.standard.set(provider.rawValue, forKey: quickNoteProviderKey)
                UserDefaults.standard.set(encoded, forKey: snapShortcutKey)
                UserDefaults.standard.set(resolvedTag, forKey: snapTagKey)
                UserDefaults.standard.set(normalized.endpoint, forKey: snapNoteMCPEndpointKey)
                UserDefaults.standard.set(normalized.port, forKey: snapNoteMCPPortKey)
                quickNoteProvider = provider
                snapNoteShortcut = encoded
                snapNoteTagName = resolvedTag
                snapNoteMCPEndpoint = normalized.endpoint
                snapNoteMCPPort = String(normalized.port)
                statusText = "已保存"
                return true
            } catch {
                statusText = "Token 保存失败：\(error.localizedDescription)"
                return false
            }
        }
    }

    @discardableResult
    func saveSnapNoteConfiguration(
        token: String,
        shortcutEncoded: String?,
        tagName: String? = nil
    ) -> Bool {
        saveQuickNoteConfiguration(
            provider: .snapNote,
            tagName: tagName ?? snapNoteTagName,
            token: token,
            shortcutEncoded: shortcutEncoded,
            mcpEndpoint: snapNoteMCPEndpoint,
            mcpPort: snapNoteMCPPort
        )
    }

    func createSnapNote() {
        let rawTag = UserDefaults.standard.string(forKey: snapTagKey) ?? snapNoteTagName
        let tagName = SnapNoteCoordinator.validTagName(rawTag)
            ? rawTag.trimmingCharacters(in: .whitespaces)
            : SnapNoteCoordinator.defaultTagName

        if quickNoteProvider == .appleNotes {
            guard snapTask == nil else { statusText = "正在新建备忘录…"; return }
            guard isSessionActive else { statusText = "未连接遥控器"; return }
            guard case .idle = voice.phase else { statusText = "收音中，无法操作"; return }
            do {
                statusText = "正在新建备忘录…"
                try bridge.send([
                    "type": "post_key",
                    "target": "appleNotesNewNote",
                    "actionId": UUID().uuidString.lowercased(),
                    "tag": tagName
                ])
            } catch {
                statusText = "新建备忘录失败：\(error.localizedDescription)"
            }
            return
        }

        guard snapTask == nil else { statusText = "正在创建闪念笔记…"; return }
        guard let adapter = snapAdapter else { statusText = "未连接遥控器"; return }
        guard case .idle = voice.phase else { statusText = "收音中，无法操作"; return }
        guard let shortcut = UserDefaults.standard.string(forKey: snapShortcutKey) else {
            statusText = "未设置闪念笔记快捷键"
            return
        }
        let endpointURL = Self.normalizeMCPEndpoint(snapNoteMCPEndpoint)?.url ?? SnapNoteLocalTransport.endpoint
        do {
            guard let token = try snapTokenStore.load() else {
                statusText = "未配置闪念笔记 Token"
                return
            }
            let client = try SnapNoteMCPClient(token: token, endpoint: endpointURL)
            let coordinator = SnapNoteCoordinator(client: client, native: adapter, isRecording: { [weak self] in
                await self?.isVoiceActive() ?? true
            })
            statusText = "正在新建闪念笔记…"
            snapTask = Task { @MainActor [weak self] in
                let result = await coordinator.createAndTag(shortcut: shortcut, tagName: tagName)
                guard let self else { return }
                self.snapTask = nil
                if result.succeeded {
                    self.statusText = "已创建闪念笔记"
                } else if result.noteMayExist {
                    self.statusText = "操作未完成，笔记可能已创建"
                } else {
                    self.statusText = "闪念操作未完成：\(String(describing: result.error))"
                }
            }
        } catch {
            statusText = "闪念笔记配置不可用。"
        }
    }

    private func isVoiceActive() -> Bool {
        if case .idle = voice.phase { return false }
        return true
    }

    private func cancelVoiceFromRemote() {
        let wasColdStartPending = pendingColdStartVoiceWake
        if wasColdStartPending {
            cancelColdStartVoiceWake(disableEscapeCancel: true)
        }
        let wasVoiceActive = isVoiceActive()
        let wasInputAppCapturing = (isTargetInputAppCapturing() == true)
        if wasVoiceActive {
            if isRecording && playRecordingSounds {
                suppressNextStopSound = true
                SoundCuePlayer.shared.play(.cancel, theme: recordingSoundTheme)
            }
            voice.cancelWithoutSubmitting()
            syncVoicePhase()
        }
        guard wasColdStartPending || wasVoiceActive || wasInputAppCapturing else {
            statusText = "未在收音"
            return
        }
        if wasVoiceActive || wasInputAppCapturing {
            try? sendHelperCommand(["type": "post_key", "target": "escape"])
            scheduleCancelVerificationIfNeeded()
        }
        statusText = "已取消收音"
        syncVoicePhase()
    }

    private func scheduleCancelVerificationIfNeeded() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, !self.isVoiceActive() else { return }
            if self.isTargetInputAppCapturing() == true {
                try? self.sendInputShortcut()
            }
        }
    }

    func handleHelperMessage(_ message: [String: Any]) {
        let messageType = message["type"] as? String
        if messageType == "audio_frame" {
            guard message["sampleRate"] as? Int == 16_000,
                  let encoded = message["pcmBase64"] as? String,
                  let pcm = Data(base64Encoded: encoded),
                  !pcm.isEmpty else { return }
            let accepted = audioRouter.receiveRemotePCM(pcm)
            if accepted, case .starting = voice.phase {
                voice.audioStarted()
                recordingFrames = max(recordingFrames, 1)
                startInputAppWatchdog()
                syncVoicePhase()
            }
            return
        }
        if let type = messageType,
           let raw = message["actionId"] as? String,
           let id = UUID(uuidString: raw),
           let adapter = snapAdapter {
            let prevented = message["prevented"] as? Bool
            Task { await adapter.handleHelperEvent(type: type, actionID: id, prevented: prevented) }
        }
        keyboardStatus.receive(message)
        let nextKeyboardState: KeyboardListenerStatus.State
        let nextKeyboardStatusText: String
        if keyboardSettings.wakeDefinition() == nil {
            nextKeyboardState = .disabled
            nextKeyboardStatusText = "未启用"
        } else {
            nextKeyboardState = keyboardStatus.state
            nextKeyboardStatusText = keyboardStatus.text
        }
        if keyboardState != nextKeyboardState {
            keyboardState = nextKeyboardState
        }
        if keyboardStatusText != nextKeyboardStatusText {
            keyboardStatusText = nextKeyboardStatusText
        }
        switch messageType {
        case "device_ready":
            voice.setReady(true)
            voiceChannelReady = true
            isRemoteInStandby = false
            requiredPermission = nil
            if hidConnected {
                markRemoteEverConnected()
                statusText = "已连接"
            } else {
                statusText = "语音通道已就绪，等待按键通道…"
            }
            if pendingColdStartVoiceWake {
                let stillHeld = coldStartVoiceButtonHeld
                coldStartWakeTimeoutWork?.cancel()
                coldStartWakeTimeoutWork = nil
                pendingColdStartVoiceWake = false
                if !isVoiceActive() && snapTask == nil {
                    coldStartAutoTriggeredAt = ProcessInfo.processInfo.systemUptime
                    voice.press(.remote)
                    if !stillHeld {
                        voice.release(.remote)
                    }
                } else {
                    coldStartVoiceButtonHeld = false
                    if !isVoiceActive() {
                        try? sendHelperCommand(["type": "set_escape_cancel", "enabled": false])
                    }
                }
            }
            syncVoicePhase()
        case "hid_listening":
            if requiredPermission == "input-monitoring" {
                requiredPermission = nil
                if hidConnected && voiceChannelReady {
                    statusText = "已连接"
                } else if hidConnected {
                    statusText = "已检测到遥控器按键，正在连接语音通道…"
                } else {
                    statusText = "输入监控权限已就绪"
                }
                syncVoicePhase()
            }
        case "hid_connected":
            hidConnected = true
            isRemoteInStandby = false
            if requiredPermission == "input-monitoring" {
                requiredPermission = nil
            }
            markRemoteEverConnected()
            if voiceChannelReady {
                statusText = "已连接"
            } else if pendingColdStartVoiceWake {
                statusText = "正在唤醒遥控器收音…"
            } else {
                statusText = "已检测到遥控器按键，正在连接语音通道…"
            }
            syncVoicePhase()
        case "keyboard_trigger_ready":
            if requiredPermission == "accessibility" {
                requiredPermission = nil
                if hidConnected && voiceChannelReady {
                    statusText = "已连接"
                } else if hidConnected {
                    statusText = "已检测到遥控器按键，正在连接语音通道…"
                } else if isRemoteInStandby {
                    statusText = hasEverConnectedRemote ? "遥控器离线（使用备用麦克风）" : "未发现遥控器"
                } else {
                    statusText = "\(Self.accessibilityPermissionName)权限已就绪"
                }
                syncVoicePhase()
            }
        case "scanning":
            isRemoteInStandby = false
            if pendingColdStartVoiceWake && !voiceChannelReady {
                statusText = "正在唤醒遥控器收音…"
            } else if !hidConnected {
                statusText = "等待系统蓝牙连接遥控器…"
            } else if !voiceChannelReady {
                statusText = "已检测到遥控器按键，正在连接语音通道…"
            }
            if !(voiceChannelReady && hidConnected) {
                connectionPhase = hidConnected ? .keysConnected : .connecting
            }
        case "remote_standby":
            if !(voiceChannelReady && hidConnected) && !pendingColdStartVoiceWake {
                isRemoteInStandby = true
                statusText = hasEverConnectedRemote ? "遥控器离线（使用备用麦克风）" : "未发现遥控器"
                connectionPhase = .standby
            }
        case "battery_level":
            if let level = message["level"] as? Int {
                remoteBatteryLevel = min(100, max(0, level))
            }
        case "ble_disconnected":
            voice.setReady(false)
            voiceChannelReady = false
            remoteBatteryLevel = nil
            if pendingColdStartVoiceWake {
                statusText = "正在唤醒遥控器收音…"
            } else {
                statusText = hidConnected ? "语音通道已断开，正在重连…" : "蓝牙已断开"
            }
            syncVoicePhase()
        case "bluetooth_off":
            cancelColdStartVoiceWake(disableEscapeCancel: true)
            voice.setReady(false)
            voiceChannelReady = false
            remoteBatteryLevel = nil
            statusText = hidConnected ? "语音通道已断开，正在重连…" : "蓝牙已断开"
            syncVoicePhase()
        case "hid_disconnected":
            buttonDispatcher.deviceDisconnected()
            cancelColdStartVoiceWake(disableEscapeCancel: true)
            hidConnected = false
            voice.setReady(false)
            voiceChannelReady = false
            remoteBatteryLevel = nil
            lastPressedButtonID = nil
            statusText = "遥控器已断开"
            syncVoicePhase()
        case "button_down":
            if let id = message["buttonId"] as? String {
                let upper = id.uppercased()
                lastPressedButtonID = upper
                if upper == "09" {
                    if voiceChannelReady {
                        coldStartAutoTriggeredAt = nil
                    } else {
                        armColdStartVoiceWake()
                    }
                }
                buttonDispatcher.down(upper)
            }
        case "button_up":
            if let id = message["buttonId"] as? String {
                let upper = id.uppercased()
                if lastPressedButtonID == upper { lastPressedButtonID = nil }
                if upper == "09", coldStartVoiceButtonHeld {
                    coldStartVoiceButtonHeld = false
                    if !pendingColdStartVoiceWake && isVoiceActive() {
                        voice.release(.remote)
                        syncVoicePhase()
                    }
                }
                buttonDispatcher.up(upper)
            }
        case "app_switcher_state":
            buttonDispatcher.switcherActive = message["active"] as? Bool == true
        case "action_done":
            if let msg = message["message"] as? String, !msg.isEmpty {
                statusText = msg
            }
        case "action_error":
            statusText = message["message"] as? String ?? "按键动作失败。"
        case "voice_press":
            guard snapTask == nil else {
                statusText = "正在创建闪念笔记，稍后再试"
                return
            }
            if !voiceChannelReady {
                armColdStartVoiceWake(buttonHeld: !pendingColdStartVoiceWake)
                return
            }
            if let t = coldStartAutoTriggeredAt, ProcessInfo.processInfo.systemUptime - t < 0.35 {
                coldStartAutoTriggeredAt = nil
                if !coldStartVoiceButtonHeld {
                    ignoringColdStartEchoRelease = true
                    return
                }
            }
            cancelColdStartVoiceWake()
            voice.press(.remote)
            syncVoicePhase()
        case "voice_release":
            coldStartVoiceButtonHeld = false
            if ignoringColdStartEchoRelease {
                ignoringColdStartEchoRelease = false
                return
            }
            voice.release(.remote)
            syncVoicePhase()
        case "keyboard_trigger_down":
            guard snapTask == nil else {
                statusText = "正在创建闪念笔记，稍后再试"
                return
            }
            cancelColdStartVoiceWake(disableEscapeCancel: true)
            voice.press(.keyboard)
            syncVoicePhase()
        case "keyboard_trigger_up":
            if message["interrupted"] as? Bool == true {
                voice.keyboardInterrupted()
            } else {
                voice.release(.keyboard)
            }
            syncVoicePhase()
        case "keyboard_cancel_session":
            if pendingColdStartVoiceWake && !isVoiceActive() {
                cancelColdStartVoiceWake(disableEscapeCancel: true)
                statusText = "已取消收音"
                syncVoicePhase()
                return
            }
            cancelColdStartVoiceWake(disableEscapeCancel: true)
            voice.cancelWithoutSubmitting()
            syncVoicePhase()
            scheduleCancelVerificationIfNeeded()
        case "capture_probe_started":
            statusText = "正在启动收音…"
        case "capture_probe_timeout":
            statusText = "收音未启动"
            syncVoicePhase()
        case "audio_start":
            if case .starting = voice.phase {
                recordingFrames = 0
                statusText = "正在启动收音…"
            }
            syncVoicePhase()
        case "audio_reopen_requested":
            statusText = "正在恢复收音…"
        case "audio_stream_progress":
            if case .recording = voice.phase, let frames = message["frames"] as? Int {
                recordingFrames = frames
                statusText = "收音中（\(frames) 帧）"
                startInputAppWatchdog()
            }
            syncVoicePhase()
        case "mic_open_error":
            if let code = message["code"] as? NSNumber {
                voice.audioFailed("麦克风开启失败（\(code.uint64Value)）")
            } else {
                voice.audioFailed("麦克风开启失败")
            }
            syncVoicePhase()
        case "permission_required":
            cancelColdStartVoiceWake(disableEscapeCancel: true)
            let perm = message["permission"] as? String ?? "unknown"
            if perm != "accessibility" {
                voice.setReady(false)
                voiceChannelReady = false
            }
            requiredPermission = perm
            switch perm {
            case "accessibility":
                statusText = "需要\(Self.accessibilityPermissionName)权限"
            case "input-monitoring":
                statusText = "需要输入监控权限"
            case "bluetooth":
                statusText = "需要蓝牙权限"
            default:
                statusText = "需要系统权限"
            }
            connectionPhase = .permissionRequired(perm)
        case "device_error", "device_not_found":
            voice.setReady(false)
            voiceChannelReady = false
            let errMsg = message["message"] as? String ?? "遥控器暂不可用"
            statusText = errMsg
            connectionPhase = .error(errMsg)
        case "helper_process_exited":
            stopInputAppWatchdog()
            snapTask?.cancel()
            if let adapter = snapAdapter { Task { await adapter.helperDisconnected() } }
            snapAdapter = nil
            buttonDispatcher.reset()
            cancelColdStartVoiceWake(disableEscapeCancel: false)
            voice.cancel()
            voice.setReady(false)
            _ = audioRouter.endSession()
            currentAudioSource = nil
            isSessionActive = false
            hidConnected = false
            voiceChannelReady = false
            isRemoteInStandby = false
            isRecording = false
            recordingFrames = 0
            remoteBatteryLevel = nil
            lastPressedButtonID = nil
            if requiredPermission == nil {
                connectionPhase = .disconnected
            }
        default:
            break
        }
    }

    private func syncVoicePhase() {
        let nextIsRecording: Bool
        let nextPhase: ConnectionPhase
        switch voice.phase {
        case .recording:
            nextIsRecording = true
            nextPhase = .recording
        case .starting, .stopping:
            nextIsRecording = false
            if hidConnected && voiceChannelReady {
                nextPhase = .voiceReady
            } else if hidConnected {
                nextPhase = .keysConnected
            } else {
                nextPhase = .connecting
            }
        case .idle:
            nextIsRecording = false
            if recordingFrames != 0 {
                recordingFrames = 0
            }
            if let perm = requiredPermission {
                nextPhase = .permissionRequired(perm)
            } else if hidConnected && voiceChannelReady {
                nextPhase = .voiceReady
            } else if hidConnected {
                nextPhase = .keysConnected
            } else if voiceChannelReady {
                nextPhase = .connecting
            } else if isRemoteInStandby {
                nextPhase = .standby
            } else if isSessionActive {
                nextPhase = .connecting
            } else {
                nextPhase = .disconnected
            }
        }
        let wasRecording = isRecording
        if isRecording != nextIsRecording {
            isRecording = nextIsRecording
            if playRecordingSounds {
                if nextIsRecording {
                    suppressNextStopSound = false
                    SoundCuePlayer.shared.play(.start, theme: recordingSoundTheme)
                } else if wasRecording {
                    if suppressNextStopSound {
                        suppressNextStopSound = false
                    } else {
                        SoundCuePlayer.shared.play(.stop, theme: recordingSoundTheme)
                    }
                }
            }
        }
        if connectionPhase != nextPhase {
            connectionPhase = nextPhase
        }
    }

    private func startInputAppWatchdog() {
        guard inputAppWatchdog == nil else { return }
        inputAppObservedActive = false
        inputAppInactiveSamples = 0
        inputAppWatchdog = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] timer in
            Task { @MainActor [weak self] in
                guard let self else { timer.invalidate(); return }
                guard case .recording = self.voice.phase else {
                    self.stopInputAppWatchdog()
                    return
                }
                guard self.selectedDeviceUID != nil else { return }
                guard let active = self.isTargetInputAppCapturing() else {
                    self.inputAppInactiveSamples = 0
                    return
                }
                if active {
                    self.inputAppObservedActive = true
                    self.inputAppInactiveSamples = 0
                    return
                }
                if self.inputAppObservedActive {
                    self.inputAppInactiveSamples += 1
                    guard self.inputAppInactiveSamples >= 3 else { return }
                    self.voice.cancelWithoutSubmitting()
                    self.stopInputAppWatchdog()
                    self.statusText = "输入软件已结束，收音已停止"
                    self.syncVoicePhase()
                }
            }
        }
    }

    private func stopInputAppWatchdog() {
        inputAppWatchdog?.invalidate()
        inputAppWatchdog = nil
        inputAppObservedActive = false
        inputAppInactiveSamples = 0
    }

    nonisolated static var accessibilityPermissionName: String {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 ? "设备控制和数据访问" : "辅助功能"
    }

    var activePermissionIssue: String? {
        if let requiredPermission {
            return requiredPermission
        }
        if keyboardState == .permissionRequired {
            return "accessibility"
        }
        return nil
    }

    func permissionTitle(for permission: String) -> String {
        switch permission {
        case "accessibility":
            return "需要\(Self.accessibilityPermissionName)权限"
        case "input-monitoring":
            return "需要输入监控权限"
        case "bluetooth":
            return "需要蓝牙权限"
        case "microphone":
            return "需要麦克风权限"
        default:
            return "需要系统权限"
        }
    }

    func permissionDescription(for permission: String) -> String {
        switch permission {
        case "accessibility":
            return "在「隐私与安全性 › \(Self.accessibilityPermissionName)」中允许 kkMic Remote Helper（带 Helper 后缀）"
        case "input-monitoring":
            return "在「隐私与安全性 › 输入监控」中允许 kkMic Remote Helper"
        case "bluetooth":
            return "在「隐私与安全性 › 蓝牙」中允许 kkMic Remote Helper"
        case "microphone":
            return "在「隐私与安全性 › 麦克风」中允许 kkMic"
        default:
            return "检查「隐私与安全性」权限设置"
        }
    }

    func refreshPermissionStateOnAppActive() {
        if !isVirtualMicAvailable && !isDriverInstalling {
            refreshDevices()
        }
        if requiredPermission == "microphone",
           MacMicrophoneSource.systemPermissionStatus() == .authorized {
            requiredPermission = nil
            statusText = "麦克风权限已就绪"
            syncVoicePhase()
        }
        guard isSessionActive, !isRecording else { return }
        if activePermissionIssue == "accessibility" || keyboardState == .permissionRequired {
            reloadHelperConfiguration()
        } else if requiredPermission == "input-monitoring" {
            reloadHelperConfiguration()
        }
    }

    func requestHelperAccessibilityPrompt() {
        guard isSessionActive else { return }
        try? sendHelperCommand(["type": "prompt_accessibility"])
    }

    func openPermissionSettings(for permission: String? = nil) {
        let target = permission ?? activePermissionIssue ?? ""
        if target == "accessibility" {
            requestHelperAccessibilityPrompt()
        }
        if target == "microphone" {
            let status = MacMicrophoneSource.systemPermissionStatus()
            if status == .authorized {
                refreshPermissionStateOnAppActive()
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                    NSWorkspace.shared.open(url)
                }
                return
            }
            if status == .notDetermined {
                NSApp?.activate(ignoringOtherApps: true)
                MacMicrophoneSource.requestSystemPermission { [weak self] granted in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        if granted {
                            if self.requiredPermission == "microphone" {
                                self.requiredPermission = nil
                            }
                            self.statusText = "麦克风权限已就绪"
                            self.syncVoicePhase()
                        } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
                return
            }
            MacMicrophoneSource.requestSystemPermission { _ in }
        }
        let urlString: String
        switch target {
        case "accessibility":
            urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case "input-monitoring":
            urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
        case "bluetooth":
            urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth"
        case "microphone":
            urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        case "login-items":
            urlString = "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"
        default:
            urlString = "x-apple.systempreferences:com.apple.preference.security"
        }
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
    }

    func openBluetoothSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") {
            NSWorkspace.shared.open(url)
        }
    }

    func openExternalURL(_ urlString: String) {
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
    }

    private static var fallbackPlistDictionary: [String: Any]? = {
        let plistURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Native/Info.plist")
        return NSDictionary(contentsOf: plistURL) as? [String: Any]
    }()

    var appVersionString: String {
        if Bundle.main.bundleIdentifier == AppUpdater.expectedBundleIdentifier,
           let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
            return short
        }
        if let short = Self.fallbackPlistDictionary?["CFBundleShortVersionString"] as? String {
            return short
        }
        return ""
    }

    var appBuildString: String {
        if Bundle.main.bundleIdentifier == AppUpdater.expectedBundleIdentifier,
           let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String {
            return build
        }
        if let build = Self.fallbackPlistDictionary?["CFBundleVersion"] as? String {
            return build
        }
        return ""
    }
}
