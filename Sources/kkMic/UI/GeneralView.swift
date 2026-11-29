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
        PageScaffold {
            VStack(alignment: .leading, spacing: 12) {
                regularCard
                updateCard
                permissionsCard
                driverCard
            }
        }
    }

    private var regularCard: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 9) {
                SectionHeader("常规", systemImage: "slider.horizontal.3")

                CardDivider()

                LabeledRow("外观", systemImage: model.appearanceMode.systemImage) {
                    Picker("", selection: appearanceBinding) {
                        ForEach(AppAppearanceMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 210)
                }

                CardDivider()

                LabeledRow("开机启动", systemImage: "sunrise") {
                    Toggle("", isOn: launchBinding)
                        .labelsHidden()
                        .toggleStyle(.kkSwitch)
                        .accessibilityLabel("开机启动")
                }

                if model.loginItemRequiresApproval {
                    HStack(spacing: DS.s12) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(.orange)
                        Text("需在系统设置「登录项」中允许")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("打开设置") {
                            model.openPermissionSettings(for: "login-items")
                        }
                        .controlSize(.small)
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: DS.controlRadius, style: .continuous)
                            .fill(Color.orange.opacity(0.10))
                    )
                }

                CardDivider()

                LabeledRow(
                    "菜单栏图标",
                    subtitle: "关闭窗口时隐藏至菜单栏",
                    systemImage: "menubar.rectangle"
                ) {
                    Toggle("", isOn: menuBarIconBinding)
                        .labelsHidden()
                        .toggleStyle(.kkSwitch)
                        .accessibilityLabel("菜单栏图标")
                }

                CardDivider()

                LabeledRow(
                    "收音提示音",
                    subtitle: "开始、结束或取消收音时播放提示音",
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
                            .frame(width: 92)

                            Button {
                                model.previewRecordingSound()
                            } label: {
                                Image(systemName: "play.circle")
                            }
                            .buttonStyle(.borderless)
                            .help("试听当前提示音")
                            .accessibilityLabel("试听提示音")
                        }

                        Toggle("", isOn: recordingSoundsBinding)
                            .labelsHidden()
                            .toggleStyle(.kkSwitch)
                            .accessibilityLabel("收音提示音")
                    }
                }
            }
        }
    }

    private var updateCard: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 9) {
                SectionHeader("软件更新", systemImage: "arrow.triangle.2.circlepath.circle") {
                    HStack(spacing: DS.s8) {
                        Text(model.updater.statusSummaryText)
                            .font(.footnote)
                            .foregroundStyle(model.updater.hasUpdateAvailable ? Color.accentColor : .secondary)
                            .lineLimit(1)

                        if model.updater.isBusy {
                            ProgressView()
                                .controlSize(.small)
                        } else if let info = model.updater.availableRelease {
                            Button("一键更新 v\(info.version)") {
                                model.updater.installUpdate(info)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        } else {
                            Button("检查更新") {
                                model.updater.checkForUpdates(userInitiated: true, showUpToDateAlert: true)
                            }
                            .controlSize(.small)
                        }
                    }
                }

                CardDivider()

                HStack(spacing: DS.s24) {
                    LabeledRow("自动检查更新", systemImage: "clock.arrow.2.circlepath") {
                        Toggle("", isOn: autoCheckUpdatesBinding)
                            .labelsHidden()
                            .toggleStyle(.kkSwitch)
                            .accessibilityLabel("自动检查更新")
                    }

                    LabeledRow("自动安装更新", systemImage: "arrow.down.circle") {
                        Toggle("", isOn: autoInstallUpdatesBinding)
                            .labelsHidden()
                            .toggleStyle(.kkSwitch)
                            .accessibilityLabel("自动安装更新")
                    }
                }
            }
        }
    }

    private var permissionsCard: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader("系统权限", systemImage: "hand.raised.circle")

                LazyVGrid(columns: permissionColumns, spacing: 10) {
                    permissionTile(
                        title: AppModel.accessibilityPermissionName,
                        purpose: "发送快捷键与键盘触发",
                        systemImage: "figure.wave.circle",
                        permissionKey: "accessibility"
                    )
                    permissionTile(
                        title: "输入监控",
                        purpose: "响应遥控器按键",
                        systemImage: "keyboard.badge.eye",
                        permissionKey: "input-monitoring"
                    )
                    permissionTile(
                        title: "蓝牙",
                        purpose: "连接遥控器语音",
                        systemImage: "dot.radiowaves.left.and.right",
                        permissionKey: "bluetooth"
                    )
                    permissionTile(
                        title: "麦克风",
                        purpose: "离线时使用备用麦克风",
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
                Text(purpose)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Button("打开") {
                model.openPermissionSettings(for: permissionKey)
            }
            .controlSize(.small)
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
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
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 9) {
                SectionHeader("驱动与卸载", systemImage: "wrench.and.screwdriver")

                CardDivider()

                LabeledRow(
                    "虚拟麦克风驱动",
                    subtitle: driverRowSubtitle,
                    systemImage: "waveform.badge.mic"
                ) {
                    if model.isDriverInstalling {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text(model.driverInstallMessage ?? "处理中…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        HStack(spacing: DS.s8) {
                            Button(model.isVirtualMicAvailable ? "重新安装驱动" : "安装驱动") {
                                model.installDriver(reinstall: model.isVirtualMicAvailable)
                            }
                            .controlSize(.small)
                            .disabled(model.isControlsLocked)

                            Button(role: .destructive) {
                                model.promptUninstallDialog()
                            } label: {
                                Text("卸载…")
                                    .foregroundStyle(.red)
                            }
                            .controlSize(.small)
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
        return model.isVirtualMicAvailable ? "kkMic 驱动已安装" : "尚未安装 kkMic 驱动"
    }
}
