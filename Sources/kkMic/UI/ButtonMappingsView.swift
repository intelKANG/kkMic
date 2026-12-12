import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VoiceSessions

struct ButtonMappingsView: View {
    private enum EditingGesture: String, CaseIterable, Identifiable {
        case singleTap
        case doubleTap
        case longPress
        var id: String { rawValue }
    }

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var model: AppModel
    @State private var draft: ButtonMappings
    @State private var lastSyncedMappings: ButtonMappings
    @State private var externalMappingsChangedWhileDirty: Bool = false
    @State private var selectedButtonID: String
    @State private var editingGesture: EditingGesture = .singleTap
    @State private var installedAppPresets: [ResolvedAppPreset] = AppPresetCatalog.installedPresets()

    private let customShortcutChoice = "__shortcut"
    private let chooseAppChoice = "__app"
    private let openURLChoice = "__url"
    private let chooseFileChoice = "__file"
    private let typeTextChoice = "__text"
    private let pasteTextChoice = "__pasteText"
    private let snapnoteChoice = "__snapnote"

    private struct ButtonMeta: Identifiable {
        let id: String
        let zhName: String
        let enName: String
        let symbol: String

        var name: String {
            L10n.t(zhName, enName)
        }
    }

    // Left column (top-to-bottom matching the physical Google TV remote left side)
    private static let leftColumnItems: [ButtonMeta] = [
        .init(id: "03", zhName: "方向上", enName: "Up", symbol: "arrow.up"),
        .init(id: "05", zhName: "方向左", enName: "Left", symbol: "arrow.left"),
        .init(id: "04", zhName: "方向下", enName: "Down", symbol: "arrow.down"),
        .init(id: "0B", zhName: "返回", enName: "Back", symbol: "arrow.uturn.backward"),
        .init(id: "0A", zhName: "Home", enName: "Home", symbol: "house.fill"),
        .init(id: "0E", zhName: "YouTube", enName: "YouTube", symbol: "play.rectangle.fill"),
        .init(id: "01", zhName: "电源", enName: "Power", symbol: "power")
    ]

    // Right column (strict monotonic top-to-bottom matching RemoteIllustration.anchorPoint(for:).y)
    private static let rightColumnItems: [ButtonMeta] = [
        .init(id: "07", zhName: "确认", enName: "Select", symbol: "circle.inset.filled"),
        .init(id: "06", zhName: "方向右", enName: "Right", symbol: "arrow.right"),
        .init(id: "0C", zhName: "音量＋", enName: "Vol +", symbol: "speaker.wave.3.fill"),
        .init(id: "0D", zhName: "音量－", enName: "Vol −", symbol: "speaker.wave.1.fill"),
        .init(id: "09", zhName: "语音键", enName: "Voice", symbol: "mic.fill"),
        .init(id: "08", zhName: "静音", enName: "Mute", symbol: "speaker.slash.fill"),
        .init(id: "0F", zhName: "Netflix", enName: "Netflix", symbol: "film.fill"),
        .init(id: "11", zhName: "信源", enName: "Input", symbol: "display")
    ]

    private static func normalizeButtonID(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        return raw.lowercased() == "voice" ? "09" : raw.uppercased()
    }

    init(model: AppModel) {
        self.model = model
        self._draft = State(initialValue: model.mappings)
        self._lastSyncedMappings = State(initialValue: model.mappings)
        self._selectedButtonID = State(initialValue: Self.normalizeButtonID(model.lastPressedButtonID) ?? "07")
    }

    private var hasUnsavedChanges: Bool {
        draft != model.mappings
    }

    var body: some View {
        VStack(spacing: 0) {
            PageScaffold(
                scrollable: false,
                padding: EdgeInsets(top: 14, leading: DS.s24, bottom: 12, trailing: DS.s24)
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    topControlBar
                    if model.isJieLi011BRemote {
                        jieli011BNoticeBar
                    }
                    mappingWorkbench
                    Spacer(minLength: 0)
                }
            }

            if hasUnsavedChanges {
                stickyBottomBar
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(DS.windowBackground)
        .animation(DS.stateAnimation, value: hasUnsavedChanges)
        .onAppear {
            installedAppPresets = AppPresetCatalog.installedPresets()
            if let id = Self.normalizeButtonID(model.lastPressedButtonID) {
                selectedButtonID = id
            }
            syncUnsavedRegistration()
        }
        .onChange(of: draft) { newDraft in
            if newDraft == model.mappings {
                externalMappingsChangedWhileDirty = false
            }
            syncUnsavedRegistration()
        }
        .onChange(of: model.mappings) { newValue in
            let wasDirty = (draft != lastSyncedMappings)
            lastSyncedMappings = newValue
            if !wasDirty {
                draft = newValue
                externalMappingsChangedWhileDirty = false
            } else if draft != newValue {
                externalMappingsChangedWhileDirty = true
            } else {
                externalMappingsChangedWhileDirty = false
            }
            syncUnsavedRegistration()
        }
        .onChange(of: model.lastPressedButtonID) { newValue in
            if let id = Self.normalizeButtonID(newValue) {
                withAnimation(DS.stateAnimation) {
                    selectedButtonID = id
                }
            }
        }
    }

    private func syncUnsavedRegistration() {
        model.registerUnsavedChanges(
            for: .mappings,
            hasChanges: draft != model.mappings,
            onSave: { saveMappings() },
            onDiscard: {
                draft = model.mappings
                lastSyncedMappings = model.mappings
                externalMappingsChangedWhileDirty = false
            }
        )
    }

    // MARK: - Compact Top Control Bar

    private var topControlBar: some View {
        HStack(alignment: .center, spacing: DS.s12) {
            Picker("", selection: $editingGesture) {
                ForEach(EditingGesture.allCases) { gesture in
                    Text(gestureTabTitle(for: gesture)).tag(gesture)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: L10n.isEnglish ? 256 : 236)
            .help(L10n.t("每个按键可同时配置单击、双击与长按动作，互不冲突", "Each button supports independent tap, double-tap, and hold actions"))

            Spacer(minLength: DS.s12)

            if model.isControlsLocked {
                StatusPill(
                    title: L10n.t("收音中不可修改", "Locked while recording"),
                    tone: .warning,
                    systemImage: "lock.fill"
                )
            }

            if draft != model.defaultMappingsForActiveProfile {
                Button(L10n.t("恢复默认", "Reset Defaults")) {
                    withAnimation(DS.stateAnimation) {
                        draft = model.defaultMappingsForActiveProfile
                    }
                }
                .controlSize(.small)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(model.isControlsLocked)
                .help(L10n.t("恢复所有按键为默认映射", "Reset all buttons to default mappings"))
            }
        }
        .frame(minHeight: 32)
    }

    private var jieli011BNoticeBar: some View {
        let isPhysicalVoiceActive = draft.buttons["09"]?.target == "toggleVoiceRecording"
        let tint: Color = isPhysicalVoiceActive ? .orange : .accentColor
        let icon = isPhysicalVoiceActive ? "exclamationmark.triangle.fill" : "bolt.fill"
        let message = isPhysicalVoiceActive
            ? L10n.t(
                "注意：0x011B 实体「语音键」单击有约 1.6 秒固件延迟，建议使用「确认键」收音（0.38s）。",
                "Warning: 0x011B's physical Voice button has a ~1.6s firmware tap delay. Select (0.38s) is recommended."
            )
            : L10n.t(
                "0x011B 默认由「确认键」极速收音（0.38s），原「语音键」改为发送 Enter；仅对本型号生效，不影响旧款遥控器。",
                "0x011B defaults to Select for fast 0.38s voice input and Voice for Enter. Older remotes are unaffected."
            )

        return HStack(spacing: DS.s8) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
            Text(message)
                .font(.caption)
                .foregroundStyle(isPhysicalVoiceActive ? .primary : .secondary)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: DS.controlRadius, style: .continuous)
                .fill(tint.opacity(isPhysicalVoiceActive ? 0.11 : 0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.controlRadius, style: .continuous)
                .strokeBorder(tint.opacity(isPhysicalVoiceActive ? 0.32 : 0.22), lineWidth: 1)
        )
    }

    // MARK: - Standard Three-Column Workbench

    private var mappingWorkbench: some View {
        HStack(alignment: .top, spacing: 20) {
            // Left column (7 × 44pt cards + 6 × 19pt spacing = 422pt)
            VStack(spacing: 19) {
                ForEach(Self.leftColumnItems) { item in
                    configurableButtonCard(for: item, side: .left)
                }
            }
            .frame(maxWidth: .infinity, alignment: .top)

            // Center remote stage (top-aligned with both card columns)
            centerRemoteStage
                .frame(width: 178, alignment: .top)

            // Right column (8 × 44pt cards + 7 × 10pt spacing = 422pt)
            VStack(spacing: 10) {
                ForEach(Self.rightColumnItems) { item in
                    configurableButtonCard(for: item, side: .right)
                }
            }
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .overlayPreferenceValue(MappingAnchorPrefKey.self) { prefs in
            GeometryReader { geo in
                connectorLinesCanvas(prefs: prefs, in: geo)
            }
            .allowsHitTesting(false)
        }
    }

    private var centerRemoteStage: some View {
        ZStack {
            // Soft Google-TV inspired stage aura behind the remote
            Capsule(style: .circular)
                .fill(
                    LinearGradient(
                        colors: [
                            Color.accentColor.opacity(0.07),
                            Color.primary.opacity(0.03),
                            Color.accentColor.opacity(0.04)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 174, height: 428)
                .overlay(
                    Capsule(style: .circular)
                        .strokeBorder(DS.border, lineWidth: 1)
                )

            RemoteIllustration(
                highlighted: selectedButtonID,
                compact: false
            ) { tappedID in
                withAnimation(DS.stateAnimation) {
                    selectedButtonID = tappedID
                }
            }
            .anchorPreference(key: MappingAnchorPrefKey.self, value: .bounds) { bounds in
                [.init(kind: .remoteBounds, id: "remote", side: .left, bounds: bounds)]
            }
        }
    }

    // MARK: - Cards

    fileprivate enum ColumnSide {
        case left
        case right
    }

    private func gestureTabTitle(for gesture: EditingGesture) -> String {
        switch gesture {
        case .singleTap:
            return L10n.t("单击", "Tap")
        case .doubleTap:
            let count = draft.doubleTapButtons.values.filter { $0.target != "none" }.count
            return count > 0 ? L10n.f("双击 · %d", "Double · %d", count) : L10n.t("双击", "Double")
        case .longPress:
            let count = draft.longPressButtons.values.filter { $0.target != "none" }.count
            return count > 0 ? L10n.f("长按 · %d", "Hold · %d", count) : L10n.t("长按", "Hold")
        }
    }

    private func currentAction(for id: String) -> ButtonAction {
        switch editingGesture {
        case .singleTap:
            return draft.buttons[id] ?? .none
        case .doubleTap:
            return draft.doubleTapButtons[id] ?? .none
        case .longPress:
            return draft.longPressButtons[id] ?? .none
        }
    }

    private func setAction(_ action: ButtonAction, for id: String) {
        switch editingGesture {
        case .singleTap:
            draft.buttons[id] = action
        case .doubleTap:
            if action.target == "none" {
                draft.doubleTapButtons.removeValue(forKey: id)
            } else {
                draft.doubleTapButtons[id] = action
            }
        case .longPress:
            if action.target == "none" {
                draft.longPressButtons.removeValue(forKey: id)
            } else {
                draft.longPressButtons[id] = action
            }
        }
    }

    private func otherConfiguredGestureBadges(for id: String) -> [(short: String, full: String)] {
        var badges: [(String, String)] = []
        if editingGesture != .singleTap, let act = draft.buttons[id], act.target != "none" {
            badges.append((L10n.t("单", "1×"), L10n.t("已配置单击", "Tap action configured")))
        }
        if editingGesture != .doubleTap, let act = draft.doubleTapButtons[id], act.target != "none" {
            badges.append((L10n.t("双", "2×"), L10n.t("已配置双击", "Double-tap action configured")))
        }
        if editingGesture != .longPress, let act = draft.longPressButtons[id], act.target != "none" {
            badges.append((L10n.t("长", "H"), L10n.t("已配置长按", "Hold action configured")))
        }
        return badges
    }

    private func configurableButtonCard(for item: ButtonMeta, side: ColumnSide) -> some View {
        let isSelected = (selectedButtonID == item.id)
        let currentAction = currentAction(for: item.id)
        let appInfo = resolvedApplication(for: currentAction)
        let otherBadges = otherConfiguredGestureBadges(for: item.id)

        return Card(
            padding: 8,
            isHighlighted: isSelected
        ) {
            HStack(spacing: 6) {
                iconBadge(
                    symbol: item.symbol,
                    isSelected: isSelected
                )

                Text(item.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .layoutPriority(2)

                if !otherBadges.isEmpty {
                    HStack(spacing: 3) {
                        ForEach(otherBadges, id: \.short) { badge in
                            Text(badge.short)
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(Color.accentColor.opacity(0.13))
                                )
                                .fixedSize(horizontal: true, vertical: false)
                                .help(badge.full)
                        }
                    }
                }

                Spacer(minLength: 4)

                if let icon = appInfo?.icon {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 15, height: 15)
                }

                actionMenu(for: item.id)
            }
            .frame(height: 28)
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(DS.stateAnimation) {
                    selectedButtonID = item.id
                }
            }
        }
        .help(L10n.f("%@：%@", "%@: %@", item.name, actionSummary(for: item.id)))
        .anchorPreference(key: MappingAnchorPrefKey.self, value: .bounds) { bounds in
            [.init(kind: .cardBounds, id: item.id, side: side, bounds: bounds)]
        }
    }

    private func iconBadge(symbol: String, isSelected: Bool) -> some View {
        ZStack {
            Circle()
                .fill(isSelected ? Color.accentColor : DS.subtleFill)
                .frame(width: 26, height: 26)

            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isSelected ? Color.white : Color.secondary)
        }
    }

    @ViewBuilder
    private func actionMenu(for id: String) -> some View {
        let action = currentAction(for: id)
        let desired = desiredMenuChoice(for: action)
        let summary = compactActionSummary(for: id)
        let appInfo = resolvedApplication(for: action)

        Menu {
            Button {
                selectMenuOption(choice: "none", for: id)
            } label: {
                let title = ActionCatalog.label(for: "none") ?? L10n.t("不操作", "None")
                if desired == "none" {
                    Label(title, systemImage: "checkmark")
                } else {
                    Text(title)
                }
            }

            ForEach(ActionCatalog.sections) { section in
                Menu {
                    ForEach(section.options, id: \.target) { option in
                        Button {
                            selectMenuOption(choice: option.target, for: id)
                        } label: {
                            if desired == option.target {
                                Label(option.label, systemImage: "checkmark")
                            } else {
                                Text(option.label)
                            }
                        }
                    }
                } label: {
                    let hasSelected = section.options.contains { $0.target == desired }
                    Label(section.title, systemImage: hasSelected ? "checkmark" : section.symbol)
                }
            }

            Divider()

            if !installedAppPresets.isEmpty {
                Menu {
                    ForEach(installedAppPresets) { preset in
                        let presetTarget = "\(preset.prefersInputFocus ? "openAppFocus:" : "openApp:")\(preset.bundleIdentifier)"
                        Button {
                            selectPresetApp(preset, for: id)
                        } label: {
                            if action.target == presetTarget {
                                Label(preset.displayName, systemImage: "checkmark")
                            } else {
                                Text(preset.displayName)
                            }
                        }
                    }
                } label: {
                    let hasSelectedPreset = installedAppPresets.contains { preset in
                        action.target == "\(preset.prefersInputFocus ? "openAppFocus:" : "openApp:")\(preset.bundleIdentifier)"
                    }
                    Label(
                        L10n.t("打开常用应用", "Open Popular App"),
                        systemImage: hasSelectedPreset ? "checkmark" : "square.grid.2x2"
                    )
                }
            }

            Button {
                selectMenuOption(choice: chooseAppChoice, for: id)
            } label: {
                let appName = appInfo?.displayName ?? (action.target.components(separatedBy: ":").last ?? "")
                let title = desired == chooseAppChoice
                    ? (action.target.hasPrefix("openAppFocus:")
                        ? L10n.f("应用（聚焦）：%@", "App (Focus): %@", appName)
                        : L10n.f("应用：%@", "App: %@", appName))
                    : L10n.t("选择其他应用…", "Choose Other App…")
                if desired == chooseAppChoice {
                    Label(title, systemImage: "checkmark")
                } else {
                    Text(title)
                }
            }

            Button {
                selectMenuOption(choice: openURLChoice, for: id)
            } label: {
                let title = desired == openURLChoice
                    ? L10n.f("网址：%@", "URL: %@", urlDisplaySummary(from: action.target))
                    : L10n.t("打开网址 / URL Scheme…", "Open URL / Scheme…")
                if desired == openURLChoice {
                    Label(title, systemImage: "checkmark")
                } else {
                    Text(title)
                }
            }

            Button {
                selectMenuOption(choice: chooseFileChoice, for: id)
            } label: {
                let title = desired == chooseFileChoice
                    ? L10n.f("文件：%@", "File: %@", URL(fileURLWithPath: String(action.target.dropFirst("openFile:".count))).lastPathComponent)
                    : L10n.t("选择文件…", "Choose File…")
                if desired == chooseFileChoice {
                    Label(title, systemImage: "checkmark")
                } else {
                    Text(title)
                }
            }

            Button {
                selectMenuOption(choice: typeTextChoice, for: id)
            } label: {
                let title = desired == typeTextChoice
                    ? ((action.text?.isEmpty == false)
                        ? L10n.f("输入并回车：%@", "Type & Enter: %@", action.text ?? "")
                        : L10n.t("输入文字并回车", "Type Text & Enter"))
                    : L10n.t("输入文字并回车…", "Type Text & Enter…")
                if desired == typeTextChoice {
                    Label(title, systemImage: "checkmark")
                } else {
                    Text(title)
                }
            }

            Button {
                selectMenuOption(choice: pasteTextChoice, for: id)
            } label: {
                let title = desired == pasteTextChoice
                    ? ((action.text?.isEmpty == false)
                        ? L10n.f("短语：%@", "Phrase: %@", action.text ?? "")
                        : L10n.t("输入常用短语", "Insert Phrase"))
                    : L10n.t("输入常用短语（不回车）…", "Insert Phrase (No Enter)…")
                if desired == pasteTextChoice {
                    Label(title, systemImage: "checkmark")
                } else {
                    Text(title)
                }
            }

            Button {
                selectMenuOption(choice: customShortcutChoice, for: id)
            } label: {
                let title = desired == customShortcutChoice
                    ? L10n.f("快捷键：%@", "Shortcut: %@", ShortcutDefinition.displayString(forEncoded: action.target))
                    : L10n.t("自定义快捷键…", "Custom Shortcut…")
                if desired == customShortcutChoice {
                    Label(title, systemImage: "checkmark")
                } else {
                    Text(title)
                }
            }

            Button {
                selectMenuOption(choice: snapnoteChoice, for: id)
            } label: {
                if desired == snapnoteChoice {
                    Label(L10n.t("新建快速笔记", "New Quick Note"), systemImage: "checkmark")
                } else {
                    Text(L10n.t("新建快速笔记", "New Quick Note"))
                }
            }
        } label: {
            Text(summary)
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .menuStyle(.borderedButton)
        .controlSize(.small)
        .frame(minWidth: 96, maxWidth: 120, alignment: .trailing)
        .disabled(model.isControlsLocked)
        .simultaneousGesture(
            TapGesture().onEnded {
                withAnimation(DS.stateAnimation) {
                    selectedButtonID = id
                }
            }
        )
    }

    // MARK: - Sticky Bottom Bar (Only shown when hasUnsavedChanges)

    private var stickyBottomBar: some View {
        VStack(spacing: 0) {
            CardDivider()

            HStack(alignment: .center, spacing: DS.s12) {
                HStack(spacing: DS.s8) {
                    StatusDot(tone: .warning, size: 7)
                    Text(
                        externalMappingsChangedWhileDirty
                            ? L10n.t("配置已从外部更新，当前保留未保存更改", "Mappings updated externally — keeping unsaved changes")
                            : L10n.t("有未保存更改", "Unsaved changes")
                    )
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: DS.s8)

                Button(L10n.t("放弃更改", "Reset")) {
                    withAnimation(DS.stateAnimation) {
                        draft = model.mappings
                        lastSyncedMappings = model.mappings
                        externalMappingsChangedWhileDirty = false
                    }
                }
                .controlSize(.regular)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(model.isControlsLocked)
                .help(L10n.t("放弃当前未保存的按键修改", "Discard unsaved button changes"))

                Button(L10n.t("保存", "Save")) {
                    saveMappings()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .fixedSize(horizontal: true, vertical: false)
                .keyboardShortcut(.defaultAction)
                .disabled(model.isControlsLocked)
                .help(L10n.t("保存", "Save"))
            }
            .padding(.horizontal, DS.s24)
            .padding(.vertical, 10)
            .background(DS.cardBackground)
        }
    }

    // MARK: - Connector Lines Canvas

    @ViewBuilder
    private func connectorLinesCanvas(prefs: [MappingAnchorItem], in geo: GeometryProxy) -> some View {
        if let remoteItem = prefs.first(where: { $0.kind == .remoteBounds }) {
            let remoteRect = geo[remoteItem.bounds]
            let cardItems = prefs.filter { $0.kind == .cardBounds }

            Canvas { context, _ in
                for item in cardItems where item.id != selectedButtonID {
                    drawConnector(for: item, remoteRect: remoteRect, in: geo, isSelected: false, context: &context)
                }
                if let activeItem = cardItems.first(where: { $0.id == selectedButtonID }) {
                    drawConnector(for: activeItem, remoteRect: remoteRect, in: geo, isSelected: true, context: &context)
                }
            }
        }
    }

    private func drawConnector(
        for item: MappingAnchorItem,
        remoteRect: CGRect,
        in geo: GeometryProxy,
        isSelected: Bool,
        context: inout GraphicsContext
    ) {
        let cardRect = geo[item.bounds]
        let unitAnchor = RemoteIllustration.anchorPoint(for: item.id)
        let targetPoint = CGPoint(
            x: remoteRect.minX + remoteRect.width * unitAnchor.x,
            y: remoteRect.minY + remoteRect.height * unitAnchor.y
        )
        let startPoint = CGPoint(
            x: item.side == .left ? cardRect.maxX : cardRect.minX,
            y: cardRect.midY
        )

        let bodyLeftX = remoteRect.minX + remoteRect.width * RemoteIllustration.bodyLeftUnitX
        let bodyRightX = remoteRect.minX + remoteRect.width * RemoteIllustration.bodyRightUnitX

        var path = Path()
        path.move(to: startPoint)

        if item.id == "07" {
            // Center OK button shares Y=92 with Right (06); arch cleanly above 06
            // while staying well right of Up (03), entering the top-right card horizontally.
            let control1 = CGPoint(x: (bodyRightX + startPoint.x) / 2, y: startPoint.y)
            let control2 = CGPoint(x: targetPoint.x + 10, y: startPoint.y)
            path.addCurve(to: targetPoint, control1: control1, control2: control2)
        } else {
            let turnX: CGFloat
            if item.side == .left {
                turnX = (startPoint.x + min(bodyLeftX, targetPoint.x)) / 2
            } else {
                turnX = (max(bodyRightX, targetPoint.x) + startPoint.x) / 2
            }
            path.addCurve(
                to: targetPoint,
                control1: CGPoint(x: turnX, y: startPoint.y),
                control2: CGPoint(x: turnX, y: targetPoint.y)
            )
        }

        if isSelected {
            context.stroke(
                path,
                with: .color(Color.accentColor.opacity(0.92)),
                style: StrokeStyle(lineWidth: 2.0, lineCap: .round)
            )
            let dotRadius: CGFloat = 3.0
            let startDot = Path(ellipseIn: CGRect(x: startPoint.x - dotRadius, y: startPoint.y - dotRadius, width: dotRadius * 2, height: dotRadius * 2))
            let endDot = Path(ellipseIn: CGRect(x: targetPoint.x - dotRadius, y: targetPoint.y - dotRadius, width: dotRadius * 2, height: dotRadius * 2))
            context.fill(startDot, with: .color(Color.accentColor))
            context.fill(endDot, with: .color(Color.accentColor))
        } else {
            let inactiveOpacity: Double = colorScheme == .dark ? 0.14 : 0.09
            context.stroke(
                path,
                with: .color(Color.primary.opacity(inactiveOpacity)),
                style: StrokeStyle(lineWidth: 1.0, lineCap: .round)
            )
        }
    }

    // MARK: - Action Selection & Prompts

    private struct ResolvedAppInfo {
        let displayName: String
        let icon: NSImage?
    }

    private static var appInfoCache: [String: ResolvedAppInfo] = [:]

    private func resolvedApplication(for action: ButtonAction) -> ResolvedAppInfo? {
        let target = action.target
        let isFocus = target.hasPrefix("openAppFocus:")
        let isOpen = target.hasPrefix("openApp:")
        guard isFocus || isOpen else { return nil }
        let prefix = isFocus ? "openAppFocus:" : "openApp:"
        let bundleID = String(target.dropFirst(prefix.count))
        guard !bundleID.isEmpty else { return nil }

        if let cached = Self.appInfoCache[bundleID] {
            return cached
        }

        let info: ResolvedAppInfo
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            var name = FileManager.default.displayName(atPath: url.path)
            if name.lowercased().hasSuffix(".app") {
                name = String(name.dropLast(4))
            }
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            icon.size = NSSize(width: 16, height: 16)
            info = ResolvedAppInfo(displayName: name.isEmpty ? bundleID : name, icon: icon)
        } else {
            info = ResolvedAppInfo(displayName: bundleID, icon: nil)
        }
        Self.appInfoCache[bundleID] = info
        return info
    }

    private func urlDisplaySummary(from target: String) -> String {
        let raw = String(target.dropFirst("openURL:".count))
        for prefix in ["https://", "http://"] {
            if raw.lowercased().hasPrefix(prefix) {
                let stripped = String(raw.dropFirst(prefix.count))
                return stripped.hasSuffix("/") ? String(stripped.dropLast()) : stripped
            }
        }
        return raw
    }

    private func desiredMenuChoice(for action: ButtonAction) -> String {
        if action.target.hasPrefix("shortcut:")
            || action.target.hasPrefix("key:")
            || (1...12).contains(where: { action.target == "F\($0)" }) {
            return customShortcutChoice
        } else if action.target.hasPrefix("openApp:") || action.target.hasPrefix("openAppFocus:") {
            return chooseAppChoice
        } else if action.target.hasPrefix("openURL:") {
            return openURLChoice
        } else if action.target.hasPrefix("openFile:") {
            return chooseFileChoice
        } else if action.target == "typeText" {
            return typeTextChoice
        } else if action.target == "pasteText" {
            return pasteTextChoice
        } else if action.target == "snapnoteNewNote" {
            return snapnoteChoice
        } else {
            return action.target
        }
    }

    func actionSummary(for id: String) -> String {
        let action = currentAction(for: id)
        let desired = desiredMenuChoice(for: action)
        switch desired {
        case customShortcutChoice:
            return L10n.f("快捷键：%@", "Shortcut: %@", ShortcutDefinition.displayString(forEncoded: action.target))
        case chooseAppChoice:
            let appName = resolvedApplication(for: action)?.displayName
                ?? (action.target.components(separatedBy: ":").last ?? "")
            if action.target.hasPrefix("openAppFocus:") {
                return L10n.f("应用（聚焦）：%@", "App (Focus): %@", appName)
            }
            return L10n.f("应用：%@", "App: %@", appName)
        case openURLChoice:
            return L10n.f("网址：%@", "URL: %@", urlDisplaySummary(from: action.target))
        case chooseFileChoice:
            return L10n.f("文件：%@", "File: %@", URL(fileURLWithPath: String(action.target.dropFirst("openFile:".count))).lastPathComponent)
        case typeTextChoice:
            if let text = action.text, !text.isEmpty {
                return L10n.f("输入并回车：%@", "Type & Enter: %@", text)
            }
            return L10n.t("输入文字并回车", "Type Text & Enter")
        case pasteTextChoice:
            if let text = action.text, !text.isEmpty {
                return L10n.f("短语：%@", "Phrase: %@", text)
            }
            return L10n.t("输入常用短语", "Insert Phrase")
        case snapnoteChoice:
            return L10n.t("新建快速笔记", "New Quick Note")
        default:
            return ActionCatalog.label(for: action.target) ?? action.target
        }
    }

    private func compactActionSummary(for id: String) -> String {
        let full = actionSummary(for: id)
        let action = currentAction(for: id)
        let desired = desiredMenuChoice(for: action)
        if desired == chooseAppChoice {
            let appName = resolvedApplication(for: action)?.displayName
                ?? (action.target.components(separatedBy: ":").last ?? "")
            if action.target.hasPrefix("openAppFocus:") {
                return L10n.f("%@（聚焦）", "%@ (Focus)", appName)
            }
            return appName
        }
        if desired == openURLChoice {
            return L10n.f("网址：%@", "URL: %@", urlDisplaySummary(from: action.target))
        }
        if desired == pasteTextChoice {
            if let text = action.text, !text.isEmpty {
                return L10n.f("短语：%@", "Phrase: %@", text)
            }
            return L10n.t("短语", "Phrase")
        }
        if L10n.isEnglish,
           desired == action.target,
           let range = full.range(of: " ("),
           full.hasSuffix(")") {
            return String(full[..<range.lowerBound])
        }
        return full
    }

    private func selectPresetApp(_ preset: ResolvedAppPreset, for id: String) {
        guard !model.isControlsLocked else { return }
        selectedButtonID = id
        let target = "\(preset.prefersInputFocus ? "openAppFocus:" : "openApp:")\(preset.bundleIdentifier)"
        let replacement = ButtonAction(target: target)
        if ActionCatalog.isValid(replacement) {
            setAction(replacement, for: id)
        }
    }

    private func selectMenuOption(choice: String, for id: String) {
        guard !model.isControlsLocked else { return }
        selectedButtonID = id
        let existing = currentAction(for: id)

        if model.isJieLi011BRemote && id == "09" && choice == "toggleVoiceRecording" {
            if existing.target != "toggleVoiceRecording" {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = L10n.t("确定将收音改回「语音键」吗？", "Use Physical Voice Button on 0x011B?")
                alert.informativeText = L10n.t(
                    "该型号（0x011B）芯片固件在单击实体「语音键」时会强制等待约 1.3–1.7 秒才开启麦克风；而使用「确认键」或其他按键仅需约 0.38 秒。\n\n若仍改回语音键，且「确认键」当前为收音，将自动把「确认键」恢复为「发送 Enter」。",
                    "On 0x011B firmware, single-tapping the physical Voice button waits ~1.3–1.7s before opening the mic, whereas Select takes ~0.38s.\n\nIf you proceed while Select is set to voice, Select will be restored to Send Enter."
                )
                alert.addButton(withTitle: L10n.t("保持确认键收音（推荐）", "Keep Select Button (Recommended)"))
                alert.addButton(withTitle: L10n.t("仍改回语音键", "Use Voice Button Anyway"))
                alert.window.appearance = AppModel.currentWindowAppearance
                guard alert.runModal() == .alertSecondButtonReturn else {
                    return
                }
            }
            let voiceAction = ButtonAction(target: "toggleVoiceRecording")
            if ActionCatalog.isValid(voiceAction) {
                setAction(voiceAction, for: id)
                if editingGesture == .singleTap && draft.buttons["07"]?.target == "toggleVoiceRecording" {
                    draft.buttons["07"] = ButtonAction(target: "sendEnter")
                }
            }
            return
        }

        var replacement: ButtonAction?
        switch choice {
        case customShortcutChoice:
            replacement = promptShortcut(previous: existing)
        case chooseAppChoice:
            replacement = promptApplication()
        case openURLChoice:
            let previousURL = existing.target.hasPrefix("openURL:")
                ? String(existing.target.dropFirst("openURL:".count))
                : nil
            replacement = promptURL(previous: previousURL)
        case chooseFileChoice:
            replacement = promptFile()
        case typeTextChoice:
            replacement = promptText(previous: existing.target == "typeText" ? existing.text : nil)
        case pasteTextChoice:
            replacement = promptPasteText(previous: existing.target == "pasteText" ? existing.text : nil)
        case snapnoteChoice:
            replacement = ButtonAction(target: "snapnoteNewNote")
        default:
            replacement = ButtonAction(target: choice)
        }
        if let replacement, ActionCatalog.isValid(replacement) {
            setAction(replacement, for: id)
        }
    }

    @discardableResult
    func saveMappings() -> Bool {
        guard !model.isControlsLocked else { return false }
        do {
            try model.applyMappings(draft)
            lastSyncedMappings = draft
            externalMappingsChangedWhileDirty = false
            model.clearUnsavedChanges(for: .mappings)
            return true
        } catch {
            showError(error.localizedDescription)
            return false
        }
    }

    private func promptShortcut(previous: ButtonAction?) -> ButtonAction? {
        guard model.canCaptureShortcut else {
            showError(L10n.t("收音中，无法录制快捷键", "Cannot record shortcut while recording"))
            return nil
        }
        let definition = previous.flatMap { action -> ShortcutDefinition? in
            if let decoded = ShortcutDefinition(encoded: action.target) { return decoded }
            return ShortcutDefinition(keyName: action.target)
        }
        guard let value = model.promptShortcut(previous: definition, globalWake: false) else { return nil }
        return ButtonAction(target: value.encoded)
    }

    private func promptApplication() -> ButtonAction? {
        let panel = NSOpenPanel()
        panel.message = L10n.t("选择应用", "Choose Application")
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.appearance = AppModel.currentWindowAppearance
        guard panel.runModal() == .OK,
              let url = panel.url,
              let id = Bundle(url: url)?.bundleIdentifier else { return nil }
        let alert = NSAlert()
        alert.messageText = L10n.t("打开后自动定位输入框？", "Auto-focus the input box after opening?")
        alert.informativeText = L10n.t(
            "通过系统辅助功能直接定位输入框，无需配置聚焦快捷键。",
            "Uses macOS Accessibility to focus the input box directly without a shortcut."
        )
        alert.addButton(withTitle: L10n.t("打开并聚焦输入框", "Open and Focus Input"))
        alert.addButton(withTitle: L10n.t("仅打开应用", "Open App Only"))
        alert.window.appearance = AppModel.currentWindowAppearance
        let focus = alert.runModal() == .alertFirstButtonReturn
        return ButtonAction(target: "\(focus ? "openAppFocus:" : "openApp:")\(id)")
    }

    private func promptURL(previous: String?) -> ButtonAction? {
        let alert = NSAlert()
        alert.messageText = L10n.t("打开网址 / URL Scheme", "Open URL / URL Scheme")
        alert.informativeText = L10n.t(
            "支持 https:// 网页链接或 raycast://、obsidian:// 等应用 Scheme。",
            "Supports https:// web links and app URL schemes such as raycast:// or obsidian://."
        )
        alert.addButton(withTitle: L10n.t("确定", "OK"))
        alert.addButton(withTitle: L10n.t("取消", "Cancel"))
        let field = NSTextField(string: previous ?? "")
        field.placeholderString = "https://... / raycast://..."
        field.frame = NSRect(x: 0, y: 0, width: 360, height: 24)
        alert.accessoryView = field
        alert.window.appearance = AppModel.currentWindowAppearance
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let trimmed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let action = ButtonAction(target: "openURL:\(trimmed)")
        guard ActionCatalog.isValid(action) else {
            showError(L10n.t(
                "请输入有效的网址或 URL Scheme（需包含如 https:// 或 raycast:// 前缀）",
                "Enter a valid URL or URL Scheme including its prefix (e.g. https:// or raycast://)"
            ))
            return nil
        }
        return action
    }

    private func promptFile() -> ButtonAction? {
        let panel = NSOpenPanel()
        panel.message = L10n.t("选择文件", "Choose File")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.appearance = AppModel.currentWindowAppearance
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return ButtonAction(target: "openFile:\(url.path)")
    }

    private func promptText(previous: String?) -> ButtonAction? {
        let alert = NSAlert()
        alert.messageText = L10n.t("输入文字并发送 Enter", "Type Text and Press Enter")
        alert.informativeText = ""
        alert.addButton(withTitle: L10n.t("确定", "OK"))
        alert.addButton(withTitle: L10n.t("取消", "Cancel"))
        let field = NSTextField(string: previous ?? "")
        field.frame = NSRect(x: 0, y: 0, width: 360, height: 24)
        alert.accessoryView = field
        alert.window.appearance = AppModel.currentWindowAppearance
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let action = ButtonAction(target: "typeText", text: field.stringValue)
        guard ActionCatalog.isValid(action) else {
            showError(L10n.t("限 128 字内单行文字", "Single-line text up to 128 characters only"))
            return nil
        }
        return action
    }

    private func promptPasteText(previous: String?) -> ButtonAction? {
        let alert = NSAlert()
        alert.messageText = L10n.t("输入常用短语（不回车）", "Insert Phrase (No Enter)")
        alert.informativeText = L10n.t(
            "按下遥控器按键时直接输入文字，不自动发送回车。",
            "Inserts the text when pressed without sending Enter."
        )
        alert.addButton(withTitle: L10n.t("确定", "OK"))
        alert.addButton(withTitle: L10n.t("取消", "Cancel"))
        let field = NSTextField(string: previous ?? "")
        field.placeholderString = L10n.t("例如：请帮我总结上面的内容", "e.g. Please summarize the above")
        field.frame = NSRect(x: 0, y: 0, width: 360, height: 24)
        alert.accessoryView = field
        alert.window.appearance = AppModel.currentWindowAppearance
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let action = ButtonAction(target: "pasteText", text: field.stringValue)
        guard ActionCatalog.isValid(action) else {
            showError(L10n.t("限 128 字内单行文字", "Single-line text up to 128 characters only"))
            return nil
        }
        return action
    }

    private func showError(_ text: String) {
        let alert = NSAlert()
        alert.messageText = text
        alert.window.appearance = AppModel.currentWindowAppearance
        alert.runModal()
    }
}

// MARK: - Anchor Preferences for Connector Lines

private struct MappingAnchorItem {
    enum Kind {
        case remoteBounds
        case cardBounds
    }
    let kind: Kind
    let id: String
    let side: ButtonMappingsView.ColumnSide
    let bounds: Anchor<CGRect>
}

private struct MappingAnchorPrefKey: PreferenceKey {
    static var defaultValue: [MappingAnchorItem] = []
    static func reduce(value: inout [MappingAnchorItem], nextValue: () -> [MappingAnchorItem]) {
        value.append(contentsOf: nextValue())
    }
}
