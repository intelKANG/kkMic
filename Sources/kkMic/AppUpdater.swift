import AppKit
import Combine
import Foundation

public struct SemanticVersion: Comparable, Equatable, Hashable, CustomStringConvertible, Sendable {
    public let components: [Int]
    public let prerelease: String?

    public init(components: [Int], prerelease: String? = nil) {
        self.components = Self.trimTrailingZeros(components)
        let trimmedPre = prerelease?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.prerelease = (trimmedPre?.isEmpty == false) ? trimmedPre : nil
    }

    public init?(_ rawString: String) {
        var cleaned = rawString.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("v") || cleaned.hasPrefix("V") {
            cleaned.removeFirst()
        }
        guard !cleaned.isEmpty else { return nil }

        // Strip build metadata (+...)
        if let plusIndex = cleaned.firstIndex(of: "+") {
            cleaned = String(cleaned[..<plusIndex])
        }

        // Split pre-release (-...)
        var prereleasePart: String? = nil
        if let dashIndex = cleaned.firstIndex(of: "-") {
            let afterDash = String(cleaned[cleaned.index(after: dashIndex)...])
            guard !afterDash.isEmpty else { return nil }
            prereleasePart = afterDash
            cleaned = String(cleaned[..<dashIndex])
        }

        let rawParts = cleaned.split(separator: ".", omittingEmptySubsequences: false)
        guard !rawParts.isEmpty else { return nil }

        var parsed: [Int] = []
        parsed.reserveCapacity(rawParts.count)
        for part in rawParts {
            guard !part.isEmpty, part.allSatisfy(\.isNumber), let value = Int(part), value >= 0 else {
                return nil
            }
            parsed.append(value)
        }

        self.init(components: parsed, prerelease: prereleasePart)
    }

    public var description: String {
        let base = (components.isEmpty ? [0] : components).map(String.init).joined(separator: ".")
        if let prerelease {
            return "\(base)-\(prerelease)"
        }
        return base
    }

    private static func trimTrailingZeros(_ values: [Int]) -> [Int] {
        var result = values
        while result.count > 3 && result.last == 0 {
            result.removeLast()
        }
        while result.count < 3 {
            result.append(0)
        }
        return result
    }

    public static func == (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        lhs.components == rhs.components && lhs.prerelease == rhs.prerelease
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        let maxCount = max(lhs.components.count, rhs.components.count)
        for idx in 0..<maxCount {
            let l = idx < lhs.components.count ? lhs.components[idx] : 0
            let r = idx < rhs.components.count ? rhs.components[idx] : 0
            if l != r {
                return l < r
            }
        }
        switch (lhs.prerelease, rhs.prerelease) {
        case (nil, nil):
            return false
        case (.some, nil):
            // Pre-release has lower precedence than normal release (e.g. 0.1.0-beta < 0.1.0)
            return true
        case (nil, .some):
            return false
        case (.some(let lPre), .some(let rPre)):
            return lPre.localizedStandardCompare(rPre) == .orderedAscending
        }
    }
}

public struct ReleaseInfo: Equatable, Sendable {
    public let version: String
    public let tagName: String
    public let downloadURL: URL
    public let assetName: String
    public let notes: String
    public let htmlURL: URL

    public init(
        version: String,
        tagName: String,
        downloadURL: URL,
        assetName: String = "kkMic.zip",
        notes: String,
        htmlURL: URL
    ) {
        self.version = version
        self.tagName = tagName
        self.downloadURL = downloadURL
        self.assetName = assetName
        self.notes = notes
        self.htmlURL = htmlURL
    }
}

public enum AppUpdaterError: LocalizedError, Equatable {
    case invalidReleaseResponse
    case noDownloadAssetFound
    case downloadFailed(String)
    case extractionFailed(String)
    case appBundleNotFoundInArchive
    case bundleIdentifierMismatch(found: String?)
    case codeSignatureVerificationFailed(String)
    case teamIdentifierMismatch(expected: String, found: String?)
    case relaunchScriptFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidReleaseResponse:
            return L10n.t("无法解析 GitHub 版本信息。", "Unable to parse GitHub release information.")
        case .noDownloadAssetFound:
            return L10n.t("未在发布版本中找到可下载的 .zip 安装包。", "No downloadable .zip package found in this release.")
        case .downloadFailed(let message):
            return L10n.f("下载更新包失败：%@", "Failed to download update: %@", message)
        case .extractionFailed(let message):
            return L10n.f("解压更新包失败：%@", "Failed to extract update archive: %@", message)
        case .appBundleNotFoundInArchive:
            return L10n.t("更新压缩包中未找到 kkMic.app。", "kkMic.app was not found in the update archive.")
        case .bundleIdentifierMismatch(let found):
            return L10n.f(
                "更新包校验未通过（Bundle ID 不匹配：%@）。",
                "Update verification failed (Bundle ID mismatch: %@).",
                found ?? L10n.t("未知", "unknown")
            )
        case .codeSignatureVerificationFailed(let message):
            return L10n.f("更新包签名校验未通过：%@", "Update code signature verification failed: %@", message)
        case .teamIdentifierMismatch(let expected, let found):
            return L10n.f(
                "更新包开发者团队签名不匹配（期望 %@，实际 %@）。",
                "Update developer team mismatch (expected %@, found %@).",
                expected,
                found ?? L10n.t("无", "none")
            )
        case .relaunchScriptFailed(let message):
            return L10n.f("启动更新替换流程失败：%@", "Failed to start update installer: %@", message)
        }
    }
}

@MainActor
public final class AppUpdater: ObservableObject {
    public enum State: Equatable {
        case idle
        case checking
        case upToDate(version: String)
        case updateAvailable(ReleaseInfo)
        case downloading(progress: Double, version: String)
        case installing(version: String)
        case failed(String)
    }

    public nonisolated static let autoCheckKey = "autoCheckUpdates"
    public nonisolated static let autoInstallKey = "autoInstallUpdates"
    public nonisolated static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/intelKANG/kkMic/releases/latest")!
    public nonisolated static let releasesPageURL = URL(string: "https://github.com/intelKANG/kkMic/releases")!
    public nonisolated static let expectedBundleIdentifier = "local.kkvoice.app"
    public nonisolated static let expectedTeamIdentifier = "AR7E4MUM8B"
    public nonisolated static let allowedDownloadHosts: Set<String> = [
        "github.com",
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com"
    ]
    public nonisolated static let periodicCheckInterval: TimeInterval = 6 * 3600

    nonisolated public static func isAllowedDownloadURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              allowedDownloadHosts.contains(host) else {
            return false
        }
        return true
    }

    public static let shared = AppUpdater()

    @Published public var autoCheckEnabled: Bool {
        didSet {
            userDefaults.set(autoCheckEnabled, forKey: Self.autoCheckKey)
            if autoCheckEnabled {
                startPeriodicTimer()
            } else {
                stopPeriodicTimer()
            }
        }
    }

    @Published public var autoDownloadAndInstall: Bool {
        didSet {
            userDefaults.set(autoDownloadAndInstall, forKey: Self.autoInstallKey)
        }
    }

    @Published public private(set) var state: State = .idle
    @Published public private(set) var latestAvailableRelease: ReleaseInfo? = nil

    /// Optional hook set by AppModel so background update prompts/installs do not interrupt active voice recording.
    public var canPresentOrAutoInstall: (() -> Bool)?

    private let userDefaults: UserDefaults
    private let currentVersionProvider: @Sendable () -> String
    private let currentBundleURLProvider: @Sendable () -> URL
    private let releaseDataFetcher: @Sendable (URL) async throws -> Data
    private let archiveDownloader: (@Sendable (URL, @escaping @Sendable (Double) -> Void) async throws -> URL)?
    private let bundleVerifier: @Sendable (URL, URL) throws -> Void
    private let installerLauncher: @Sendable (URL, URL, URL) throws -> Void
    private let alertPresenter: (@MainActor (ReleaseInfo) -> Bool)?
    private let upToDateAlertPresenter: (@MainActor (String) -> Void)?

    private nonisolated(unsafe) var periodicTimer: Timer?
    private var activeTask: Task<Void, Never>?
    private var isPresentingAlert: Bool = false

    public init(
        userDefaults: UserDefaults = .standard,
        currentVersionProvider: @escaping @Sendable () -> String = AppUpdater.defaultCurrentVersion,
        currentBundleURLProvider: @escaping @Sendable () -> URL = { Bundle.main.bundleURL },
        releaseDataFetcher: @escaping @Sendable (URL) async throws -> Data = AppUpdater.defaultFetchReleaseData,
        archiveDownloader: (@Sendable (URL, @escaping @Sendable (Double) -> Void) async throws -> URL)? = nil,
        bundleVerifier: @escaping @Sendable (URL, URL) throws -> Void = AppUpdater.verifyExtractedAppBundle,
        installerLauncher: @escaping @Sendable (URL, URL, URL) throws -> Void = AppUpdater.defaultLaunchReplacementAndTerminate,
        alertPresenter: (@MainActor (ReleaseInfo) -> Bool)? = nil,
        upToDateAlertPresenter: (@MainActor (String) -> Void)? = nil,
        enablePeriodicTimer: Bool = true
    ) {
        self.userDefaults = userDefaults
        self.currentVersionProvider = currentVersionProvider
        self.currentBundleURLProvider = currentBundleURLProvider
        self.releaseDataFetcher = releaseDataFetcher
        self.archiveDownloader = archiveDownloader
        self.bundleVerifier = bundleVerifier
        self.installerLauncher = installerLauncher
        self.alertPresenter = alertPresenter
        self.upToDateAlertPresenter = upToDateAlertPresenter

        if userDefaults.object(forKey: Self.autoCheckKey) == nil {
            self.autoCheckEnabled = true
            userDefaults.set(true, forKey: Self.autoCheckKey)
        } else {
            self.autoCheckEnabled = userDefaults.bool(forKey: Self.autoCheckKey)
        }

        if userDefaults.object(forKey: Self.autoInstallKey) == nil {
            self.autoDownloadAndInstall = false
        } else {
            self.autoDownloadAndInstall = userDefaults.bool(forKey: Self.autoInstallKey)
        }

        if enablePeriodicTimer && self.autoCheckEnabled {
            startPeriodicTimer()
        }
    }

    deinit {
        periodicTimer?.invalidate()
        periodicTimer = nil
        activeTask?.cancel()
    }

    // MARK: - Convenience State Properties for UI

    public var currentVersionString: String {
        currentVersionProvider()
    }

    public var hasUpdateAvailable: Bool {
        if case .updateAvailable = state { return true }
        return latestAvailableRelease != nil
    }

    public var availableRelease: ReleaseInfo? {
        if case .updateAvailable(let info) = state {
            return info
        }
        return latestAvailableRelease
    }

    public var isBusy: Bool {
        switch state {
        case .checking, .downloading, .installing:
            return true
        case .idle, .upToDate, .updateAvailable, .failed:
            return false
        }
    }

    public var statusSummaryText: String {
        switch state {
        case .idle:
            return L10n.f("当前版本 v%@", "Current version v%@", currentVersionString)
        case .checking:
            return L10n.t("正在检查更新…", "Checking for updates…")
        case .upToDate(let version):
            return L10n.f("已是最新版本（v%@）", "Up to date (v%@)", version)
        case .updateAvailable(let info):
            return L10n.f("发现新版本 v%@", "Update available: v%@", info.version)
        case .downloading(let progress, let version):
            let pct = Int((min(max(progress, 0.0), 1.0) * 100.0).rounded())
            return L10n.f("正在下载 v%@（%d%%）…", "Downloading v%@ (%d%%)…", version, pct)
        case .installing(let version):
            return L10n.f("正在安装 v%@ 并重启…", "Installing v%@ and relaunching…", version)
        case .failed(let message):
            return message
        }
    }

    // MARK: - Periodic & Launch Check

    public func scheduleLaunchCheckIfNeeded(delaySeconds: TimeInterval = 3.0) {
        guard autoCheckEnabled else { return }
        Task { @MainActor [weak self] in
            let ns = UInt64(max(delaySeconds, 0) * 1_000_000_000)
            if ns > 0 {
                try? await Task.sleep(nanoseconds: ns)
            }
            guard let self, self.autoCheckEnabled else { return }
            if let canProceed = self.canPresentOrAutoInstall, !canProceed() {
                return
            }
            await self.checkForUpdatesAsync(userInitiated: false)
        }
    }

    private func startPeriodicTimer() {
        stopPeriodicTimer()
        periodicTimer = Timer.scheduledTimer(withTimeInterval: Self.periodicCheckInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.autoCheckEnabled else { return }
                if let canProceed = self.canPresentOrAutoInstall, !canProceed() {
                    return
                }
                await self.checkForUpdatesAsync(userInitiated: false)
            }
        }
    }

    private func stopPeriodicTimer() {
        periodicTimer?.invalidate()
        periodicTimer = nil
    }

    // MARK: - Check For Updates

    public func checkForUpdates(userInitiated: Bool = true, showUpToDateAlert: Bool = false) {
        guard !isBusy else { return }
        activeTask?.cancel()
        activeTask = Task { @MainActor [weak self] in
            await self?.checkForUpdatesAsync(userInitiated: userInitiated, showUpToDateAlert: showUpToDateAlert)
        }
    }

    public func checkForUpdatesAsync(userInitiated: Bool = true, showUpToDateAlert: Bool = false) async {
        guard !isBusy else { return }
        state = .checking
        let currentVersionRaw = currentVersionProvider()
        let currentSemVer = SemanticVersion(currentVersionRaw) ?? SemanticVersion(components: [0, 2, 0])

        do {
            let data = try await releaseDataFetcher(Self.latestReleaseAPIURL)
            guard !Task.isCancelled, userInitiated || autoCheckEnabled else {
                state = latestAvailableRelease.map(State.updateAvailable) ?? .idle
                return
            }
            let releaseInfo = try Self.parseLatestRelease(from: data)
            guard let remoteSemVer = SemanticVersion(releaseInfo.tagName) ?? SemanticVersion(releaseInfo.version) else {
                throw AppUpdaterError.invalidReleaseResponse
            }

            if remoteSemVer > currentSemVer {
                latestAvailableRelease = releaseInfo
                state = .updateAvailable(releaseInfo)

                let allowedToAct = canPresentOrAutoInstall?() ?? true
                if !userInitiated && autoDownloadAndInstall && allowedToAct {
                    await installUpdateAsync(releaseInfo, automatic: true)
                } else if userInitiated || allowedToAct {
                    let shouldInstall: Bool
                    if let alertPresenter {
                        shouldInstall = alertPresenter(releaseInfo)
                    } else {
                        shouldInstall = presentUpdateAlert(for: releaseInfo)
                    }
                    if shouldInstall {
                        await installUpdateAsync(releaseInfo)
                    }
                }
            } else {
                latestAvailableRelease = nil
                state = .upToDate(version: currentSemVer.description)
                if userInitiated && showUpToDateAlert {
                    if let upToDateAlertPresenter {
                        upToDateAlertPresenter(currentSemVer.description)
                    } else {
                        presentUpToDateAlert(version: currentSemVer.description)
                    }
                }
            }
        } catch {
            if userInitiated {
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                state = .failed(L10n.f("检查更新失败：%@", "Update check failed: %@", message))
            } else {
                // Silent background checks should not leave an alarming error banner on transient offline states.
                state = latestAvailableRelease.map(State.updateAvailable) ?? .idle
            }
        }
    }

    // MARK: - Install Update

    public func installUpdate(_ info: ReleaseInfo? = nil) {
        guard !isBusy else { return }
        guard let targetInfo = info ?? availableRelease else { return }
        activeTask?.cancel()
        activeTask = Task { @MainActor [weak self] in
            await self?.installUpdateAsync(targetInfo)
        }
    }

    public func installUpdateAsync(_ info: ReleaseInfo, automatic: Bool = false) async {
        guard !isBusy else { return }
        func mayReplace() -> Bool {
            !Task.isCancelled && (!automatic || (autoCheckEnabled && autoDownloadAndInstall))
                && (canPresentOrAutoInstall?() ?? true)
        }
        guard mayReplace() else {
            state = .updateAvailable(info)
            return
        }
        guard let expectedVersion = SemanticVersion(info.version),
              let installedVersion = SemanticVersion(currentVersionProvider()),
              expectedVersion > installedVersion else {
            state = .failed(AppUpdaterError.invalidReleaseResponse.localizedDescription)
            return
        }
        guard Self.isAllowedDownloadURL(info.downloadURL) else {
            state = .failed(AppUpdaterError.downloadFailed(
                L10n.t("不受信任的更新下载地址", "Untrusted update download URL")
            ).localizedDescription)
            return
        }
        state = .downloading(progress: 0.0, version: info.version)

        let stageRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("kkmic-update.\(UUID().uuidString)", isDirectory: true)

        var externalZipToClean: URL?
        defer {
            if let externalZipToClean {
                try? FileManager.default.removeItem(at: externalZipToClean)
            }
        }

        do {
            try FileManager.default.createDirectory(
                at: stageRoot,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )

            let progressHandler: @Sendable (Double) -> Void = { [weak self] fraction in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if case .downloading = self.state {
                        self.state = .downloading(progress: min(max(fraction, 0.0), 1.0), version: info.version)
                    }
                }
            }

            let zipURL: URL
            if let customDownloader = archiveDownloader {
                zipURL = try await customDownloader(info.downloadURL, progressHandler)
                if zipURL.deletingLastPathComponent().standardizedFileURL != stageRoot.standardizedFileURL {
                    externalZipToClean = zipURL
                }
            } else {
                zipURL = try await Self.downloadArchive(
                    from: info.downloadURL,
                    into: stageRoot,
                    onProgress: progressHandler
                )
            }

            state = .installing(version: info.version)

            let extractDir = stageRoot.appendingPathComponent("extracted", isDirectory: true)
            try FileManager.default.createDirectory(
                at: extractDir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )

            let currentBundleURL = currentBundleURLProvider()
            let verifier = self.bundleVerifier
            let stagedAppURL = try await Task.detached(priority: .userInitiated) {
                try Self.extractZipArchive(zipURL: zipURL, destinationDirectoryURL: extractDir)
                guard let appURL = Self.locateAppBundle(in: extractDir) else {
                    throw AppUpdaterError.appBundleNotFoundInArchive
                }
                try verifier(appURL, currentBundleURL)
                let metadata = NSDictionary(contentsOf: appURL.appendingPathComponent("Contents/Info.plist"))
                guard let actual = metadata?["CFBundleShortVersionString"] as? String,
                      SemanticVersion(actual) == expectedVersion else {
                    throw AppUpdaterError.downloadFailed(
                        L10n.t("安装包版本与所选更新不一致", "The app version does not match the selected update.")
                    )
                }
                Self.stripQuarantineAttribute(at: appURL)
                return appURL
            }.value

            if let externalZip = externalZipToClean {
                try? FileManager.default.removeItem(at: externalZip)
                externalZipToClean = nil
            }

            // Voice input or a note can start while downloading or verifying.
            guard mayReplace() else {
                try? FileManager.default.removeItem(at: stageRoot)
                state = .updateAvailable(info)
                return
            }
            let targetBundleURL = Self.resolveTargetAppBundleURL(from: currentBundleURL)
            try installerLauncher(stagedAppURL, targetBundleURL, stageRoot)
        } catch {
            try? FileManager.default.removeItem(at: stageRoot)
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            state = .failed(message)
        }
    }

    // MARK: - Release JSON Parsing

    nonisolated public static func parseLatestRelease(from data: Data) throws -> ReleaseInfo {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tagNameRaw = json["tag_name"] as? String else {
            throw AppUpdaterError.invalidReleaseResponse
        }
        let tagName = tagNameRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let semVer = SemanticVersion(tagName) else {
            throw AppUpdaterError.invalidReleaseResponse
        }

        let notes = (json["body"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let htmlURLString = (json["html_url"] as? String) ?? releasesPageURL.absoluteString
        let parsedHTMLURL = URL(string: htmlURLString)
        let htmlURL: URL
        if let parsedHTMLURL,
           parsedHTMLURL.scheme?.lowercased() == "https",
           parsedHTMLURL.host?.lowercased() == "github.com" {
            htmlURL = parsedHTMLURL
        } else {
            htmlURL = releasesPageURL
        }

        guard let assets = json["assets"] as? [[String: Any]] else {
            throw AppUpdaterError.noDownloadAssetFound
        }

        struct CandidateAsset {
            let name: String
            let url: URL
        }

        let zipAssets: [CandidateAsset] = assets.compactMap { asset in
            guard let name = asset["name"] as? String,
                  name.lowercased().hasSuffix(".zip"),
                  let urlString = asset["browser_download_url"] as? String,
                  let url = URL(string: urlString),
                  Self.isAllowedDownloadURL(url) else {
                return nil
            }
            return CandidateAsset(name: name, url: url)
        }

        let chosen = zipAssets.first(where: { $0.name.lowercased().hasPrefix("kkmic") }) ?? zipAssets.first
        guard let chosen else {
            throw AppUpdaterError.noDownloadAssetFound
        }

        return ReleaseInfo(
            version: semVer.description,
            tagName: tagName,
            downloadURL: chosen.url,
            assetName: chosen.name,
            notes: notes,
            htmlURL: htmlURL
        )
    }

    // MARK: - Bundle Verification & Replacement Helpers

    nonisolated internal static func validateTeamIdentifier(
        expectedTeamID: String?,
        foundTeamID: String?,
        allowAdHoc: Bool
    ) throws {
        if let expectedTeamID, !expectedTeamID.isEmpty {
            guard foundTeamID == expectedTeamID else {
                throw AppUpdaterError.teamIdentifierMismatch(expected: expectedTeamID, found: foundTeamID)
            }
            return
        }
        if !allowAdHoc {
            guard foundTeamID == expectedTeamIdentifier else {
                throw AppUpdaterError.teamIdentifierMismatch(expected: expectedTeamIdentifier, found: foundTeamID)
            }
        }
    }

    nonisolated internal static func verifyNoEscapingSymlinks(in bundleURL: URL) throws {
        let rootValues = try? bundleURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard rootValues?.isDirectory == true, rootValues?.isSymbolicLink != true else {
            throw AppUpdaterError.codeSignatureVerificationFailed("App bundle root must be a non-symlink directory")
        }

        let canonicalRoot = bundleURL.resolvingSymlinksInPath().standardizedFileURL.path
        let rootPrefix = canonicalRoot.hasSuffix("/") ? canonicalRoot : canonicalRoot + "/"

        guard let enumerator = FileManager.default.enumerator(
            at: bundleURL,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: []
        ) else {
            throw AppUpdaterError.codeSignatureVerificationFailed("Unable to inspect extracted app bundle")
        }

        for case let itemURL as URL in enumerator {
            let values = try? itemURL.resourceValues(forKeys: [.isSymbolicLinkKey])
            if values?.isSymbolicLink == true {
                let resolvedPath = itemURL.resolvingSymlinksInPath().standardizedFileURL.path
                guard resolvedPath == canonicalRoot || resolvedPath.hasPrefix(rootPrefix) else {
                    throw AppUpdaterError.codeSignatureVerificationFailed("App bundle contains symlink escaping bundle root")
                }
            }
        }
    }

    @Sendable
    nonisolated public static func verifyExtractedAppBundle(at extractedAppURL: URL, currentBundleURL: URL) throws {
        try verifyNoEscapingSymlinks(in: extractedAppURL)

        let infoPlistURL = extractedAppURL.appendingPathComponent("Contents/Info.plist")
        let plist = NSDictionary(contentsOf: infoPlistURL) as? [String: Any]
        let bundleID = plist?["CFBundleIdentifier"] as? String
        guard bundleID == expectedBundleIdentifier else {
            throw AppUpdaterError.bundleIdentifierMismatch(found: bundleID)
        }

        let verifyResult = try runProcess(
            executablePath: "/usr/bin/codesign",
            arguments: ["--verify", "--deep", "--strict", extractedAppURL.path]
        )
        guard verifyResult.exitCode == 0 else {
            let detail = verifyResult.stderr.isEmpty ? verifyResult.stdout : verifyResult.stderr
            throw AppUpdaterError.codeSignatureVerificationFailed(
                detail.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }

        let currentTeamID: String? = (currentBundleURL.pathExtension == "app")
            ? readCodeSignTeamIdentifier(for: currentBundleURL)
            : nil
        let newTeamID = readCodeSignTeamIdentifier(for: extractedAppURL)
        #if DEBUG
        let allowAdHoc = (currentTeamID == nil)
        #else
        let allowAdHoc = false
        #endif
        try validateTeamIdentifier(
            expectedTeamID: currentTeamID,
            foundTeamID: newTeamID,
            allowAdHoc: allowAdHoc
        )
    }

    nonisolated public static func readCodeSignTeamIdentifier(for bundleURL: URL) -> String? {
        guard let output = try? runProcess(
            executablePath: "/usr/bin/codesign",
            arguments: ["-dv", "--verbose=2", bundleURL.path]
        ) else {
            return nil
        }
        let combined = output.stderr + "\n" + output.stdout
        for line in combined.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("TeamIdentifier=") {
                let value = String(line.dropFirst("TeamIdentifier=".count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty && value != "not set" {
                    return value
                }
                return nil
            }
        }
        return nil
    }

    nonisolated internal static func extractZipArchive(zipURL: URL, destinationDirectoryURL: URL) throws {
        let result = try runProcess(
            executablePath: "/usr/bin/ditto",
            arguments: ["-x", "-k", zipURL.path, destinationDirectoryURL.path]
        )
        guard result.exitCode == 0 else {
            throw AppUpdaterError.extractionFailed(
                result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
    }

    nonisolated private static func isValidLocatedAppBundle(_ candidate: URL) -> Bool {
        guard candidate.lastPathComponent == "kkMic.app" else { return false }
        let values = try? candidate.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values?.isDirectory == true, values?.isSymbolicLink != true else { return false }
        let infoPlistURL = candidate.appendingPathComponent("Contents/Info.plist")
        let plistValues = try? infoPlistURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        return plistValues?.isRegularFile == true && plistValues?.isSymbolicLink != true
    }

    nonisolated internal static func locateAppBundle(in directoryURL: URL) -> URL? {
        let direct = directoryURL.appendingPathComponent("kkMic.app", isDirectory: true)
        if isValidLocatedAppBundle(direct) {
            return direct
        }

        guard let topEntries = try? FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        for entry in topEntries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values?.isDirectory == true, values?.isSymbolicLink != true else { continue }
            let nested = entry.appendingPathComponent("kkMic.app", isDirectory: true)
            if isValidLocatedAppBundle(nested) {
                return nested
            }
        }
        return nil
    }

    nonisolated internal static func stripQuarantineAttribute(at appURL: URL) {
        _ = try? runProcess(
            executablePath: "/usr/bin/xattr",
            arguments: ["-dr", "com.apple.quarantine", appURL.path]
        )
    }

    nonisolated internal static func resolveTargetAppBundleURL(from currentBundleURL: URL) -> URL {
        if currentBundleURL.pathExtension == "app" {
            return currentBundleURL
        }
        return URL(fileURLWithPath: "/Applications/kkMic.app", isDirectory: true)
    }

    nonisolated internal static func makeRelaunchScript(
        currentPID: Int32,
        stagedAppPath: String,
        targetAppPath: String,
        stagingRootPath: String
    ) -> String {
        let staged = DriverInstaller.shellSingleQuoted(stagedAppPath)
        let target = DriverInstaller.shellSingleQuoted(targetAppPath)
        let targetDir = DriverInstaller.shellSingleQuoted((targetAppPath as NSString).deletingLastPathComponent)
        let stageRoot = DriverInstaller.shellSingleQuoted(stagingRootPath)
        let backupApp = DriverInstaller.shellSingleQuoted((stagingRootPath as NSString).appendingPathComponent("previous-kkMic.app"))
        let ownerSpec = "\(getuid()):\(getgid())"

        let adminCommand = "/usr/bin/codesign --verify --deep --strict \(staged) && (if [ -e \(target) ]; then /bin/mv \(target) \(backupApp) && { /usr/bin/ditto \(staged) \(target) && /usr/bin/codesign --verify --deep --strict \(target) && /usr/sbin/chown -R \(ownerSpec) \(target) || { /bin/rm -rf \(target); /bin/mv \(backupApp) \(target); exit 1; }; }; else /usr/bin/ditto \(staged) \(target) && /usr/bin/codesign --verify --deep --strict \(target) && /usr/sbin/chown -R \(ownerSpec) \(target); fi) && (/usr/bin/xattr -dr com.apple.quarantine \(target) || true) && /bin/rm -rf \(backupApp)"
        let escapedAdminCommand = DriverInstaller.appleScriptStringEscaped(adminCommand)

        return """
        #!/bin/zsh
        set -euo pipefail
        pid=\(currentPID)
        for _ in {1..60}; do
          if ! kill -0 "$pid" 2>/dev/null; then
            break
          fi
          /bin/sleep 0.25
        done
        if kill -0 "$pid" 2>/dev/null; then
          exit 1
        fi
        /usr/bin/codesign --verify --deep --strict \(staged)
        replaced=0
        if [ -w \(targetDir) ]; then
          moved_backup=0
          if [ ! -e \(target) ]; then
            moved_backup=1
          elif /bin/mv \(target) \(backupApp) 2>/dev/null; then
            moved_backup=1
          fi
          if [ "$moved_backup" -eq 1 ]; then
            if /usr/bin/ditto \(staged) \(target) 2>/dev/null && /usr/bin/codesign --verify --deep --strict \(target); then
              /usr/bin/xattr -dr com.apple.quarantine \(target) 2>/dev/null || true
              /bin/rm -rf \(backupApp) 2>/dev/null || true
              replaced=1
            else
              /bin/rm -rf \(target) 2>/dev/null || exit 1
              if [ -e \(backupApp) ]; then
                /bin/mv \(backupApp) \(target) 2>/dev/null || exit 1
              fi
            fi
          fi
        fi
        if [ "$replaced" -ne 1 ]; then
          /usr/bin/osascript <<'APPLESCRIPT'
        do shell script "\(escapedAdminCommand)" with administrator privileges
        APPLESCRIPT
        fi
        /bin/rm -rf \(stageRoot) 2>/dev/null || true
        /usr/bin/open \(target)
        """
    }

    @Sendable
    nonisolated public static func defaultLaunchReplacementAndTerminate(
        stagedAppURL: URL,
        targetAppURL: URL,
        stageRootURL: URL
    ) throws {
        let scriptURL = stageRootURL.appendingPathComponent("relaunch-update.sh")
        let scriptContent = makeRelaunchScript(
            currentPID: ProcessInfo.processInfo.processIdentifier,
            stagedAppPath: stagedAppURL.path,
            targetAppPath: targetAppURL.path,
            stagingRootPath: stageRootURL.path
        )
        try Data(scriptContent.utf8).write(to: scriptURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/nohup")
        process.arguments = ["/bin/zsh", scriptURL.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw AppUpdaterError.relaunchScriptFailed(error.localizedDescription)
        }

        DispatchQueue.main.async {
            NSApplication.shared.terminate(nil)
        }
    }

    // MARK: - Default Network & Version Providers

    @Sendable
    nonisolated public static func defaultCurrentVersion() -> String {
        if let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
           !short.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return short.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        #if DEBUG
        let plistURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Native/Info.plist")
        if let dict = NSDictionary(contentsOf: plistURL) as? [String: Any],
           let short = dict["CFBundleShortVersionString"] as? String {
            return short.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        #endif
        return "1.2.1"
    }

    @Sendable
    nonisolated public static func defaultFetchReleaseData(from url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("kkMic", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw AppUpdaterError.invalidReleaseResponse
        }
        return data
    }

    private final class ArchiveDownloadDelegate: NSObject, URLSessionDownloadDelegate, URLSessionTaskDelegate, @unchecked Sendable {
        private let destinationURL: URL
        private let onProgress: @Sendable (Double) -> Void
        private let lock = NSLock()
        private var continuation: CheckedContinuation<URL, Error>?
        private var downloadedURL: URL?
        private var finishError: Error?

        init(destinationURL: URL, onProgress: @escaping @Sendable (Double) -> Void) {
            self.destinationURL = destinationURL
            self.onProgress = onProgress
        }

        func setContinuation(_ cont: CheckedContinuation<URL, Error>) {
            lock.lock()
            continuation = cont
            lock.unlock()
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            if let redirectURL = request.url, AppUpdater.isAllowedDownloadURL(redirectURL) {
                completionHandler(request)
            } else {
                lock.lock()
                if finishError == nil {
                    finishError = AppUpdaterError.downloadFailed(
                        L10n.t("更新重定向地址不受信任", "Untrusted update redirect URL")
                    )
                }
                lock.unlock()
                completionHandler(nil)
            }
        }

        func urlSession(
            _ session: URLSession,
            downloadTask: URLSessionDownloadTask,
            didWriteData bytesWritten: Int64,
            totalBytesWritten: Int64,
            totalBytesExpectedToWrite: Int64
        ) {
            if totalBytesExpectedToWrite > 0 {
                onProgress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
            }
        }

        func urlSession(
            _ session: URLSession,
            downloadTask: URLSessionDownloadTask,
            didFinishDownloadingTo location: URL
        ) {
            guard let http = downloadTask.response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode) else {
                lock.lock()
                finishError = AppUpdaterError.downloadFailed(L10n.t("HTTP 状态异常", "Unexpected HTTP status"))
                lock.unlock()
                return
            }
            do {
                if FileManager.default.fileExists(atPath: destinationURL.path) {
                    try FileManager.default.removeItem(at: destinationURL)
                }
                try FileManager.default.moveItem(at: location, to: destinationURL)
                lock.lock()
                downloadedURL = destinationURL
                lock.unlock()
            } catch {
                try? FileManager.default.removeItem(at: destinationURL)
                lock.lock()
                finishError = AppUpdaterError.downloadFailed(error.localizedDescription)
                lock.unlock()
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            session.finishTasksAndInvalidate()
            lock.lock()
            let cont = continuation
            continuation = nil
            let resultURL = downloadedURL
            let recordedError = finishError
            lock.unlock()

            if let error {
                try? FileManager.default.removeItem(at: destinationURL)
                cont?.resume(throwing: recordedError ?? AppUpdaterError.downloadFailed(error.localizedDescription))
            } else if let recordedError {
                try? FileManager.default.removeItem(at: destinationURL)
                cont?.resume(throwing: recordedError)
            } else if let resultURL {
                onProgress(1.0)
                cont?.resume(returning: resultURL)
            } else {
                try? FileManager.default.removeItem(at: destinationURL)
                cont?.resume(throwing: AppUpdaterError.downloadFailed(L10n.t("下载未完成", "Download incomplete")))
            }
        }
    }

    nonisolated internal static func downloadArchive(
        from url: URL,
        into directoryURL: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        guard isAllowedDownloadURL(url) else {
            throw AppUpdaterError.downloadFailed(L10n.t("不受信任的更新下载地址", "Untrusted update download URL"))
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        request.setValue("kkMic", forHTTPHeaderField: "User-Agent")

        let destURL = directoryURL.appendingPathComponent("kkMic-download-\(UUID().uuidString).zip")
        let delegate = ArchiveDownloadDelegate(destinationURL: destURL, onProgress: onProgress)
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        let task = session.downloadTask(with: request)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                delegate.setContinuation(continuation)
                task.resume()
            }
        } onCancel: {
            task.cancel()
            session.invalidateAndCancel()
        }
    }

    @Sendable
    nonisolated public static func defaultDownloadArchive(
        from url: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return try await downloadArchive(from: url, into: tempDir, onProgress: onProgress)
    }

    // MARK: - Alerts

    @discardableResult
    public func presentUpdateAlert(for info: ReleaseInfo) -> Bool {
        guard !isPresentingAlert else { return false }
        isPresentingAlert = true
        defer { isPresentingAlert = false }

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.f("发现新版本 kkMic v%@", "Update Available: kkMic v%@", info.version)
        let trimmedNotes = info.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let notesPreview: String
        if trimmedNotes.isEmpty {
            notesPreview = L10n.t("包含功能改进与问题修复。", "Includes improvements and bug fixes.")
        } else if trimmedNotes.count > 360 {
            notesPreview = String(trimmedNotes.prefix(360)) + "…"
        } else {
            notesPreview = trimmedNotes
        }
        alert.informativeText = L10n.f(
            "当前版本：v%@\n最新版本：v%@\n\n%@",
            "Current version: v%@\nLatest version: v%@\n\n%@",
            currentVersionString,
            info.version,
            notesPreview
        )
        alert.addButton(withTitle: L10n.t("一键更新", "Update Now"))
        alert.addButton(withTitle: L10n.t("稍后", "Later"))
        alert.window.appearance = AppModel.currentWindowAppearance
        NSApplication.shared.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    public func presentUpToDateAlert(version: String) {
        guard !isPresentingAlert else { return }
        isPresentingAlert = true
        defer { isPresentingAlert = false }

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.t("当前已是最新版本", "You're Up to Date")
        alert.informativeText = L10n.f(
            "kkMic v%@ 已是最新发布的版本。",
            "kkMic v%@ is the latest available version.",
            version
        )
        alert.addButton(withTitle: L10n.t("好", "OK"))
        alert.window.appearance = AppModel.currentWindowAppearance
        NSApplication.shared.activate(ignoringOtherApps: true)
        _ = alert.runModal()
    }

    // MARK: - Subprocess Helper

    private struct ProcessOutput {
        let exitCode: Int32
        let stdout: String
        let stderr: String
    }

    private final class PipeDataBox: @unchecked Sendable {
        var data = Data()
    }

    nonisolated private static func runProcess(executablePath: String, arguments: [String]) throws -> ProcessOutput {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        try process.run()

        let outBox = PipeDataBox()
        let errBox = PipeDataBox()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            outBox.data = outPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            errBox.data = errPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        process.waitUntilExit()
        group.wait()
        try? outPipe.fileHandleForReading.close()
        try? errPipe.fileHandleForReading.close()

        return ProcessOutput(
            exitCode: process.terminationStatus,
            stdout: String(data: outBox.data, encoding: .utf8) ?? "",
            stderr: String(data: errBox.data, encoding: .utf8) ?? ""
        )
    }
}
