import AppKit
import CoreGraphics
import SwiftUI
import VoiceSessions

extension ShortcutDefinition {
    static func localizedKeyLabel(for keyName: String) -> String {
        switch keyName {
        case "Space": return L10n.t("空格", "Space")
        case "Return": return L10n.t("回车 ↩", "Return ↩")
        case "Escape": return "Esc ⎋"
        case "Tab": return "Tab ⇥"
        case "Backspace": return L10n.t("退格 ⌫", "Delete ⌫")
        case "ForwardDelete": return L10n.t("删除 ⌦", "Forward Delete ⌦")
        case "Home": return "Home ↖"
        case "End": return "End ↘"
        case "PageUp": return "Page Up ⇞"
        case "PageDown": return "Page Down ⇟"
        case "ArrowUp": return L10n.t("↑ 方向上", "↑ Up Arrow")
        case "ArrowDown": return L10n.t("↓ 方向下", "↓ Down Arrow")
        case "ArrowLeft": return L10n.t("← 方向左", "← Left Arrow")
        case "ArrowRight": return L10n.t("→ 方向右", "→ Right Arrow")
        case "LeftCommand": return L10n.t("左 ⌘ Command", "Left ⌘ Command")
        case "RightCommand": return L10n.t("右 ⌘ Command", "Right ⌘ Command")
        case "LeftOption": return L10n.t("左 ⌥ Option", "Left ⌥ Option")
        case "RightOption": return L10n.t("右 ⌥ Option", "Right ⌥ Option")
        case "LeftControl": return L10n.t("左 ⌃ Control", "Left ⌃ Control")
        case "RightControl": return L10n.t("右 ⌃ Control", "Right ⌃ Control")
        case "LeftShift": return L10n.t("左 ⇧ Shift", "Left ⇧ Shift")
        case "RightShift": return L10n.t("右 ⇧ Shift", "Right ⇧ Shift")
        case "Fn": return "Fn"
        default: return keyName
        }
    }

    static func compactKeySymbol(for keyName: String) -> String {
        switch keyName {
        case "Space": return L10n.t("空格", "Space")
        case "Return": return "↩"
        case "Escape": return "Esc"
        case "Tab": return "⇥"
        case "Backspace": return "⌫"
        case "ForwardDelete": return "⌦"
        case "Home": return "↖"
        case "End": return "↘"
        case "PageUp": return "⇞"
        case "PageDown": return "⇟"
        case "ArrowUp": return "↑"
        case "ArrowDown": return "↓"
        case "ArrowLeft": return "←"
        case "ArrowRight": return "→"
        case "LeftCommand": return L10n.t("左 ⌘", "Left ⌘")
        case "RightCommand": return L10n.t("右 ⌘", "Right ⌘")
        case "LeftOption": return L10n.t("左 ⌥", "Left ⌥")
        case "RightOption": return L10n.t("右 ⌥", "Right ⌥")
        case "LeftControl": return L10n.t("左 Control", "Left Control")
        case "RightControl": return L10n.t("右 Control", "Right Control")
        case "LeftShift": return L10n.t("左 Shift", "Left Shift")
        case "RightShift": return L10n.t("右 Shift", "Right Shift")
        case "Fn": return "Fn"
        default: return keyName
        }
    }

    var displayString: String {
        var prefix = ""
        let lowerMods = Set(modifiers.map { $0.lowercased() })
        if lowerMods.contains("fn") { prefix += "Fn " }
        if lowerMods.contains("control") || lowerMods.contains("leftcontrol") { prefix += "⌃" }
        if lowerMods.contains("rightcontrol") { prefix += L10n.t("右⌃", "R⌃") }
        if lowerMods.contains("option") || lowerMods.contains("leftoption") { prefix += "⌥" }
        if lowerMods.contains("rightoption") { prefix += L10n.t("右⌥", "R⌥") }
        if lowerMods.contains("shift") || lowerMods.contains("leftshift") { prefix += "⇧" }
        if lowerMods.contains("rightshift") { prefix += L10n.t("右⇧", "R⇧") }
        if lowerMods.contains("command") || lowerMods.contains("leftcommand") { prefix += "⌘" }
        if lowerMods.contains("rightcommand") { prefix += L10n.t("右⌘", "R⌘") }
        return prefix + Self.compactKeySymbol(for: keyName)
    }

    static func displayString(forEncoded raw: String) -> String {
        if let decoded = ShortcutDefinition(encoded: raw) ?? ShortcutDefinition(keyName: raw) {
            return decoded.displayString
        }
        return raw
    }
}

@MainActor
private final class ShortcutCaptureState: ObservableObject {
    @Published var selectedKey: String
    @Published var selectedModifiers: Set<String>
    @Published var errorMessage: String? = nil

    static let modifierOptions: [(id: String, symbol: String, title: String)] = [
        ("command", "⌘", "⌘ Command"),
        ("option", "⌥", "⌥ Option"),
        ("control", "⌃", "⌃ Control"),
        ("shift", "⇧", "⇧ Shift"),
        ("fn", "Fn", "Fn")
    ]

    static let standaloneModifiers: Set<String> = [
        "LeftCommand", "RightCommand",
        "LeftOption", "RightOption",
        "LeftControl", "RightControl",
        "LeftShift", "RightShift",
        "Fn"
    ]

    init(previous: ShortcutDefinition?) {
        self.selectedKey = previous?.keyName ?? "N"
        self.selectedModifiers = Set(previous?.modifiers ?? ["command", "option"])
    }

    var orderedModifiers: [String] {
        Self.modifierOptions.map(\.id).filter { selectedModifiers.contains($0) }
    }

    var previewText: String {
        if let def = ShortcutDefinition(keyName: selectedKey, modifiers: orderedModifiers) {
            return def.displayString
        }
        let symbols = Self.modifierOptions
            .filter { selectedModifiers.contains($0.id) }
            .map(\.symbol)
            .joined()
        return symbols + ShortcutDefinition.compactKeySymbol(for: selectedKey)
    }

    func toggleModifier(_ id: String) {
        errorMessage = nil
        if Self.standaloneModifiers.contains(selectedKey) {
            selectedKey = "Space"
        }
        if selectedModifiers.contains(id) {
            selectedModifiers.remove(id)
        } else {
            selectedModifiers.insert(id)
        }
    }

    func chooseKey(_ key: String) {
        errorMessage = nil
        selectedKey = key
        if Self.standaloneModifiers.contains(key) {
            selectedModifiers.removeAll()
        }
    }
}

private struct ShortcutRecorderPanelView: View {
    @ObservedObject var state: ShortcutCaptureState
    let globalWake: Bool
    let onConfirm: (ShortcutDefinition) -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.s16) {
            HStack(spacing: DS.s8) {
                Image(systemName: "keyboard.badge.ellipsis")
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                Text(L10n.t("录制快捷键", "Record Shortcut"))
                    .font(.headline)
                    .foregroundStyle(.primary)
                Spacer()
            }

            VStack(spacing: DS.s8) {
                Text(L10n.t("请按下快捷键", "Press a shortcut"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                Text(state.previewText)
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, DS.s16)
                    .padding(.vertical, 6)

                Text(L10n.t("直接按键自动识别 · 按 Esc 取消", "Press any key to capture · Esc to cancel"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, DS.s12)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.accentColor.opacity(0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 1.5)
            )

            VStack(alignment: .leading, spacing: 10) {
                Text(L10n.t("手动选择", "Manual Selection"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: DS.s12) {
                    Text(L10n.t("主键", "Key"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(width: L10n.isEnglish ? 64 : 44, alignment: .leading)

                    Menu {
                        ForEach(ShortcutDefinition.supportedKeyNames, id: \.self) { name in
                            Button {
                                state.chooseKey(name)
                            } label: {
                                if name == state.selectedKey {
                                    Label(ShortcutDefinition.localizedKeyLabel(for: name), systemImage: "checkmark")
                                } else {
                                    Text(ShortcutDefinition.localizedKeyLabel(for: name))
                                }
                            }
                        }
                    } label: {
                        Text(ShortcutDefinition.localizedKeyLabel(for: state.selectedKey))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .menuStyle(.borderedButton)
                }

                HStack(alignment: .top, spacing: DS.s12) {
                    Text(L10n.t("修饰键", "Modifiers"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(width: L10n.isEnglish ? 64 : 44, alignment: .leading)
                        .padding(.top, 4)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            ForEach(ShortcutCaptureState.modifierOptions.prefix(3), id: \.id) { item in
                                modifierChip(item)
                            }
                        }
                        HStack(spacing: 6) {
                            ForEach(ShortcutCaptureState.modifierOptions.suffix(2), id: \.id) { item in
                                modifierChip(item)
                            }
                        }
                    }
                }
            }

            if let errorMessage = state.errorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            CardDivider()

            HStack {
                Spacer()
                Button(L10n.t("取消", "Cancel")) {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)

                Button(L10n.t("确定", "OK")) {
                    validateAndSubmit()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(DS.s20)
        .frame(width: L10n.isEnglish ? 390 : 360)
        .background(DS.windowBackground)
    }

    private func modifierChip(_ item: (id: String, symbol: String, title: String)) -> some View {
        let isOn = state.selectedModifiers.contains(item.id)
        return Button {
            state.toggleModifier(item.id)
        } label: {
            Text(item.title)
                .font(.caption.weight(isOn ? .semibold : .regular))
                .foregroundStyle(isOn ? Color.accentColor : .primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isOn ? Color.accentColor.opacity(0.15) : DS.subtleFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(isOn ? Color.accentColor.opacity(0.45) : DS.border, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    private func validateAndSubmit() {
        guard let value = ShortcutDefinition(keyName: state.selectedKey, modifiers: state.orderedModifiers) else {
            state.errorMessage = L10n.t("单独修饰键不能再叠加其他修饰键", "A standalone modifier key cannot be combined with other modifiers.")
            return
        }
        if globalWake && !value.supportedByLegacyKeyboardTrigger {
            state.errorMessage = L10n.t("键盘触发键使用字母或数字时需搭配修饰键", "Letter or number keys require a modifier for Keyboard Trigger.")
            return
        }
        onConfirm(value)
    }
}

@MainActor
private final class ModalPanelCloseDelegate: NSObject, NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        if NSApp.modalWindow != nil {
            NSApp.stopModal(withCode: .cancel)
        }
    }
}

/// Capture in the foreground with a SwiftUI recording panel and localized manual fallback.
enum ShortcutPicker {
    @MainActor
    static func prompt(previous: ShortcutDefinition?, globalWake: Bool) -> ShortcutDefinition? {
        let state = ShortcutCaptureState(previous: previous)
        var confirmedResult: ShortcutDefinition? = nil

        let panelWidth: CGFloat = L10n.isEnglish ? 390 : 360
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: 340),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        panel.title = L10n.t("录制快捷键", "Record Shortcut")
        panel.isReleasedWhenClosed = false
        panel.appearance = AppModel.currentWindowAppearance
        let closeDelegate = ModalPanelCloseDelegate()
        panel.delegate = closeDelegate

        let rootView = ShortcutRecorderPanelView(
            state: state,
            globalWake: globalWake,
            onConfirm: { result in
                confirmedResult = result
                NSApp.stopModal(withCode: .OK)
            },
            onCancel: {
                NSApp.stopModal(withCode: .cancel)
            }
        )
        panel.contentViewController = NSHostingController(rootView: rootView)
        panel.center()

        var ordinaryKeyCaptured = false
        let monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            let matched = ShortcutDefinition.supportedKeyNames.first { name in
                guard let definition = ShortcutDefinition(keyName: name),
                      let first = definition.systemShortcut.events.first else { return false }
                return first.keyCode == event.keyCode
            }
            if event.type == .keyDown {
                if event.keyCode == 0x35 {
                    NSApp.stopModal(withCode: .cancel)
                    return nil
                }
                guard let matched else { return nil }
                ordinaryKeyCaptured = true
                state.selectedKey = matched
                state.errorMessage = nil
                let flags = event.modifierFlags
                var mods = Set<String>()
                if flags.contains(.command) { mods.insert("command") }
                if flags.contains(.option) { mods.insert("option") }
                if flags.contains(.control) { mods.insert("control") }
                if flags.contains(.shift) { mods.insert("shift") }
                if flags.contains(.function) { mods.insert("fn") }
                state.selectedModifiers = mods
                return nil
            }
            if let matched, ShortcutCaptureState.standaloneModifiers.contains(matched) {
                let down = CGEventSource.keyState(.combinedSessionState, key: event.keyCode)
                if down {
                    ordinaryKeyCaptured = false
                } else if !ordinaryKeyCaptured {
                    state.selectedKey = matched
                    state.selectedModifiers.removeAll()
                    state.errorMessage = nil
                }
            }
            return event
        }
        defer {
            if let monitor { NSEvent.removeMonitor(monitor) }
            panel.delegate = nil
            panel.orderOut(nil)
        }

        let response = withExtendedLifetime(closeDelegate) {
            NSApp.runModal(for: panel)
        }
        return response == .OK ? confirmedResult : nil
    }
}
