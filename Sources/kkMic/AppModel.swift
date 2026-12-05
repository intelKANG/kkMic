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
        "inputShortcutTriggerMode",
        "remoteHybridGesture",
        "quickNoteProvider",
        "snapNoteNewShortcut",
        "snapNoteTagName",
        "snapNoteMCPEndpoint",
        "snapNoteMCPPort",
        "appAppearanceMode",
        L10n.userDefaultsKey,
        "showMenuBarIcon",
        "playRecordingSounds",
        "recordingSoundTheme",
        "hasEverConnectedRemote",
        "hasSeenIMEOnboardingGuide",
        "btleLogButtonRecoveryEnabled",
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
        case .light: return L10n.t("浅色", "Light")
        case .dark: return L10n.t("深色", "Dark")
        case .system: return L10n.t("跟随系统", "System")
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

enum InputShortcutTriggerMode: String, CaseIterable, Equatable, Identifiable, Sendable {
    case auto
    case toggle
    case hold

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return L10n.t("自动适配（推荐）", "Auto (Recommended)")
        case .toggle: return L10n.t("单击开始 / 再按结束", "Tap to Start / Stop")
        case .hold: return L10n.t("按住说话", "Hold to Talk")
        }
    }
}

enum QuickNoteProvider: String, CaseIterable, Identifiable {
    case appleNotes
    case snapNote

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appleNotes: return L10n.t("Apple 备忘录", "Apple Notes")
        case .snapNote: return L10n.t("闪念笔记", "SnapNote")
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
        case .connection: return L10n.t("连接", "Connection")
        case .mappings: return L10n.t("按键", "Buttons")
        case .snapNote: return L10n.t("快速笔记", "Quick Note")
        case .general: return L10n.t("通用", "General")
        case .about: return L10n.t("关于", "About")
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
            return L10n.t("未连接", "Disconnected")
        case .connecting:
            return L10n.t("等待连接", "Connecting")
        case .standby:
            return L10n.t("备用麦克风就绪", "Backup Mic Ready")
        case .keysConnected:
            return L10n.t("正在连接语音", "Connecting Voice")
        case .voiceReady:
            return L10n.t("已连接", "Connected")
        case .recording:
            return L10n.t("收音中", "Recording")
        case .permissionRequired:
            return L10n.t("需要权限", "Permission Needed")
        case .error:
            return L10n.t("连接异常", "Connection Error")
        }
    }

    var headlineTitle: String {
        switch self {
        case .disconnected:
            return L10n.t("未连接", "Disconnected")
        case .connecting:
            return L10n.t("等待遥控器连接…", "Waiting for Remote…")
        case .standby:
            return L10n.t("遥控器离线", "Remote Offline")
        case .keysConnected:
            return L10n.t("正在连接语音通道…", "Connecting Voice Channel…")
        case .voiceReady:
            return L10n.t("已连接", "Connected")
        case .recording:
            return L10n.t("收音中", "Recording")
        case .permissionRequired:
            return L10n.t("需要权限", "Permission Required")
        case .error:
            return L10n.t("连接异常", "Connection Error")
        }
    }
}

enum ButtonEventSource: String, Equatable, Sendable {
    case hid
    case btleLog
    case atvv
}

@MainActor
final class AppModel: ObservableObject {
    @Published var selectedTab: SidebarTab = .connection
    @Published var connectionPhase: ConnectionPhase = .disconnected
    @Published var statusText: String = L10n.t("未连接", "Disconnected")
    @Published var keyboardStatusText: String = L10n.t("未连接", "Disconnected")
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

    // Remote identity / batch metadata
    @Published var remoteModelFamily: String? = nil
    @Published var remoteVariant: String? = nil
    @Published var remoteManufacturer: String? = nil
    @Published var remoteModelNumber: String? = nil
    @Published var remoteFirmwareRevision: String? = nil
    @Published var remoteHardwareRevision: String? = nil
    @Published var remoteHIDVersion: Int? = nil
    @Published var remoteVendorID: Int? = nil
    @Published var remoteProductID: Int? = nil
    @Published var remoteProductName: String? = nil
    @Published var remoteRequiresBtleLogRecovery: Bool = false
    @Published var connectedPeripheralUUID: UUID? = nil
    @Published var nativeSingleKeyHIDConfirmed: Bool = false

    // Optional BTLEServer log button recovery (strictly opt-in, default OFF)
    @Published var btleLogRecoveryEnabled: Bool = false
    @Published var btleProfileStatus: BluetoothLoggingProfileStatus = .unknown
    @Published var btleLogRecoveryState: BTLERecoveryState = .disabled
    @Published var btlePrivateDataRedacted: Bool = false
    @Published var isCheckingBtleProfile: Bool = false

    var remoteBatchBadgeText: String? {
        let trimmedFW = remoteFirmwareRevision?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fw = (trimmedFW?.isEmpty == false) ? trimmedFW : nil

        if let variant = remoteVariant?.lowercased(), !variant.isEmpty {
            switch variant {
            case "g9n9n_jieli_011b":
                return "G9N9N · 0x011B"
            case "g9n9n_native_26_2":
                return "G9N9N · FW \(fw ?? "26.2")"
            case "g9n9n_short_26_7":
                return "G9N9N · FW \(fw ?? "26.7")"
            case "g9n9n_short_26_0":
                return "G9N9N · FW \(fw ?? "26.0")"
            case "g9n9n_0110":
                if let fw { return "G9N9N · FW \(fw)" }
                return "G9N9N · 0x0110"
            case "g9n9n_generic":
                if remoteHIDVersion == 0x011B { return "G9N9N · 0x011B" }
                if let fw { return "G9N9N · FW \(fw)" }
                if remoteHIDVersion == 0x0110 { return "G9N9N · 0x0110" }
                return "G9N9N"
            case "gy3le_streamer":
                return "GY3LE · Streamer"
            case "android_tv_generic":
                break
            default:
                break
            }
        }

        if let family = remoteModelFamily?.lowercased(), !family.isEmpty {
            switch family {
            case "g9n9n":
                if remoteHIDVersion == 0x011B { return "G9N9N · 0x011B" }
                if let fw { return "G9N9N · FW \(fw)" }
                if remoteHIDVersion == 0x0110 { return "G9N9N · 0x0110" }
                return "G9N9N"
            case "gy3le":
                return "GY3LE · Streamer"
            case "google_tv_generic":
                return "Google TV"
            case "android_tv_g10":
                return "Remote G10"
            case "android_tv_g20s":
                return "G20S PRO"
            case "android_tv_ur02":
                return "UR02"
            case "android_tv_atvv":
                return "Android TV · ATVV"
            default:
                break
            }
        }

        if remoteHIDVersion == 0x011B {
            return "G9N9N · 0x011B"
        }
        return nil
    }

    var resolvedBtleReportLayout: BTLERemoteReportLayout {
        if let variant = remoteVariant?.lowercased() {
            if variant == "g9n9n_jieli_011b" {
                return .consumerReport2
            }
            if variant == "g9n9n_short_26_7"
                || variant == "g9n9n_short_26_0"
                || variant == "g9n9n_native_26_2"
                || variant == "g9n9n_0110" {
                return .indexedReport1
            }
        }
        if remoteHIDVersion == 0x011B {
            return .consumerReport2
        }
        if remoteHIDVersion == 0x0110 {
            return .indexedReport1
        }
        return .auto
    }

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
    @Published var shortcutTriggerMode: InputShortcutTriggerMode = .auto
    @Published private(set) var weTypeDiagnostic: WeTypeDiagnostic? = nil
    @Published var voiceModeIndex: Int = 0
    @Published var customWakeTitle: String = L10n.t("自定义…", "Custom…")
    @Published var customInputTitle: String = L10n.t("自定义…", "Custom…")

    @Published var launchAtLogin: Bool = false
    @Published var loginItemRequiresApproval: Bool = false
    @Published var appearanceMode: AppAppearanceMode = .system
    @Published var appLanguage: AppLanguage = L10n.currentPreference
    @Published var showMenuBarIcon: Bool = true
    @Published var playRecordingSounds: Bool = true
    @Published var recordingSoundTheme: RecordingSoundTheme = .crisp

    @Published var mappings: ButtonMappings
    @Published var quickNoteProvider: QuickNoteProvider = .appleNotes
    @Published var snapNoteShortcut: String? = nil
    @Published var snapNoteTagName: String = AppModel.defaultQuickNoteTagName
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
    var onLanguageChanged: (() -> Void)?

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
    static var defaultQuickNoteTagName: String {
        L10n.t(SnapNoteCoordinator.defaultTagName, "QuickNote")
    }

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
    static let inputShortcutTriggerModeKey = "inputShortcutTriggerMode"
    static let btleLogRecoveryEnabledKey = "btleLogButtonRecoveryEnabled"
    static let crossSourceDedupWindowSeconds: TimeInterval = 0.150
    static let unattributedRedactedRefreshThrottleSeconds: TimeInterval = 10.0

    static let uninstallKnownPreferenceKeys: [String] = [
        "keyboardWakeKey",
        "inputShortcutKey",
        inputShortcutTriggerModeKey,
        KeyboardSettings.followMigrationDoneKey,
        "remoteHybridGesture",
        "quickNoteProvider",
        "snapNoteNewShortcut",
        "snapNoteTagName",
        "snapNoteMCPEndpoint",
        "snapNoteMCPPort",
        "showMenuBarIcon",
        "playRecordingSounds",
        "recordingSoundTheme",
        "hasEverConnectedRemote",
        "hasSeenIMEOnboardingGuide",
        btleLogRecoveryEnabledKey,
        "appAppearanceMode",
        L10n.userDefaultsKey,
        "remoteButtonMappings.v1",
        "remoteButtonMappings.jieli011b.v1",
        KKInputDeviceCatalog.userDefaultsKey,
        AppUpdater.autoCheckKey,
        AppUpdater.autoInstallKey,
        LegacyPreferencesMigrator.migrationDoneKey
    ]

    private struct ButtonDedupKey: Hashable {
        let buttonID: String
        let isDown: Bool
    }

    private struct RecentButtonEvent {
        let source: ButtonEventSource
        let timestamp: TimeInterval
    }

    private let bluetoothProfileService: BluetoothLoggingProfileService
    private nonisolated(unsafe) let btleLogRecovery: BTLEServerLogRecovery
    private let btleDefaults: UserDefaults
    private let clock: () -> TimeInterval
    private var bleConnected: Bool = false
    private var recentButtonEvents: [ButtonDedupKey: RecentButtonEvent] = [:]
    private var lastUnattributedProfileRefreshAt: TimeInterval? = nil
    private var btleProfileCheckTask: Task<Void, Never>? = nil
    private let mappingStore: ButtonMappingStore
    private var loadedMappingProfile: ButtonMappingProfile = .standard
    private lazy var buttonDispatcher = ButtonActionDispatcher(
        mappings: mappings,
        send: { [weak self] message in
            guard let self else { throw NSError(domain: "kkMic", code: 21) }
            try self.sendHelperCommand(message)
            if message["type"] as? String == "post_key",
               message["target"] as? String == "escape" {
                if self.pendingColdStartVoiceWake && !self.isVoiceActive() {
                    self.cancelColdStartVoiceWake(disableEscapeCancel: true)
                    self.statusText = L10n.t("已取消收音", "Recording cancelled")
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
    private let customHoldDownSender: ((SystemShortcut) throws -> Void)?
    private let customHoldUpSender: (() -> Void)?
    private let heldInputShortcut: HeldSystemShortcut
    private let autoRefreshDevices: Bool
    private let weTypeDoctor: WeTypeConfigDoctor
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
            guard let self,
                  let uid = self.selectedDeviceUID?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !uid.isEmpty else {
                throw NSError(domain: "kkMic", code: 10, userInfo: [NSLocalizedDescriptionKey: L10n.t("未选择虚拟麦克风", "No virtual microphone selected")])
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
                throw NSError(
                    domain: "kkMic.MacMicrophone",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: Self.localizedDescription(for: error)]
                )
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
            var enriched = message
            if enriched["type"] as? String == "set_escape_cancel",
               enriched["enabled"] as? Bool == true,
               self.effectiveShortcutDeliveryMode == .hold {
                let inputDef = self.keyboardSettings.inputDefinition()
                if inputDef.modifiers.isEmpty && inputDef.systemShortcut.key == nil {
                    enriched["heldModifierKey"] = inputDef.keyName
                }
            }
            try self.sendHelperCommand(enriched)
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
        },
        deliveryModeProvider: { [weak self] in
            self?.effectiveShortcutDeliveryMode ?? .toggle
        },
        holdDown: { [weak self] in
            guard let self else { throw NSError(domain: "kkMic", code: 12) }
            try self.holdInputShortcutDown()
        },
        holdUp: { [weak self] in
            self?.releaseHeldInputShortcut()
        },
        clock: { [weak self] in
            self?.clock() ?? ProcessInfo.processInfo.systemUptime
        }
    )

    var effectiveShortcutDeliveryMode: ShortcutRelay.DeliveryMode {
        switch shortcutTriggerMode {
        case .toggle:
            return .toggle
        case .hold:
            return .hold
        case .auto:
            if weTypeDiagnostic?.isWeTypeRunning == true,
               weTypeDiagnostic?.detectedMode == .holdToTalk {
                return .hold
            }
            return .toggle
        }
    }

    var canConnect: Bool { !isSessionActive && isVirtualMicAvailable && !isDriverInstalling }
    var canDisconnect: Bool { isSessionActive }
    var canCaptureShortcut: Bool { !isRecording }
    var isControlsLocked: Bool { isRecording }
    var isVirtualMicAvailable: Bool {
        availableDevices.contains(where: { $0.uid == DriverInstaller.deviceUID })
    }
    var isJieLi011BRemote: Bool {
        remoteVariant?.lowercased() == "g9n9n_jieli_011b" || remoteHIDVersion == 0x011B
    }
    var activeMappingProfile: ButtonMappingProfile {
        isJieLi011BRemote ? .jieli011B : .standard
    }
    var defaultMappingsForActiveProfile: ButtonMappings {
        ButtonMappings.defaults(for: activeMappingProfile)
    }
    var isPhysicalVoiceKeyMappedToVoice: Bool {
        let singleIsVoice = mappings.buttons["09"]?.target == "toggleVoiceRecording"
        let hasDouble = mappings.doubleTapButtons["09"].map { $0.target != "none" } ?? false
        let hasLong = mappings.longPressButtons["09"].map { $0.target != "none" } ?? false
        return singleIsVoice && !hasDouble && !hasLong
    }
    var primaryVoiceButtonID: String? {
        let preferredOrder: [String] = isJieLi011BRemote ? ["07", "09"] : ["09", "07"]
        for id in preferredOrder {
            if mappings.buttons[id]?.target == "toggleVoiceRecording" {
                return id
            }
        }
        if let match = RemoteButton.all.first(where: { mappings.buttons[$0.id]?.target == "toggleVoiceRecording" }) {
            return match.id
        }
        if let match = RemoteButton.all.first(where: {
            mappings.doubleTapButtons[$0.id]?.target == "toggleVoiceRecording"
                || mappings.longPressButtons[$0.id]?.target == "toggleVoiceRecording"
        }) {
            return match.id
        }
        return nil
    }
    var primaryVoiceButtonName: String? {
        guard let id = primaryVoiceButtonID else { return nil }
        return RemoteButton.all.first(where: { $0.id == id })?.name
    }
    private var isDelayedHostOpenRemote: Bool {
        isJieLi011BRemote
    }
    private var pendingMappedVoiceToggleEarlyStart = false
    private let delayedPreWakeDelay: TimeInterval
    private var awaitingDelayedVoiceButtonOutcome = false
    private var pendingDelayedStartSound = false
    private var delayedPreWakeWork: DispatchWorkItem?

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
        [
            L10n.t("跟随语音软件快捷键", "Follow Voice App Shortcut"),
            L10n.t("不启用", "Disabled")
        ] + InputShortcut.choices.map(\.name) + [customWakeTitle]
    }

    var inputKeyTitles: [String] {
        InputShortcut.choices.map(\.name) + [customInputTitle]
    }

    static var voiceModeTitles: [String] {
        [
            L10n.t("按一次开始，再按一次结束", "Tap to start, tap again to stop"),
            L10n.t("短按切换，长按松开结束", "Tap to toggle, hold to talk")
        ]
    }

    init(
        autoRefreshDevices: Bool = true,
        updater: AppUpdater? = nil,
        audioOutput: RemoteAudioOutput? = nil,
        audioRouter customAudioRouter: AudioSourceRouter? = nil,
        commandSender: (([String: Any]) throws -> Void)? = nil,
        shortcutSender: (() throws -> Void)? = nil,
        holdDownSender: ((SystemShortcut) throws -> Void)? = nil,
        holdUpSender: (() -> Void)? = nil,
        heldShortcutPoster: HeldSystemShortcut.EventPoster? = nil,
        weTypeDoctor: WeTypeConfigDoctor = WeTypeConfigDoctor(),
        targetCapturingCheck: (() -> Bool)? = nil,
        coldStartWakeTimeout: TimeInterval = 3.5,
        delayedPreWakeDelay: TimeInterval = 0.12,
        bluetoothProfileService: BluetoothLoggingProfileService = BluetoothLoggingProfileService(),
        btleLogRecovery: BTLEServerLogRecovery = BTLEServerLogRecovery(),
        btleDefaults: UserDefaults = .standard,
        mappingDefaults: UserDefaults = .standard,
        clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        let resolvedUpdater = updater ?? AppUpdater.shared
        self.autoRefreshDevices = autoRefreshDevices
        self.updater = resolvedUpdater
        self.customCommandSender = commandSender
        self.customShortcutSender = shortcutSender
        self.customHoldDownSender = holdDownSender
        self.customHoldUpSender = holdUpSender
        if let heldShortcutPoster {
            self.heldInputShortcut = HeldSystemShortcut(poster: heldShortcutPoster)
        } else {
            self.heldInputShortcut = HeldSystemShortcut()
        }
        self.weTypeDoctor = weTypeDoctor
        self.customTargetCapturingCheck = targetCapturingCheck
        self.coldStartWakeTimeout = coldStartWakeTimeout
        self.delayedPreWakeDelay = delayedPreWakeDelay
        self.bluetoothProfileService = bluetoothProfileService
        self.btleLogRecovery = btleLogRecovery
        self.btleDefaults = btleDefaults
        self.mappingStore = ButtonMappingStore(defaults: mappingDefaults)
        self.loadedMappingProfile = .standard
        self.clock = clock
        if let customAudioRouter {
            self.audioRouter = customAudioRouter
        } else if let audioOutput {
            self.audioRouter = AudioSourceRouter(output: audioOutput, autoRefreshDevices: false)
        } else {
            let coreOutput = KKCoreAudioOutput()
            self.audioRouter = AudioSourceRouter(output: coreOutput, autoRefreshDevices: false)
        }
        let initialMappings = self.mappingStore.load(profile: .standard)
        self.mappings = initialMappings
        self.voiceModeIndex = 1
        keyboardSettings.migrateSameKeyWakeToFollowIfNeeded()
        self.isWakeFollowingInput = keyboardSettings.isWakeFollowingInput
        self.wakeSelectionIndex = keyboardSettings.wakeSelection(choices: InputShortcut.choices)
        self.inputSelectionIndex = keyboardSettings.inputSelection(choices: InputShortcut.choices)
        self.chosenInputShortcut = keyboardSettings.inputDefinition().systemShortcut
        self.shortcutTriggerMode = UserDefaults.standard.string(forKey: Self.inputShortcutTriggerModeKey)
            .flatMap(InputShortcutTriggerMode.init(rawValue:)) ?? .auto
        _ = self.voice.setRemoteGesture(.hybrid)
        if keyboardSettings.wakeDefinition() == nil {
            self.keyboardState = .disabled
            self.keyboardStatusText = L10n.t("未启用", "Disabled")
        } else {
            self.keyboardState = .stopped
            self.keyboardStatusText = L10n.t("未连接", "Disconnected")
        }
        let storedProvider = UserDefaults.standard.string(forKey: quickNoteProviderKey)
            .flatMap(QuickNoteProvider.init(rawValue:)) ?? .appleNotes
        self.quickNoteProvider = storedProvider
        self.snapNoteShortcut = UserDefaults.standard.string(forKey: snapShortcutKey)
        if let storedTag = UserDefaults.standard.string(forKey: snapTagKey),
           SnapNoteCoordinator.validTagName(storedTag) {
            self.snapNoteTagName = storedTag.trimmingCharacters(in: .whitespaces)
        } else {
            self.snapNoteTagName = Self.defaultQuickNoteTagName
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
        self.btleLogRecoveryEnabled = btleDefaults.bool(forKey: Self.btleLogRecoveryEnabledKey)

        let serviceStatus = SMAppService.mainApp.status
        self.launchAtLogin = (serviceStatus == .enabled)
        self.loginItemRequiresApproval = (serviceStatus == .requiresApproval)

        btleLogRecovery.onButtonEvent = { [weak self] event in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if event.isDown {
                    self.handleButtonDown(event.buttonID, source: .btleLog)
                } else {
                    self.handleButtonUp(event.buttonID, source: .btleLog)
                }
            }
        }
        btleLogRecovery.onRedactedObserved = { [weak self] attributed in
            Task { @MainActor [weak self] in
                self?.handleBtleRedactedObserved(attributed: attributed)
            }
        }
        btleLogRecovery.onStateChange = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if !self.btleLogRecoveryEnabled && state != .disabled {
                    return
                }
                if self.btlePrivateDataRedacted && state == .active {
                    return
                }
                self.btleLogRecoveryState = state
            }
        }

        bridge.onStatus = { [weak self] text in
            self?.statusText = text
        }
        bridge.onMessage = { [weak self] message in
            self?.handleHelperMessage(message)
        }
        buttonDispatcher.createSnapNote = { [weak self] in
            self?.createSnapNote()
        }
        buttonDispatcher.toggleVoice = { [weak self] in
            self?.triggerMappedVoiceToggle()
        }
        buttonDispatcher.skipNativeVoiceButtonSingleTap = true
        self.selectedMacMicUID = audioRouter.selectedMacMicUID
        audioRouter.onPermissionDenied = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.requiredPermission = "microphone"
                self.currentAudioSource = nil
                self.voice.audioFailed(L10n.t("需要麦克风权限", "Microphone permission required"))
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
        if btleLogRecoveryEnabled {
            refreshBluetoothLoggingProfileStatus()
        }
        if autoRefreshDevices {
            refreshDevices()
            installAudioDevicesListener()
        }
        refreshWeTypeDiagnostic()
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
        alert.messageText = L10n.t("有未保存的修改", "Unsaved Changes")
        alert.informativeText = L10n.t("是否在离开当前页面前保存修改？", "Do you want to save your changes before leaving this page?")
        alert.addButton(withTitle: L10n.t("保存", "Save"))
        alert.addButton(withTitle: L10n.t("不保存", "Don't Save"))
        alert.addButton(withTitle: L10n.t("取消", "Cancel"))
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
            statusText = L10n.f("读取音频设备失败：%@", "Failed to load audio devices: %@", String(describing: error))
        }
        refreshMacMics()
        reconcileDriverStatusAfterDeviceRefresh()
        refreshWeTypeDiagnostic()
    }

    func reconcileDriverStatusAfterDeviceRefresh() {
        if isVirtualMicAvailable {
            driverRecoveryTask?.cancel()
            driverRecoveryTask = nil
            driverInstallError = nil
            let wasWaitingAutoConnect = pendingAutoConnectAfterDriverInstall
            pendingAutoConnectAfterDriverInstall = false

            if let msg = driverInstallMessage,
               msg.contains("正在等待") || msg.contains("已卸载")
                || msg.localizedCaseInsensitiveContains("waiting")
                || msg.localizedCaseInsensitiveContains("uninstalled") {
                driverInstallMessage = wasWaitingAutoConnect ? L10n.t("kkMic 驱动已就绪", "kkMic driver is ready") : nil
            }
            if !isSessionActive,
               statusText == "需要安装 kkMic"
                || statusText == "需要安装 kkMic 虚拟麦克风驱动"
                || statusText == "正在等待虚拟麦克风就绪…"
                || statusText == "kkMic driver required"
                || statusText == "kkMic virtual mic driver required"
                || statusText == "Waiting for virtual microphone…" {
                statusText = wasWaitingAutoConnect
                    ? L10n.t("kkMic 驱动已就绪", "kkMic driver is ready")
                    : L10n.t("未连接", "Disconnected")
            }
            if wasWaitingAutoConnect && canConnect {
                connect()
            }
        } else if !isDriverInstalling {
            if let msg = driverInstallMessage,
               msg == "kkMic 已就绪" || msg == "kkMic 驱动已就绪"
                || msg == "kkMic is ready" || msg == "kkMic driver is ready" {
                driverInstallMessage = nil
            }
            if statusText == "kkMic 已安装" || statusText == "kkMic 驱动已就绪"
                || statusText == "kkMic installed" || statusText == "kkMic driver is ready" {
                statusText = L10n.t("需要安装 kkMic 虚拟麦克风驱动", "kkMic virtual mic driver required")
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
            self.driverInstallMessage = L10n.t(
                "驱动文件已写入，但系统音频服务尚未加载完成，请点击「刷新」或重启电脑",
                "Driver installed, but macOS audio hasn't loaded yet. Click Refresh or restart your Mac."
            )
            self.statusText = L10n.t("等待系统加载虚拟麦克风", "Waiting for system to load virtual mic")
        }
    }

    func selectVirtualDevice(at index: Int) {
        guard availableDevices.indices.contains(index) else { return }
        selectedDeviceIndex = index
        selectedDeviceUID = availableDevices[index].uid
        refreshWeTypeDiagnostic()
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
        if selectedMacMicUID.isEmpty {
            return L10n.t("系统默认", "System Default")
        }
        if let match = availableMacMics.first(where: { $0.uid == selectedMacMicUID }) {
            return match.displayName
        }
        return L10n.t("系统默认", "System Default")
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
            statusText = L10n.t("收音中，无法安装驱动", "Cannot install driver while recording")
            return
        }
        driverRecoveryTask?.cancel()
        driverRecoveryTask = nil
        pendingAutoConnectAfterDriverInstall = false
        isDriverInstalling = true
        driverInstallError = nil
        driverInstallMessage = reinstall
            ? L10n.t("正在重新安装 kkMic…", "Reinstalling kkMic driver…")
            : L10n.t("正在安装 kkMic…", "Installing kkMic driver…")
        statusText = driverInstallMessage ?? L10n.t("正在安装驱动…", "Installing driver…")

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await DriverInstaller.install()
                self.isDriverInstalling = false
                self.refreshDevices()
                if self.isVirtualMicAvailable {
                    self.driverInstallError = nil
                    self.driverInstallMessage = L10n.t("kkMic 驱动已就绪", "kkMic driver is ready")
                    self.statusText = L10n.t("kkMic 驱动已就绪", "kkMic driver is ready")
                    if autoConnectAfterInstall && self.canConnect {
                        self.connect()
                    }
                } else {
                    self.driverInstallError = nil
                    self.driverInstallMessage = L10n.t(
                        "驱动文件已写入，正在等待系统音频服务恢复…",
                        "Driver installed, waiting for macOS audio service to recover…"
                    )
                    self.statusText = L10n.t("正在等待虚拟麦克风就绪…", "Waiting for virtual microphone…")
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
            statusText = L10n.t("收音中，无法卸载", "Cannot uninstall while recording")
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.t("卸载 kkMic 驱动或应用", "Uninstall kkMic Driver or App")
        alert.informativeText = L10n.t(
            "卸载后请在语音输入软件（豆包 / Vokie 等）中将麦克风改回「系统默认」，以免语音软件录不到声音。",
            "After uninstalling, switch your voice dictation app's microphone back to System Default so it continues recording normally."
        )
        alert.addButton(withTitle: L10n.t("仅卸载驱动", "Uninstall Driver Only"))
        alert.addButton(withTitle: L10n.t("彻底卸载 kkMic", "Uninstall kkMic Completely"))
        alert.addButton(withTitle: L10n.t("取消", "Cancel"))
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
            statusText = L10n.t("收音中，无法卸载驱动", "Cannot uninstall driver while recording")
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
        driverInstallMessage = L10n.t("正在卸载 kkMic…", "Uninstalling kkMic driver…")
        statusText = L10n.t("正在卸载 kkMic…", "Uninstalling kkMic driver…")

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await DriverInstaller.uninstall()
                self.refreshDevices()
                self.isDriverInstalling = false
                self.driverInstallError = nil
                self.driverInstallMessage = L10n.t(
                    "已卸载驱动（请将语音软件麦克风改回系统默认）",
                    "Driver uninstalled (switch your voice app mic back to System Default)"
                )
                self.statusText = L10n.t("已卸载 kkMic", "kkMic driver uninstalled")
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
            statusText = L10n.t("收音中，无法卸载", "Cannot uninstall while recording")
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
        driverInstallMessage = L10n.t("正在彻底卸载 kkMic…", "Uninstalling kkMic completely…")
        statusText = L10n.t("正在彻底卸载 kkMic…", "Uninstalling kkMic completely…")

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
                let knownKeys = Self.uninstallKnownPreferenceKeys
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
        statusText = L10n.t("需要安装 kkMic", "kkMic driver required")
        let alert = NSAlert()
        alert.messageText = L10n.t("需要安装 kkMic 才能使用", "Install kkMic Virtual Microphone Driver")
        alert.informativeText = L10n.t(
            "点击「安装」并授权管理员权限，即可完成内置虚拟麦克风驱动安装。",
            "Click Install and grant administrator permission to install the built-in virtual microphone driver."
        )
        alert.addButton(withTitle: L10n.t("安装", "Install"))
        alert.addButton(withTitle: L10n.t("稍后", "Later"))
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
        deviceLoadFailed
            ? L10n.t("读取设备失败", "Failed to load devices")
            : L10n.t("无可用虚拟麦克风", "No virtual microphone available")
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
        loadedMappingProfile = activeMappingProfile
        let profileDefaults = defaultMappingsForActiveProfile
        mappings = profileDefaults
        buttonDispatcher.mappings = profileDefaults
        _ = voice.setRemoteGesture(.hybrid)
        _ = voice.setKeyboardPassThrough(false)
        requiredPermission = nil
        isRemoteInStandby = false
        isSessionActive = true
        connectionPhase = .connecting
        refreshWeTypeDiagnostic()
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

    private func holdInputShortcutDown() throws {
        if let customHoldDownSender {
            try customHoldDownSender(chosenInputShortcut)
        } else {
            try heldInputShortcut.press(chosenInputShortcut)
        }
    }

    private func releaseHeldInputShortcut() {
        if let customHoldUpSender {
            customHoldUpSender()
        } else {
            heldInputShortcut.release()
        }
    }

    func setShortcutTriggerMode(_ mode: InputShortcutTriggerMode) {
        shortcutTriggerMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: Self.inputShortcutTriggerModeKey)
        refreshWeTypeDiagnostic()
    }

    func refreshWeTypeDiagnostic() {
        let trimmedUID = selectedDeviceUID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let expectedUID = (trimmedUID?.isEmpty == false) ? trimmedUID! : DriverInstaller.deviceUID
        let next = weTypeDoctor.diagnose(
            expectedMicUID: expectedUID,
            inputDefinition: keyboardSettings.inputDefinition()
        )
        if weTypeDiagnostic != next {
            weTypeDiagnostic = next
        }
    }

    private func refreshAutoShortcutModeBeforeVoiceStart() {
        guard shortcutTriggerMode == .auto else { return }
        refreshWeTypeDiagnostic()
    }

    private func prewarmRecordingSoundsIfNeeded() {
        guard autoRefreshDevices, playRecordingSounds else { return }
        let theme = recordingSoundTheme
        Task { @MainActor in
            SoundCuePlayer.shared.prewarm(theme: theme)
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
            statusText = L10n.t("正在创建闪念笔记，稍后再试", "Creating quick note, please wait")
            return
        }
        let wasAlreadyPending = pendingColdStartVoiceWake
        pendingColdStartVoiceWake = true
        if buttonHeld {
            coldStartVoiceButtonHeld = true
        }
        coldStartAutoTriggeredAt = nil
        ignoringColdStartEchoRelease = false
        statusText = L10n.t("正在唤醒遥控器收音…", "Waking remote microphone…")
        if !wasAlreadyPending {
            try? sendHelperCommand(["type": "set_escape_cancel", "enabled": true])
        }
        coldStartWakeTimeoutWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.pendingColdStartVoiceWake else { return }
            self.cancelColdStartVoiceWake(disableEscapeCancel: true)
            if !self.voiceChannelReady && !self.isVoiceActive() {
                self.statusText = L10n.t(
                    "遥控器语音通道连接超时，请再按一次语音键",
                    "Remote voice channel timed out — press the voice button again"
                )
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
                keyboardStatusText = L10n.t("未启用", "Disabled")
            } else {
                keyboardState = .stopped
                keyboardStatusText = L10n.t("未连接", "Disconnected")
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
        refreshWeTypeDiagnostic()
    }

    func promptCustomInputShortcut() {
        guard canCaptureShortcut else { return }
        if let value = promptShortcutSafely(previous: keyboardSettings.inputDefinition(), globalWake: false) {
            keyboardSettings.saveInputDefinition(value)
        }
        inputSelectionIndex = keyboardSettings.inputSelection(choices: InputShortcut.choices)
        chosenInputShortcut = keyboardSettings.inputDefinition().systemShortcut
        syncWakeShortcutState(reloadHelper: keyboardSettings.isWakeFollowingInput)
        refreshWeTypeDiagnostic()
    }

    private func syncWakeShortcutState(reloadHelper: Bool) {
        let choices = InputShortcut.choices
        isWakeFollowingInput = keyboardSettings.isWakeFollowingInput
        wakeSelectionIndex = keyboardSettings.wakeSelection(choices: choices)
        updateCustomShortcutTitles()
        if !isSessionActive {
            if keyboardSettings.wakeDefinition() == nil {
                keyboardState = .disabled
                keyboardStatusText = L10n.t("未启用", "Disabled")
            } else {
                keyboardState = .stopped
                keyboardStatusText = L10n.t("未连接", "Disconnected")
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
            customWakeTitle = L10n.f("自定义：%@", "Custom: %@", definition.displayString)
        } else {
            customWakeTitle = L10n.t("自定义…", "Custom…")
        }
        if keyboardSettings.inputSelection(choices: choices) == choices.count {
            customInputTitle = L10n.f("自定义：%@", "Custom: %@", keyboardSettings.inputDefinition().displayString)
        } else {
            customInputTitle = L10n.t("自定义…", "Custom…")
        }
    }

    // MARK: - Language, Appearance, Menu Bar & Login Item

    func setAppLanguage(_ language: AppLanguage) {
        UserDefaults.standard.set(language.rawValue, forKey: L10n.userDefaultsKey)
        appLanguage = language
        updateCustomShortcutTitles()
        if UserDefaults.standard.string(forKey: snapTagKey) == nil {
            snapNoteTagName = Self.defaultQuickNoteTagName
        }
        if keyboardSettings.wakeDefinition() == nil {
            keyboardStatusText = L10n.t("未启用", "Disabled")
        } else if !isSessionActive {
            keyboardStatusText = L10n.t("未连接", "Disconnected")
        } else {
            keyboardStatusText = keyboardStatus.text
        }
        if !isDriverInstalling {
            switch connectionPhase {
            case .disconnected:
                if statusText == "等待系统加载虚拟麦克风" || statusText == "Waiting for system to load virtual mic" {
                    statusText = L10n.t("等待系统加载虚拟麦克风", "Waiting for system to load virtual mic")
                } else if !isVirtualMicAvailable && !deviceLoadFailed
                    && (statusText == "需要安装 kkMic"
                        || statusText == "需要安装 kkMic 虚拟麦克风驱动"
                        || statusText == "kkMic driver required"
                        || statusText == "kkMic virtual mic driver required") {
                    statusText = L10n.t("需要安装 kkMic 虚拟麦克风驱动", "kkMic virtual mic driver required")
                } else {
                    statusText = L10n.t("未连接", "Disconnected")
                }
            case .connecting:
                statusText = L10n.t("等待系统蓝牙连接遥控器…", "Waiting for Bluetooth remote…")
            case .standby:
                statusText = hasEverConnectedRemote
                    ? L10n.t("遥控器离线（使用备用麦克风）", "Remote offline (using backup mic)")
                    : L10n.t("未发现遥控器", "No remote found")
            case .keysConnected:
                statusText = L10n.t("已检测到遥控器按键，正在连接语音通道…", "Remote buttons detected, connecting voice channel…")
            case .voiceReady:
                statusText = L10n.t("已连接", "Connected")
            case .recording:
                statusText = recordingFrames > 0
                    ? L10n.f("收音中（%d 帧）", "Recording (%d frames)", recordingFrames)
                    : L10n.t("收音中", "Recording")
            case .permissionRequired(let perm):
                statusText = permissionTitle(for: perm)
            case .error:
                break
            }
            if let msg = driverInstallMessage {
                if msg == "kkMic 已就绪" || msg == "kkMic 驱动已就绪"
                    || msg == "kkMic is ready" || msg == "kkMic driver is ready" {
                    driverInstallMessage = L10n.t("kkMic 驱动已就绪", "kkMic driver is ready")
                } else if msg.contains("尚未加载完成") || msg.localizedCaseInsensitiveContains("hasn't loaded") {
                    driverInstallMessage = L10n.t(
                        "驱动文件已写入，但系统音频服务尚未加载完成，请点击「刷新」或重启电脑",
                        "Driver installed, but macOS audio hasn't loaded yet. Click Refresh or restart your Mac."
                    )
                } else if msg.contains("正在等待") || msg.localizedCaseInsensitiveContains("waiting") {
                    driverInstallMessage = L10n.t(
                        "驱动文件已写入，正在等待系统音频服务恢复…",
                        "Driver installed, waiting for macOS audio service to recover…"
                    )
                } else if msg.contains("已卸载") || msg.localizedCaseInsensitiveContains("uninstalled") {
                    driverInstallMessage = L10n.t(
                        "已卸载驱动（请将语音软件麦克风改回系统默认）",
                        "Driver uninstalled (switch your voice app mic back to System Default)"
                    )
                }
            }
        }
        onLanguageChanged?()
    }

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
            prewarmRecordingSoundsIfNeeded()
            SoundCuePlayer.shared.play(.start, theme: recordingSoundTheme)
        }
    }

    func setRecordingSoundTheme(_ theme: RecordingSoundTheme) {
        recordingSoundTheme = theme
        UserDefaults.standard.set(theme.rawValue, forKey: recordingSoundThemeKey)
        prewarmRecordingSoundsIfNeeded()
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
                statusText = L10n.t("需在系统设置「登录项」中允许", "Approve kkMic in System Settings › Login Items")
            }
        } catch {
            let current = SMAppService.mainApp.status
            launchAtLogin = current == .enabled
            loginItemRequiresApproval = current == .requiresApproval
            statusText = L10n.f("开机启动设置失败：%@", "Failed to update Launch at Login: %@", error.localizedDescription)
        }
    }

    // MARK: - Connection & SnapNote

    func connect() {
        guard !isSessionActive else { return }
        guard isVirtualMicAvailable else {
            statusText = L10n.t("需要安装 kkMic", "kkMic driver required")
            return
        }
        guard !isDriverInstalling else { return }
        guard let resourceURL = Bundle.main.resourceURL else {
            statusText = L10n.t("找不到应用资源。", "Application resources not found.")
            return
        }
        let index = selectedDeviceIndex
        selectedDeviceUID = availableDevices.indices.contains(index) ? availableDevices[index].uid : nil
        chosenInputShortcut = keyboardSettings.inputDefinition().systemShortcut
        let wakeDefinition = keyboardSettings.wakeDefinition()
        guard voice.setRemoteGesture(.hybrid) else {
            statusText = L10n.t("收音中，无法操作", "Unavailable while recording")
            return
        }
        // Start the remote audio route before Vokie receives its toggle. Passing
        // through the physical key can make Vokie open the input before CoreAudio
        // has attached to the virtual microphone, which yields an empty recording.
        let passThrough = false
        guard voice.setKeyboardPassThrough(passThrough) else {
            statusText = L10n.t("收音中，无法操作", "Unavailable while recording")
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
            syncVoiceKeyHelperGate()
            prewarmRecordingSoundsIfNeeded()
            if !hasEverConnectedRemote {
                try? bridge.send(["type": "scan_remote", "duration": 60])
            }
        } catch {
            keyboardStatus.receive(["type": "helper_process_exited"])
            if keyboardSettings.wakeDefinition() == nil {
                keyboardState = .disabled
                keyboardStatusText = L10n.t("未启用", "Disabled")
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
            statusText = L10n.t("正在搜索遥控器…", "Scanning for remote…")
        }
        try? sendHelperCommand(["type": "scan_remote", "duration": duration])
    }

    func disconnect() {
        pendingMappedVoiceToggleEarlyStart = false
        cancelDelayedPreWake()
        pendingDelayedStartSound = false
        stopInputAppWatchdog()
        snapTask?.cancel()
        if let adapter = snapAdapter { Task { await adapter.helperDisconnected() } }
        snapAdapter = nil
        voice.cancel()
        cancelColdStartVoiceWake(disableEscapeCancel: true)
        voice.setReady(false)
        releaseHeldInputShortcut()
        _ = audioRouter.endSession()
        currentAudioSource = nil
        stopBtleLogRecoveryForTeardown()
        bridge.stop()
    }

    func shutdown() {
        disconnect()
        releaseHeldInputShortcut()
    }

    // MARK: - Bluetooth Log Button Recovery

    func setBtleLogRecoveryEnabled(_ enabled: Bool) {
        btleLogRecoveryEnabled = enabled
        btleDefaults.set(enabled, forKey: Self.btleLogRecoveryEnabledKey)
        if enabled {
            reconcileBtleLogRecovery()
            refreshBluetoothLoggingProfileStatus()
        } else {
            btleProfileCheckTask?.cancel()
            btleProfileCheckTask = nil
            isCheckingBtleProfile = false
            btlePrivateDataRedacted = false
            btleLogRecovery.clearRedactedLatch()
            btleLogRecovery.stop(reasonState: .disabled)
            btleLogRecoveryState = .disabled
        }
    }

    func refreshBluetoothLoggingProfileStatus() {
        btleProfileCheckTask?.cancel()
        btleProfileCheckTask = Task { @MainActor [weak self] in
            await self?.refreshBluetoothLoggingProfileStatusAsync()
        }
    }

    func refreshBluetoothLoggingProfileStatusAsync() async {
        isCheckingBtleProfile = true
        let status = await bluetoothProfileService.checkStatus()
        guard !Task.isCancelled else {
            isCheckingBtleProfile = false
            return
        }
        btleProfileStatus = status
        isCheckingBtleProfile = false
        reconcileBtleLogRecovery()
    }

    func installBluetoothLoggingProfile() {
        let opened = bluetoothProfileService.openBundledProfile()
        if !opened {
            statusText = L10n.t(
                "未找到蓝牙日志描述文件",
                "Bluetooth logging profile not found"
            )
        }
    }

    func openBluetoothDeviceManagementSettings() {
        _ = bluetoothProfileService.openDeviceManagementSettings()
    }

    func recheckAfterPrivateDataRedaction() {
        btlePrivateDataRedacted = false
        btleLogRecovery.clearRedactedLatch()
        reconcileBtleLogRecovery()
        refreshBluetoothLoggingProfileStatus()
    }

    func handleBtleRedactedObserved(attributed: Bool) {
        if attributed {
            btlePrivateDataRedacted = true
            btleLogRecoveryState = .pausedPrivateDataRedacted
            reconcileBtleLogRecovery()
        } else {
            let now = clock()
            if let last = lastUnattributedProfileRefreshAt,
               (now - last) < Self.unattributedRedactedRefreshThrottleSeconds {
                return
            }
            lastUnattributedProfileRefreshAt = now
            refreshBluetoothLoggingProfileStatus()
        }
    }

    func reconcileBtleLogRecovery() {
        btleLogRecovery.updateTarget(
            peripheralUUID: connectedPeripheralUUID,
            layout: resolvedBtleReportLayout,
            nativeSingleKeyConfirmed: nativeSingleKeyHIDConfirmed
        )

        guard btleLogRecoveryEnabled else {
            btleLogRecovery.stop(reasonState: .disabled)
            btleLogRecoveryState = .disabled
            return
        }

        if btlePrivateDataRedacted {
            btleLogRecovery.stop(reasonState: .pausedPrivateDataRedacted)
            btleLogRecoveryState = .pausedPrivateDataRedacted
            return
        }

        guard btleProfileStatus == .installed else {
            btleLogRecovery.stop(reasonState: .waitingForProfile)
            btleLogRecoveryState = .waitingForProfile
            return
        }

        if nativeSingleKeyHIDConfirmed {
            btleLogRecovery.stop(reasonState: .disabled)
            btleLogRecoveryState = .disabled
            return
        }

        guard connectedPeripheralUUID != nil else {
            btleLogRecovery.stop(reasonState: .waitingForRemote)
            btleLogRecoveryState = .waitingForRemote
            return
        }

        btleLogRecovery.start(profileStatus: btleProfileStatus)
    }

    private func stopBtleLogRecoveryForTeardown() {
        btleProfileCheckTask?.cancel()
        btleProfileCheckTask = nil
        isCheckingBtleProfile = false
        bleConnected = false
        clearRemoteMetadata(keepPeripheralUUID: false)
        recentButtonEvents.removeAll()
        btleLogRecovery.stop(reasonState: .disabled)
        // Drain pending async work on BTLEServerLogRecovery's serial queue so teardown is deterministic
        // and no background queue block retains the final reference during deallocation.
        _ = btleLogRecovery.state
        btleLogRecoveryState = .disabled
    }

    private var isKnownShortReportBatch: Bool {
        if remoteRequiresBtleLogRecovery {
            return true
        }
        if let variant = remoteVariant?.lowercased(),
           variant == "g9n9n_jieli_011b"
            || variant == "g9n9n_short_26_7"
            || variant == "g9n9n_short_26_0" {
            return true
        }
        if remoteHIDVersion == 0x011B {
            return true
        }
        return false
    }

    private func applyRemoteMetadata(from message: [String: Any]) {
        if let rawUUID = (message["peripheralUuid"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           let parsedUUID = UUID(uuidString: rawUUID) {
            if connectedPeripheralUUID != parsedUUID {
                nativeSingleKeyHIDConfirmed = false
                connectedPeripheralUUID = parsedUUID
            }
        }
        if let name = Self.nonEmptyString(message["name"]) ?? Self.nonEmptyString(message["product"]) {
            remoteProductName = name
        }
        if let family = Self.nonEmptyString(message["modelFamily"]) {
            remoteModelFamily = family
        }
        if let variant = Self.nonEmptyString(message["variant"]) {
            remoteVariant = variant
        }
        if let manufacturer = Self.nonEmptyString(message["manufacturer"]) {
            remoteManufacturer = manufacturer
        }
        if let modelNumber = Self.nonEmptyString(message["modelNumber"]) {
            remoteModelNumber = modelNumber
        }
        if let firmware = Self.nonEmptyString(message["firmwareRevision"]) {
            remoteFirmwareRevision = firmware
        }
        if let hardware = Self.nonEmptyString(message["hardwareRevision"]) {
            remoteHardwareRevision = hardware
        }
        if let vendorID = Self.integerValue(message["vendorId"]) {
            remoteVendorID = vendorID
        }
        if let productID = Self.integerValue(message["productId"]) {
            remoteProductID = productID
        }
        if let hidVersion = Self.integerValue(message["hidVersion"]) ?? Self.integerValue(message["versionNumber"]) {
            remoteHIDVersion = hidVersion
        }
        if let requires = message["requiresBtleLogRecovery"] as? Bool {
            remoteRequiresBtleLogRecovery = requires
        } else if let number = message["requiresBtleLogRecovery"] as? NSNumber {
            remoteRequiresBtleLogRecovery = number.boolValue
        } else if let variant = remoteVariant?.lowercased(),
                  variant == "g9n9n_jieli_011b"
                    || variant == "g9n9n_short_26_7"
                    || variant == "g9n9n_short_26_0" {
            remoteRequiresBtleLogRecovery = true
        }
        syncActiveMappingProfileIfNeeded()
    }

    private func clearRemoteMetadata(keepPeripheralUUID: Bool) {
        if !keepPeripheralUUID {
            connectedPeripheralUUID = nil
        }
        remoteModelFamily = nil
        remoteVariant = nil
        remoteManufacturer = nil
        remoteModelNumber = nil
        remoteFirmwareRevision = nil
        remoteHardwareRevision = nil
        remoteHIDVersion = nil
        remoteVendorID = nil
        remoteProductID = nil
        remoteProductName = nil
        remoteRequiresBtleLogRecovery = false
        nativeSingleKeyHIDConfirmed = false
        syncActiveMappingProfileIfNeeded()
    }

    private func syncActiveMappingProfileIfNeeded() {
        let targetProfile = activeMappingProfile
        guard targetProfile != loadedMappingProfile else { return }
        loadedMappingProfile = targetProfile
        let reloaded = mappingStore.load(profile: targetProfile)
        mappings = reloaded
        buttonDispatcher.mappings = reloaded
        syncVoiceKeyHelperGate()
    }

    private func syncVoiceKeyHelperGate() {
        guard isSessionActive || customCommandSender != nil else { return }
        try? sendHelperCommand([
            "type": "set_voice_key_enabled",
            "enabled": isPhysicalVoiceKeyMappedToVoice
        ])
    }

    private static func nonEmptyString(_ value: Any?) -> String? {
        guard let str = value as? String else { return nil }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func integerValue(_ value: Any?) -> Int? {
        if let intVal = value as? Int {
            return intVal
        }
        if let num = value as? NSNumber {
            return num.intValue
        }
        return nil
    }

    private static func parseButtonEventSource(_ raw: Any?) -> ButtonEventSource {
        switch raw as? String {
        case "btle_log":
            return .btleLog
        case "atvv":
            return .atvv
        default:
            return .hid
        }
    }

    func handleButtonDown(_ buttonID: String, source: ButtonEventSource) {
        let upper = buttonID.uppercased()
        guard !upper.isEmpty else { return }

        if source == .hid && upper != "09" && !isKnownShortReportBatch {
            if !nativeSingleKeyHIDConfirmed {
                nativeSingleKeyHIDConfirmed = true
                reconcileBtleLogRecovery()
            }
        }

        let now = clock()
        let key = ButtonDedupKey(buttonID: upper, isDown: true)
        if let previous = recentButtonEvents[key],
           previous.source != source,
           (now - previous.timestamp) < Self.crossSourceDedupWindowSeconds {
            return
        }
        recentButtonEvents[key] = RecentButtonEvent(source: source, timestamp: now)

        if source == .btleLog && !voiceChannelReady && isSessionActive {
            try? sendHelperCommand(["type": "scan_remote", "duration": 20])
        }

        lastPressedButtonID = upper
        if upper == "09", isPhysicalVoiceKeyMappedToVoice {
            if voiceChannelReady {
                coldStartAutoTriggeredAt = nil
            } else {
                armColdStartVoiceWake()
            }
        }
        buttonDispatcher.down(upper)
    }

    func handleButtonUp(_ buttonID: String, source: ButtonEventSource) {
        let upper = buttonID.uppercased()
        guard !upper.isEmpty else { return }

        let now = clock()
        let key = ButtonDedupKey(buttonID: upper, isDown: false)
        if let previous = recentButtonEvents[key],
           previous.source != source,
           (now - previous.timestamp) < Self.crossSourceDedupWindowSeconds {
            return
        }
        recentButtonEvents[key] = RecentButtonEvent(source: source, timestamp: now)

        if lastPressedButtonID == upper {
            lastPressedButtonID = nil
        }
        if upper == "09", isPhysicalVoiceKeyMappedToVoice, coldStartVoiceButtonHeld {
            coldStartVoiceButtonHeld = false
            if !pendingColdStartVoiceWake && isVoiceActive() {
                voice.release(.remote)
                syncVoicePhase()
            }
        }
        buttonDispatcher.up(upper)
    }

    func applyMappings(_ newMappings: ButtonMappings) throws {
        let profile = activeMappingProfile
        try mappingStore.save(newMappings, profile: profile)
        loadedMappingProfile = profile
        mappings = newMappings
        buttonDispatcher.mappings = newMappings
        syncVoiceKeyHelperGate()
    }

    func pickSnapNoteShortcut(currentEncoded: String? = nil) -> String? {
        guard canCaptureShortcut else {
            statusText = L10n.t("收音中，无法修改", "Cannot edit while recording")
            return nil
        }
        let source = currentEncoded ?? UserDefaults.standard.string(forKey: snapShortcutKey)
        let previous = source.flatMap(ShortcutDefinition.init(encoded:))
        guard let selected = promptShortcutSafely(previous: previous, globalWake: false),
              SnapNoteCoordinator.validShortcut(selected.encoded) else {
            statusText = L10n.t("新建快捷键需包含修饰键", "Shortcut must include a modifier key")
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
            statusText = L10n.t("收音中，无法修改", "Cannot edit while recording")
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
            statusText = L10n.t("收音中，无法修改", "Cannot edit while recording")
            return false
        }
        let resolvedTag = tagName.trimmingCharacters(in: .whitespaces)
        guard SnapNoteCoordinator.validTagName(resolvedTag) else {
            statusText = L10n.t("标签需为 1–20 字单行文字", "Tag must be 1–20 single-line characters")
            return false
        }

        switch provider {
        case .appleNotes:
            UserDefaults.standard.set(provider.rawValue, forKey: quickNoteProviderKey)
            UserDefaults.standard.set(resolvedTag, forKey: snapTagKey)
            quickNoteProvider = provider
            snapNoteTagName = resolvedTag
            statusText = L10n.t("已保存", "Saved")
            return true

        case .snapNote:
            let portCandidate = (mcpPort ?? snapNoteMCPPort).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let parsedPort = Int(portCandidate), (1...65535).contains(parsedPort) else {
                statusText = L10n.t("端口号无效（需为 1–65535）", "Invalid port number (must be 1–65535)")
                return false
            }
            let rawEndpoint = mcpEndpoint ?? snapNoteMCPEndpoint
            let endpointWithPort = Self.applyingPort(String(parsedPort), to: rawEndpoint) ?? rawEndpoint
            guard let normalized = Self.normalizeMCPEndpoint(endpointWithPort, fallbackPort: parsedPort) else {
                statusText = L10n.t("MCP 地址无效，请检查格式", "Invalid MCP URL format")
                return false
            }
            do {
                if !token.isEmpty {
                    try snapTokenStore.save(token)
                    hasSnapNoteToken = true
                }
                guard let encoded = shortcutEncoded,
                      SnapNoteCoordinator.validShortcut(encoded) else {
                    statusText = L10n.t("新建快捷键需包含修饰键", "Shortcut must include a modifier key")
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
                statusText = L10n.t("已保存", "Saved")
                return true
            } catch {
                statusText = L10n.f("Token 保存失败：%@", "Failed to save token: %@", error.localizedDescription)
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
            : Self.defaultQuickNoteTagName

        if quickNoteProvider == .appleNotes {
            guard snapTask == nil else { statusText = L10n.t("正在新建备忘录…", "Creating Apple Note…"); return }
            guard isSessionActive else { statusText = L10n.t("未连接遥控器", "Remote not connected"); return }
            guard case .idle = voice.phase else { statusText = L10n.t("收音中，无法操作", "Unavailable while recording"); return }
            do {
                statusText = L10n.t("正在新建备忘录…", "Creating Apple Note…")
                try bridge.send([
                    "type": "post_key",
                    "target": "appleNotesNewNote",
                    "actionId": UUID().uuidString.lowercased(),
                    "tag": tagName
                ])
            } catch {
                statusText = L10n.f("新建备忘录失败：%@", "Failed to create Apple Note: %@", error.localizedDescription)
            }
            return
        }

        guard snapTask == nil else { statusText = L10n.t("正在创建闪念笔记…", "Creating SnapNote…"); return }
        guard let adapter = snapAdapter else { statusText = L10n.t("未连接遥控器", "Remote not connected"); return }
        guard case .idle = voice.phase else { statusText = L10n.t("收音中，无法操作", "Unavailable while recording"); return }
        guard let shortcut = UserDefaults.standard.string(forKey: snapShortcutKey) else {
            statusText = L10n.t("未设置闪念笔记快捷键", "SnapNote shortcut not configured")
            return
        }
        let endpointURL = Self.normalizeMCPEndpoint(snapNoteMCPEndpoint)?.url ?? SnapNoteLocalTransport.endpoint
        do {
            guard let token = try snapTokenStore.load() else {
                statusText = L10n.t("未配置闪念笔记 Token", "SnapNote token not configured")
                return
            }
            let client = try SnapNoteMCPClient(token: token, endpoint: endpointURL)
            let coordinator = SnapNoteCoordinator(client: client, native: adapter, isRecording: { [weak self] in
                await self?.isVoiceActive() ?? true
            })
            statusText = L10n.t("正在新建闪念笔记…", "Creating SnapNote…")
            snapTask = Task { @MainActor [weak self] in
                let result = await coordinator.createAndTag(shortcut: shortcut, tagName: tagName)
                guard let self else { return }
                self.snapTask = nil
                if result.succeeded {
                    self.statusText = L10n.t("已创建闪念笔记", "SnapNote created")
                } else if result.noteMayExist {
                    self.statusText = L10n.t("操作未完成，笔记可能已创建", "Action incomplete — note may have been created")
                } else {
                    self.statusText = L10n.f("闪念操作未完成：%@", "SnapNote action failed: %@", String(describing: result.error))
                }
            }
        } catch {
            statusText = L10n.t("闪念笔记配置不可用。", "SnapNote configuration unavailable.")
        }
    }

    private func isVoiceActive() -> Bool {
        if case .idle = voice.phase { return false }
        return true
    }

    private func cancelDelayedPreWake() {
        delayedPreWakeWork?.cancel()
        delayedPreWakeWork = nil
        awaitingDelayedVoiceButtonOutcome = false
    }

    func triggerMappedVoiceToggle() {
        guard snapTask == nil else {
            statusText = L10n.t("正在创建闪念笔记，稍后再试", "Creating quick note, please wait")
            return
        }
        if !voiceChannelReady {
            armColdStartVoiceWake(buttonHeld: false)
            if isSessionActive {
                try? sendHelperCommand(["type": "scan_remote", "duration": 15])
            }
            return
        }
        cancelColdStartVoiceWake()
        let startingNewSession = !isVoiceActive()
        if startingNewSession {
            cancelDelayedPreWake()
            refreshAutoShortcutModeBeforeVoiceStart()
        }
        voice.press(.remote)
        voice.releaseShortTap(.remote)
        if startingNewSession, case .starting = voice.phase {
            pendingMappedVoiceToggleEarlyStart = true
        }
        syncVoicePhase()
    }

    private func cancelVoiceFromRemote() {
        cancelDelayedPreWake()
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
        pendingDelayedStartSound = false
        guard wasColdStartPending || wasVoiceActive || wasInputAppCapturing else {
            statusText = L10n.t("未在收音", "Not recording")
            return
        }
        if wasVoiceActive || wasInputAppCapturing {
            try? sendHelperCommand(["type": "post_key", "target": "escape"])
            scheduleCancelVerificationIfNeeded()
        }
        statusText = L10n.t("已取消收音", "Recording cancelled")
        syncVoicePhase()
    }

    private func scheduleCancelVerificationIfNeeded() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, !self.isVoiceActive() else { return }
            if self.effectiveShortcutDeliveryMode == .hold {
                self.releaseHeldInputShortcut()
            } else if self.isTargetInputAppCapturing() == true {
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
            if accepted {
                cancelDelayedPreWake()
                if case .starting = voice.phase {
                    if autoRefreshDevices {
                        audioRouter.holdRemotePlayback(for: 0.09)
                    }
                    pendingDelayedStartSound = false
                    voice.audioStarted()
                    recordingFrames = max(recordingFrames, 1)
                    startInputAppWatchdog()
                    syncVoicePhase()
                } else if case .recording = voice.phase, recordingFrames == 0 {
                    recordingFrames = 1
                    statusText = L10n.t("收音中", "Recording")
                    if pendingDelayedStartSound {
                        pendingDelayedStartSound = false
                        if playRecordingSounds {
                            SoundCuePlayer.shared.play(.start, theme: recordingSoundTheme)
                        }
                    }
                    startInputAppWatchdog()
                }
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
            nextKeyboardStatusText = L10n.t("未启用", "Disabled")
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
        case "ble_connected":
            bleConnected = true
            applyRemoteMetadata(from: message)
            reconcileBtleLogRecovery()
        case "device_info":
            applyRemoteMetadata(from: message)
            reconcileBtleLogRecovery()
        case "device_ready":
            bleConnected = true
            applyRemoteMetadata(from: message)
            voice.setReady(true)
            voiceChannelReady = true
            syncVoiceKeyHelperGate()
            isRemoteInStandby = false
            requiredPermission = nil
            if hidConnected {
                markRemoteEverConnected()
                statusText = L10n.t("已连接", "Connected")
            } else {
                statusText = L10n.t("语音通道已就绪，等待按键通道…", "Voice channel ready, waiting for buttons…")
            }
            if pendingColdStartVoiceWake {
                let stillHeld = coldStartVoiceButtonHeld
                coldStartWakeTimeoutWork?.cancel()
                coldStartWakeTimeoutWork = nil
                pendingColdStartVoiceWake = false
                if !isVoiceActive() && snapTask == nil {
                    cancelDelayedPreWake()
                    refreshAutoShortcutModeBeforeVoiceStart()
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
            reconcileBtleLogRecovery()
            syncVoicePhase()
        case "hid_listening":
            if requiredPermission == "input-monitoring" {
                requiredPermission = nil
                if hidConnected && voiceChannelReady {
                    statusText = L10n.t("已连接", "Connected")
                } else if hidConnected {
                    statusText = L10n.t("已检测到遥控器按键，正在连接语音通道…", "Remote buttons detected, connecting voice channel…")
                } else {
                    statusText = L10n.t("输入监控权限已就绪", "Input Monitoring permission ready")
                }
                syncVoicePhase()
            }
        case "hid_connected":
            applyRemoteMetadata(from: message)
            hidConnected = true
            isRemoteInStandby = false
            if requiredPermission == "input-monitoring" {
                requiredPermission = nil
            }
            markRemoteEverConnected()
            if voiceChannelReady {
                statusText = L10n.t("已连接", "Connected")
            } else if pendingColdStartVoiceWake {
                statusText = L10n.t("正在唤醒遥控器收音…", "Waking remote microphone…")
            } else {
                statusText = L10n.t("已检测到遥控器按键，正在连接语音通道…", "Remote buttons detected, connecting voice channel…")
            }
            reconcileBtleLogRecovery()
            syncVoicePhase()
        case "keyboard_trigger_ready":
            if requiredPermission == "accessibility" {
                requiredPermission = nil
                if hidConnected && voiceChannelReady {
                    statusText = L10n.t("已连接", "Connected")
                } else if hidConnected {
                    statusText = L10n.t("已检测到遥控器按键，正在连接语音通道…", "Remote buttons detected, connecting voice channel…")
                } else if isRemoteInStandby {
                    statusText = hasEverConnectedRemote
                        ? L10n.t("遥控器离线（使用备用麦克风）", "Remote offline (using backup mic)")
                        : L10n.t("未发现遥控器", "No remote found")
                } else {
                    statusText = L10n.f("%@权限已就绪", "%@ permission ready", Self.accessibilityPermissionName)
                }
                syncVoicePhase()
            }
        case "scanning":
            isRemoteInStandby = false
            if pendingColdStartVoiceWake && !voiceChannelReady {
                statusText = L10n.t("正在唤醒遥控器收音…", "Waking remote microphone…")
            } else if !hidConnected {
                statusText = L10n.t("等待系统蓝牙连接遥控器…", "Waiting for Bluetooth remote…")
            } else if !voiceChannelReady {
                statusText = L10n.t("已检测到遥控器按键，正在连接语音通道…", "Remote buttons detected, connecting voice channel…")
            }
            if !(voiceChannelReady && hidConnected) {
                connectionPhase = hidConnected ? .keysConnected : .connecting
            }
        case "remote_standby":
            if !(voiceChannelReady && hidConnected) && !pendingColdStartVoiceWake {
                isRemoteInStandby = true
                statusText = hasEverConnectedRemote
                    ? L10n.t("遥控器离线（使用备用麦克风）", "Remote offline (using backup mic)")
                    : L10n.t("未发现遥控器", "No remote found")
                connectionPhase = .standby
            }
        case "battery_level":
            if let level = message["level"] as? Int {
                remoteBatteryLevel = min(100, max(0, level))
            }
        case "ble_disconnected":
            cancelDelayedPreWake()
            bleConnected = false
            connectedPeripheralUUID = nil
            voice.setReady(false)
            voiceChannelReady = false
            remoteBatteryLevel = nil
            if !hidConnected {
                clearRemoteMetadata(keepPeripheralUUID: false)
            }
            reconcileBtleLogRecovery()
            if pendingColdStartVoiceWake {
                statusText = L10n.t("正在唤醒遥控器收音…", "Waking remote microphone…")
            } else {
                statusText = hidConnected
                    ? L10n.t("语音通道已断开，正在重连…", "Voice channel disconnected, reconnecting…")
                    : L10n.t("蓝牙已断开", "Bluetooth disconnected")
            }
            syncVoicePhase()
        case "bluetooth_off":
            cancelDelayedPreWake()
            bleConnected = false
            connectedPeripheralUUID = nil
            cancelColdStartVoiceWake(disableEscapeCancel: true)
            voice.setReady(false)
            voiceChannelReady = false
            remoteBatteryLevel = nil
            if !hidConnected {
                clearRemoteMetadata(keepPeripheralUUID: false)
            }
            reconcileBtleLogRecovery()
            statusText = hidConnected
                ? L10n.t("语音通道已断开，正在重连…", "Voice channel disconnected, reconnecting…")
                : L10n.t("蓝牙已断开", "Bluetooth disconnected")
            syncVoicePhase()
        case "hid_disconnected":
            cancelDelayedPreWake()
            buttonDispatcher.deviceDisconnected()
            cancelColdStartVoiceWake(disableEscapeCancel: true)
            hidConnected = false
            voice.setReady(false)
            voiceChannelReady = false
            remoteBatteryLevel = nil
            lastPressedButtonID = nil
            clearRemoteMetadata(keepPeripheralUUID: bleConnected)
            recentButtonEvents.removeAll()
            reconcileBtleLogRecovery()
            statusText = L10n.t("遥控器已断开", "Remote disconnected")
            syncVoicePhase()
        case "button_down":
            if let id = message["buttonId"] as? String {
                let source = Self.parseButtonEventSource(message["source"])
                handleButtonDown(id, source: source)
            }
        case "button_up":
            if let id = message["buttonId"] as? String {
                let source = Self.parseButtonEventSource(message["source"])
                handleButtonUp(id, source: source)
            }
        case "app_switcher_state":
            buttonDispatcher.switcherActive = message["active"] as? Bool == true
        case "action_done":
            if let msg = message["message"] as? String, !msg.isEmpty {
                statusText = Self.localizedHelperMessage(msg, isError: false)
            }
        case "action_error":
            if let msg = message["message"] as? String, !msg.isEmpty {
                statusText = Self.localizedHelperMessage(msg, isError: true)
            } else {
                statusText = L10n.t("按键动作失败。", "Button action failed.")
            }
        case "voice_press":
            if !isPhysicalVoiceKeyMappedToVoice {
                handleButtonDown("09", source: .atvv)
                return
            }
            guard snapTask == nil else {
                statusText = L10n.t("正在创建闪念笔记，稍后再试", "Creating quick note, please wait")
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
            if case .idle = voice.phase {
                cancelDelayedPreWake()
                refreshAutoShortcutModeBeforeVoiceStart()
                if (message["reason"] as? NSNumber)?.intValue == 3 {
                    awaitingDelayedVoiceButtonOutcome = true
                }
            } else {
                cancelDelayedPreWake()
            }
            voice.press(.remote)
            syncVoicePhase()
        case "voice_release":
            if !isPhysicalVoiceKeyMappedToVoice && !coldStartVoiceButtonHeld {
                handleButtonUp("09", source: .atvv)
                return
            }
            coldStartVoiceButtonHeld = false
            if ignoringColdStartEchoRelease {
                ignoringColdStartEchoRelease = false
                return
            }
            if message["shortTap"] as? Bool == true {
                voice.releaseShortTap(.remote)
            } else {
                voice.release(.remote)
            }
            syncVoicePhase()
        case "keyboard_trigger_down":
            guard snapTask == nil else {
                statusText = L10n.t("正在创建闪念笔记，稍后再试", "Creating quick note, please wait")
                return
            }
            cancelColdStartVoiceWake(disableEscapeCancel: true)
            if case .idle = voice.phase {
                refreshAutoShortcutModeBeforeVoiceStart()
            }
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
            cancelDelayedPreWake()
            if pendingColdStartVoiceWake && !isVoiceActive() {
                cancelColdStartVoiceWake(disableEscapeCancel: true)
                statusText = L10n.t("已取消收音", "Recording cancelled")
                syncVoicePhase()
                return
            }
            cancelColdStartVoiceWake(disableEscapeCancel: true)
            voice.cancelWithoutSubmitting()
            syncVoicePhase()
            scheduleCancelVerificationIfNeeded()
        case "capture_probe_started":
            statusText = L10n.t("正在启动收音…", "Starting recording…")
        case "capture_probe_timeout":
            statusText = L10n.t("收音未启动", "Recording did not start")
            syncVoicePhase()
        case "audio_start":
            let isDelayedRemote = (message["delayedHostOpen"] as? Bool == true) || isDelayedHostOpenRemote
            let reason = (message["reason"] as? NSNumber)?.intValue
            let shouldPreWakeNow =
                pendingMappedVoiceToggleEarlyStart ||
                (isDelayedRemote && reason == 0 && !awaitingDelayedVoiceButtonOutcome && delayedPreWakeWork == nil)
            pendingMappedVoiceToggleEarlyStart = false
            if case .starting = voice.phase {
                recordingFrames = 0
                if shouldPreWakeNow {
                    pendingDelayedStartSound = isDelayedRemote
                    voice.audioStarted()
                    statusText = L10n.t("正在启动收音…", "Starting recording…")
                    startInputAppWatchdog()
                } else {
                    statusText = isDelayedRemote
                        ? L10n.t("正在唤醒遥控器麦克风…", "Waking remote microphone…")
                        : L10n.t("正在启动收音…", "Starting recording…")
                }
            }
            syncVoicePhase()
        case "audio_stop_ignored_stale_button_timeout":
            awaitingDelayedVoiceButtonOutcome = false
            delayedPreWakeWork?.cancel()
            delayedPreWakeWork = nil
            guard case .starting = voice.phase else { break }
            let firePreWake: () -> Void = { [weak self] in
                guard let self else { return }
                self.delayedPreWakeWork = nil
                guard case .starting = self.voice.phase else { return }
                self.pendingDelayedStartSound = true
                self.voice.audioStarted()
                self.statusText = L10n.t("正在启动收音…", "Starting recording…")
                self.startInputAppWatchdog()
                self.syncVoicePhase()
            }
            if delayedPreWakeDelay <= 0 {
                firePreWake()
            } else {
                let work = DispatchWorkItem(block: firePreWake)
                delayedPreWakeWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + delayedPreWakeDelay, execute: work)
            }
        case "audio_reopen_requested":
            statusText = L10n.t("正在恢复收音…", "Resuming recording…")
        case "audio_stream_progress":
            if case .recording = voice.phase, let frames = message["frames"] as? Int {
                recordingFrames = frames
                statusText = L10n.f("收音中（%d 帧）", "Recording (%d frames)", frames)
                startInputAppWatchdog()
            }
            syncVoicePhase()
        case "mic_open_error":
            pendingMappedVoiceToggleEarlyStart = false
            cancelDelayedPreWake()
            if let code = message["code"] as? NSNumber {
                voice.audioFailed(L10n.f("麦克风开启失败（%llu）", "Failed to open microphone (%llu)", code.uint64Value))
            } else {
                voice.audioFailed(L10n.t("麦克风开启失败", "Failed to open microphone"))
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
            statusText = permissionTitle(for: perm)
            connectionPhase = .permissionRequired(perm)
        case "device_error", "device_not_found":
            voice.setReady(false)
            voiceChannelReady = false
            let errMsg: String
            if let raw = message["message"] as? String, !raw.isEmpty {
                errMsg = Self.localizedHelperMessage(raw, isError: true)
            } else {
                errMsg = L10n.t("遥控器暂不可用", "Remote temporarily unavailable")
            }
            statusText = errMsg
            connectionPhase = .error(errMsg)
        case "helper_process_exited":
            pendingMappedVoiceToggleEarlyStart = false
            cancelDelayedPreWake()
            pendingDelayedStartSound = false
            stopInputAppWatchdog()
            snapTask?.cancel()
            if let adapter = snapAdapter { Task { await adapter.helperDisconnected() } }
            snapAdapter = nil
            buttonDispatcher.reset()
            cancelColdStartVoiceWake(disableEscapeCancel: false)
            voice.cancel()
            voice.setReady(false)
            releaseHeldInputShortcut()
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
            stopBtleLogRecoveryForTeardown()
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
            pendingMappedVoiceToggleEarlyStart = false
            cancelDelayedPreWake()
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
            if nextIsRecording {
                suppressNextStopSound = false
                if playRecordingSounds && !pendingDelayedStartSound {
                    SoundCuePlayer.shared.play(.start, theme: recordingSoundTheme)
                }
            } else if wasRecording {
                let skippedStartSound = pendingDelayedStartSound
                pendingDelayedStartSound = false
                if playRecordingSounds {
                    if suppressNextStopSound || skippedStartSound {
                        suppressNextStopSound = false
                    } else {
                        SoundCuePlayer.shared.play(.stop, theme: recordingSoundTheme)
                    }
                } else {
                    suppressNextStopSound = false
                }
            }
        }
        if !nextIsRecording {
            pendingDelayedStartSound = false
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
                    self.statusText = L10n.t("输入软件已结束，收音已停止", "Dictation app stopped — recording ended")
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

    static func localizedDescription(for error: MacMicrophoneError) -> String {
        switch error {
        case .permissionDenied:
            return L10n.t("需要麦克风权限", "Microphone permission required")
        case .noInputDeviceAvailable:
            return L10n.t("未找到可用的 Mac 麦克风", "No available Mac microphone found")
        case .missingOutputDeviceUID:
            return L10n.t("未选择虚拟麦克风", "No virtual microphone selected")
        case .alreadyRunning:
            return L10n.t("麦克风已在收音中", "Microphone is already recording")
        case let .deviceNotFound(uid):
            return L10n.f("找不到 Mac 麦克风：%@", "Mac microphone not found: %@", uid)
        case let .unsupportedInputFormat(detail):
            return L10n.f("不支持的麦克风格式：%@", "Unsupported microphone format: %@", detail)
        case let .system(operation, status):
            return L10n.f("Mac 麦克风启动失败（%@: %d）", "Failed to start Mac microphone (%@: %d)", operation, Int(status))
        }
    }

    static func localizedHelperMessage(_ raw: String, isError: Bool) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard L10n.isEnglish else {
            return trimmed
        }

        let exactMap: [String: String] = [
            "此按键没有设置要输入的字符串。": "No text configured for this button.",
            "字符串最多 128 个字符，且不能包含换行或控制字符。": "Text must be 128 characters or fewer with no line breaks or control characters.",
            "无法发送输入字符串。": "Failed to type text.",
            "⌥+L 聚焦只支持 ChatGPT App。": "⌥+L focus is only supported for the ChatGPT app.",
            "ChatGPT 未切到前台，未发送 ⌥+L。": "ChatGPT did not come to the front; ⌥+L was not sent.",
            "已向 ChatGPT 发送 ⌥+L。": "Sent ⌥+L to ChatGPT.",
            "闪念笔记动作缺少请求标识。": "SnapNote action is missing a request ID.",
            "已有闪念笔记动作正在执行。": "A SnapNote action is already in progress.",
            "找不到闪念笔记 App。": "SnapNote app not found.",
            "无法启动闪念笔记 App。": "Failed to launch SnapNote app.",
            "闪念笔记未完成启动，未发送所设快捷键。": "SnapNote did not finish launching; shortcut was not sent.",
            "闪念笔记没有保持在前台，插件未继续处理。": "SnapNote lost focus; action stopped.",
            "无法输入句点，未继续添加标签。": "Failed to type placeholder text; tagging skipped.",
            "已输入句点；等待本机接口核对新笔记。": "Waiting for SnapNote MCP to verify the new note.",
            "已有笔记动作正在执行。": "A Quick Note action is already in progress.",
            "找不到系统备忘录 App。": "Apple Notes app not found.",
            "无法启动系统备忘录 App。": "Failed to launch Apple Notes.",
            "备忘录未切到前台，未发送新建快捷键。": "Apple Notes did not come to the front; shortcut was not sent.",
            "备忘录没有保持在前台，未写入标签。": "Apple Notes lost focus; tag was not added.",
            "无法在备忘录中输入标签。": "Failed to insert tag in Apple Notes.",
            "已新建备忘录并添加标签。": "Created Apple Note with tag.",
            "已有一个文件选择窗口打开。": "A file picker is already open.",
            "已打开应用并定位输入框。": "Opened app and focused input box.",
            "已打开应用。": "Opened app.",
            "已打开应用（授权辅助功能后可自动定位输入框）。": "Opened app (grant \(Self.accessibilityPermissionName) permission to auto-focus input box).",
            "已定位到输入框。": "Focused input box."
        ]
        if let mapped = exactMap[trimmed] {
            return mapped
        }

        if trimmed.hasPrefix("找不到应用 "), trimmed.hasSuffix("。请重新选择应用。") {
            let bundleID = String(trimmed.dropFirst("找不到应用 ".count).dropLast("。请重新选择应用。".count))
            return "App \(bundleID) not found. Please select the app again."
        }
        if trimmed.hasPrefix("打开应用失败：") {
            let detail = String(trimmed.dropFirst("打开应用失败：".count))
            return Self.containsCJK(detail) ? "Failed to open app." : "Failed to open app: \(detail)"
        }
        if trimmed.hasPrefix("文件不存在或不是文件：") {
            let name = String(trimmed.dropFirst("文件不存在或不是文件：".count))
            return "File not found: \(name)"
        }
        if trimmed.hasPrefix("无法打开文件：") {
            let name = String(trimmed.dropFirst("无法打开文件：".count))
            return "Failed to open file: \(name)"
        }

        if Self.containsCJK(trimmed) {
            return isError ? "Button action failed." : "Action completed."
        }
        return trimmed
    }

    private static func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            let v = scalar.value
            return (0x4E00...0x9FFF).contains(v)
                || (0x3400...0x4DBF).contains(v)
                || (0xF900...0xFAFF).contains(v)
        }
    }

    nonisolated static var accessibilityPermissionName: String {
        if ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 {
            return L10n.t("设备控制和数据访问", "Device Control and Data Access")
        }
        return L10n.t("辅助功能", "Accessibility")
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
            return L10n.f("需要%@权限", "%@ Permission Required", Self.accessibilityPermissionName)
        case "input-monitoring":
            return L10n.t("需要输入监控权限", "Input Monitoring Permission Required")
        case "bluetooth":
            return L10n.t("需要蓝牙权限", "Bluetooth Permission Required")
        case "microphone":
            return L10n.t("需要麦克风权限", "Microphone Permission Required")
        default:
            return L10n.t("需要系统权限", "System Permission Required")
        }
    }

    func permissionDescription(for permission: String) -> String {
        switch permission {
        case "accessibility":
            return L10n.f(
                "在「隐私与安全性 › %@」中允许 kkMic Remote Helper（带 Helper 后缀）",
                "Allow kkMic Remote Helper in Privacy & Security › %@",
                Self.accessibilityPermissionName
            )
        case "input-monitoring":
            return L10n.t(
                "在「隐私与安全性 › 输入监控」中允许 kkMic Remote Helper",
                "Allow kkMic Remote Helper in Privacy & Security › Input Monitoring"
            )
        case "bluetooth":
            return L10n.t(
                "在「隐私与安全性 › 蓝牙」中允许 kkMic Remote Helper",
                "Allow kkMic Remote Helper in Privacy & Security › Bluetooth"
            )
        case "microphone":
            return L10n.t(
                "在「隐私与安全性 › 麦克风」中允许 kkMic",
                "Allow kkMic in Privacy & Security › Microphone"
            )
        default:
            return L10n.t(
                "检查「隐私与安全性」权限设置",
                "Check Privacy & Security permission settings"
            )
        }
    }

    func refreshPermissionStateOnAppActive() {
        refreshWeTypeDiagnostic()
        if btleLogRecoveryEnabled {
            refreshBluetoothLoggingProfileStatus()
        }
        if !isVirtualMicAvailable && !isDriverInstalling {
            refreshDevices()
        }
        if requiredPermission == "microphone",
           MacMicrophoneSource.systemPermissionStatus() == .authorized {
            requiredPermission = nil
            statusText = L10n.t("麦克风权限已就绪", "Microphone permission ready")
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
                            self.statusText = L10n.t("麦克风权限已就绪", "Microphone permission ready")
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
