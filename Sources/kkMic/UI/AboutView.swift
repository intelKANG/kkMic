import AppKit
import SwiftUI

struct AboutView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        PageScaffold {
            VStack(alignment: .leading, spacing: DS.s16) {
                brandHeroCard
                projectSupportCard
                acknowledgementsCard
            }
        }
    }

    private var brandHeroCard: some View {
        Card(padding: DS.s20) {
            HStack(alignment: .center, spacing: DS.s20) {
                AppLogoImage(size: 68)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("kkMic")
                            .font(.title.bold())
                            .foregroundStyle(.primary)

                        Text("v\(model.appVersionString) (\(model.appBuildString))")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(DS.subtleFill)
                            )
                    }

                    Text(L10n.t(
                        "Google TV / Chromecast 语音遥控器 macOS 配套软件",
                        "Possibly the best macOS companion app for your Google TV / Chromecast Voice Remote"
                    ))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 6) {
                    if model.updater.isBusy {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text(model.updater.statusSummaryText)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else if let info = model.updater.availableRelease {
                        Button(L10n.f("一键更新 v%@", "Update to v%@", info.version)) {
                            model.updater.installUpdate(info)
                        }
                        .buttonStyle(.borderedProminent)
                        .fixedSize()
                        .disabled(model.isControlsLocked)
                    } else {
                        Button(L10n.t("检查更新", "Check for Updates")) {
                            model.updater.checkForUpdates(userInitiated: true, showUpToDateAlert: true)
                        }
                        .fixedSize()
                    }

                    if !model.updater.isBusy, case .idle = model.updater.state {
                        EmptyView()
                    } else if !model.updater.isBusy {
                        Text(model.updater.statusSummaryText)
                            .font(.caption2)
                            .foregroundStyle(model.updater.hasUpdateAvailable ? Color.accentColor : .secondary)
                            .multilineTextAlignment(.trailing)
                    }
                }
            }
        }
    }

    private var projectSupportCard: some View {
        Card(padding: DS.s16) {
            VStack(alignment: .leading, spacing: DS.s12) {
                SectionHeader(L10n.t("项目与反馈", "Project & Feedback"), systemImage: "bubble.left.and.exclamationmark.bubble.right")

                CardDivider()

                LabeledRow(
                    L10n.t("开源仓库", "Open Source Repository"),
                    subtitle: L10n.t("源码、版本说明与使用指南", "Source code, release notes, and documentation"),
                    systemImage: "chevron.left.forwardslash.chevron.right"
                ) {
                    Button {
                        model.openExternalURL("https://github.com/intelKANG/kkMic")
                    } label: {
                        Label(L10n.t("GitHub 主页", "View on GitHub"), systemImage: "arrow.up.right.square")
                    }
                    .fixedSize()
                    .help(L10n.t("打开 kkMic GitHub 主页", "Open the kkMic GitHub repository"))
                }

                CardDivider()

                LabeledRow(
                    L10n.t("问题与建议", "Issues & Feedback"),
                    subtitle: L10n.t("遇到 Bug 或有功能建议，欢迎提交 Issue", "Report a bug or suggest a feature on GitHub"),
                    systemImage: "exclamationmark.bubble"
                ) {
                    Button {
                        model.openExternalURL("https://github.com/intelKANG/kkMic/issues")
                    } label: {
                        Label(L10n.t("提交 Issue", "Open Issue"), systemImage: "arrow.up.right.square")
                    }
                    .fixedSize()
                    .help(L10n.t("在 GitHub Issues 提交问题或建议", "Report an issue or suggest a feature on GitHub"))
                }
            }
        }
    }

    private var acknowledgementsCard: some View {
        Card(padding: DS.s16) {
            VStack(alignment: .leading, spacing: DS.s12) {
                SectionHeader(L10n.t("开源鸣谢", "Acknowledgements"), systemImage: "heart.text.square")

                CardDivider()

                LabeledRow(
                    "BlackHole (GPL-3.0)",
                    subtitle: L10n.t("虚拟音频驱动", "Virtual audio driver"),
                    systemImage: "waveform.circle"
                ) {
                    Button {
                        model.openExternalURL("https://github.com/ExistentialAudio/BlackHole")
                    } label: {
                        Label("GitHub", systemImage: "arrow.up.right.square")
                    }
                    .fixedSize()
                    .help(L10n.t("打开 GitHub", "Open on GitHub"))
                }

                CardDivider()

                LabeledRow(
                    "vRemoter",
                    subtitle: L10n.t("遥控器协议参考", "Remote protocol reference"),
                    systemImage: "appletvremote.gen4"
                ) {
                    Button {
                        model.openExternalURL("https://github.com/VincentKingHsu/vRemoter")
                    } label: {
                        Label("GitHub", systemImage: "arrow.up.right.square")
                    }
                    .fixedSize()
                    .help(L10n.t("打开 GitHub", "Open on GitHub"))
                }
            }
        }
    }
}

struct AppLogoImage: View {
    var size: CGFloat = 36

    private static let cachedLogo: NSImage? = loadLogo()

    private static func loadLogo() -> NSImage? {
        if let resourceURL = Bundle.main.resourceURL {
            let bundled = resourceURL.appendingPathComponent("kkMic-logo.png")
            if let img = NSImage(contentsOf: bundled) {
                return img
            }
        }
        #if DEBUG
        let repoAsset = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Native/Assets/kkMic-logo.png")
        if let img = NSImage(contentsOf: repoAsset) {
            return img
        }
        #endif
        return nil
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.98, green: 0.98, blue: 0.99),
                            Color(red: 0.92, green: 0.93, blue: 0.96)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                )

            if let image = Self.cachedLogo {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .padding(size * 0.14)
            } else {
                Image(systemName: "mic.badge.plus")
                    .font(.system(size: size * 0.45, weight: .bold))
                    .foregroundStyle(Color(red: 0.11, green: 0.13, blue: 0.16))
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(L10n.t("kkMic 图标", "kkMic Icon"))
    }
}
