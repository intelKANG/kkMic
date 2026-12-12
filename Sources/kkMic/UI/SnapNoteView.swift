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
            return L10n.t("未设置", "Not Set")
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
            .animation(DS.stateAnimation, value: saveError)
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

    private enum EndpointValidationError: Error {
        case invalidURL
        case invalidPort

        var message: String {
            switch self {
            case .invalidURL:
                return L10n.t("MCP 地址无效，请检查格式", "Invalid MCP URL format")
            case .invalidPort:
                return L10n.t("端口号无效（需为 1–65535）", "Invalid port number (must be 1–65535)")
            }
        }
    }

    private static func validateAndResolvePort(from rawEndpoint: String) -> Result<String?, EndpointValidationError> {
        let trimmed = rawEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil else {
            return .failure(.invalidURL)
        }

        let lower = trimmed.lowercased()
        let afterScheme: Substring
        if lower.hasPrefix("https://") {
            afterScheme = trimmed.dropFirst("https://".count)
        } else if lower.hasPrefix("http://") {
            afterScheme = trimmed.dropFirst("http://".count)
        } else if trimmed.contains("://") {
            return .failure(.invalidURL)
        } else {
            afterScheme = trimmed[...]
        }

        let authorityEnd = afterScheme.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? afterScheme.endIndex
        var authority = afterScheme[..<authorityEnd]
        if let atIndex = authority.lastIndex(of: "@") {
            authority = authority[authority.index(after: atIndex)...]
        }
        guard !authority.isEmpty else {
            return .failure(.invalidURL)
        }

        let explicitPort: Substring?
        if authority.hasPrefix("[") {
            guard let closingBracket = authority.firstIndex(of: "]") else {
                return .failure(.invalidURL)
            }
            let hostPart = authority[authority.index(after: authority.startIndex)..<closingBracket]
            guard !hostPart.isEmpty else {
                return .failure(.invalidURL)
            }
            let suffix = authority[authority.index(after: closingBracket)...]
            if suffix.isEmpty {
                explicitPort = nil
            } else if suffix.hasPrefix(":") {
                explicitPort = suffix.dropFirst()
            } else {
                return .failure(.invalidURL)
            }
        } else if let colonIndex = authority.firstIndex(of: ":") {
            let hostPart = authority[..<colonIndex]
            let portPart = authority[authority.index(after: colonIndex)...]
            guard !hostPart.isEmpty else {
                return .failure(.invalidURL)
            }
            if portPart.contains(":") {
                return .failure(.invalidPort)
            }
            explicitPort = portPart
        } else {
            explicitPort = nil
        }

        if let explicitPort {
            guard !explicitPort.isEmpty,
                  explicitPort.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let parsed = Int(explicitPort),
                  (1...65535).contains(parsed) else {
                return .failure(.invalidPort)
            }
            return .success(String(parsed))
        }

        return .success(nil)
    }

    @discardableResult
    private func performSave() -> Bool {
        let resolvedPort: String?
        if draftProvider == .snapNote {
            switch Self.validateAndResolvePort(from: draftEndpoint) {
            case .success(let port):
                resolvedPort = port
            case .failure(let error):
                saveError = error.message
                return false
            }
        } else {
            resolvedPort = nil
        }

        let ok = model.saveQuickNoteConfiguration(
            provider: draftProvider,
            tagName: draftTag,
            token: tokenInput,
            shortcutEncoded: draftShortcut ?? model.snapNoteShortcut,
            mcpEndpoint: draftProvider == .snapNote ? draftEndpoint : nil,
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
                SectionHeader(L10n.t("快速笔记设置", "Quick Note Settings"), systemImage: "note.text.badge.plus") {
                    if model.isControlsLocked {
                        StatusPill(
                            title: L10n.t("收音中不可修改", "Locked while recording"),
                            tone: .warning,
                            systemImage: "lock.fill"
                        )
                    } else if draftProvider == .snapNote {
                        HStack(spacing: DS.s8) {
                            Button {
                                model.openSnapNoteWebsite()
                            } label: {
                                Label(L10n.t("闪念笔记官网", "SnapNote Website"), systemImage: "arrow.up.right.square")
                            }
                            .controlSize(.small)
                            .fixedSize()
                            .help(L10n.t("打开闪念笔记官方网站", "Open the SnapNote website"))

                            let isConfigured = model.hasSnapNoteToken && model.snapNoteShortcut != nil
                            StatusPill(
                                title: isConfigured ? L10n.t("已配置", "Configured") : L10n.t("待配置", "Not Configured"),
                                tone: isConfigured ? .connected : .disconnected
                            )
                        }
                    }
                }

                CardDivider()

                LabeledRow(L10n.t("笔记软件", "Notes App"), systemImage: "app.badge.checkmark") {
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
                        L10n.t("MCP 地址", "MCP Endpoint"),
                        subtitle: L10n.t("本机或局域网 MCP 接口，含端口号（默认 31090）", "Local or LAN MCP endpoint with port (default 31090)"),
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
                            model.hasSnapNoteToken
                                ? L10n.t("已保存，留空不修改", "Saved — leave blank to keep")
                                : L10n.t("输入 Token", "Enter Token"),
                            text: $tokenInput
                        )
                        .textFieldStyle(.roundedBorder)
                        .frame(width: Self.controlColumnWidth)
                        .disabled(model.isControlsLocked)
                    }

                    CardDivider()

                    LabeledRow(
                        L10n.t("新建快捷键", "New Note Shortcut"),
                        subtitle: L10n.t("需与闪念笔记内一致", "Must match the shortcut configured in SnapNote"),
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

                            Button(L10n.t("录制…", "Record…")) {
                                let previousStatus = model.statusText
                                if let picked = model.pickSnapNoteShortcut(currentEncoded: draftShortcut) {
                                    draftShortcut = picked
                                    saveError = nil
                                } else if !model.statusText.isEmpty && model.statusText != previousStatus {
                                    saveError = model.statusText
                                } else if model.statusText == L10n.t("新建快捷键需包含修饰键", "Shortcut must include a modifier key")
                                    || model.statusText == L10n.t("收音中，无法修改", "Cannot edit while recording") {
                                    saveError = model.statusText
                                }
                            }
                            .fixedSize()
                            .disabled(model.isControlsLocked)
                            .help(L10n.t("录制快捷键", "Record shortcut"))
                        }
                        .frame(width: Self.controlColumnWidth, alignment: .trailing)
                    }
                }

                CardDivider()

                LabeledRow(
                    L10n.t("标签", "Tag"),
                    subtitle: draftProvider == .appleNotes
                        ? L10n.t("新建备忘录后自动写入 #标签（1–20 字）", "Automatically appends #tag to new notes (1–20 chars)")
                        : L10n.t("新建笔记后自动添加（1–20 字）", "Automatically added to new notes (1–20 chars)"),
                    systemImage: "tag"
                ) {
                    TextField(L10n.t("闪念", "QuickNote"), text: $draftTag)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: Self.controlColumnWidth)
                        .disabled(model.isControlsLocked)
                }

                if hasUnsavedChanges || (saveError?.isEmpty == false) {
                    CardDivider()

                    HStack(alignment: .center, spacing: DS.s12) {
                        if let saveError, !saveError.isEmpty {
                            HStack(spacing: 6) {
                                StatusDot(tone: .error, size: 7)
                                Text(saveError)
                                    .font(.footnote)
                                    .foregroundStyle(.red)
                                    .lineLimit(2)
                            }
                        } else {
                            HStack(spacing: 6) {
                                StatusDot(tone: .warning, size: 7)
                                Text(L10n.t("有未保存修改", "Unsaved changes"))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }

                        Spacer()

                        if hasUnsavedChanges {
                            Button(L10n.t("放弃", "Discard")) {
                                withAnimation(DS.stateAnimation) {
                                    tokenInput = ""
                                    loadFromModel()
                                }
                            }
                            .fixedSize()
                            .disabled(model.isControlsLocked)
                            .help(L10n.t("放弃未保存的修改", "Discard unsaved changes"))

                            Button(L10n.t("保存", "Save")) {
                                performSave()
                            }
                            .buttonStyle(.borderedProminent)
                            .fixedSize()
                            .keyboardShortcut(.defaultAction)
                            .disabled(model.isControlsLocked)
                            .help(L10n.t("保存设置", "Save settings"))
                        }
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
                    ? L10n.t(
                        "在「按键」页将任意按键设为「新建快速笔记」，按下后自动打开 Apple 备忘录并写入 #标签。",
                        "Assign any remote button to \"New Quick Note\" in Buttons to open Apple Notes and insert #tag automatically."
                    )
                    : L10n.t(
                        "在「按键」页将任意按键设为「新建快速笔记」，按下后发送快捷键新建笔记并通过 MCP 自动打标签。",
                        "Assign any remote button to \"New Quick Note\" in Buttons to send the shortcut and apply the tag via MCP."
                    )
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: DS.s8)

            Button(L10n.t("前往按键页", "Open Buttons")) {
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
