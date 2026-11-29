import SwiftUI
import VoiceSessions

struct SnapNoteView: View {
    @ObservedObject var model: AppModel
    @State private var draftProvider: QuickNoteProvider
    @State private var tokenInput: String
    @State private var draftShortcut: String?
    @State private var draftTag: String
    @State private var draftEndpoint: String
    @State private var saveError: String? = nil

    private static let controlColumnWidth: CGFloat = 240
    private static let wideControlColumnWidth: CGFloat = 310

    init(model: AppModel) {
        self.model = model
        _draftProvider = State(initialValue: model.quickNoteProvider)
        _tokenInput = State(initialValue: "")
        _draftShortcut = State(initialValue: model.snapNoteShortcut)
        _draftTag = State(initialValue: model.snapNoteTagName)
        _draftEndpoint = State(initialValue: model.snapNoteMCPEndpoint)
    }

    private var effectiveShortcutText: String {
        guard let raw = draftShortcut ?? model.snapNoteShortcut else {
            return "未设置"
        }
        return ShortcutDefinition.displayString(forEncoded: raw)
    }

    private var hasUnsavedChanges: Bool {
        if draftProvider != model.quickNoteProvider {
            return true
        }
        if draftTag.trimmingCharacters(in: .whitespaces) != model.snapNoteTagName {
            return true
        }
        if draftProvider == .snapNote {
            let tokenDirty = !tokenInput.isEmpty
            let shortcutDirty = (draftShortcut != model.snapNoteShortcut)
            let endpointDirty = (draftEndpoint.trimmingCharacters(in: .whitespacesAndNewlines) != model.snapNoteMCPEndpoint)
            return tokenDirty || shortcutDirty || endpointDirty
        }
        return false
    }

    var body: some View {
        PageScaffold {
            VStack(alignment: .leading, spacing: DS.s12) {
                configurationCard
                triggerHintBar
            }
            .animation(DS.stateAnimation, value: draftProvider)
            .animation(DS.stateAnimation, value: hasUnsavedChanges)
        }
        .onAppear {
            loadFromModel()
            syncUnsavedState()
        }
        .onChange(of: model.quickNoteProvider) { newValue in
            draftProvider = newValue
            syncUnsavedState()
        }
        .onChange(of: model.snapNoteShortcut) { newValue in
            draftShortcut = newValue
            syncUnsavedState()
        }
        .onChange(of: model.snapNoteTagName) { newValue in
            draftTag = newValue
            syncUnsavedState()
        }
        .onChange(of: model.snapNoteMCPEndpoint) { newValue in
            draftEndpoint = newValue
            syncUnsavedState()
        }
        .onChange(of: draftProvider) { _ in
            saveError = nil
            syncUnsavedState()
        }
        .onChange(of: tokenInput) { _ in
            saveError = nil
            syncUnsavedState()
        }
        .onChange(of: draftShortcut) { _ in
            saveError = nil
            syncUnsavedState()
        }
        .onChange(of: draftTag) { _ in
            saveError = nil
            syncUnsavedState()
        }
        .onChange(of: draftEndpoint) { _ in
            saveError = nil
            syncUnsavedState()
        }
    }

    private func loadFromModel() {
        draftProvider = model.quickNoteProvider
        draftShortcut = model.snapNoteShortcut
        draftTag = model.snapNoteTagName
        draftEndpoint = model.snapNoteMCPEndpoint
        saveError = nil
    }

    @discardableResult
    private func performSave() -> Bool {
        let resolvedPort = AppModel.extractPortString(from: draftEndpoint)
            ?? String(AppModel.defaultSnapNotePort)
        let ok = model.saveQuickNoteConfiguration(
            provider: draftProvider,
            tagName: draftTag,
            token: tokenInput,
            shortcutEncoded: draftShortcut ?? model.snapNoteShortcut,
            mcpEndpoint: draftEndpoint,
            mcpPort: resolvedPort
        )
        if ok {
            tokenInput = ""
            saveError = nil
            draftProvider = model.quickNoteProvider
            draftTag = model.snapNoteTagName
            draftShortcut = model.snapNoteShortcut
            draftEndpoint = model.snapNoteMCPEndpoint
            model.clearUnsavedChanges(for: .snapNote)
        } else {
            saveError = model.statusText
        }
        return ok
    }

    private func syncUnsavedState() {
        model.registerUnsavedChanges(
            for: .snapNote,
            hasChanges: hasUnsavedChanges,
            onSave: {
                performSave()
            },
            onDiscard: {
                tokenInput = ""
                loadFromModel()
            }
        )
    }

    private var configurationCard: some View {
        Card(padding: DS.s16) {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader("快速笔记设置", systemImage: "note.text.badge.plus") {
                    if model.isControlsLocked {
                        StatusPill(
                            title: "收音中不可修改",
                            tone: .warning,
                            systemImage: "lock.fill"
                        )
                    } else if draftProvider == .snapNote {
                        HStack(spacing: DS.s8) {
                            Button {
                                model.openSnapNoteWebsite()
                            } label: {
                                Label("闪念笔记官网", systemImage: "arrow.up.right.square")
                            }
                            .controlSize(.small)
                            .help("打开闪念笔记官方网站")

                            let isConfigured = model.hasSnapNoteToken && model.snapNoteShortcut != nil
                            StatusPill(
                                title: isConfigured ? "已配置" : "待配置",
                                tone: isConfigured ? .connected : .disconnected
                            )
                        }
                    }
                }

                CardDivider()

                LabeledRow("笔记软件", systemImage: "app.badge.checkmark") {
                    Menu {
                        ForEach(QuickNoteProvider.allCases) { provider in
                            Button {
                                withAnimation(DS.stateAnimation) {
                                    draftProvider = provider
                                    saveError = nil
                                }
                            } label: {
                                if draftProvider == provider {
                                    Label(provider.title, systemImage: "checkmark")
                                } else {
                                    Text(provider.title)
                                }
                            }
                        }
                    } label: {
                        Text(draftProvider.title)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .menuStyle(.borderedButton)
                    .frame(width: Self.controlColumnWidth)
                    .disabled(model.isControlsLocked)
                }

                if draftProvider == .snapNote {
                    CardDivider()

                    LabeledRow(
                        "MCP 地址",
                        subtitle: "本机或局域网 MCP 接口，含端口号（默认 31090）",
                        systemImage: "network"
                    ) {
                        TextField(AppModel.defaultSnapNoteEndpoint, text: $draftEndpoint)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption.monospaced())
                            .frame(width: Self.wideControlColumnWidth)
                            .disabled(model.isControlsLocked)
                    }

                    CardDivider()

                    LabeledRow("Token", systemImage: "lock.rectangle") {
                        SecureField(
                            model.hasSnapNoteToken ? "已保存，留空不修改" : "输入 Token",
                            text: $tokenInput
                        )
                        .textFieldStyle(.roundedBorder)
                        .frame(width: Self.controlColumnWidth)
                        .disabled(model.isControlsLocked)
                    }

                    CardDivider()

                    LabeledRow(
                        "新建快捷键",
                        subtitle: "需与闪念笔记内一致",
                        systemImage: "keyboard.badge.ellipsis"
                    ) {
                        HStack(spacing: DS.s8) {
                            Text(effectiveShortcutText)
                                .font(.callout.weight(.medium))
                                .foregroundStyle((draftShortcut ?? model.snapNoteShortcut) == nil ? .secondary : .primary)
                                .lineLimit(1)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(DS.subtleFill)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(DS.border, lineWidth: 1)
                                )

                            Button("录制…") {
                                if let picked = model.pickSnapNoteShortcut(currentEncoded: draftShortcut) {
                                    draftShortcut = picked
                                }
                            }
                            .disabled(model.isControlsLocked)
                            .help("录制快捷键")
                        }
                        .frame(width: Self.controlColumnWidth, alignment: .trailing)
                    }
                }

                CardDivider()

                LabeledRow(
                    "标签",
                    subtitle: draftProvider == .appleNotes ? "新建备忘录后自动写入 #标签（1–20 字）" : "新建笔记后自动添加（1–20 字）",
                    systemImage: "tag"
                ) {
                    TextField("闪念", text: $draftTag)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: Self.controlColumnWidth)
                        .disabled(model.isControlsLocked)
                }

                if hasUnsavedChanges {
                    CardDivider()

                    HStack(alignment: .center, spacing: DS.s12) {
                        if let saveError, !saveError.isEmpty {
                            HStack(spacing: 6) {
                                StatusDot(tone: .error, size: 7)
                                Text(saveError)
                                    .font(.footnote)
                                    .foregroundStyle(.red)
                                    .lineLimit(1)
                            }
                        } else {
                            HStack(spacing: 6) {
                                StatusDot(tone: .warning, size: 7)
                                Text("有未保存修改")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }

                        Spacer()

                        Button("放弃") {
                            withAnimation(DS.stateAnimation) {
                                tokenInput = ""
                                loadFromModel()
                            }
                        }
                        .disabled(model.isControlsLocked)
                        .help("放弃未保存的修改")

                        Button("保存") {
                            performSave()
                        }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.isControlsLocked)
                        .help("保存设置")
                    }
                    .transition(.opacity)
                }
            }
        }
    }

    private var triggerHintBar: some View {
        HStack(alignment: .center, spacing: DS.s12) {
            Image(systemName: "info.circle")
                .font(.callout)
                .foregroundStyle(.secondary)

            Text(
                draftProvider == .appleNotes
                    ? "在「按键」页将任意按键设为「新建快速笔记」，按下后自动打开 Apple 备忘录并写入 #标签。"
                    : "在「按键」页将任意按键设为「新建快速笔记」，按下后发送快捷键新建笔记并通过 MCP 自动打标签。"
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: DS.s8)

            Button("前往按键页") {
                model.requestSelectTab(.mappings)
            }
            .controlSize(.small)
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, DS.s16)
        .padding(.vertical, DS.s12)
        .background(
            RoundedRectangle(cornerRadius: DS.cardRadius, style: .continuous)
                .fill(DS.subtleFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.cardRadius, style: .continuous)
                .strokeBorder(DS.border, lineWidth: 1)
        )
    }
}
