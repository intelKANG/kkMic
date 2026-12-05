import RemoteAudio
import SwiftUI
import VoiceSessions

struct ConnectionView: View {
    @ObservedObject var model: AppModel
    @State private var showBatteryInfoPopover: Bool = false
    @State private var showVoiceKeyInfoPopover: Bool = false
    @State private var isBtleRecoveryExpanded: Bool = false

    private var controlColumnWidth: CGFloat {
        L10n.isEnglish ? 186 : 192
    }
    private static let refreshButtonWidth: CGFloat = 28

    private var remoteHighlightedID: String? {
        if model.isRecording {
            return model.primaryVoiceButtonID ?? "09"
        }
        return model.lastPressedButtonID
    }

    private var shouldAutoExpandBtleRecovery: Bool {
        if model.btlePrivateDataRedacted { return true }
        if case .error = model.btleLogRecoveryState { return true }
        if model.btleLogRecoveryEnabled && model.btleProfileStatus == .notInstalled { return true }
        if model.remoteRequiresBtleLogRecovery && (!model.btleLogRecoveryEnabled || model.btleProfileStatus == .notInstalled) {
            return true
        }
        return false
    }

    var body: some View {
        PageScaffold(
            padding: EdgeInsets(top: 16, leading: DS.s24, bottom: 16, trailing: DS.s24)
        ) {
            HStack(alignment: .top, spacing: DS.s16) {
                deviceHeroCard
                    .frame(width: 268)

                VStack(alignment: .leading, spacing: DS.s12) {
                    if !model.isVirtualMicAvailable {
                        driverInstallBanner
                    }
                    if let permission = model.activePermissionIssue {
                        permissionBanner(for: permission)
                    }
                    if model.shouldShowPairingGuide {
                        pairingGuideBar
                    }
                    voiceSettingsCard
                    btleLogRecoveryCard
                }
                .frame(maxWidth: .infinity)
            }
        }
        .onAppear {
            isBtleRecoveryExpanded = shouldAutoExpandBtleRecovery
        }
        .onChange(of: model.btleLogRecoveryEnabled) { enabled in
            if enabled && model.btleProfileStatus != .installed {
                withAnimation(DS.stateAnimation) {
                    isBtleRecoveryExpanded = true
                }
            }
        }
        .onChange(of: model.remoteRequiresBtleLogRecovery) { _ in
            if shouldAutoExpandBtleRecovery {
                withAnimation(DS.stateAnimation) {
                    isBtleRecoveryExpanded = true
                }
            }
        }
        .onChange(of: model.btlePrivateDataRedacted) { redacted in
            if redacted {
                withAnimation(DS.stateAnimation) {
                    isBtleRecoveryExpanded = true
                }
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
        Card(padding: 18) {
            VStack(alignment: .center, spacing: 12) {
                HStack(spacing: DS.s8) {
                    GoogleAssistantDotsView(size: 14)
                    Text(L10n.t("遥控器", "Remote"))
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
                                    Text(
                                        model.isRemoteBatteryLow
                                            ? L10n.t("遥控器电量偏低", "Remote Battery Low")
                                            : L10n.t("遥控器电量说明", "About Remote Battery")
                                    )
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                }
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(L10n.t(
                                        "• 数值直接来自遥控器蓝牙实时上报",
                                        "• Reported directly by the remote over Bluetooth"
                                    ))
                                    Text(L10n.t(
                                        "• 遥控器按电压分档估算，普通 7 号干电池前期掉压慢，长时间显示 100% 属正常",
                                        "• Estimated from battery voltage — standard AAA alkaline batteries stay at 100% for a long time before dropping"
                                    ))
                                    Text(L10n.t(
                                        "• 若使用 1.5V 恒压充电锂电，因全程稳压会一直显示 100%，临近耗尽时才会骤降",
                                        "• Regulated 1.5V rechargeable lithium cells report 100% until nearly empty, then drop rapidly"
                                    ))
                                    Text(L10n.t(
                                        "• 电量低于 15% 时会自动提醒更换电池",
                                        "• You'll be notified automatically when battery drops below 15%"
                                    ))
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(12)
                            .frame(width: L10n.isEnglish ? 290 : 262, alignment: .leading)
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
                        primaryVoiceID: model.primaryVoiceButtonID,
                        compact: true
                    )
                    .padding(.vertical, 6)
                }
                .frame(height: 188)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .animation(DS.stateAnimation, value: model.isRecording)

                VStack(spacing: 4) {
                    HStack(spacing: DS.s8) {
                        StatusDot(tone: heroStageTone, size: 9)
                        Text(model.connectionPhase.headlineTitle)
                            .font(.title3.bold())
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    if let badge = model.remoteBatchBadgeText {
                        Text(badge)
                            .font(.caption2.monospaced().weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(DS.subtleFill)
                            )
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(DS.border, lineWidth: 1)
                            )
                    }
                    if model.isRecording && model.recordingFrames > 0 {
                        Text(L10n.f("已接收 %d 帧", "%d frames received", model.recordingFrames))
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

                VStack(alignment: .leading, spacing: 8) {
                    channelStepRow(
                        icon: "dot.radiowaves.left.and.right",
                        title: L10n.t("蓝牙连接", "Bluetooth"),
                        stateText: bluetoothStepText,
                        tone: bluetoothStepTone,
                        helpText: L10n.t("遥控器与 Mac 的蓝牙链路状态", "Bluetooth link status between the remote and Mac")
                    )
                    channelStepRow(
                        icon: "dpad.fill",
                        title: L10n.t("按键控制", "Buttons"),
                        stateText: hidStepText,
                        tone: hidStepTone,
                        helpText: L10n.t("方向键、返回键与自定义按键监听状态", "D-pad, Back, and custom button listener status")
                    )
                    channelStepRow(
                        icon: "waveform.badge.mic",
                        title: L10n.t("语音通道", "Voice"),
                        stateText: voiceStepText,
                        tone: voiceStepTone,
                        helpText: L10n.t("遥控器麦克风蓝牙音频通道状态", "Remote microphone Bluetooth audio channel status")
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                voiceKeyQuickRow

                if !model.isSessionActive {
                    Button {
                        model.connect()
                    } label: {
                        HStack(spacing: DS.s8) {
                            Image(systemName: "link")
                            Text(L10n.t("连接", "Connect"))
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(!model.canConnect)
                    .help(
                        !model.isVirtualMicAvailable
                            ? L10n.t("请先安装 kkMic 虚拟麦克风驱动", "Install the kkMic virtual microphone driver first")
                            : L10n.t("连接遥控器", "Connect remote")
                    )

                    if !model.isVirtualMicAvailable {
                        Text(
                            DriverInstaller.isBundleInstalled
                                ? L10n.t("等待虚拟麦克风驱动生效", "Waiting for virtual mic driver…")
                                : L10n.t("需先安装虚拟麦克风驱动", "Virtual mic driver required")
                        )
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
                                Text(
                                    model.hasEverConnectedRemote
                                        ? L10n.t("搜索遥控器", "Scan")
                                        : L10n.t("搜索遥控器", "Scan Remote")
                                )
                                    .fontWeight(.semibold)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .help(L10n.t("开启 60 秒蓝牙扫描窗口", "Start a 60-second Bluetooth scan"))

                        if model.hasEverConnectedRemote {
                            Button {
                                withAnimation(DS.stateAnimation) {
                                    model.showManualPairingGuide.toggle()
                                }
                            } label: {
                                Text(L10n.t("配对说明", "Pairing Guide"))
                                    .lineLimit(1)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                            .fixedSize()
                            .help(L10n.t("显示首次蓝牙配对说明", "Show Bluetooth pairing instructions"))
                        }
                    }
                } else {
                    Button {
                        model.disconnect()
                    } label: {
                        HStack(spacing: DS.s8) {
                            Image(systemName: "xmark.circle")
                            Text(L10n.t("断开", "Disconnect"))
                                .fontWeight(.medium)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .help(L10n.t("断开遥控器", "Disconnect remote"))
                }
            }
        }
    }

    private var deviceSubtitleText: String {
        switch model.connectionPhase {
        case .disconnected:
            return ""
        case .connecting:
            return L10n.t("配对或按键唤醒后将自动连接", "Connects automatically once paired or woken")
        case .standby:
            return L10n.t("使用备用麦克风 · 按遥控器任意键重连", "Using backup mic · Press any remote button to reconnect")
        case .keysConnected:
            return L10n.t("正在连接语音", "Connecting voice channel")
        case .voiceReady:
            let wakeLabel = model.isWakeFollowingInput ? model.inputShortcutDisplayName : selectedWakeSummary
            if let btn = model.primaryVoiceButtonName {
                return model.isWakeTriggerEnabled
                    ? L10n.f("按「%@」或 %@ 说话", "Press %@ or %@ to talk", btn, wakeLabel)
                    : L10n.f("按遥控器「%@」说话", "Press %@ on your remote to talk", btn)
            }
            return model.isWakeTriggerEnabled
                ? L10n.f("按 %@ 说话", "Press %@ to talk", wakeLabel)
                : L10n.t("请在「按键」页指定收音键", "Assign a voice button in Buttons")
        case .recording:
            let wakeLabel = model.isWakeFollowingInput ? model.inputShortcutDisplayName : selectedWakeSummary
            if let btn = model.primaryVoiceButtonName {
                return model.isWakeTriggerEnabled
                    ? L10n.f("按「%@」或 %@ 结束", "Press %@ or %@ to stop", btn, wakeLabel)
                    : L10n.f("再按「%@」结束", "Press %@ again to stop", btn)
            }
            return model.isWakeTriggerEnabled
                ? L10n.f("按 %@ 结束", "Press %@ to stop", wakeLabel)
                : L10n.t("收音中…", "Recording…")
        case .permissionRequired:
            return L10n.t("授权后自动恢复", "Resumes automatically once granted")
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
            return L10n.t("需蓝牙权限", "Need Bluetooth")
        }
        if model.voiceChannelReady && model.hidConnected {
            return L10n.t("已连接", "Connected")
        }
        if model.voiceChannelReady || model.hidConnected {
            return L10n.t("连接中", "Connecting")
        }
        if model.connectionPhase == .standby {
            return L10n.t("待机", "Standby")
        }
        if model.isSessionActive {
            return L10n.t("等待连接", "Waiting")
        }
        return L10n.t("未连接", "Disconnected")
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
                return L10n.t("需输入监控", "Input Monitoring")
            }
            if perm == "accessibility" {
                let permName = AppModel.accessibilityPermissionName
                if L10n.isEnglish {
                    return permName.count <= 16 ? "Need \(permName)" : "Needs Permission"
                }
                return "需\(permName)"
            }
        }
        if model.hidConnected {
            return L10n.t("已就绪", "Ready")
        }
        if model.connectionPhase == .standby {
            return L10n.t("待唤醒", "Standby")
        }
        if model.isSessionActive {
            return L10n.t("待唤醒", "Waiting")
        }
        return L10n.t("未连接", "Disconnected")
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
            return L10n.t("收音中", "Recording")
        }
        if model.voiceChannelReady {
            return L10n.t("已就绪", "Ready")
        }
        if model.connectionPhase == .standby {
            return L10n.t("备用收音", "Backup Mic")
        }
        if model.isSessionActive {
            return L10n.t("待连接", "Waiting")
        }
        return L10n.t("未连接", "Disconnected")
    }

    private func channelStepRow(
        icon: String,
        title: String,
        stateText: String,
        tone: StatusTone,
        helpText: String
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle((tone == .warning || tone == .error) ? tone.color : .secondary)
                .frame(width: 16)
            Text(title)
                .font(.footnote)
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 4)
            HStack(spacing: 5) {
                StatusDot(tone: tone, size: 6)
                Text(stateText)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(tone == .disconnected ? .secondary : .primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
        }
        .frame(minHeight: 20)
        .help(helpText)
    }

    private var voiceKeyQuickRow: some View {
        let is011B = model.isJieLi011BRemote
        let is011BPhysicalVoiceWarning = is011B && model.isPhysicalVoiceKeyMappedToVoice
        let isUnassigned = (model.primaryVoiceButtonName == nil)
        let accent: Color = (is011BPhysicalVoiceWarning || isUnassigned) ? .orange : .accentColor

        return HStack(spacing: 6) {
            Image(systemName: (is011BPhysicalVoiceWarning || isUnassigned) ? "exclamationmark.triangle.fill" : "mic.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(accent)

            if let btn = model.primaryVoiceButtonName {
                Text(L10n.f("收音键：%@", "Voice: %@", btn))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            } else {
                Text(L10n.t("收音键：未绑定", "Voice: None"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            }

            if is011B {
                let tagText = is011BPhysicalVoiceWarning
                    ? L10n.t("1.6s 延迟", "1.6s delay")
                    : "0.38s"
                Text(tagText)
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(accent)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(accent.opacity(0.14))
                    )
                    .fixedSize()

                Button {
                    showVoiceKeyInfoPopover.toggle()
                } label: {
                    Image(systemName: "questionmark.circle")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    showVoiceKeyInfoPopover = hovering
                }
                .help(L10n.t("查看 0x011B 收音键说明", "About 0x011B voice button"))
                .popover(isPresented: $showVoiceKeyInfoPopover, arrowEdge: .trailing) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: is011BPhysicalVoiceWarning ? "exclamationmark.triangle.fill" : "bolt.fill")
                                .foregroundStyle(accent)
                            Text(L10n.t("0x011B 收音键说明", "About 0x011B Voice Key"))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            Text(L10n.t(
                                "• 该批次实体语音键单击存在约 1.6 秒固件延迟",
                                "• This batch's physical Voice button has a ~1.6s firmware tap delay"
                            ))
                            Text(L10n.t(
                                "• 已默认将中间「确认」设为收音键（约 0.38 秒响应），原语音键改为发送 Enter",
                                "• Select is defaulted to voice input (~0.38s) and Voice is set to Send Enter"
                            ))
                            Text(L10n.t(
                                "• 按键方案按型号独立保存，不影响旧款遥控器",
                                "• Saved per remote profile without affecting older remotes"
                            ))
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .frame(width: L10n.isEnglish ? 290 : 268, alignment: .leading)
                }
            }

            Spacer(minLength: 4)

            Button {
                model.requestSelectTab(.mappings)
            } label: {
                HStack(spacing: 2) {
                    Text(isUnassigned ? L10n.t("设置", "Set") : L10n.t("改键", "Remap"))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.accentColor)
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help(L10n.t("前往「按键」页自定义收音键", "Customize remote buttons"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: DS.controlRadius, style: .continuous)
                .fill((is011BPhysicalVoiceWarning || isUnassigned) ? Color.orange.opacity(0.10) : DS.subtleFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.controlRadius, style: .continuous)
                .strokeBorder((is011BPhysicalVoiceWarning || isUnassigned) ? Color.orange.opacity(0.28) : DS.border, lineWidth: 1)
        )
    }

    private var audioSourceHeaderLabel: String {
        if !model.isVirtualMicAvailable {
            return L10n.t("驱动未就绪", "Driver Needed")
        }
        if model.isRecording {
            return model.activeOrStandbySource.isRemote
                ? L10n.t("收音中 · 遥控器", "Recording · Remote")
                : L10n.t("收音中 · 备用麦", "Recording · Backup")
        }
        if !model.isSessionActive {
            return L10n.t("音源：未连接", "Source: Off")
        }
        return model.activeOrStandbySource.isRemote
            ? L10n.t("音源：遥控器", "Source: Remote")
            : L10n.t("音源：备用麦", "Source: Backup Mic")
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

    private var driverBannerDisplayMessage: String? {
        guard let msg = model.driverInstallMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
              !msg.isEmpty else {
            return nil
        }
        // Never show stale positive "ready/installed" copy inside a missing-driver warning banner.
        let staleReadyMessages: Set<String> = [
            "kkMic 已就绪",
            "kkMic 驱动已就绪",
            "kkMic 已安装",
            "kkMic is ready",
            "kkMic driver is ready",
            "kkMic driver ready",
            "kkMic installed",
            "kkMic is installed"
        ]
        if staleReadyMessages.contains(msg) {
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
                Text(
                    bundleOnDisk
                        ? L10n.t("kkMic 虚拟麦克风尚未生效", "kkMic virtual microphone is not active yet")
                        : L10n.t("尚未安装 kkMic 虚拟麦克风驱动", "kkMic virtual microphone driver not installed")
                )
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
                    Text(L10n.t(
                        "系统音频服务可能尚未加载完成，请点击「刷新」或重新安装驱动",
                        "macOS CoreAudio may still be loading. Click Refresh or reinstall the driver."
                    ))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(L10n.t(
                        "安装后即可在语音输入法中选用 kkMic 麦克风",
                        "Install to select kkMic as the microphone in your dictation app."
                    ))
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
                    Text(L10n.t("安装中…", "Installing…"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if bundleOnDisk {
                HStack(spacing: 6) {
                    Button(L10n.t("刷新", "Refresh")) {
                        model.refreshDevices()
                    }
                    .controlSize(.small)
                    .fixedSize()

                    Button(L10n.t("重新安装", "Reinstall")) {
                        model.installDriver(reinstall: true)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(model.isControlsLocked)
                }
            } else {
                Button(L10n.t("一键安装", "Install")) {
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

            Text(L10n.t(
                "首次配对：同时长按「← + 🏠」3 秒至指示灯闪烁，在系统蓝牙中连接 Chromecast Remote",
                "First-time pairing: Hold ← + 🏠 for 3s until the LED blinks, then connect Chromecast Remote in Bluetooth Settings."
            ))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: DS.s8)

            Button(L10n.t("蓝牙设置", "Bluetooth")) {
                model.openBluetoothSettings()
            }
            .controlSize(.small)
            .fixedSize()
            .help(L10n.t("打开系统蓝牙设置", "Open Bluetooth Settings"))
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

            Button(L10n.t("打开设置", "Open Settings")) {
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
            return L10n.f("%@（跟随）", "%@ (Follow)", model.inputShortcutDisplayName)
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
            return L10n.t(
                "当前语音热键不支持全局监听，请单独选择",
                "This shortcut can't be monitored globally — pick another"
            )
        }
        if !model.isWakeTriggerEnabled {
            return L10n.t("未启用电脑键盘触发", "Mac keyboard trigger disabled")
        }
        if case .ready = model.keyboardState {
            return L10n.t("电脑键盘可直接触发收音 · 已就绪", "Press on Mac keyboard to talk · Ready")
        }
        return L10n.t("电脑键盘可直接触发收音", "Press on Mac keyboard to talk")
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

    private var shortcutTriggerModeSubtitle: String {
        switch model.shortcutTriggerMode {
        case .auto:
            if model.effectiveShortcutDeliveryMode == .hold {
                return L10n.t("已自动匹配微信输入法「按住说话」", "Matched WeType Hold-to-Talk")
            }
            if model.weTypeDiagnostic?.isWeTypeRunning == true {
                return L10n.t(
                    "已匹配「单击切换」（改设按住说话更快）",
                    "Matched Tap-to-Toggle (Hold is faster)"
                )
            }
            return L10n.t("自动匹配输入法触发模式", "Matches dictation app automatically")
        case .toggle:
            return L10n.t("按一次开始，再按一次结束", "Tap to start and tap again to stop")
        case .hold:
            return L10n.t("收音期间持续按住热键，松开结束", "Holds shortcut while recording")
        }
    }

    private func weTypeDiagnosticBanner(_ diagnostic: WeTypeDiagnostic) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(.orange)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.t("微信输入法配置提示", "WeType Configuration Check"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)

                ForEach(diagnostic.warnings) { warning in
                    Text("• \(warning.message)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: DS.s8)

            Button(L10n.t("重新检测", "Recheck")) {
                model.refreshWeTypeDiagnostic()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()
        }
        .padding(10)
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

    private var voiceSettingsCard: some View {
        Card(padding: 18) {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(L10n.t("语音设置", "Voice Settings"), systemImage: "slider.horizontal.3") {
                    if model.isControlsLocked {
                        HStack(spacing: 4) {
                            Image(systemName: "lock.fill")
                                .font(.caption2)
                            Text(L10n.t("收音中不可修改", "Locked while recording"))
                                .font(.caption.weight(.medium))
                        }
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.orange.opacity(0.12))
                        )
                    } else {
                        HStack(spacing: 5) {
                            StatusDot(tone: audioSourceTileTone, size: 6)
                            Text(audioSourceHeaderLabel)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(audioSourceTileTone == .disconnected ? .secondary : .primary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous)
                                .fill(DS.subtleFill)
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(DS.border, lineWidth: 1)
                        )
                    }
                }

                CardDivider()

                LabeledRow(
                    L10n.t("语音软件快捷键", "Voice App Shortcut"),
                    subtitle: L10n.t("与输入法中的语音热键一致", "Match your dictation app's shortcut"),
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
                    .frame(width: controlColumnWidth, alignment: .trailing)
                    .disabled(model.isControlsLocked)
                }

                CardDivider()

                LabeledRow(
                    L10n.t("热键触发方式", "Shortcut Mode"),
                    subtitle: shortcutTriggerModeSubtitle,
                    systemImage: "hand.tap"
                ) {
                    Menu {
                        ForEach(InputShortcutTriggerMode.allCases) { mode in
                            Button {
                                model.setShortcutTriggerMode(mode)
                            } label: {
                                if model.shortcutTriggerMode == mode {
                                    Label(mode.title, systemImage: "checkmark")
                                } else {
                                    Text(mode.title)
                                }
                            }
                        }
                    } label: {
                        Text(model.shortcutTriggerMode.title)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .menuStyle(.borderedButton)
                    .frame(width: controlColumnWidth, alignment: .trailing)
                    .disabled(model.isControlsLocked)
                }

                if let diagnostic = model.weTypeDiagnostic,
                   diagnostic.isWeTypeRunning,
                   !diagnostic.warnings.isEmpty {
                    weTypeDiagnosticBanner(diagnostic)
                }

                CardDivider()

                LabeledRow(
                    L10n.t("键盘触发键", "Keyboard Trigger"),
                    subtitle: wakeRowSubtitle,
                    subtitleColor: wakeRowSubtitleColor,
                    systemImage: "command.square"
                ) {
                    Menu {
                        Button {
                            model.selectWakeKey(at: KeyboardSettings.followInputSelectionIndex)
                        } label: {
                            let title = L10n.f("跟随语音软件快捷键（%@）", "Follow Voice App Shortcut (%@)", model.inputShortcutDisplayName)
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
                                Label(L10n.t("不启用", "Disabled"), systemImage: "checkmark")
                            } else {
                                Text(L10n.t("不启用", "Disabled"))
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
                    .frame(width: controlColumnWidth, alignment: .trailing)
                    .disabled(model.isControlsLocked)
                }

                CardDivider()

                LabeledRow(
                    L10n.t("备用麦克风", "Backup Mic"),
                    subtitle: L10n.t("遥控器待机或离线时自动切换", "Used automatically when remote is asleep"),
                    systemImage: "mic.badge.plus"
                ) {
                    Menu {
                        Button {
                            model.selectSystemDefaultMacMic()
                        } label: {
                            if model.selectedMacMicUID.isEmpty {
                                Label(L10n.t("系统默认", "System Default"), systemImage: "checkmark")
                            } else {
                                Text(L10n.t("系统默认", "System Default"))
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
                    .frame(width: controlColumnWidth, alignment: .trailing)
                    .disabled(model.isControlsLocked)
                }

                CardDivider()

                LabeledRow(
                    L10n.t("虚拟麦克风", "Virtual Mic"),
                    subtitle: L10n.t("在输入法中选用此音频输入设备", "Select this input device in your dictation app"),
                    systemImage: "mic.and.signal.meter"
                ) {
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
                        .frame(width: controlColumnWidth - DS.s8 - Self.refreshButtonWidth, alignment: .trailing)
                        .disabled(model.isControlsLocked || model.availableDevices.isEmpty)

                        Button {
                            model.refreshDevices()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .frame(maxWidth: .infinity)
                        }
                        .frame(width: Self.refreshButtonWidth)
                        .disabled(model.isControlsLocked)
                        .help(L10n.t("刷新设备", "Refresh devices"))
                        .accessibilityLabel(L10n.t("刷新设备", "Refresh devices"))
                    }
                    .frame(width: controlColumnWidth, alignment: .trailing)
                }

                voiceSettingsFooterBar
            }
        }
    }

    private var voiceSettingsFooterBar: some View {
        let weTypeReady = (
            model.weTypeDiagnostic?.isWeTypeRunning == true
            && model.weTypeDiagnostic?.warnings.isEmpty == true
            && model.isVirtualMicAvailable
        )
        let modeSummary = model.effectiveShortcutDeliveryMode == .hold
            ? L10n.t("按住说话", "Hold to Talk")
            : L10n.t("单击切换", "Tap to Toggle")

        return HStack(alignment: .center, spacing: 8) {
            Image(systemName: weTypeReady ? "checkmark.circle.fill" : "info.circle.fill")
                .font(.caption)
                .foregroundStyle(weTypeReady ? Color.green : Color.accentColor)

            Text(
                weTypeReady
                    ? L10n.f("微信输入法已就绪 · 麦克风 kkMic · %@", "WeType ready · Mic kkMic · %@", modeSummary)
                    : L10n.t(
                        "在语音输入法中将麦克风设为 kkMic，并核对快捷键一致",
                        "Set your dictation app's microphone to kkMic and match the shortcut"
                    )
            )
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            Button(L10n.t("上手引导", "Quick Start")) {
                model.showIMEOnboardingGuide = true
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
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

    private var btleRecoveryStatusText: String {
        if model.nativeSingleKeyHIDConfirmed && model.btleLogRecoveryEnabled {
            return L10n.t("原生直通", "Native")
        }
        if model.btlePrivateDataRedacted || model.btleLogRecoveryState == .pausedPrivateDataRedacted {
            return L10n.t("已脱敏暂停", "Redacted")
        }
        guard model.btleLogRecoveryEnabled else {
            return L10n.t("未开启", "Off")
        }
        switch model.btleLogRecoveryState {
        case .disabled:
            return model.nativeSingleKeyHIDConfirmed
                ? L10n.t("原生直通", "Native")
                : L10n.t("未开启", "Off")
        case .waitingForProfile:
            return L10n.t("待装描述文件", "Needs Profile")
        case .waitingForRemote:
            return L10n.t("等待遥控器", "Waiting")
        case .active:
            return L10n.t("运行中", "Active")
        case .pausedPrivateDataRedacted:
            return L10n.t("已脱敏暂停", "Redacted")
        case .error:
            return L10n.t("异常重试", "Retrying")
        }
    }

    private var btleRecoveryStatusTone: StatusTone {
        if model.nativeSingleKeyHIDConfirmed && model.btleLogRecoveryEnabled {
            return .connected
        }
        if model.btlePrivateDataRedacted || model.btleLogRecoveryState == .pausedPrivateDataRedacted {
            return .warning
        }
        guard model.btleLogRecoveryEnabled else {
            return .disconnected
        }
        switch model.btleLogRecoveryState {
        case .disabled:
            return model.nativeSingleKeyHIDConfirmed ? .connected : .disconnected
        case .waitingForProfile:
            return .warning
        case .waitingForRemote:
            return .connecting
        case .active:
            return .connected
        case .pausedPrivateDataRedacted:
            return .warning
        case .error:
            return .error
        }
    }

    private var btleProfileStatusText: String {
        if model.isCheckingBtleProfile {
            return L10n.t("检测中…", "Checking…")
        }
        switch model.btleProfileStatus {
        case .installed:
            return L10n.t("已安装", "Installed")
        case .notInstalled:
            return L10n.t("未安装", "Not Installed")
        case .unknown:
            return L10n.t("未检测到", "Unknown")
        }
    }

    private var btleProfileStatusTone: StatusTone {
        if model.isCheckingBtleProfile {
            return .connecting
        }
        switch model.btleProfileStatus {
        case .installed:
            return .connected
        case .notInstalled:
            return .warning
        case .unknown:
            return .disconnected
        }
    }

    private var btleCollapsedSummaryText: String {
        if model.btlePrivateDataRedacted || model.btleLogRecoveryState == .pausedPrivateDataRedacted {
            return L10n.t("蓝牙日志已脱敏，请展开检查描述文件", "Bluetooth logs redacted — expand to check profile")
        }
        if model.btleLogRecoveryEnabled {
            if model.nativeSingleKeyHIDConfirmed {
                return L10n.t("当前遥控器原生直通，无需日志恢复", "Native HID confirmed — log stream paused")
            }
            if model.btleProfileStatus == .installed {
                return L10n.t("描述文件已安装 · 短报文按键恢复就绪", "Profile installed · Short-report recovery ready")
            }
            return L10n.t("待安装蓝牙日志描述文件", "Bluetooth logging profile required")
        }
        if model.remoteRequiresBtleLogRecovery {
            return L10n.t("当前批次建议开启以恢复普通按键", "Recommended for this remote to restore standard buttons")
        }
        return L10n.t("用于 0x011B 等短报文批次恢复普通按键", "For short-report batches like 0x011B to restore buttons")
    }

    private var btleLogRecoveryCard: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: DS.s8) {
                    Button {
                        withAnimation(DS.stateAnimation) {
                            isBtleRecoveryExpanded.toggle()
                        }
                    } label: {
                        HStack(alignment: .center, spacing: 8) {
                            Image(systemName: "wrench.and.screwdriver")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L10n.t("蓝牙日志全键兼容", "Bluetooth Log Button Recovery"))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                                    .allowsTightening(true)
                                if !isBtleRecoveryExpanded {
                                    Text(btleCollapsedSummaryText)
                                        .font(.caption)
                                        .foregroundStyle(
                                            (model.remoteRequiresBtleLogRecovery && !model.btleLogRecoveryEnabled) || model.btlePrivateDataRedacted
                                                ? .orange
                                                : .secondary
                                        )
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                }
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .layoutPriority(1)

                    Spacer(minLength: 4)

                    HStack(spacing: 4) {
                        StatusDot(tone: btleRecoveryStatusTone, size: 5.5)
                        Text(btleRecoveryStatusText)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(btleRecoveryStatusTone == .disconnected ? .secondary : .primary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        Capsule(style: .continuous)
                            .fill(btleRecoveryStatusTone.color.opacity(0.12))
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(btleRecoveryStatusTone.color.opacity(0.28), lineWidth: 1)
                    )

                    Toggle(
                        isOn: Binding(
                            get: { model.btleLogRecoveryEnabled },
                            set: { model.setBtleLogRecoveryEnabled($0) }
                        )
                    ) {
                        EmptyView()
                    }
                    .labelsHidden()
                    .toggleStyle(.kkSwitch)
                    .disabled(model.isControlsLocked)
                    .accessibilityLabel(L10n.t("蓝牙日志全键兼容", "Bluetooth Log Button Recovery"))

                    Button {
                        withAnimation(DS.stateAnimation) {
                            isBtleRecoveryExpanded.toggle()
                        }
                    } label: {
                        Image(systemName: isBtleRecoveryExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(
                        isBtleRecoveryExpanded
                            ? L10n.t("收起", "Collapse")
                            : L10n.t("展开", "Expand")
                    )
                    .accessibilityLabel(
                        isBtleRecoveryExpanded
                            ? L10n.t("收起蓝牙日志兼容设置", "Collapse Bluetooth log recovery settings")
                            : L10n.t("展开蓝牙日志兼容设置", "Expand Bluetooth log recovery settings")
                    )
                }

                if isBtleRecoveryExpanded {
                    CardDivider()

                    Text(L10n.t(
                        "用于恢复 0x011B / FW 26.7 / FW 26.0 等短报文遥控器的普通按键（仅实时解析蓝牙事件，不写入磁盘）。",
                        "Recovers standard buttons on short-report remotes (0x011B / FW 26.7 / FW 26.0) in memory without writing to disk."
                    ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if model.btlePrivateDataRedacted {
                        HStack(alignment: .top, spacing: DS.s8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.subheadline)
                                .foregroundStyle(.orange)
                                .padding(.top, 1)

                            Text(L10n.t(
                                "系统蓝牙日志已脱敏（<private>），恢复已自动暂停。请在「设备管理」中确认描述文件已安装，再点击「重新检测」。",
                                "Bluetooth logs are redacted (<private>) and recovery is paused. Verify the profile in Device Management, then click Recheck."
                            ))
                                .font(.caption)
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)

                            Spacer(minLength: 4)

                            Button(L10n.t("重新检测", "Recheck")) {
                                model.recheckAfterPrivateDataRedaction()
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.orange)
                            .controlSize(.small)
                            .fixedSize()
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: DS.controlRadius, style: .continuous)
                                .fill(Color.orange.opacity(0.11))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: DS.controlRadius, style: .continuous)
                                .strokeBorder(Color.orange.opacity(0.32), lineWidth: 1)
                        )
                    } else if model.btleLogRecoveryEnabled && model.nativeSingleKeyHIDConfirmed {
                        HStack(alignment: .center, spacing: 6) {
                            Image(systemName: "checkmark.shield.fill")
                                .font(.caption)
                                .foregroundStyle(.green)
                            Text(L10n.t(
                                "已确认当前遥控器支持原生单键 HID，自动保持原生直通，无需启用日志流。",
                                "Native single-key HID confirmed for this remote — log stream stays paused automatically."
                            ))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else if case .error(let detail) = model.btleLogRecoveryState {
                        HStack(alignment: .center, spacing: 6) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.red)
                            Text(L10n.f("日志流异常（%@），将自动重试。", "Log stream error (%@), retrying automatically.", detail))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    HStack(alignment: .center, spacing: DS.s8) {
                        HStack(spacing: 6) {
                            Text(L10n.t("描述文件", "Profile"))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)

                            HStack(spacing: 4) {
                                StatusDot(tone: btleProfileStatusTone, size: 5.5)
                                Text(btleProfileStatusText)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(btleProfileStatusTone == .disconnected ? .secondary : .primary)
                                    .lineLimit(1)
                            }

                            if model.remoteRequiresBtleLogRecovery && !model.btleLogRecoveryEnabled {
                                Text(L10n.t("建议开启", "Recommended"))
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.orange)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(Color.orange.opacity(0.12))
                                    )
                            }
                        }

                        Spacer(minLength: 4)

                        if model.btleProfileStatus != .installed {
                            Button(L10n.t("安装描述文件", "Install Profile")) {
                                model.installBluetoothLoggingProfile()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .fixedSize()
                        }

                        Button(L10n.t("设备管理", "Device Mgmt")) {
                            model.openBluetoothDeviceManagementSettings()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .fixedSize()

                        Button(L10n.t("重新检测", "Recheck")) {
                            if model.btlePrivateDataRedacted {
                                model.recheckAfterPrivateDataRedaction()
                            } else {
                                model.refreshBluetoothLoggingProfileStatus()
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .fixedSize()
                        .disabled(model.isCheckingBtleProfile)

                        if model.btleProfileStatus == .installed {
                            Button(L10n.t("重装描述文件", "Reinstall")) {
                                model.installBluetoothLoggingProfile()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .fixedSize()
                        }
                    }
                }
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
                    Text(L10n.t("快速上手引导", "Quick Start Guide"))
                        .font(.title3.bold())
                    Text(L10n.t(
                        "按以下 3 步完成配置，即可用遥控器语音输入",
                        "Follow these 3 steps to start dictating with your remote"
                    ))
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
                            Text(L10n.t("配对遥控器", "Pair Remote"))
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Button(L10n.t("打开蓝牙设置", "Bluetooth Settings")) {
                                model.openBluetoothSettings()
                            }
                            .controlSize(.small)
                            .fixedSize()
                        }
                        Text(L10n.t(
                            "同时长按遥控器「← 返回 + 🏠 主页」3 秒至指示灯闪烁，在系统蓝牙中连接 Chromecast Remote。",
                            "Hold ← Back + 🏠 Home for 3 seconds until the LED blinks, then connect Chromecast Remote in macOS Bluetooth Settings."
                        ))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if L10n.isEnglish {
                    guideSection(
                        step: "2",
                        title: "Select kkMic as Your Microphone",
                        detail: "In your voice dictation app, select kkMic as the input microphone (switch back to System Default if you ever disable or uninstall kkMic)."
                    )

                    guideSection(
                        step: "3",
                        title: "Use Toggle / Hands-Free Mode & Match Your Shortcut",
                        detail: "Confirm your dictation app's toggle shortcut matches kkMic's Voice App Shortcut (default Fn). kkMic automatically enables both tap-to-toggle and hold-to-talk:"
                    )

                    VStack(alignment: .leading, spacing: 8) {
                        englishAppRuleRow(
                            app: "Wispr Flow",
                            rule: "Go to Settings → Microphone and click \"Show other devices\" to select kkMic; use the Hands-Free shortcut (default Fn + Space, or customize in Settings → Shortcuts)."
                        )
                        englishAppRuleRow(
                            app: "Superwhisper",
                            rule: "Click the microphone icon in Settings to select kkMic; use Toggle Recording (default ⌥ Space in Shortcuts)."
                        )
                        englishAppRuleRow(
                            app: "MacWhisper / VoiceInk / Aqua Voice",
                            rule: "Select kkMic as your input device and bind a single-press Toggle dictation shortcut."
                        )
                        englishAppRuleRow(
                            app: "macOS Dictation (Built-in)",
                            rule: "Open System Settings → Keyboard → Dictation, turn it on, set Microphone to kkMic, and match the shortcut."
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
                } else {
                    guideSection(
                        step: "2",
                        title: "设置输入法麦克风",
                        detail: "在豆包输入法 / 微信输入法 / Vokie / Typeless 的设置中，将麦克风选为「kkMic」（停用或卸载后改回「系统默认」）。"
                    )

                    guideSection(
                        step: "3",
                        title: "配置语音快捷键",
                        detail: "确认输入法中的语音快捷键与 kkMic「语音软件快捷键」一致，kkMic 自动支持遥控器「短按切换」与「长按对讲」："
                    )

                    VStack(alignment: .leading, spacing: 8) {
                        appRuleRow(
                            app: "豆包输入法",
                            rule: "语音输入 → 开启「免按模式」，「全局唤起语音」设为「持续模式」。"
                        )
                        appRuleRow(
                            app: "微信输入法",
                            rule: "语音输入 → 推荐使用「按住说话」（响应更快，kkMic 自动适配），或使用「启动语音输入」，保持全局生效开启。"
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
            }

            HStack {
                Text(L10n.t(
                    "后续可随时在「连接」页点击「上手引导」再次查看",
                    "Reopen anytime from Connection → Quick Start"
                ))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                Button(L10n.t("我知道了", "Got It")) {
                    model.dismissIMEOnboardingGuide()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(width: L10n.isEnglish ? 570 : 530)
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

    private func englishAppRuleRow(app: String, rule: String) -> some View {
        (
            Text("• ")
                .font(.footnote.weight(.semibold))
                .foregroundColor(.primary)
            + Text(app)
                .font(.footnote.weight(.semibold))
                .foregroundColor(.primary)
            + Text(": ")
                .font(.footnote.weight(.semibold))
                .foregroundColor(.primary)
            + Text(rule)
                .font(.footnote)
                .foregroundColor(.secondary)
        )
        .fixedSize(horizontal: false, vertical: true)
    }
}
