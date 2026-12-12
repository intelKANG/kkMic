import AppKit
import Foundation
import VoiceSessions

struct RemoteButton: Equatable {
    let id: String
    private let zhName: String
    private let enName: String
    var name: String { L10n.t(zhName, enName) }
    static let all: [RemoteButton] = [
        .init(id: "03", zhName: "方向上", enName: "Up"),
        .init(id: "04", zhName: "方向下", enName: "Down"),
        .init(id: "05", zhName: "方向左", enName: "Left"),
        .init(id: "06", zhName: "方向右", enName: "Right"),
        .init(id: "07", zhName: "确认", enName: "Select"),
        .init(id: "0B", zhName: "返回", enName: "Back"),
        .init(id: "0A", zhName: "Home", enName: "Home"),
        .init(id: "09", zhName: "语音键", enName: "Voice"),
        .init(id: "0E", zhName: "YouTube", enName: "YouTube"),
        .init(id: "08", zhName: "静音", enName: "Mute"),
        .init(id: "0F", zhName: "Netflix", enName: "Netflix"),
        .init(id: "01", zhName: "电源", enName: "Power"),
        .init(id: "11", zhName: "信源", enName: "Input"),
        .init(id: "0C", zhName: "音量＋", enName: "Vol +"),
        .init(id: "0D", zhName: "音量－", enName: "Vol −")
    ]
}

enum ButtonMappingProfile: String, Codable, Equatable, Sendable {
    case standard
    case jieli011B
}

struct ButtonAction: Codable, Equatable {
    var target: String
    var text: String? = nil
    static let none = ButtonAction(target: "none")
}

struct ButtonMappings: Codable, Equatable {
    var appSwitcherNavigation: Bool
    var buttons: [String: ButtonAction]
    var doubleTapButtons: [String: ButtonAction]
    var longPressButtons: [String: ButtonAction]

    init(
        appSwitcherNavigation: Bool = false,
        buttons: [String: ButtonAction],
        doubleTapButtons: [String: ButtonAction] = [:],
        longPressButtons: [String: ButtonAction] = [:]
    ) {
        self.appSwitcherNavigation = appSwitcherNavigation
        self.buttons = buttons
        self.doubleTapButtons = doubleTapButtons
        self.longPressButtons = longPressButtons
    }

    enum CodingKeys: String, CodingKey {
        case appSwitcherNavigation
        case buttons
        case doubleTapButtons
        case longPressButtons
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.appSwitcherNavigation = try container.decodeIfPresent(Bool.self, forKey: .appSwitcherNavigation) ?? false
        self.buttons = try container.decode([String: ButtonAction].self, forKey: .buttons)
        self.doubleTapButtons = try container.decodeIfPresent([String: ButtonAction].self, forKey: .doubleTapButtons) ?? [:]
        self.longPressButtons = try container.decodeIfPresent([String: ButtonAction].self, forKey: .longPressButtons) ?? [:]
    }

    static let defaults = ButtonMappings(appSwitcherNavigation: false, buttons: [
        "03": .init(target: "arrowUp"), "04": .init(target: "arrowDown"),
        "05": .init(target: "appSwitcherLeft"), "06": .init(target: "appSwitcherRight"),
        "07": .init(target: "sendEnter"), "0B": .init(target: "cancelRecording"),
        "0A": .init(target: "showDesktop"), "09": .init(target: "toggleVoiceRecording"),
        "0E": .none,
        "08": .init(target: "mute"), "0F": .none,
        "01": .init(target: "lockScreen"), "11": .none,
        "0C": .init(target: "volumeUp"), "0D": .init(target: "volumeDown")
    ], doubleTapButtons: [:], longPressButtons: [:])

    static let jieli011BDefaults: ButtonMappings = {
        var mappings = ButtonMappings.defaults
        mappings.buttons["07"] = .init(target: "toggleVoiceRecording")
        mappings.buttons["09"] = .init(target: "sendEnter")
        return mappings
    }()

    static func defaults(for profile: ButtonMappingProfile) -> ButtonMappings {
        switch profile {
        case .standard:
            return .defaults
        case .jieli011B:
            return .jieli011BDefaults
        }
    }
}

struct ButtonMappingStore {
    static let standardKey = "remoteButtonMappings.v1"
    static let jieli011BKey = "remoteButtonMappings.jieli011b.v1"

    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private func storageKey(for profile: ButtonMappingProfile) -> String {
        switch profile {
        case .standard: return Self.standardKey
        case .jieli011B: return Self.jieli011BKey
        }
    }

    private func decodeMappings(from data: Data, profile: ButtonMappingProfile) -> ButtonMappings? {
        guard data.count <= 100_000,
              let saved = try? JSONDecoder().decode(ButtonMappings.self, from: data) else {
            return nil
        }
        var result = ButtonMappings.defaults(for: profile)
        for button in RemoteButton.all {
            if let action = saved.buttons[button.id], ActionCatalog.isValid(action) {
                result.buttons[button.id] = action
            }
            if let doubleAction = saved.doubleTapButtons[button.id],
               doubleAction.target != "none",
               ActionCatalog.isValid(doubleAction) {
                result.doubleTapButtons[button.id] = doubleAction
            }
            if let longAction = saved.longPressButtons[button.id],
               longAction.target != "none",
               ActionCatalog.isValid(longAction) {
                result.longPressButtons[button.id] = longAction
            }
        }
        if saved.appSwitcherNavigation {
            if saved.buttons["05"] == nil || saved.buttons["05"]?.target == "arrowLeft" {
                result.buttons["05"] = .init(target: "appSwitcherLeft")
            }
            if saved.buttons["06"] == nil || saved.buttons["06"]?.target == "arrowRight" {
                result.buttons["06"] = .init(target: "appSwitcherRight")
            }
        }
        result.appSwitcherNavigation = false
        return result
    }

    func load(profile: ButtonMappingProfile = .standard) -> ButtonMappings {
        switch profile {
        case .standard:
            guard let data = defaults.data(forKey: Self.standardKey),
                  let decoded = decodeMappings(from: data, profile: .standard) else {
                return .defaults
            }
            return decoded
        case .jieli011B:
            if let data = defaults.data(forKey: Self.jieli011BKey) {
                return decodeMappings(from: data, profile: .jieli011B) ?? .jieli011BDefaults
            }
            var result = ButtonMappings.jieli011BDefaults
            let standard = load(profile: .standard)
            for button in RemoteButton.all where button.id != "07" && button.id != "09" {
                if let action = standard.buttons[button.id], ActionCatalog.isValid(action) {
                    result.buttons[button.id] = action
                }
                if let doubleAction = standard.doubleTapButtons[button.id],
                   doubleAction.target != "none",
                   ActionCatalog.isValid(doubleAction) {
                    result.doubleTapButtons[button.id] = doubleAction
                }
                if let longAction = standard.longPressButtons[button.id],
                   longAction.target != "none",
                   ActionCatalog.isValid(longAction) {
                    result.longPressButtons[button.id] = longAction
                }
            }
            result.buttons["07"] = .init(target: "toggleVoiceRecording")
            result.buttons["09"] = .init(target: "sendEnter")
            result.doubleTapButtons.removeValue(forKey: "07")
            result.doubleTapButtons.removeValue(forKey: "09")
            result.longPressButtons.removeValue(forKey: "07")
            result.longPressButtons.removeValue(forKey: "09")
            result.appSwitcherNavigation = false
            return result
        }
    }

    func save(_ mappings: ButtonMappings, profile: ButtonMappingProfile = .standard) throws {
        let validIDs = Set(RemoteButton.all.map(\.id))
        guard Set(mappings.buttons.keys).isSubset(of: validIDs),
              Set(mappings.doubleTapButtons.keys).isSubset(of: validIDs),
              Set(mappings.longPressButtons.keys).isSubset(of: validIDs),
              mappings.buttons.values.allSatisfy(ActionCatalog.isValid),
              mappings.doubleTapButtons.values.allSatisfy(ActionCatalog.isValid),
              mappings.longPressButtons.values.allSatisfy(ActionCatalog.isValid) else { throw MappingError.invalid }
        defaults.set(try JSONEncoder().encode(mappings), forKey: storageKey(for: profile))
    }
}

enum MappingError: LocalizedError, Equatable {
    case invalid
    case recordingInProgress
    var errorDescription: String? {
        switch self {
        case .invalid:
            return L10n.t("按键设置无效", "Invalid button mapping")
        case .recordingInProgress:
            return L10n.t("收音中，无法修改按键设置", "Cannot edit button mappings while recording")
        }
    }
}

struct ActionOption {
    let target: String
    fileprivate let zhLabel: String
    fileprivate let enLabel: String
    var label: String { L10n.t(zhLabel, enLabel) }
}

struct ActionSection: Identifiable {
    let id: String
    let zhTitle: String
    let enTitle: String
    let symbol: String
    let options: [ActionOption]
    var title: String { L10n.t(zhTitle, enTitle) }
}

enum ActionCatalog {
    static let sections: [ActionSection] = [
        .init(
            id: "voice",
            zhTitle: "语音与输入",
            enTitle: "Voice & Input",
            symbol: "waveform.badge.mic",
            options: [
                .init(target: "toggleVoiceRecording", zhLabel: "开始/停止收音", enLabel: "Start / Stop Recording"),
                .init(target: "cancelRecording", zhLabel: "取消收音", enLabel: "Cancel Recording"),
                .init(target: "focusInput", zhLabel: "聚焦输入框", enLabel: "Focus Input Box")
            ]
        ),
        .init(
            id: "switcher",
            zhTitle: "应用与桌面",
            enTitle: "Apps & Spaces",
            symbol: "rectangle.3.group",
            options: [
                .init(target: "appSwitcherLeft", zhLabel: "切换应用（向左）", enLabel: "Switch App (Left)"),
                .init(target: "appSwitcherRight", zhLabel: "切换应用（向右）", enLabel: "Switch App (Right)"),
                .init(target: "appSwitcher", zhLabel: "切换应用", enLabel: "App Switcher"),
                .init(target: "missionControl", zhLabel: "调度中心", enLabel: "Mission Control"),
                .init(target: "showDesktop", zhLabel: "显示桌面（Fn+F11）", enLabel: "Show Desktop (Fn+F11)"),
                .init(target: "spaceLeft", zhLabel: "上一桌面（⌃←）", enLabel: "Previous Space (⌃←)"),
                .init(target: "spaceRight", zhLabel: "下一桌面（⌃→）", enLabel: "Next Space (⌃→)"),
                .init(target: "notificationCenter", zhLabel: "通知中心", enLabel: "Notification Center")
            ]
        ),
        .init(
            id: "navigation",
            zhTitle: "导航与滚动",
            enTitle: "Navigation & Scroll",
            symbol: "dpad",
            options: [
                .init(target: "sendEnter", zhLabel: "发送 Enter", enLabel: "Send Enter"),
                .init(target: "return", zhLabel: "Enter", enLabel: "Enter"),
                .init(target: "commandReturn", zhLabel: "发送消息（⌘↩）", enLabel: "Send Message (⌘↩)"),
                .init(target: "shiftReturn", zhLabel: "换行（⇧↩）", enLabel: "New Line (⇧↩)"),
                .init(target: "escape", zhLabel: "Escape", enLabel: "Escape"),
                .init(target: "arrowUp", zhLabel: "方向上", enLabel: "Arrow Up"),
                .init(target: "arrowDown", zhLabel: "方向下", enLabel: "Arrow Down"),
                .init(target: "arrowLeft", zhLabel: "方向左", enLabel: "Arrow Left"),
                .init(target: "arrowRight", zhLabel: "方向右", enLabel: "Arrow Right"),
                .init(target: "scrollUp", zhLabel: "向上滚动", enLabel: "Scroll Up"),
                .init(target: "scrollDown", zhLabel: "向下滚动", enLabel: "Scroll Down"),
                .init(target: "tab", zhLabel: "Tab", enLabel: "Tab"),
                .init(target: "nextTab", zhLabel: "下一个标签页（⌃Tab）", enLabel: "Next Tab (⌃Tab)"),
                .init(target: "previousTab", zhLabel: "上一个标签页（⌃⇧Tab）", enLabel: "Previous Tab (⌃⇧Tab)"),
                .init(target: "space", zhLabel: "空格", enLabel: "Space"),
                .init(target: "contextMenu", zhLabel: "右键菜单", enLabel: "Context Menu"),
                .init(target: "home", zhLabel: "Home", enLabel: "Home"),
                .init(target: "end", zhLabel: "End", enLabel: "End"),
                .init(target: "pageUp", zhLabel: "Page Up", enLabel: "Page Up"),
                .init(target: "pageDown", zhLabel: "Page Down", enLabel: "Page Down")
            ]
        ),
        .init(
            id: "editing",
            zhTitle: "编辑与窗口",
            enTitle: "Editing & Window",
            symbol: "command",
            options: [
                .init(target: "delete", zhLabel: "退格（⌫）", enLabel: "Backspace (⌫)"),
                .init(target: "forwardDelete", zhLabel: "向后删除（⌦）", enLabel: "Forward Delete (⌦)"),
                .init(target: "commandBackspace", zhLabel: "删除整行（⌘⌫）", enLabel: "Delete Line (⌘⌫)"),
                .init(target: "commandC", zhLabel: "复制（⌘C）", enLabel: "Copy (⌘C)"),
                .init(target: "commandV", zhLabel: "粘贴（⌘V）", enLabel: "Paste (⌘V)"),
                .init(target: "commandX", zhLabel: "剪切（⌘X）", enLabel: "Cut (⌘X)"),
                .init(target: "commandZ", zhLabel: "撤销（⌘Z）", enLabel: "Undo (⌘Z)"),
                .init(target: "commandShiftZ", zhLabel: "重做（⇧⌘Z）", enLabel: "Redo (⇧⌘Z)"),
                .init(target: "commandA", zhLabel: "全选（⌘A）", enLabel: "Select All (⌘A)"),
                .init(target: "commandF", zhLabel: "查找（⌘F）", enLabel: "Find (⌘F)"),
                .init(target: "commandR", zhLabel: "刷新（⌘R）", enLabel: "Refresh (⌘R)"),
                .init(target: "commandS", zhLabel: "保存（⌘S）", enLabel: "Save (⌘S)"),
                .init(target: "commandM", zhLabel: "最小化窗口（⌘M）", enLabel: "Minimize Window (⌘M)"),
                .init(target: "commandW", zhLabel: "关闭窗口（⌘W）", enLabel: "Close Window (⌘W)"),
                .init(target: "commandQ", zhLabel: "退出应用（⌘Q）", enLabel: "Quit App (⌘Q)"),
                .init(target: "commandSpace", zhLabel: "Spotlight（⌘Space）", enLabel: "Spotlight (⌘Space)"),
                .init(target: "screenshot", zhLabel: "截屏（⇧⌘4）", enLabel: "Screenshot (⇧⌘4)"),
                .init(target: "lockScreen", zhLabel: "锁定屏幕（⌃⌘Q）", enLabel: "Lock Screen (⌃⌘Q)")
            ]
        ),
        .init(
            id: "media",
            zhTitle: "媒体、音量与亮度",
            enTitle: "Media & Display",
            symbol: "play.circle",
            options: [
                .init(target: "playPause", zhLabel: "播放 / 暂停", enLabel: "Play / Pause"),
                .init(target: "previousTrack", zhLabel: "上一曲", enLabel: "Previous Track"),
                .init(target: "nextTrack", zhLabel: "下一曲", enLabel: "Next Track"),
                .init(target: "volumeUp", zhLabel: "系统音量＋", enLabel: "Volume Up"),
                .init(target: "volumeDown", zhLabel: "系统音量－", enLabel: "Volume Down"),
                .init(target: "mute", zhLabel: "系统静音", enLabel: "Mute"),
                .init(target: "brightnessUp", zhLabel: "屏幕亮度＋", enLabel: "Brightness Up"),
                .init(target: "brightnessDown", zhLabel: "屏幕亮度－", enLabel: "Brightness Down")
            ]
        ),
        .init(
            id: "passthrough",
            zhTitle: "按住直通（倍速）",
            enTitle: "Hold Passthrough",
            symbol: "forward.fill",
            options: [
                .init(target: "passthrough:space", zhLabel: "按住直通：空格（倍速）", enLabel: "Hold Space (2x Speed)"),
                .init(target: "passthrough:arrowRight", zhLabel: "按住直通：方向右（快进）", enLabel: "Hold Right (Fast Forward)"),
                .init(target: "passthrough:arrowLeft", zhLabel: "按住直通：方向左（快退）", enLabel: "Hold Left (Rewind)"),
                .init(target: "passthrough:arrowUp", zhLabel: "按住直通：方向上", enLabel: "Hold Up"),
                .init(target: "passthrough:arrowDown", zhLabel: "按住直通：方向下", enLabel: "Hold Down")
            ]
        )
    ]

    static let fixed: [ActionOption] = [
        .init(target: "none", zhLabel: "不操作", enLabel: "None")
    ] + sections.flatMap(\.options)

    static func label(for target: String) -> String? {
        fixed.first(where: { $0.target == target })?.label
    }

    static let modifiers = ["command", "option", "control", "shift", "fn"]
    static let standaloneModifiers = ["LeftCommand", "RightCommand", "LeftOption", "RightOption", "LeftControl", "RightControl", "LeftShift", "RightShift", "Fn"]
    static let keys: [String] = (1...12).map { "F\($0)" } + Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789").map(String.init) + ["Space", "Return", "Escape", "Tab", "Backspace", "ForwardDelete", "Home", "End", "PageUp", "PageDown", "ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight"] + standaloneModifiers
    static func shortcut(key: String, modifiers requested: [String]) -> String? {
        guard keys.contains(key), Set(requested).count == requested.count,
              requested.allSatisfy({ modifiers.contains($0) }),
              !(standaloneModifiers.contains(key) && !requested.isEmpty) else { return nil }
        let order = modifiers.filter { requested.contains($0) }
        return ShortcutDefinition(keyName: key, modifiers: order)?.encoded
    }
    private static let blockedURLSchemes: Set<String> = [
        "file", "smb", "afp", "nfs", "vnc", "ssh",
        "applescript", "javascript", "data"
    ]
    private static let blockedFileExtensions: Set<String> = [
        "command", "tool", "terminal", "workflow"
    ]

    static func isValid(_ action: ButtonAction) -> Bool {
        let target = action.target
        if fixed.contains(where: { $0.target == target }) { return action.text == nil }
        if (1...12).contains(where: { target == "F\($0)" }) { return action.text == nil && ShortcutDefinition(keyName: target) != nil }
        if target.hasPrefix("key:") { return action.text == nil && ShortcutDefinition(encoded: target) != nil }
        if target == "typeText" || target == "pasteText" {
            guard let text = action.text, !text.isEmpty, text.utf16.count <= 128 else { return false }
            return text.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
        }
        if target.hasPrefix("shortcut:") {
            return action.text == nil && ShortcutDefinition(encoded: target) != nil
        }
        if target.hasPrefix("openApp:") || target.hasPrefix("openAppFocus:") {
            let focus = target.hasPrefix("openAppFocus:")
            let bundleID = String(target.dropFirst(focus ? "openAppFocus:".count : "openApp:".count))
            let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.-")
            return !bundleID.isEmpty && bundleID.count <= 255 && action.text == nil
                && bundleID.unicodeScalars.allSatisfy { allowed.contains($0) }
        }
        if target.hasPrefix("openURL:") {
            let rawURL = String(target.dropFirst("openURL:".count))
            guard action.text == nil,
                  !rawURL.isEmpty,
                  rawURL.utf8.count <= 2048,
                  rawURL.unicodeScalars.allSatisfy({ !CharacterSet.whitespacesAndNewlines.contains($0) && !CharacterSet.controlCharacters.contains($0) }),
                  let url = URL(string: rawURL),
                  let scheme = url.scheme,
                  !scheme.isEmpty,
                  !blockedURLSchemes.contains(scheme.lowercased()) else {
                return false
            }
            let schemeScalars = Array(scheme.unicodeScalars)
            let firstAllowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")
            let restAllowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+.-")
            guard let first = schemeScalars.first, firstAllowed.contains(first),
                  schemeScalars.dropFirst().allSatisfy({ restAllowed.contains($0) }) else {
                return false
            }
            return true
        }
        if target.hasPrefix("openFile:") {
            let path = String(target.dropFirst("openFile:".count))
            guard action.text == nil,
                  path.hasPrefix("/"),
                  path.utf8.count <= 4096,
                  !path.contains("\n"),
                  !path.contains("\r"),
                  !path.contains("\0") else {
                return false
            }
            let segments = path.split(separator: "/")
            guard !segments.contains("..") else {
                return false
            }
            let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let ext = (trimmed as NSString).pathExtension.lowercased()
            guard !blockedFileExtensions.contains(ext) else {
                return false
            }
            return true
        }
        // Preserve the target in persisted configurations, but do not execute
        // until the safety-checked SnapNote flow has been migrated.
        return target == "snapnoteNewNote" && action.text == nil
    }
}

struct ResolvedAppPreset: Identifiable, Equatable {
    let id: String
    let zhName: String
    let enName: String
    let bundleIdentifier: String
    let appURL: URL
    let prefersInputFocus: Bool
    var displayName: String { L10n.t(zhName, enName) }
}

enum AppPresetCatalog {
    private struct Spec {
        let id: String
        let zhName: String
        let enName: String
        let bundleIdentifiers: [String]
        let prefersInputFocus: Bool
    }

    private static let specs: [Spec] = [
        .init(id: "codex", zhName: "Codex", enName: "Codex", bundleIdentifiers: ["com.openai.codex"], prefersInputFocus: true),
        .init(id: "chatgpt", zhName: "ChatGPT", enName: "ChatGPT", bundleIdentifiers: ["com.openai.chatgpt"], prefersInputFocus: true),
        .init(id: "claude", zhName: "Claude", enName: "Claude", bundleIdentifiers: ["com.anthropic.claudefordesktop"], prefersInputFocus: true),
        .init(id: "antigravity", zhName: "Antigravity", enName: "Antigravity", bundleIdentifiers: ["com.google.antigravity"], prefersInputFocus: true),
        .init(id: "cursor", zhName: "Cursor", enName: "Cursor", bundleIdentifiers: ["com.todesktop.230313mzl4w4u92"], prefersInputFocus: true),
        .init(id: "vscode", zhName: "VS Code", enName: "VS Code", bundleIdentifiers: ["com.microsoft.VSCode", "com.microsoft.VSCodeInsiders"], prefersInputFocus: true),
        .init(id: "zed", zhName: "Zed", enName: "Zed", bundleIdentifiers: ["dev.zed.Zed", "dev.zed.Zed-Preview"], prefersInputFocus: true),
        .init(id: "xcode", zhName: "Xcode", enName: "Xcode", bundleIdentifiers: ["com.apple.dt.Xcode"], prefersInputFocus: false),
        .init(id: "workbuddy", zhName: "WorkBuddy", enName: "WorkBuddy", bundleIdentifiers: ["com.tencent.workbuddy.mac", "com.tencent.workbuddy"], prefersInputFocus: true),
        .init(id: "ghostty", zhName: "Ghostty", enName: "Ghostty", bundleIdentifiers: ["com.mitchellh.ghostty"], prefersInputFocus: false),
        .init(id: "iterm2", zhName: "iTerm2", enName: "iTerm2", bundleIdentifiers: ["com.googlecode.iterm2"], prefersInputFocus: false),
        .init(id: "terminal", zhName: "终端", enName: "Terminal", bundleIdentifiers: ["com.apple.Terminal"], prefersInputFocus: false),
        .init(id: "wechat", zhName: "微信", enName: "WeChat", bundleIdentifiers: ["com.tencent.xinWeChat"], prefersInputFocus: true),
        .init(id: "wecom", zhName: "企业微信", enName: "WeCom", bundleIdentifiers: ["com.tencent.WeWorkMac"], prefersInputFocus: true),
        .init(id: "feishu", zhName: "飞书", enName: "Feishu", bundleIdentifiers: ["com.electron.lark", "com.bytedance.feishu", "com.electron.feishu"], prefersInputFocus: true),
        .init(id: "dingtalk", zhName: "钉钉", enName: "DingTalk", bundleIdentifiers: ["com.alibaba.DingTalkMac"], prefersInputFocus: true),
        .init(id: "slack", zhName: "Slack", enName: "Slack", bundleIdentifiers: ["com.tinyspeck.slackmacgap"], prefersInputFocus: true),
        .init(id: "chrome", zhName: "Google Chrome", enName: "Google Chrome", bundleIdentifiers: ["com.google.Chrome"], prefersInputFocus: false),
        .init(id: "safari", zhName: "Safari", enName: "Safari", bundleIdentifiers: ["com.apple.Safari"], prefersInputFocus: false),
        .init(id: "finder", zhName: "访达", enName: "Finder", bundleIdentifiers: ["com.apple.finder"], prefersInputFocus: false),
        .init(id: "music", zhName: "音乐", enName: "Music", bundleIdentifiers: ["com.apple.Music"], prefersInputFocus: false),
        .init(id: "spotify", zhName: "Spotify", enName: "Spotify", bundleIdentifiers: ["com.spotify.client"], prefersInputFocus: false),
        .init(id: "neteaseMusic", zhName: "网易云音乐", enName: "NetEase Music", bundleIdentifiers: ["com.netease.163music"], prefersInputFocus: false)
    ]

    static func installedPresets() -> [ResolvedAppPreset] {
        var seenBundleIDs: Set<String> = []
        var resolved: [ResolvedAppPreset] = []
        for spec in specs {
            for bundleID in spec.bundleIdentifiers {
                guard !seenBundleIDs.contains(bundleID),
                      let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
                    continue
                }
                seenBundleIDs.insert(bundleID)
                resolved.append(
                    ResolvedAppPreset(
                        id: spec.id,
                        zhName: spec.zhName,
                        enName: spec.enName,
                        bundleIdentifier: bundleID,
                        appURL: url,
                        prefersInputFocus: spec.prefersInputFocus
                    )
                )
                break
            }
        }
        return resolved
    }
}

final class ButtonActionDispatcher {
    var mappings: ButtonMappings
    var switcherActive = false
    var skipNativeVoiceButtonSingleTap: Bool = false
    var longPressThreshold: TimeInterval
    var doubleTapWindow: TimeInterval
    private var pressed: Set<String> = []
    private var activePassthroughButtons: [String: String] = [:]
    private var pendingHoldWorkItems: [String: DispatchWorkItem] = [:]
    private var pendingSingleTapWorkItems: [String: DispatchWorkItem] = [:]
    private var deferredShortPressButtons: Set<String> = []
    private var firedGestureButtons: Set<String> = []
    private let send: ([String: Any]) throws -> Void
    private let sendShortcut: (ShortcutDefinition) throws -> Void
    private let cancelVoice: () -> Void
    var toggleVoice: () -> Void = {}
    var createSnapNote: () -> Void
    private let status: (String) -> Void

    init(mappings: ButtonMappings, send: @escaping ([String: Any]) throws -> Void,
         sendShortcut: @escaping (ShortcutDefinition) throws -> Void = { try SystemShortcutSender.send($0.systemShortcut) },
         cancelVoice: @escaping () -> Void, status: @escaping (String) -> Void,
         longPressThreshold: TimeInterval = 0.45,
         doubleTapWindow: TimeInterval = 0.28) {
        self.mappings = mappings; self.send = send; self.sendShortcut = sendShortcut; self.cancelVoice = cancelVoice; self.status = status
        self.longPressThreshold = longPressThreshold
        self.doubleTapWindow = doubleTapWindow
        self.createSnapNote = { status(L10n.t("未配置快速笔记", "Quick Note is not configured")) }
    }

    private func shouldSkipNativeVoiceButton(_ button: String) -> Bool {
        guard skipNativeVoiceButtonSingleTap, button == "09" else { return false }
        let singleIsVoice = mappings.buttons["09"]?.target == "toggleVoiceRecording"
        let hasDouble = mappings.doubleTapButtons["09"].map { $0.target != "none" } ?? false
        let hasLong = mappings.longPressButtons["09"].map { $0.target != "none" } ?? false
        return singleIsVoice && !hasDouble && !hasLong
    }

    private func releaseAllPassthroughKeys() {
        let active = activePassthroughButtons
        activePassthroughButtons.removeAll()
        for (_, key) in active.sorted(by: { $0.key < $1.key }) {
            do { try send(["type": "post_key_up", "target": key]) }
            catch { status(L10n.f("按键发送失败：%@", "Failed to send button action: %@", error.localizedDescription)) }
        }
    }

    func reset() {
        for item in pendingHoldWorkItems.values { item.cancel() }
        for item in pendingSingleTapWorkItems.values { item.cancel() }
        pendingHoldWorkItems.removeAll()
        pendingSingleTapWorkItems.removeAll()
        deferredShortPressButtons.removeAll()
        firedGestureButtons.removeAll()
        releaseAllPassthroughKeys()
        pressed.removeAll()
        switcherActive = false
    }
    func deviceDisconnected() {
        if switcherActive {
            do { try send(["type": "app_switcher_cancel"]) }
            catch { status(L10n.f("切换应用失败：%@", "App Switcher failed: %@", error.localizedDescription)) }
        }
        reset()
    }
    func up(_ button: String) {
        if let passthroughTarget = activePassthroughButtons.removeValue(forKey: button) {
            pressed.remove(button)
            do { try send(["type": "post_key_up", "target": passthroughTarget]) }
            catch { status(L10n.f("按键发送失败：%@", "Failed to send button action: %@", error.localizedDescription)) }
            return
        }
        if shouldSkipNativeVoiceButton(button) {
            pressed.remove(button)
            return
        }
        let wasPressed = pressed.remove(button) != nil
        pendingHoldWorkItems.removeValue(forKey: button)?.cancel()
        let wasDeferred = deferredShortPressButtons.remove(button) != nil
        if firedGestureButtons.remove(button) != nil {
            return
        }
        guard wasPressed, wasDeferred else { return }
        if let doubleAction = mappings.doubleTapButtons[button], doubleAction.target != "none" {
            let shortAction = mappings.buttons[button] ?? .none
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.pendingSingleTapWorkItems.removeValue(forKey: button)
                self.execute(action: shortAction, for: button)
            }
            pendingSingleTapWorkItems[button]?.cancel()
            pendingSingleTapWorkItems[button] = work
            DispatchQueue.main.asyncAfter(deadline: .now() + doubleTapWindow, execute: work)
        } else {
            let shortAction = mappings.buttons[button] ?? .none
            execute(action: shortAction, for: button)
        }
    }
    func down(_ button: String) {
        guard RemoteButton.all.contains(where: { $0.id == button }) else { return }
        if shouldSkipNativeVoiceButton(button) { return }
        guard pressed.insert(button).inserted else { return }
        // Second press within doubleTapWindow -> immediately fire double-tap action!
        if let pendingSingle = pendingSingleTapWorkItems.removeValue(forKey: button) {
            pendingSingle.cancel()
            firedGestureButtons.insert(button)
            if let doubleAction = mappings.doubleTapButtons[button], doubleAction.target != "none" {
                execute(action: doubleAction, for: button)
            }
            return
        }
        let longAction = mappings.longPressButtons[button].flatMap { $0.target == "none" ? nil : $0 }
        let doubleAction = mappings.doubleTapButtons[button].flatMap { $0.target == "none" ? nil : $0 }
        if let longAction {
            guard ActionCatalog.isValid(longAction) else { status(L10n.t("按键设置无效", "Invalid button mapping")); return }
            deferredShortPressButtons.insert(button)
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.pressed.contains(button) else { return }
                self.pendingHoldWorkItems.removeValue(forKey: button)
                self.deferredShortPressButtons.remove(button)
                self.firedGestureButtons.insert(button)
                self.execute(action: longAction, for: button)
            }
            pendingHoldWorkItems[button] = work
            DispatchQueue.main.asyncAfter(deadline: .now() + longPressThreshold, execute: work)
            return
        }
        if doubleAction != nil {
            deferredShortPressButtons.insert(button)
            return
        }
        let action = mappings.buttons[button] ?? .none
        if action.target.hasPrefix("passthrough:") {
            guard ActionCatalog.isValid(action) else { status(L10n.t("按键设置无效", "Invalid button mapping")); return }
            let passthroughKey = String(action.target.dropFirst("passthrough:".count))
            do {
                if switcherActive {
                    if button == "07" {
                        try send(["type": "app_switcher_commit"])
                        switcherActive = false
                        return
                    }
                    try send(["type": "app_switcher_cancel"])
                    switcherActive = false
                }
                try send(["type": "post_key_down", "target": passthroughKey])
                activePassthroughButtons[button] = passthroughKey
            } catch { status(L10n.f("按键发送失败：%@", "Failed to send button action: %@", error.localizedDescription)) }
            return
        }
        execute(action: action, for: button)
    }

    private func execute(action: ButtonAction, for button: String) {
        guard ActionCatalog.isValid(action) else { status(L10n.t("按键设置无效", "Invalid button mapping")); return }
        do {
            if switcherActive && button == "07" {
                try send(["type": "app_switcher_commit"])
                switcherActive = false
                return
            }
            if switcherActive && action.target != "none" && !["sendEnter", "cancelRecording", "appSwitcher", "appSwitcherLeft", "appSwitcherRight", "arrowLeft", "arrowRight"].contains(action.target) {
                try send(["type": "app_switcher_cancel"])
                switcherActive = false
            }
            switch action.target {
            case "none": break
            case "snapnoteNewNote": createSnapNote()
            case "sendEnter":
                if switcherActive { try send(["type": "app_switcher_commit"]); switcherActive = false }
                else { try send(["type": "post_key", "target": "return"]) }
            case "toggleVoiceRecording":
                toggleVoice()
            case "cancelRecording":
                if switcherActive { try send(["type": "app_switcher_cancel"]); switcherActive = false }
                else { cancelVoice() }
            case "appSwitcher", "appSwitcherLeft", "appSwitcherRight":
                try send(["type": "post_key", "target": action.target])
                switcherActive = true
            case "typeText":
                try send(["type": "post_key", "target": "typeTextAndEnter", "text": action.text ?? ""])
            case "pasteText":
                try send(["type": "post_key", "target": "typeTextOnly", "text": action.text ?? ""])
            default:
                if action.target.hasPrefix("passthrough:") {
                    let passthroughKey = String(action.target.dropFirst("passthrough:".count))
                    try send(["type": "post_key", "target": passthroughKey])
                    return
                }
                let shortcut: ShortcutDefinition?
                if action.target.hasPrefix("shortcut:") || action.target.hasPrefix("key:") { shortcut = ShortcutDefinition(encoded: action.target) }
                else if (1...12).contains(where: { action.target == "F\($0)" }) { shortcut = ShortcutDefinition(keyName: action.target) }
                else { shortcut = nil }
                if let shortcut { try sendShortcut(shortcut) }
                else { try send(["type": "post_key", "target": action.target]) }
            }
        } catch { status(L10n.f("按键发送失败：%@", "Failed to send button action: %@", error.localizedDescription)) }
    }
}
