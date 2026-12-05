import Foundation
import VoiceSessions

/// Persist stable helper key identifiers rather than menu indexes or titles.
struct KeyboardSettings {
    static let followInputSelectionIndex = 0
    static let disabledSelectionIndex = 1
    static let firstChoiceSelectionIndex = 2
    static func customSelectionIndex(choicesCount: Int) -> Int { firstChoiceSelectionIndex + choicesCount }
    static let followMigrationDoneKey = "didMigrateWakeFollowInput.v1"

    private static let defaultKeyName = "Fn"
    private static let followInputValue = "follow_input"
    private static let disabledValue = "disabled"
    private let defaults: UserDefaults
    private let wakeKey = "keyboardWakeKey"
    private let inputKey = "inputShortcutKey"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// Default on fresh install is following `inputShortcutKey` until the user explicitly changes wake key.
    var isWakeFollowingInput: Bool {
        guard let raw = defaults.string(forKey: wakeKey) else { return true }
        return raw == Self.followInputValue
    }

    /// One-time migration for upgrading users who previously had to set wake key manually to the exact same key as input shortcut.
    func migrateSameKeyWakeToFollowIfNeeded() {
        guard !defaults.bool(forKey: Self.followMigrationDoneKey) else { return }
        defer { defaults.set(true, forKey: Self.followMigrationDoneKey) }
        guard let rawWake = defaults.string(forKey: wakeKey),
              rawWake != Self.disabledValue,
              rawWake != Self.followInputValue,
              let wakeDef = ShortcutDefinition(encoded: rawWake) ?? ShortcutDefinition(keyName: rawWake),
              wakeDef == inputDefinition() else {
            return
        }
        defaults.set(Self.followInputValue, forKey: wakeKey)
    }

    func wakeSelection(choices: [InputShortcut]) -> Int {
        if isWakeFollowingInput { return Self.followInputSelectionIndex }
        guard let definition = wakeDefinition() else { return Self.disabledSelectionIndex }
        guard definition.modifiers.isEmpty,
              let index = choices.firstIndex(where: { $0.helperKey == definition.keyName }) else {
            return Self.customSelectionIndex(choicesCount: choices.count)
        }
        return Self.firstChoiceSelectionIndex + index
    }

    func inputSelection(choices: [InputShortcut]) -> Int {
        let definition = inputDefinition()
        guard definition.modifiers.isEmpty,
              let index = choices.firstIndex(where: { $0.helperKey == definition.keyName }) else { return choices.count }
        return index
    }

    func wakeDefinition() -> ShortcutDefinition? {
        if isWakeFollowingInput {
            let input = inputDefinition()
            return input.supportedByLegacyKeyboardTrigger ? input : nil
        }
        guard let raw = defaults.string(forKey: wakeKey), raw != Self.disabledValue else {
            return nil
        }
        guard let result = ShortcutDefinition(encoded: raw) ?? ShortcutDefinition(keyName: raw),
              result.supportedByLegacyKeyboardTrigger else { return nil }
        return result
    }
    func inputDefinition() -> ShortcutDefinition {
        if let raw = defaults.string(forKey: inputKey),
           let value = ShortcutDefinition(encoded: raw) ?? ShortcutDefinition(keyName: raw) { return value }
        return ShortcutDefinition(keyName: Self.defaultKeyName)!
    }
    func saveWakeDefinition(_ value: ShortcutDefinition) {
        guard value.supportedByLegacyKeyboardTrigger else { return }
        defaults.set(value.encoded, forKey: wakeKey)
    }
    func saveInputDefinition(_ value: ShortcutDefinition) { defaults.set(value.encoded, forKey: inputKey) }

    func saveWakeFollowInput() {
        defaults.set(Self.followInputValue, forKey: wakeKey)
    }

    func saveWakeDisabled() {
        defaults.set(Self.disabledValue, forKey: wakeKey)
    }

    func saveWake(selection: Int, choices: [InputShortcut]) {
        if selection == Self.followInputSelectionIndex {
            saveWakeFollowInput()
            return
        }
        if selection == Self.disabledSelectionIndex {
            saveWakeDisabled()
            return
        }
        let index = selection - Self.firstChoiceSelectionIndex
        if choices.indices.contains(index) {
            defaults.set(choices[index].helperKey, forKey: wakeKey)
        } else {
            saveWakeDisabled()
        }
    }

    func saveInput(selection: Int, choices: [InputShortcut]) {
        guard choices.indices.contains(selection) else { return }
        defaults.set(choices[selection].helperKey, forKey: inputKey)
    }
}

/// Independent of Bluetooth and audio status, which can change concurrently.
struct KeyboardListenerStatus {
    enum State: Equatable { case disabled, stopped, starting, ready(String), permissionRequired, failed }
    private(set) var state: State = .stopped

    mutating func connecting(key: String?) { state = key == nil ? .disabled : .starting }
    mutating func receive(_ message: [String: Any]) {
        switch message["type"] as? String {
        case "keyboard_trigger_ready":
            guard message["captureCancelOnly"] as? Bool != true else { return }
            state = .ready(message["key"] as? String ?? "")
        case "keyboard_trigger_error": state = .failed
        case "permission_required":
            if message["permission"] as? String == "accessibility",
               message["source"] as? String == "keyboard-trigger" { state = .permissionRequired }
        case "helper_process_exited": state = .stopped
        default: break
        }
    }

    var text: String {
        switch state {
        case .disabled: return L10n.t("未启用", "Disabled")
        case .stopped: return L10n.t("未连接", "Disconnected")
        case .starting: return L10n.t("启动中", "Starting")
        case .ready: return L10n.t("已启用", "Enabled")
        case .permissionRequired: return L10n.f("需要%@权限", "Needs %@", AppModel.accessibilityPermissionName)
        case .failed: return L10n.t("启动失败", "Failed")
        }
    }
}
