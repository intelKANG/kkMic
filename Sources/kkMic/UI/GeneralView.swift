import SwiftUI

struct GeneralView: View {
    @ObservedObject var model: AppModel

    private var launchBinding: Binding<Bool> {
        Binding(
            get: { model.launchAtLogin },
            set: { model.setLaunchAtLogin($0) }
        )
    }

    private var appearanceBinding: Binding<AppAppearanceMode> {
        Binding(
            get: { model.appearanceMode },
            set: { model.setAppearanceMode($0) }
        )
    }

    private var languageBinding: Binding<AppLanguage> {
        Binding(
            get: { model.appLanguage },
            set: { model.setAppLanguage($0) }
        )
    }

    private var menuBarIconBinding: Binding<Bool> {
        Binding(
            get: { model.showMenuBarIcon },
            set: { model.setShowMenuBarIcon($0) }
        )
    }

    private var recordingSoundsBinding: Binding<Bool> {
        Binding(
            get: { model.playRecordingSounds },
            set: { model.setPlayRecordingSounds($0) }
        )
    }

    private var recordingSoundThemeBinding: Binding<RecordingSoundTheme> {
        Binding(
            get: { model.recordingSoundTheme },
            set: { model.setRecordingSoundTheme($0) }
        )
    }

    private var autoCheckUpdatesBinding: Binding<Bool> {
        Binding(
            get: { model.updater.autoCheckEnabled },
            set: { model.updater.autoCheckEnabled = $0 }
        )
    }

    private var autoInstallUpdatesBinding: Binding<Bool> {
        Binding(
            get: { model.updater.autoDownloadAndInstall },
            set: { model.updater.autoDownloadAndInstall = $0 }
        )
    }

    private let permissionColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        PageScaffold(
            padding: EdgeInsets(top: 14, leading: DS.s24, bottom: 14, trailing: DS.s24)
        ) {
            VStack(alignment: .leading, spacing: 10) {
                regularCard
                updateCard
                permissionsCard
                driverCard
            }
        }
    }

    private var regularCard: some View {
        Card(padding: 12) {
            VStack(alignment: .leading, spacing: 7) {
                SectionHeader(L10n.t("常规", "General"), systemImage: "slider.horizontal.3")

                CardDivider()

                LabeledRow(L10n.t("外观", "Appearance"), systemImage: model.appearanceMode.systemImage) {
                    Picker("", selection: appearanceBinding) {
                        ForEach(AppAppearanceMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 224, alignment: .trailing)
                    .accessibilityLabel(L10n.t("外观", "Appearance"))
                }

                CardDivider()

                LabeledRow(L10n.t("语言", "Language"), systemImage: "globe") {
                    Picker("", selection: languageBinding) {
                        ForEach(AppLanguage.allCases) { language in
                            Text(language.menuTitle).tag(language)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 224, alignment: .trailing)
                    .accessibilityLabel(L10n.t("语言", "Language"))
                }

                CardDivider()

                LabeledRow(L10n.t("开机启动", "Launch at Login"), systemImage: "sunrise") {
                    Toggle("", isOn: launchBinding)
                        .labelsHidden()
                        .toggleStyle(.kkSwitch)
                        .accessibilityLabel(L10n.t("开机启动", "Launch at Login"))
                }

                if model.loginItemRequiresApproval {
                    HStack(spacing: DS.s12) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(.orange)
                        Text(L10n.t("需在系统设置「登录项」中允许", "Allow kkMic in System Settings → Login Items"))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(L10n.t("打开设置", "Open Settings")) {
                            model.openPermissionSettings(for: "login-items")
                        }
                        .controlSize(.small)
                        .fixedSize()
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: DS.controlRadius, style: .continuous)
                            .fill(Color.orange.opacity(0.10))
                    )
                }

                CardDivider()

                LabeledRow(
                    L10n.t("菜单栏图标", "Menu Bar Icon"),
                    subtitle: L10n.t("关闭窗口时隐藏至菜单栏", "Keep kkMic in the menu bar when closed"),
                    systemImage: "menubar.rectangle"
                ) {
                    Toggle("", isOn: menuBarIconBinding)
                        .labelsHidden()
                        .toggleStyle(.kkSwitch)
                        .accessibilityLabel(L10n.t("菜单栏图标", "Menu Bar Icon"))
                }

                CardDivider()

                LabeledRow(
                    L10n.t("收音提示音", "Recording Sounds"),
                    subtitle: L10n.t("开始、结束或取消收音时播放提示音", "Play chimes when recording starts, stops, or cancels"),
                    systemImage: "speaker.wave.2"
                ) {
                    HStack(spacing: DS.s8) {
                        if model.playRecordingSounds {
                            Picker("", selection: recordingSoundThemeBinding) {
                                ForEach(RecordingSoundTheme.allCases) { theme in
                                    Text(theme.title).tag(theme)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 118, alignment: .trailing)

                            Button {
                                model.previewRecordingSound()
                            } label: {
                                Image(systemName: "play.circle")
                            }
                            .buttonStyle(.borderless)
                            .help(L10n.t("试听当前提示音", "Preview current sound"))
                            .accessibilityLabel(L10n.t("试听提示音", "Preview Sound"))
                        }

                        Toggle("", isOn: recordingSoundsBinding)
                            .labelsHidden()
                            .toggleStyle(.kkSwitch)
                            .accessibilityLabel(L10n.t("收音提示音", "Recording Sounds"))
                    }
                }
            }
        }
    }

    private var updateCard: some View {
        Card(padding: 12) {
            VStack(alignment: .leading, spacing: 7) {
                SectionHeader(L10n.t("软件更新", "Software Updates"), systemImage: "arrow.triangle.2.circlepath.circle") {
                    HStack(spacing: DS.s8) {
                        Text(model.updater.statusSummaryText)
                            .font(.footnote)
                            .foregroundStyle(model.updater.hasUpdateAvailable ? Color.accentColor : .secondary)
                            .lineLimit(1)

                        if model.updater.isBusy {
                            ProgressView()
                                .controlSize(.small)
                        } else if let info = model.updater.availableRelease {
                            Button(L10n.f("一键更新 v%@", "Update to v%@", info.version)) {
                                model.updater.installUpdate(info)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .fixedSize()
                        } else {
                            Button(L10n.t("检查更新", "Check for Updates")) {
                                model.updater.checkForUpdates(userInitiated: true, showUpToDateAlert: true)
                            }
                            .controlSize(.small)
                            .fixedSize()
                        }
                    }
                }

                CardDivider()

                HStack(spacing: DS.s24) {
                    LabeledRow(L10n.t("自动检查更新", "Check Automatically"), systemImage: "clock.arrow.2.circlepath") {
                        Toggle("", isOn: autoCheckUpdatesBinding)
                            .labelsHidden()
                            .toggleStyle(.kkSwitch)
                            .accessibilityLabel(L10n.t("自动检查更新", "Check Automatically"))
                    }

                    LabeledRow(L10n.t("自动安装更新", "Install Automatically"), systemImage: "arrow.down.circle") {
                        Toggle("", isOn: autoInstallUpdatesBinding)
                            .labelsHidden()
                            .toggleStyle(.kkSwitch)
                            .accessibilityLabel(L10n.t("自动安装更新", "Install Automatically"))
                    }
                }
            }
        }
    }

    private var permissionsCard: some View {
        Card(padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(L10n.t("系统权限", "System Permissions"), systemImage: "hand.raised.circle")

                LazyVGrid(columns: permissionColumns, spacing: 8) {
                    permissionTile(
                        title: AppModel.accessibilityPermissionName,
                        purpose: L10n.t("发送快捷键与键盘触发", "Shortcuts & keyboard triggers"),
                        systemImage: "figure.wave.circle",
                        permissionKey: "accessibility"
                    )
                    permissionTile(
                        title: L10n.t("输入监控", "Input Monitoring"),
                        purpose: L10n.t("响应遥控器按键", "Listen to remote button presses"),
                        systemImage: "keyboard.badge.eye",
                        permissionKey: "input-monitoring"
                    )
                    permissionTile(
                        title: L10n.t("蓝牙", "Bluetooth"),
                        purpose: L10n.t("连接遥控器语音", "Connect remote voice audio"),
                        systemImage: "dot.radiowaves.left.and.right",
                        permissionKey: "bluetooth"
                    )
                    permissionTile(
                        title: L10n.t("麦克风", "Microphone"),
                        purpose: L10n.t("离线时使用备用麦克风", "Backup mic when remote is offline"),
                        systemImage: "mic.circle",
                        permissionKey: "microphone"
                    )
                }
            }
        }
    }

    private func permissionTile(
        title: String,
        purpose: String,
        systemImage: String,
        permissionKey: String
    ) -> some View {
        let hasIssue = (model.activePermissionIssue == permissionKey)

        return HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(hasIssue ? Color.orange : .secondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(purpose)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
            }

            Spacer(minLength: 6)

            Button(L10n.t("打开", "Open")) {
                model.openPermissionSettings(for: permissionKey)
            }
            .controlSize(.small)
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: DS.controlRadius, style: .continuous)
                .fill(hasIssue ? Color.orange.opacity(0.08) : DS.subtleFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.controlRadius, style: .continuous)
                .strokeBorder(hasIssue ? Color.orange.opacity(0.32) : DS.border, lineWidth: 1)
        )
    }

    private var driverCard: some View {
        Card(padding: 12) {
            VStack(alignment: .leading, spacing: 7) {
                SectionHeader(L10n.t("驱动与卸载", "Driver & Uninstall"), systemImage: "wrench.and.screwdriver")

                CardDivider()

                LabeledRow(
                    L10n.t("虚拟麦克风驱动", "Virtual Microphone Driver"),
                    subtitle: driverRowSubtitle,
                    systemImage: "waveform.badge.mic"
                ) {
                    if model.isDriverInstalling {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text(model.driverInstallMessage ?? L10n.t("处理中…", "Working…"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        HStack(spacing: DS.s8) {
                            Button(model.isVirtualMicAvailable ? L10n.t("重新安装驱动", "Reinstall Driver") : L10n.t("安装驱动", "Install Driver")) {
                                model.installDriver(reinstall: model.isVirtualMicAvailable)
                            }
                            .controlSize(.small)
                            .fixedSize()
                            .disabled(model.isControlsLocked)

                            Button(role: .destructive) {
                                model.promptUninstallDialog()
                            } label: {
                                Text(L10n.t("卸载…", "Uninstall…"))
                                    .foregroundStyle(.red)
                            }
                            .controlSize(.small)
                            .fixedSize()
                            .disabled(model.isControlsLocked)
                        }
                    }
                }
            }
        }
    }

    private var driverRowSubtitle: String {
        if let err = model.driverInstallError {
            return err
        }
        if let msg = model.driverInstallMessage {
            return msg
        }
        return model.isVirtualMicAvailable
            ? L10n.t("kkMic 驱动已安装", "kkMic driver is installed")
            : L10n.t("尚未安装 kkMic 驱动", "kkMic driver is not installed")
    }
}
