import Foundation
import XCTest
@testable import kkMic

@MainActor
final class AppUpdaterTests: XCTestCase {
    private var tempRoot: URL!
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("kkmic-app-updater-tests.\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        suiteName = "local.kkmic.updatertests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDownWithError() throws {
        if let suiteName {
            defaults?.removePersistentDomain(forName: suiteName)
        }
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    func testSemanticVersionParsingAndComparison() {
        XCTAssertEqual(SemanticVersion("v0.1.0"), SemanticVersion(components: [0, 1, 0]))
        XCTAssertEqual(SemanticVersion("V0.1"), SemanticVersion("0.1.0"))
        XCTAssertEqual(SemanticVersion("0.1.0+build42"), SemanticVersion("0.1.0"))

        XCTAssertLessThan(SemanticVersion("0.1.0")!, SemanticVersion("0.1.1")!)
        XCTAssertLessThan(SemanticVersion("0.1.9")!, SemanticVersion("0.2.0")!)
        XCTAssertLessThan(SemanticVersion("0.9.99")!, SemanticVersion("1.0.0")!)
        XCTAssertLessThan(SemanticVersion("0.1.0-beta.1")!, SemanticVersion("0.1.0")!)
        XCTAssertLessThan(SemanticVersion("0.1.0-beta.1")!, SemanticVersion("0.1.0-beta.2")!)

        XCTAssertNil(SemanticVersion(""))
        XCTAssertNil(SemanticVersion("v"))
        XCTAssertNil(SemanticVersion("0.1.a"))
        XCTAssertNil(SemanticVersion("1..0"))
        XCTAssertNil(SemanticVersion("0.1.0-"))
    }

    func testParseLatestReleasePrioritizeskkMicZipAsset() throws {
        let json = """
        {
          "tag_name": "v0.2.0",
          "html_url": "https://github.com/intelKANG/kkMic/releases/tag/v0.2.0",
          "body": "新增自动更新与蓝牙配对提示",
          "assets": [
            {
              "name": "debug-symbols.zip",
              "browser_download_url": "https://github.com/intelKANG/kkMic/releases/download/v0.2.0/debug-symbols.zip"
            },
            {
              "name": "kkMic-0.2.0.zip",
              "browser_download_url": "https://github.com/intelKANG/kkMic/releases/download/v0.2.0/kkMic-0.2.0.zip"
            }
          ]
        }
        """.data(using: .utf8)!

        let info = try AppUpdater.parseLatestRelease(from: json)
        XCTAssertEqual(info.version, "0.2.0")
        XCTAssertEqual(info.tagName, "v0.2.0")
        XCTAssertEqual(info.assetName, "kkMic-0.2.0.zip")
        XCTAssertEqual(info.downloadURL.absoluteString, "https://github.com/intelKANG/kkMic/releases/download/v0.2.0/kkMic-0.2.0.zip")
        XCTAssertEqual(info.notes, "新增自动更新与蓝牙配对提示")
        XCTAssertEqual(info.htmlURL.absoluteString, "https://github.com/intelKANG/kkMic/releases/tag/v0.2.0")
    }

    func testParseLatestReleaseThrowsWhenNoZipAssetPresent() {
        let json = """
        {
          "tag_name": "v0.2.0",
          "html_url": "https://github.com/intelKANG/kkMic/releases/tag/v0.2.0",
          "body": "No zip",
          "assets": [
            {
              "name": "README.md",
              "browser_download_url": "https://example.com/README.md"
            }
          ]
        }
        """.data(using: .utf8)!

        XCTAssertThrowsError(try AppUpdater.parseLatestRelease(from: json)) { error in
            XCTAssertEqual(error as? AppUpdaterError, .noDownloadAssetFound)
        }
    }

    func testUserDefaultsPersistenceAndCheckForUpdatesLifecycle() async {
        let releaseJSON = """
        {
          "tag_name": "v0.1.1",
          "html_url": "https://github.com/intelKANG/kkMic/releases/tag/v0.1.1",
          "body": "修复问题并支持一键更新",
          "assets": [
            {
              "name": "kkMic-0.1.1.zip",
              "browser_download_url": "https://github.com/intelKANG/kkMic/releases/download/v0.1.1/kkMic-0.1.1.zip"
            }
          ]
        }
        """.data(using: .utf8)!

        var promptedRelease: ReleaseInfo?
        let updater = AppUpdater(
            userDefaults: defaults,
            currentVersionProvider: { "0.1.0" },
            releaseDataFetcher: { _ in releaseJSON },
            alertPresenter: { info in
                promptedRelease = info
                return false // User clicks "稍后"
            },
            enablePeriodicTimer: false
        )

        // Defaults: autoCheckUpdates = true, autoInstallUpdates = false
        XCTAssertTrue(updater.autoCheckEnabled)
        XCTAssertFalse(updater.autoDownloadAndInstall)

        updater.autoCheckEnabled = false
        updater.autoDownloadAndInstall = true
        XCTAssertFalse(defaults.bool(forKey: AppUpdater.autoCheckKey))
        XCTAssertTrue(defaults.bool(forKey: AppUpdater.autoInstallKey))

        updater.autoDownloadAndInstall = false
        await updater.checkForUpdatesAsync(userInitiated: true)

        XCTAssertEqual(promptedRelease?.version, "0.1.1")
        XCTAssertTrue(updater.hasUpdateAvailable)
        XCTAssertEqual(updater.availableRelease?.version, "0.1.1")
        if case .updateAvailable(let info) = updater.state {
            XCTAssertEqual(info.version, "0.1.1")
        } else {
            XCTFail("Expected .updateAvailable state, got \(updater.state)")
        }

        // When current version matches remote version -> .upToDate
        let upToDateUpdater = AppUpdater(
            userDefaults: defaults,
            currentVersionProvider: { "0.1.1" },
            releaseDataFetcher: { _ in releaseJSON },
            alertPresenter: { _ in
                XCTFail("Should not prompt when already up to date")
                return false
            },
            enablePeriodicTimer: false
        )
        await upToDateUpdater.checkForUpdatesAsync(userInitiated: true)
        XCTAssertEqual(upToDateUpdater.state, .upToDate(version: "0.1.1"))
        XCTAssertFalse(upToDateUpdater.hasUpdateAvailable)
    }

    func testDisableBackgroundCheckWhileRequestIsPending() async {
        let json = Data(#"{"tag_name":"v2.0.0","assets":[{"name":"kkMic.zip","browser_download_url":"https://github.com/intelKANG/kkMic/kkMic.zip"}]}"#.utf8)
        let updater = AppUpdater(userDefaults: defaults, currentVersionProvider: { "1.0.0" },
            releaseDataFetcher: { _ in
                try await Task.sleep(nanoseconds: 20_000_000)
                return json
            }, alertPresenter: { _ in XCTFail("Disabled background check prompted"); return false },
            enablePeriodicTimer: false)
        let task = Task { await updater.checkForUpdatesAsync(userInitiated: false) }
        await Task.yield()
        updater.autoCheckEnabled = false
        await task.value
        XCTAssertFalse(updater.isBusy)
        XCTAssertNil(updater.availableRelease)
    }

    func testReplacementPreservesBackupIfCopyAndRestoreFail() throws {
        let target = tempRoot.appendingPathComponent("original.app")
        let stage = tempRoot.appendingPathComponent("staging")
        let source = stage.appendingPathComponent("update.app")
        let backup = stage.appendingPathComponent("previous-kkMic.app")
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
        try Data("original".utf8).write(to: target)
        try Data("updated".utf8).write(to: source)
        let quote = DriverInstaller.shellSingleQuoted
        let script = AppUpdater.makeRelaunchScript(currentPID: 2147483647, stagedAppPath: source.path,
                                                   targetAppPath: target.path, stagingRootPath: stage.path)
        let admin = try XCTUnwrap(script.range(of: "/usr/bin/osascript"))
        // Only run the unprivileged part with disposable files and simulated failures.
        let simulated = script[..<admin.lowerBound]
            .replacingOccurrences(of: "/usr/bin/codesign --verify --deep --strict", with: "true")
            .replacingOccurrences(of: "/usr/bin/ditto", with: "false")
            .replacingOccurrences(of: "/bin/mv " + quote(backup.path), with: "false " + quote(backup.path))
            + "exit 90\nfi\n"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-c", simulated]
        try p.run()
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 1, "A failed rollback must not retry with admin rights")
        XCTAssertEqual(try Data(contentsOf: backup), Data("original".utf8))
    }

    func testRelaunchAbortsIfAppStillRunning() throws {
        let marker = tempRoot.appendingPathComponent("replaced")
        let script = AppUpdater.makeRelaunchScript(currentPID: ProcessInfo.processInfo.processIdentifier,
            stagedAppPath: "test", targetAppPath: "test", stagingRootPath: "test")
        let verify = try XCTUnwrap(script.range(of: "/usr/bin/codesign"))
        let waitOnly = script[..<verify.lowerBound].replacingOccurrences(of: "/bin/sleep 0.25", with: "true")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-c", waitOnly + "touch " + DriverInstaller.shellSingleQuoted(marker.path)]
        try p.run()
        p.waitUntilExit()
        XCTAssertNotEqual(p.terminationStatus, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    }

    func testInstallUpdateExtractsVerifiesBundleAndLaunchesReplacement() async throws {
        // Create a valid signed dummy kkMic.app inside a zip archive
        let buildArea = tempRoot.appendingPathComponent("build-area", isDirectory: true)
        let dummyApp = buildArea.appendingPathComponent("kkMic.app", isDirectory: true)
        let macOSDir = dummyApp.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOSDir, withIntermediateDirectories: true)

        let execURL = macOSDir.appendingPathComponent("kkMic")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: execURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: execURL.path)

        let infoPlist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
        <key>CFBundleExecutable</key><string>kkMic</string>
        <key>CFBundleIdentifier</key><string>local.kkvoice.app</string>
        <key>CFBundleName</key><string>kkMic</string>
        <key>CFBundlePackageType</key><string>APPL</string>
        <key>CFBundleShortVersionString</key><string>0.2.0</string>
        <key>CFBundleVersion</key><string>2</string>
        </dict></plist>
        """
        try Data(infoPlist.utf8).write(to: dummyApp.appendingPathComponent("Contents/Info.plist"))

        // Sign dummyApp ad-hoc so codesign --verify --deep --strict passes
        let signProc = Process()
        signProc.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        signProc.arguments = ["--force", "--deep", "--sign", "-", "--timestamp=none", dummyApp.path]
        try signProc.run()
        signProc.waitUntilExit()
        XCTAssertEqual(signProc.terminationStatus, 0)

        let zipURL = tempRoot.appendingPathComponent("kkMic-0.2.0.zip")
        let dittoProc = Process()
        dittoProc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        dittoProc.arguments = ["-c", "-k", "--keepParent", dummyApp.path, zipURL.path]
        try dittoProc.run()
        dittoProc.waitUntilExit()
        XCTAssertEqual(dittoProc.terminationStatus, 0)

        let currentAppURL = tempRoot.appendingPathComponent("Current/kkMic.app", isDirectory: true)
        final class LaunchCapture: @unchecked Sendable {
            var launchedTargetPath: String?
            var verifiedStagedAppExists = false
        }
        let capture = LaunchCapture()

        let rootForDownload = tempRoot!
        let updater = AppUpdater(
            userDefaults: defaults,
            currentVersionProvider: { "0.1.0" },
            currentBundleURLProvider: { currentAppURL },
            releaseDataFetcher: { _ in Data() },
            archiveDownloader: { _, onProgress in
                onProgress(0.5)
                onProgress(1.0)
                let copyURL = rootForDownload.appendingPathComponent("downloaded-\(UUID().uuidString).zip")
                try FileManager.default.copyItem(at: zipURL, to: copyURL)
                return copyURL
            },
            bundleVerifier: AppUpdater.verifyExtractedAppBundle,
            installerLauncher: { stagedApp, targetApp, stageRoot in
                capture.verifiedStagedAppExists = FileManager.default.fileExists(
                    atPath: stagedApp.appendingPathComponent("Contents/MacOS/kkMic").path
                )
                capture.launchedTargetPath = targetApp.path
                let script = AppUpdater.makeRelaunchScript(
                    currentPID: 99999,
                    stagedAppPath: stagedApp.path,
                    targetAppPath: targetApp.path,
                    stagingRootPath: stageRoot.path
                )
                XCTAssertTrue(script.contains("/usr/bin/ditto"))
                XCTAssertTrue(script.contains("/usr/bin/open"))
                XCTAssertTrue(script.contains("previous-kkMic.app"))
                XCTAssertTrue(script.contains("/usr/sbin/chown -R"))
                try? FileManager.default.removeItem(at: stageRoot)
            },
            enablePeriodicTimer: false
        )

        let releaseInfo = ReleaseInfo(
            version: "0.2.0",
            tagName: "v0.2.0",
            downloadURL: URL(string: "https://github.com/intelKANG/kkMic/releases/download/v0.2.0/kkMic-0.2.0.zip")!,
            assetName: "kkMic-0.2.0.zip",
            notes: "Update notes",
            htmlURL: AppUpdater.releasesPageURL
        )

        let wrongVersion = ReleaseInfo(version: "0.3.0", tagName: "v0.3.0", downloadURL: releaseInfo.downloadURL,
                                       assetName: releaseInfo.assetName, notes: "", htmlURL: releaseInfo.htmlURL)
        await updater.installUpdateAsync(wrongVersion)
        XCTAssertFalse(capture.verifiedStagedAppExists)
        guard case .failed = updater.state else { return XCTFail("Wrong version allowed") }
        // Starting a recording during download must prevent the relaunch.
        var readyChecks = 0
        updater.canPresentOrAutoInstall = {
            readyChecks += 1
            return readyChecks == 1
        }
        await updater.installUpdateAsync(releaseInfo)
        XCTAssertEqual(updater.availableRelease, releaseInfo)
        XCTAssertFalse(capture.verifiedStagedAppExists)
        updater.canPresentOrAutoInstall = { true }
        await updater.installUpdateAsync(releaseInfo)
        XCTAssertTrue(capture.verifiedStagedAppExists)
        XCTAssertEqual(capture.launchedTargetPath, currentAppURL.path)
        XCTAssertEqual(updater.state, .installing(version: "0.2.0"))
    }

    func testVerifyExtractedAppBundleRejectsWrongBundleIdentifier() throws {
        let wrongApp = tempRoot.appendingPathComponent("Wrong.app", isDirectory: true)
        try FileManager.default.createDirectory(
            at: wrongApp.appendingPathComponent("Contents"),
            withIntermediateDirectories: true
        )
        let wrongPlist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict>
        <key>CFBundleIdentifier</key><string>com.malicious.other</string>
        </dict></plist>
        """
        try Data(wrongPlist.utf8).write(to: wrongApp.appendingPathComponent("Contents/Info.plist"))

        XCTAssertEqual(AppUpdater.expectedBundleIdentifier, "local.kkvoice.app")
        XCTAssertThrowsError(
            try AppUpdater.verifyExtractedAppBundle(
                at: wrongApp,
                currentBundleURL: URL(fileURLWithPath: "/Applications/kkMic.app")
            )
        ) { error in
            XCTAssertEqual(error as? AppUpdaterError, .bundleIdentifierMismatch(found: "com.malicious.other"))
        }
    }

    func testParseLatestReleaseEnforcesHTTPSAndGitHubHostAllowlist() throws {
        let disallowedURLs = [
            "http://github.com/intelKANG/kkMic/releases/download/v0.2.0/kkMic.zip",
            "https://evil.example.com/kkMic.zip",
            "https://github.com.evil.com/kkMic.zip",
            "file:///tmp/kkMic.zip"
        ]
        for badURL in disallowedURLs {
            let json = """
            {
              "tag_name": "v0.2.0",
              "html_url": "https://evil.example.com/release",
              "body": "Notes",
              "assets": [
                { "name": "kkMic-0.2.0.zip", "browser_download_url": "\(badURL)" }
              ]
            }
            """.data(using: .utf8)!
            XCTAssertThrowsError(try AppUpdater.parseLatestRelease(from: json), "Expected rejection for \(badURL)") { error in
                XCTAssertEqual(error as? AppUpdaterError, .noDownloadAssetFound)
            }
        }

        let allowedURLs = [
            "https://github.com/intelKANG/kkMic/releases/download/v0.2.0/kkMic.zip",
            "https://objects.githubusercontent.com/github-production-release-asset/kkMic.zip",
            "https://release-assets.githubusercontent.com/kkMic.zip"
        ]
        for goodURL in allowedURLs {
            let json = """
            {
              "tag_name": "v0.2.0",
              "html_url": "https://github.com/intelKANG/kkMic/releases/tag/v0.2.0",
              "body": "Notes",
              "assets": [
                { "name": "kkMic-0.2.0.zip", "browser_download_url": "\(goodURL)" }
              ]
            }
            """.data(using: .utf8)!
            let info = try AppUpdater.parseLatestRelease(from: json)
            XCTAssertEqual(info.downloadURL.absoluteString, goodURL)
        }
    }

    func testRelaunchScriptEscapingAndBackupBeforeDittoRollback() throws {
        let evilTarget = "/Applications/Bob's $(touch /tmp/pwn) `id` \"kkMic\".app"
        let staged = "/tmp/stage/kkMic.app"
        let stageRoot = "/tmp/stage"

        let script = AppUpdater.makeRelaunchScript(
            currentPID: 12345,
            stagedAppPath: staged,
            targetAppPath: evilTarget,
            stagingRootPath: stageRoot
        )

        // Must use single-quoted heredoc so zsh never expands $() or backticks
        XCTAssertTrue(script.contains("/usr/bin/osascript <<'APPLESCRIPT'"))
        XCTAssertFalse(script.contains("osascript -e \""))

        // Must verify codesign on staged app before replacing target
        XCTAssertTrue(script.contains("/usr/bin/codesign --verify --deep --strict"))

        // Must move target -> backup BEFORE ditto (never rm -rf target before backup)
        XCTAssertFalse(script.contains("|| /bin/rm -rf"))
        let mvRange = try XCTUnwrap(script.range(of: "/bin/mv "))
        let dittoRange = try XCTUnwrap(script.range(of: "/usr/bin/ditto "))
        XCTAssertLessThan(mvRange.lowerBound, dittoRange.lowerBound)

        // AppleScript escaper strips CR/LF/NUL and escapes quotes & backslashes
        let escaped = DriverInstaller.appleScriptStringEscaped("a\"b\\c\nd\re\0f")
        XCTAssertEqual(escaped, "a\\\"b\\\\cdef")
        XCTAssertFalse(escaped.contains("\n"))
        XCTAssertFalse(escaped.contains("\r"))
        XCTAssertFalse(escaped.contains("\0"))

        // Verify zsh syntax validity of the generated script with dangerous characters
        let scriptFile = tempRoot.appendingPathComponent("syntax-check.sh")
        try Data(script.utf8).write(to: scriptFile)
        let syntaxProc = Process()
        syntaxProc.executableURL = URL(fileURLWithPath: "/bin/zsh")
        syntaxProc.arguments = ["-n", scriptFile.path]
        try syntaxProc.run()
        syntaxProc.waitUntilExit()
        XCTAssertEqual(syntaxProc.terminationStatus, 0, "Generated relaunch script must have valid zsh syntax")
    }

    func testTeamIdentifierValidationAndEscapingSymlinkRejection() throws {
        // Release mode (allowAdHoc == false) rejects ad-hoc replacement
        XCTAssertThrowsError(
            try AppUpdater.validateTeamIdentifier(expectedTeamID: nil, foundTeamID: nil, allowAdHoc: false)
        ) { error in
            XCTAssertEqual(
                error as? AppUpdaterError,
                .teamIdentifierMismatch(expected: AppUpdater.expectedTeamIdentifier, found: nil)
            )
        }

        // Signed current app rejects ad-hoc replacement even if allowAdHoc were true
        XCTAssertThrowsError(
            try AppUpdater.validateTeamIdentifier(expectedTeamID: "AR7E4MUM8B", foundTeamID: nil, allowAdHoc: true)
        ) { error in
            XCTAssertEqual(error as? AppUpdaterError, .teamIdentifierMismatch(expected: "AR7E4MUM8B", found: nil))
        }

        // Mismatched TeamID is rejected
        XCTAssertThrowsError(
            try AppUpdater.validateTeamIdentifier(expectedTeamID: "AR7E4MUM8B", foundTeamID: "OTHER12345", allowAdHoc: false)
        ) { error in
            XCTAssertEqual(error as? AppUpdaterError, .teamIdentifierMismatch(expected: "AR7E4MUM8B", found: "OTHER12345"))
        }

        // Matching TeamID succeeds
        XCTAssertNoThrow(
            try AppUpdater.validateTeamIdentifier(expectedTeamID: "AR7E4MUM8B", foundTeamID: "AR7E4MUM8B", allowAdHoc: false)
        )

        // Escaping symlink inside bundle is rejected
        let evilApp = tempRoot.appendingPathComponent("kkMic.app", isDirectory: true)
        try FileManager.default.createDirectory(
            at: evilApp.appendingPathComponent("Contents/Resources"),
            withIntermediateDirectories: true
        )
        let escapingLink = evilApp.appendingPathComponent("Contents/Resources/escape")
        try FileManager.default.createSymbolicLink(atPath: escapingLink.path, withDestinationPath: "/etc/hosts")
        XCTAssertThrowsError(try AppUpdater.verifyNoEscapingSymlinks(in: evilApp))

        // locateAppBundle rejects symlink kkMic.app
        let extractDir = tempRoot.appendingPathComponent("symlink-extract", isDirectory: true)
        try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            atPath: extractDir.appendingPathComponent("kkMic.app").path,
            withDestinationPath: evilApp.path
        )
        XCTAssertNil(AppUpdater.locateAppBundle(in: extractDir))
    }
}
