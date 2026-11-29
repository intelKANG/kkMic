import RemoteAudio
import SwiftUI
import VoiceSessions

struct ConnectionView: View {
    @ObservedObject var model: AppModel
    @State private var showBatteryInfoPopover: Bool = false

    private static let controlColumnWidth: CGFloat = 240
    private static let refreshButtonWidth: CGFloat = 28

    private var remoteHighlightedID: String? {
        if model.isRecording {
            return "voice"
        }
        return model.lastPressedButtonID
    }

    var body: some View {
        PageScaffold {
            HStack(alignment: .top, spacing: DS.s20) {
                deviceHeroCard
                    .frame(width: 264)

                VStack(alignment: .leading, spacing: DS.s16) {
                    statusCard
                    voiceSettingsCard
                }
                .frame(maxWidth: .infinity)
            }
        }
        .sheet(isPresented: $model.showIMEOnboardingGuide) {
            IMEOnboardingGuideSheet(model: model)
        }
    }

    private var heroStageTone: StatusTone {
        if model.connectionPhase == .standby {
            return .disconnected
        }
        return model.connectionPhase.tone
    }

    private var deviceHeroCard: some View {
        Card(padding: DS.s20) {
            VStack(alignment: .center, spacing: 15) {
                HStack(spacing: DS.s8) {
                    GoogleAssistantDotsView(size: 14)
                    Text("遥控器")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    if let level = model.remoteBatteryLevel {
                        HStack(spacing: 4) {
                            Image(systemName: model.remoteBatterySymbol)
                                .font(.system(size: 12, weight: .semibold))
                            Text("\(level)%")
                                .font(.caption.monospacedDigit().weight(.medium))
                            Image(systemName: "questionmark.circle")
                                .font(.system(size: 10, weight: .medium))
                                .opacity(0.65)
                        }
                        .foregroundStyle(model.isRemoteBatteryLow ? Color.orange : Color.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            Capsule(style: .continuous)
                                .fill(model.isRemoteBatteryLow ? Color.orange.opacity(0.14) : DS.subtleFill)
                        )
                        .contentShape(Capsule(style: .continuous))
                        .onHover { hovering in
                            showBatteryInfoPopover = hovering
                        }
                        .onTapGesture {
                            showBatteryInfoPopover.toggle()
                        }
                        .popover(isPresented: $showBatteryInfoPopover, arrowEdge: .top) {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 6) {
                                    Image(systemName: model.remoteBatterySymbol)
                                        .foregroundStyle(model.isRemoteBatteryLow ? Color.orange : Color.accentColor)
                                    Text(model.isRemoteBatteryLow ? "遥控器电量偏低" : "遥控器电量说明")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                }
                                VStack(alignment: .leading, spacing: 5) {
                                    Text("• 数值直接来自遥控器蓝牙实时上报")
                                    Text("• 遥控器按电压分档估算，普通 7 号干电池前期掉压慢，长时间显示 100% 属正常")
                                    Text("• 若使用 1.5V 恒压充电锂电，因全程稳压会一直显示 100%，临近耗尽时才会骤降")
                                    Text("• 电量低于 15% 时会自动提醒更换电池")
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(12)
                            .frame(width: 262, alignment: .leading)
                        }
                    }
                }

                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    heroStageTone.color.opacity(0.11),
                                    DS.subtleFill
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(heroStageTone.color.opacity(0.20), lineWidth: 1)
                        )

                    if model.isRecording {
                        Circle()
                            .stroke(Color.blue.opacity(0.32), lineWidth: 2)
                            .frame(width: 146, height: 146)
                    }

                    RemoteIllustration(
                        highlighted: remoteHighlightedID,
                        compact: true
                    )
                    .padding(.vertical, 8)
                }
                .frame(height: 204)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .animation(DS.stateAnimation, value: model.isRecording)

                VStack(spacing: 4) {
                    HStack(spacing: DS.s8) {
                        StatusDot(tone: heroStageTone, size: 9)
                        Text(model.connectionPhase.headlineTitle)
                            .font(.title3.bold())
                            .foregroundStyle(.primary)
                    }
                    if model.isRecording && model.recordingFrames > 0 {
                        Text("已接收 \(model.recordingFrames) 帧")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.blue)
                    } else if !deviceSubtitleText.isEmpty {
                        Text(deviceSubtitleText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                CardDivider()

                VStack(alignment: .leading, spacing: 10) {
                    channelStepRow(
                        icon: "dot.radiowaves.left.and.right",
                        title: "蓝牙连接",
                        stateText: bluetoothStepText,
                        tone: bluetoothStepTone,
                        helpText: "遥控器与 Mac 的蓝牙链路状态"
                    )
                    channelStepRow(
                        icon: "dpad.fill",
                        title: "按键控制",
                        stateText: hidStepText,
                        tone: hidStepTone,
                        helpText: "方向键、返回键与自定义按键监听状态"
                    )
                    channelStepRow(
                        icon: "waveform.badge.mic",
                        title: "语音通道",
                        stateText: voiceStepText,
                        tone: voiceStepTone,
                        helpText: "遥控器麦克风蓝牙音频通道状态"
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if !model.isSessionActive {
                    Button {
                        model.connect()
                    } label: {
                        HStack(spacing: DS.s8) {
                            Image(systemName: "link")
                            Text("连接")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(!model.canConnect)
                    .help(!model.isVirtualMicAvailable ? "请先安装 kkMic 虚拟麦克风驱动" : "连接遥控器")

                    if !model.isVirtualMicAvailable {
                        Text(DriverInstaller.isBundleInstalled ? "等待虚拟麦克风驱动生效" : "需先安装虚拟麦克风驱动")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                } else if model.connectionPhase == .standby {
                    HStack(spacing: DS.s8) {
                        Button {
                            model.scanRemote(duration: 60)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "dot.radiowaves.left.and.right")
                                Text("搜索遥控器")
                                    .fontWeight(.semibold)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .help("开启 60 秒蓝牙扫描窗口")

                        if model.hasEverConnectedRemote {
                            Button {
                                withAnimation(DS.stateAnimation) {
                                    model.showManualPairingGuide.toggle()
                                }
                            } label: {
                                Text("配对说明")
                                    .lineLimit(1)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                            .fixedSize()
                            .help("显示首次蓝牙配对说明")
                        }
                    }
                } else {
                    Button {
                        model.disconnect()
                    } label: {
                        HStack(spacing: DS.s8) {
                            Image(systemName: "xmark.circle")
                            Text("断开")
                                .fontWeight(.medium)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .help("断开遥控器")
                }
            }
        }
    }

    private var deviceSubtitleText: String {
        switch model.connectionPhase {
        case .disconnected:
            return ""
        case .connecting:
            return "配对或按键唤醒后将自动连接"
        case .standby:
            return "使用备用麦克风 · 按遥控器任意键重连"
        case .keysConnected:
            return "正在连接语音"
        case .voiceReady:
            return model.isWakeTriggerEnabled ? "按语音键或键盘触发键说话" : "按遥控器语音键说话"
        case .recording:
            return model.isWakeTriggerEnabled ? "按语音键或键盘触发键结束" : "再按语音键结束"
        case .permissionRequired:
            return "授权后自动恢复"
        case .error(let msg):
            return msg
        }
    }

    private var bluetoothStepTone: StatusTone {
        if let perm = model.requiredPermission, perm == "bluetooth" {
            return .warning
        }
        if model.voiceChannelReady && model.hidConnected {
            return .connected
        }
        if model.voiceChannelReady || model.hidConnected {
            return .connecting
        }
        if model.connectionPhase == .standby {
            return .disconnected
        }
        if model.isSessionActive {
            return .connecting
        }
        return .disconnected
    }

    private var bluetoothStepText: String {
        if let perm = model.requiredPermission, perm == "bluetooth" {
            return "需蓝牙权限"
        }
        if model.voiceChannelReady && model.hidConnected {
            return "已连接"
        }
        if model.voiceChannelReady || model.hidConnected {
            return "连接中"
        }
        if model.connectionPhase == .standby {
            return "待机"
        }
        if model.isSessionActive {
            return "等待连接"
        }
        return "未连接"
    }

    private var hidStepTone: StatusTone {
        if let perm = model.requiredPermission, perm == "input-monitoring" || perm == "accessibility" {
            return .warning
        }
        if model.hidConnected {
            return .connected
        }
        if model.connectionPhase == .standby {
            return .disconnected
        }
        if model.isSessionActive {
            return .connecting
        }
        return .disconnected
    }

    private var hidStepText: String {
        if let perm = model.requiredPermission {
            if perm == "input-monitoring" {
                return "需输入监控"
            }
            if perm == "accessibility" {
                return "需\(AppModel.accessibilityPermissionName)"
            }
        }
        if model.hidConnected {
            return "已就绪"
        }
        if model.connectionPhase == .standby {
            return "待唤醒"
        }
        if model.isSessionActive {
            return "待唤醒"
        }
        return "未连接"
    }

    private var voiceStepTone: StatusTone {
        if model.isRecording {
            return .recording
        }
        if model.voiceChannelReady {
            return .connected
        }
        if model.connectionPhase == .standby {
            return .connected
        }
        if model.isSessionActive {
            return .connecting
        }
        return .disconnected
    }

    private var voiceStepText: String {
        if model.isRecording {
            return "收音中"
        }
        if model.voiceChannelReady {
            return "已就绪"
        }
        if model.connectionPhase == .standby {
            return "备用收音"
        }
        if model.isSessionActive {
            return "待连接"
        }
        return "未连接"
    }

    private func channelStepRow(
        icon: String,
        title: String,
        stateText: String,
        tone: StatusTone,
        helpText: String
    ) -> some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(tone.color.opacity(0.14))
                    .frame(width: 26, height: 26)
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tone.color)
            }
            Text(title)
                .font(.callout)
                .foregroundStyle(.primary)
            Spacer()
            HStack(spacing: 5) {
                StatusDot(tone: tone, size: 6)
                Text(stateText)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(tone == .disconnected ? .secondary : .primary)
            }
        }
        .help(helpText)
    }

    private var statusCard: some View {
        Card(padding: DS.s16) {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader("状态", systemImage: "waveform.path.ecg")

                if !model.isVirtualMicAvailable {
                    driverInstallBanner
                }

                if let permission = model.activePermissionIssue {
                    permissionBanner(for: permission)
                }

                HStack(alignment: .top, spacing: DS.s12) {
                    statusTile(
                        title: "遥控器",
                        value: remoteStatusTileText,
                        icon: "dot.radiowaves.up.forward",
                        tone: remoteStatusTileTone
                    )
                    statusTile(
                        title: "键盘触发键",
                        value: !model.isWakeTriggerEnabled ? "未启用" : model.keyboardStatusText,
                        icon: "keyboard",
                        tone: !model.isWakeTriggerEnabled ? .disconnected : keyboardTone
                    )
                    statusTile(
                        title: "当前音源",
                        value: audioSourceTileText,
                        icon: audioSourceTileIcon,
                        tone: audioSourceTileTone
                    )
                }

                if model.shouldShowPairingGuide {
                    pairingGuideBar
                }
            }
        }
    }

    private var remoteStatusTileText: String {
        if model.isDriverInstalling {
            return "正在安装驱动…"
        }
        if !model.isVirtualMicAvailable {
            return DriverInstaller.isBundleInstalled ? "等待驱动生效" : "需安装驱动"
        }
        let trimmed = model.statusText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return model.connectionPhase.headlineTitle
        }
        return trimmed
    }

    private var remoteStatusTileTone: StatusTone {
        if model.isDriverInstalling {
            return .connecting
        }
        if !model.isVirtualMicAvailable {
            return .warning
        }
        return model.connectionPhase.tone
    }

    private var keyboardTone: StatusTone {
        switch model.keyboardState {
        case .ready:
            return .connected
        case .starting:
            return .connecting
        case .permissionRequired:
            return .warning
        case .failed:
            return .error
        case .disabled, .stopped:
            return .disconnected
        }
    }

    private var audioSourceTileText: String {
        if !model.isVirtualMicAvailable {
            return "驱动未就绪"
        }
        if model.isRecording {
            return model.activeOrStandbySource.isRemote ? "遥控器（收音中）" : "备用麦克风（收音中）"
        }
        if !model.isSessionActive {
            return "未连接"
        }
        return model.activeOrStandbySource.isRemote ? "遥控器" : "备用麦克风"
    }

    private var audioSourceTileIcon: String {
        if !model.isVirtualMicAvailable {
            return "exclamationmark.triangle"
        }
        if model.isRecording {
            return "waveform"
        }
        if !model.isSessionActive {
            return "mic"
        }
        return model.activeOrStandbySource.isRemote ? "appletvremote.gen4" : "mic.fill"
    }

    private var audioSourceTileTone: StatusTone {
        if !model.isVirtualMicAvailable {
            return .warning
        }
        if model.isRecording {
            return .recording
        }
        if !model.isSessionActive {
            return .disconnected
        }
        return .connected
    }

    private func statusTile(
        title: String,
        value: String,
        icon: String,
        tone: StatusTone
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption)
                    .foregroundStyle(tone.color)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                StatusDot(tone: tone, size: 6)
            }
            Text(value)
                .font(.callout.weight(.medium))
                .foregroundStyle(tone == .disconnected ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: DS.controlRadius, style: .continuous)
                .fill(DS.subtleFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.controlRadius, style: .continuous)
                .strokeBorder(DS.border, lineWidth: 1)
        )
    }

    private var driverBannerDisplayMessage: String? {
        guard let msg = model.driverInstallMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
              !msg.isEmpty else {
            return nil
        }
        // Never show stale positive "ready/installed" copy inside a missing-driver warning banner.
        if msg == "kkMic 已就绪" || msg == "kkMic 驱动已就绪" || msg == "kkMic 已安装" {
            return nil
        }
        return msg
    }

    private var driverInstallBanner: some View {
        let bundleOnDisk = DriverInstaller.isBundleInstalled
        return HStack(alignment: .center, spacing: DS.s12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title3)
                .foregroundStyle(.orange)

            VStack(alignment: .leading, spacing: 3) {
                Text(bundleOnDisk ? "kkMic 虚拟麦克风尚未生效" : "尚未安装 kkMic 虚拟麦克风驱动")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                if let err = model.driverInstallError {
                    Text(err)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let msg = driverBannerDisplayMessage {
                    Text(msg)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if bundleOnDisk {
                    Text("系统音频服务可能尚未加载完成，请点击「刷新」或重新安装驱动")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("安装后即可在语音输入法中选用 kkMic 麦克风")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: DS.s8)

            if model.isDriverInstalling {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("安装中…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if bundleOnDisk {
                HStack(spacing: 6) {
                    Button("刷新") {
                        model.refreshDevices()
                    }
                    .controlSize(.small)
                    .fixedSize()

                    Button("重新安装") {
                        model.installDriver(reinstall: true)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(model.isControlsLocked)
                }
            } else {
                Button("一键安装") {
                    model.installDriver(reinstall: false)
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .controlSize(.small)
                .fixedSize()
                .disabled(model.isControlsLocked)
            }
        }
        .padding(DS.s12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.orange.opacity(0.11))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.32), lineWidth: 1)
        )
    }

    private var pairingGuideBar: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.caption)
                .foregroundStyle(Color.accentColor)

            Text("首次配对：同时长按「← + 🏠」3 秒至指示灯闪烁，在系统蓝牙中连接 Chromecast Remote")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: DS.s8)

            Button("蓝牙设置") {
                model.openBluetoothSettings()
            }
            .controlSize(.small)
            .fixedSize()
            .help("打开系统蓝牙设置")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: DS.controlRadius, style: .continuous)
                .fill(DS.subtleFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.controlRadius, style: .continuous)
                .strokeBorder(DS.border, lineWidth: 1)
        )
    }

    private func permissionBanner(for permission: String) -> some View {
        HStack(alignment: .center, spacing: DS.s12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title3)
                .foregroundStyle(.orange)

            VStack(alignment: .leading, spacing: 3) {
                Text(model.permissionTitle(for: permission))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(model.permissionDescription(for: permission))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: DS.s8)

            Button("打开设置") {
                model.openPermissionSettings(for: permission)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .controlSize(.small)
            .fixedSize()
        }
        .padding(DS.s12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.orange.opacity(0.11))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.32), lineWidth: 1)
        )
    }

    private var selectedDeviceSummary: String {
        guard !model.availableDevices.isEmpty else {
            return model.emptyDevicePlaceholderTitle
        }
        let idx = model.availableDevices.indices.contains(model.selectedDeviceIndex) ? model.selectedDeviceIndex : 0
        return model.deviceDisplayTitle(model.availableDevices[idx])
    }

    private var selectedWakeSummary: String {
        if model.isWakeFollowingInput {
            return "\(model.inputShortcutDisplayName)（跟随）"
        }
        let titles = model.wakeKeyTitles
        let idx = titles.indices.contains(model.wakeSelectionIndex) ? model.wakeSelectionIndex : KeyboardSettings.disabledSelectionIndex
        return titles[idx]
    }

    private var selectedInputSummary: String {
        let titles = model.inputKeyTitles
        let idx = titles.indices.contains(model.inputSelectionIndex) ? model.inputSelectionIndex : 0
        return titles[idx]
    }

    private var wakeRowSubtitle: String {
        if model.isWakeTriggerEnabled,
           model.keyboardState == .permissionRequired || model.keyboardState == .failed {
            return model.keyboardStatusText
        }
        if model.isWakeFollowUnsupported {
            return "当前语音快捷键不支持全局监听，请单独选择触发键"
        }
        if model.isWakeFollowingInput {
            return "默认跟随语音软件快捷键，也可单独调整"
        }
        return "用电脑键盘触发遥控器收音（可选）"
    }

    private var wakeRowSubtitleColor: Color {
        if model.isWakeTriggerEnabled {
            if model.keyboardState == .permissionRequired {
                return .orange
            }
            if model.keyboardState == .failed {
                return .red
            }
        }
        if model.isWakeFollowUnsupported {
            return .orange
        }
        return .secondary
    }

    private var voiceSettingsCard: some View {
        Card(padding: DS.s20) {
            VStack(alignment: .leading, spacing: 11) {
                SectionHeader("语音设置", systemImage: "slider.horizontal.3") {
                    if model.isControlsLocked {
                        HStack(spacing: 4) {
                            Image(systemName: "lock.fill")
                                .font(.caption2)
                            Text("收音中不可修改")
                                .font(.caption.weight(.medium))
                        }
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.orange.opacity(0.12))
                        )
                    }
                }

                CardDivider()

                LabeledRow(
                    "语音软件快捷键",
                    subtitle: "需与输入法「免按 / 点按」快捷键一致",
                    systemImage: "bolt.horizontal.circle"
                ) {
                    Menu {
                        ForEach(Array(model.inputKeyTitles.enumerated()), id: \.offset) { idx, title in
                            Button {
                                model.selectInputKey(at: idx)
                            } label: {
                                if idx == model.inputSelectionIndex {
                                    Label(title, systemImage: "checkmark")
                                } else {
                                    Text(title)
                                }
                            }
                        }
                    } label: {
                        Text(selectedInputSummary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .menuStyle(.borderedButton)
                    .frame(width: Self.controlColumnWidth)
                    .disabled(model.isControlsLocked)
                }

                CardDivider()

                LabeledRow(
                    "键盘触发键",
                    subtitle: wakeRowSubtitle,
                    subtitleColor: wakeRowSubtitleColor,
                    systemImage: "command.square"
                ) {
                    Menu {
                        Button {
                            model.selectWakeKey(at: KeyboardSettings.followInputSelectionIndex)
                        } label: {
                            let title = "跟随语音软件快捷键（\(model.inputShortcutDisplayName)）"
                            if model.isWakeFollowingInput {
                                Label(title, systemImage: "checkmark")
                            } else {
                                Text(title)
                            }
                        }

                        Button {
                            model.selectWakeKey(at: KeyboardSettings.disabledSelectionIndex)
                        } label: {
                            if model.wakeSelectionIndex == KeyboardSettings.disabledSelectionIndex {
                                Label("不启用", systemImage: "checkmark")
                            } else {
                                Text("不启用")
                            }
                        }

                        Divider()

                        ForEach(Array(InputShortcut.choices.enumerated()), id: \.offset) { offset, choice in
                            let idx = KeyboardSettings.firstChoiceSelectionIndex + offset
                            Button {
                                model.selectWakeKey(at: idx)
                            } label: {
                                if model.wakeSelectionIndex == idx {
                                    Label(choice.name, systemImage: "checkmark")
                                } else {
                                    Text(choice.name)
                                }
                            }
                        }

                        Divider()

                        let customIdx = KeyboardSettings.customSelectionIndex(choicesCount: InputShortcut.choices.count)
                        Button {
                            model.selectWakeKey(at: customIdx)
                        } label: {
                            if model.wakeSelectionIndex == customIdx {
                                Label(model.customWakeTitle, systemImage: "checkmark")
                            } else {
                                Text(model.customWakeTitle)
                            }
                        }
                    } label: {
                        Text(selectedWakeSummary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .menuStyle(.borderedButton)
                    .frame(width: Self.controlColumnWidth)
                    .disabled(model.isControlsLocked)
                }

                CardDivider()

                LabeledRow(
                    "备用麦克风",
                    subtitle: "遥控器离线时自动切换",
                    systemImage: "mic.badge.plus"
                ) {
                    Menu {
                        Button {
                            model.selectSystemDefaultMacMic()
                        } label: {
                            if model.selectedMacMicUID.isEmpty {
                                Label("系统默认", systemImage: "checkmark")
                            } else {
                                Text("系统默认")
                            }
                        }

                        if !model.availableMacMics.isEmpty {
                            Divider()
                            ForEach(model.availableMacMics, id: \.uid) { mic in
                                Button {
                                    model.selectMacMic(uid: mic.uid)
                                } label: {
                                    if model.selectedMacMicUID == mic.uid {
                                        Label(mic.displayName, systemImage: "checkmark")
                                    } else {
                                        Text(mic.displayName)
                                    }
                                }
                            }
                        }
                    } label: {
                        Text(model.selectedMacMicTitle)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .menuStyle(.borderedButton)
                    .frame(width: Self.controlColumnWidth)
                    .disabled(model.isControlsLocked)
                }

                CardDivider()

                LabeledRow("虚拟麦克风", systemImage: "mic.and.signal.meter") {
                    HStack(spacing: DS.s8) {
                        Menu {
                            ForEach(Array(model.availableDevices.enumerated()), id: \.offset) { idx, dev in
                                Button {
                                    model.selectVirtualDevice(at: idx)
                                } label: {
                                    if idx == model.selectedDeviceIndex {
                                        Label(model.deviceDisplayTitle(dev), systemImage: "checkmark")
                                    } else {
                                        Text(model.deviceDisplayTitle(dev))
                                    }
                                }
                            }
                        } label: {
                            Text(selectedDeviceSummary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .menuStyle(.borderedButton)
                        .frame(width: Self.controlColumnWidth - DS.s8 - Self.refreshButtonWidth)
                        .disabled(model.isControlsLocked || model.availableDevices.isEmpty)

                        Button {
                            model.refreshDevices()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .frame(maxWidth: .infinity)
                        }
                        .frame(width: Self.refreshButtonWidth)
                        .disabled(model.isControlsLocked)
                        .help("刷新设备")
                        .accessibilityLabel("刷新设备")
                    }
                    .frame(width: Self.controlColumnWidth, alignment: .trailing)
                }

                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)

                    Text("在语音输入法中将麦克风设为「kkMic」并开启免按模式")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 4)

                    Button("上手引导") {
                        model.showIMEOnboardingGuide = true
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: DS.controlRadius, style: .continuous)
                        .fill(DS.subtleFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DS.controlRadius, style: .continuous)
                        .strokeBorder(DS.border, lineWidth: 1)
                )
            }
        }
    }
}

struct GoogleAssistantDotsView: View {
    var size: CGFloat = 14

    var body: some View {
        ZStack {
            Circle()
                .fill(Color(red: 0.26, green: 0.52, blue: 0.96))
                .frame(width: size * 0.46, height: size * 0.46)
                .offset(x: -size * 0.22, y: -size * 0.08)
            Circle()
                .fill(Color(red: 0.92, green: 0.26, blue: 0.21))
                .frame(width: size * 0.28, height: size * 0.28)
                .offset(x: size * 0.16, y: -size * 0.16)
            Circle()
                .fill(Color(red: 0.98, green: 0.74, blue: 0.02))
                .frame(width: size * 0.33, height: size * 0.33)
                .offset(x: size * 0.16, y: size * 0.20)
            Circle()
                .fill(Color(red: 0.20, green: 0.66, blue: 0.33))
                .frame(width: size * 0.16, height: size * 0.16)
                .offset(x: size * 0.40, y: -size * 0.02)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct IMEOnboardingGuideSheet: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "mic.badge.plus")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 44, height: 44)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.accentColor.opacity(0.12))
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text("快速上手引导")
                        .font(.title3.bold())
                    Text("按以下 3 步完成配置，即可用遥控器语音输入")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    stepBadge("1")

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .center, spacing: 8) {
                            Text("配对遥控器")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Button("打开蓝牙设置") {
                                model.openBluetoothSettings()
                            }
                            .controlSize(.small)
                        }
                        Text("同时长按遥控器「← 返回 + 🏠 主页」3 秒至指示灯闪烁，在系统蓝牙中连接 Chromecast Remote。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                guideSection(
                    step: "2",
                    title: "设置输入法麦克风",
                    detail: "在豆包输入法 / 微信输入法 / Vokie / Typeless 的设置中，将麦克风选为「kkMic」（停用或卸载后改回「系统默认」）。"
                )

                guideSection(
                    step: "3",
                    title: "开启免按模式 & 核对快捷键",
                    detail: "在输入法中开启下方模式并确认快捷键与 kkMic「语音软件快捷键」一致（默认 Fn），kkMic 会自动同时支持「短按切换」与「按住说话、松开结束」："
                )

                VStack(alignment: .leading, spacing: 8) {
                    appRuleRow(
                        app: "豆包输入法",
                        rule: "语音输入 → 开启「免按模式」，「全局唤起语音」设为「持续模式」。"
                    )
                    appRuleRow(
                        app: "微信输入法",
                        rule: "语音输入 → 快捷键 → 选「启动语音输入」，关闭「按住说话」，启用「全局生效」。"
                    )
                    appRuleRow(
                        app: "Vokie",
                        rule: "设置 → 通用 → 修改快捷键 → 打开「免提」模式。"
                    )
                    appRuleRow(
                        app: "Typeless",
                        rule: "开启单击开始 / 结束语音输入的快捷键模式即可。"
                    )
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(DS.subtleFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(DS.border, lineWidth: 1)
                )
            }

            HStack {
                Text("后续可随时在「连接」页点击「上手引导」再次查看")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                Button("我知道了") {
                    model.dismissIMEOnboardingGuide()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(width: 530)
    }

    private func stepBadge(_ step: String) -> some View {
        Text(step)
            .font(.caption.bold())
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background(Circle().fill(Color.accentColor))
            .padding(.top, 1)
    }

    private func guideSection(step: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            stepBadge(step)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func appRuleRow(app: String, rule: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("• \(app)：")
                .font(.footnote.weight(.semibold))
                .frame(width: 82, alignment: .leading)
            Text(rule)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
