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

    var body: some View {
        PageScaffold(title: "通用") {
            VStack(alignment: .leading, spacing: 10) {
                startupCard
                updateCard
                permissionsCard
            }
        }
    }

    private var startupCard: some View {
        Card(padding: 13) {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader("启动与运行", systemImage: "power.circle")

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
                    subtitle: model.showMenuBarIcon ? "关闭窗口时隐藏至菜单栏" : "已关闭，关闭窗口时保留在程序坞",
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
                    subtitle: "开始、结束或取消收音时播放轻柔提示音，盲操更安心",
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
                            Button(model.isVirtualMicAvailable ? "重新安装驱动" : "安装 kkMic") {
                                model.installDriver(reinstall: true)
                            }
                            .controlSize(.small)
                            .disabled(model.isControlsLocked)

                            if model.isVirtualMicAvailable || DriverInstaller.isBundleInstalled || DriverInstaller.isLegacyBundleInstalled {
                                Button("卸载驱动") {
                                    model.promptUninstallDialog()
                                }
                                .controlSize(.small)
                                .disabled(model.isControlsLocked)
                            }
                        }
                    }
                }

                CardDivider()

                LabeledRow(
                    "完全卸载 kkMic",
                    subtitle: "移除虚拟麦克风驱动、清理配置并将应用移至废纸篓",
                    systemImage: "trash"
                ) {
                    Button(role: .destructive) {
                        model.promptUninstallDialog()
                    } label: {
                        Text("卸载 kkMic…")
                            .foregroundStyle(.red)
                    }
                    .controlSize(.small)
                    .disabled(model.isControlsLocked || model.isDriverInstalling)
                }
            }
        }
    }

    private var updateCard: some View {
        Card(padding: 13) {
            VStack(alignment: .leading, spacing: 8) {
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

    private var driverRowSubtitle: String {
        if let err = model.driverInstallError {
            return err
        }
        if let msg = model.driverInstallMessage {
            return msg
        }
        return model.isVirtualMicAvailable ? "kkMic 已安装" : "尚未安装 kkMic"
    }

    private var permissionsCard: some View {
        Card(padding: 13) {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader("系统权限", systemImage: "hand.raised.circle")

                CardDivider()

                LabeledRow(
                    AppModel.accessibilityPermissionName,
                    subtitle: "发送快捷键与监听唤醒键",
                    systemImage: "figure.wave.circle"
                ) {
                    Button("打开设置") {
                        model.openPermissionSettings(for: "accessibility")
                    }
                    .controlSize(.small)
                }

                CardDivider()

                LabeledRow(
                    "输入监控",
                    subtitle: "响应遥控器按键",
                    systemImage: "keyboard.badge.eye"
                ) {
                    Button("打开设置") {
                        model.openPermissionSettings(for: "input-monitoring")
                    }
                    .controlSize(.small)
                }

                CardDivider()

                LabeledRow(
                    "蓝牙",
                    subtitle: "连接遥控器语音",
                    systemImage: "dot.radiowaves.left.and.right"
                ) {
                    Button("打开设置") {
                        model.openPermissionSettings(for: "bluetooth")
                    }
                    .controlSize(.small)
                }

                CardDivider()

                LabeledRow(
                    "麦克风",
                    subtitle: "遥控器未就绪时使用其他收音设备",
                    systemImage: "mic.circle"
                ) {
                    Button("打开设置") {
                        model.openPermissionSettings(for: "microphone")
                    }
                    .controlSize(.small)
                }
            }
        }
    }
}
