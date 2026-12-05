import Foundation
import RemoteAudio
import VoiceSessions
import XCTest
@testable import kkMic

@MainActor
final class LocalizationTests: XCTestCase {
    private var savedLanguageRaw: String?
    private var savedSnapTagRaw: String?

    override func setUp() {
        super.setUp()
        savedLanguageRaw = UserDefaults.standard.string(forKey: L10n.userDefaultsKey)
        savedSnapTagRaw = UserDefaults.standard.string(forKey: "snapNoteTagName")
        L10n.overrideLanguageForTesting = nil
    }

    override func tearDown() {
        L10n.overrideLanguageForTesting = nil
        if let savedLanguageRaw {
            UserDefaults.standard.set(savedLanguageRaw, forKey: L10n.userDefaultsKey)
        } else {
            UserDefaults.standard.removeObject(forKey: L10n.userDefaultsKey)
        }
        if let savedSnapTagRaw {
            UserDefaults.standard.set(savedSnapTagRaw, forKey: "snapNoteTagName")
        } else {
            UserDefaults.standard.removeObject(forKey: "snapNoteTagName")
        }
        super.tearDown()
    }

    private func containsChineseOrFullwidthPunctuation(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v)
                || (0x3400...0x4DBF).contains(v)
                || (0xF900...0xFAFF).contains(v)
                || (0x3000...0x303F).contains(v)
                || (0xFF00...0xFFEF).contains(v) {
                return true
            }
        }
        return false
    }

    private func assertCleanEnglish(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Expected non-empty English string", file: file, line: line)
        XCTAssertFalse(
            containsChineseOrFullwidthPunctuation(text),
            "Unexpected Chinese character or fullwidth punctuation in English mode: \(text)",
            file: file,
            line: line
        )
    }

    func testAppLanguageResolutionAndHelpers() {
        XCTAssertTrue(AppLanguage.en.resolvedIsEnglish)
        XCTAssertFalse(AppLanguage.zhHans.resolvedIsEnglish)

        L10n.overrideLanguageForTesting = .en
        XCTAssertTrue(L10n.isEnglish)
        XCTAssertEqual(AppLanguage.system.menuTitle, "System")
        XCTAssertEqual(AppLanguage.zhHans.menuTitle, "简体中文")
        XCTAssertEqual(AppLanguage.en.menuTitle, "English")
        XCTAssertEqual(L10n.t("中文", "English"), "English")
        XCTAssertEqual(L10n.f("版本 %@", "Version %@", "1.1.3"), "Version 1.1.3")

        L10n.overrideLanguageForTesting = .zhHans
        XCTAssertFalse(L10n.isEnglish)
        XCTAssertEqual(AppLanguage.system.menuTitle, "跟随系统")
        XCTAssertEqual(AppLanguage.zhHans.menuTitle, "简体中文")
        XCTAssertEqual(AppLanguage.en.menuTitle, "English")
        XCTAssertEqual(L10n.t("中文", "English"), "中文")
        XCTAssertEqual(L10n.f("版本 %@", "Version %@", "1.1.3"), "版本 1.1.3")
    }

    func testAppModelTabsAppearanceAndProviders() {
        L10n.overrideLanguageForTesting = .en
        for tab in SidebarTab.allCases {
            assertCleanEnglish(tab.title)
        }
        XCTAssertEqual(SidebarTab.connection.title, "Connection")
        XCTAssertEqual(SidebarTab.mappings.title, "Buttons")
        XCTAssertEqual(SidebarTab.snapNote.title, "Quick Note")
        XCTAssertEqual(SidebarTab.general.title, "General")
        XCTAssertEqual(SidebarTab.about.title, "About")

        for mode in AppAppearanceMode.allCases {
            assertCleanEnglish(mode.title)
        }
        XCTAssertEqual(AppAppearanceMode.light.title, "Light")
        XCTAssertEqual(AppAppearanceMode.dark.title, "Dark")
        XCTAssertEqual(AppAppearanceMode.system.title, "System")

        for provider in QuickNoteProvider.allCases {
            assertCleanEnglish(provider.title)
        }
        XCTAssertEqual(QuickNoteProvider.appleNotes.title, "Apple Notes")
        XCTAssertEqual(QuickNoteProvider.snapNote.title, "SnapNote")

        L10n.overrideLanguageForTesting = .zhHans
        XCTAssertEqual(SidebarTab.connection.title, "连接")
        XCTAssertEqual(SidebarTab.mappings.title, "按键")
        XCTAssertEqual(SidebarTab.snapNote.title, "快速笔记")
        XCTAssertEqual(SidebarTab.general.title, "通用")
        XCTAssertEqual(SidebarTab.about.title, "关于")
        XCTAssertEqual(AppAppearanceMode.light.title, "浅色")
        XCTAssertEqual(AppAppearanceMode.dark.title, "深色")
        XCTAssertEqual(AppAppearanceMode.system.title, "跟随系统")
        XCTAssertEqual(QuickNoteProvider.appleNotes.title, "Apple 备忘录")
        XCTAssertEqual(QuickNoteProvider.snapNote.title, "闪念笔记")
    }

    func testConnectionPhasesAndPermissions() {
        let phases: [ConnectionPhase] = [
            .disconnected,
            .connecting,
            .standby,
            .keysConnected,
            .voiceReady,
            .recording,
            .permissionRequired("accessibility"),
            .error("Error")
        ]
        let permissions = ["accessibility", "input-monitoring", "bluetooth", "microphone", "unknown"]
        let model = AppModel(autoRefreshDevices: false)

        L10n.overrideLanguageForTesting = .en
        for phase in phases {
            assertCleanEnglish(phase.badgeTitle)
            assertCleanEnglish(phase.headlineTitle)
        }
        let expectedEnglishAccessibility = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
            ? "Device Control and Data Access"
            : "Accessibility"
        XCTAssertEqual(AppModel.accessibilityPermissionName, expectedEnglishAccessibility)
        assertCleanEnglish(AppModel.accessibilityPermissionName)
        for perm in permissions {
            assertCleanEnglish(model.permissionTitle(for: perm))
            assertCleanEnglish(model.permissionDescription(for: perm))
        }
        XCTAssertTrue(model.permissionDescription(for: "accessibility").contains(expectedEnglishAccessibility))

        L10n.overrideLanguageForTesting = .zhHans
        let expectedChineseAccessibility = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
            ? "设备控制和数据访问"
            : "辅助功能"
        XCTAssertEqual(AppModel.accessibilityPermissionName, expectedChineseAccessibility)
        XCTAssertEqual(model.permissionTitle(for: "accessibility"), "需要\(expectedChineseAccessibility)权限")
        XCTAssertEqual(ConnectionPhase.disconnected.badgeTitle, "未连接")
        XCTAssertEqual(ConnectionPhase.recording.headlineTitle, "收音中")
        for perm in permissions {
            XCTAssertTrue(containsChineseOrFullwidthPunctuation(model.permissionTitle(for: perm)))
            XCTAssertTrue(containsChineseOrFullwidthPunctuation(model.permissionDescription(for: perm)))
        }
    }

    func testShortcutsSoundThemesAndButtonActions() throws {
        L10n.overrideLanguageForTesting = .en
        for choice in InputShortcut.choices {
            assertCleanEnglish(choice.name)
        }
        XCTAssertEqual(InputShortcut.choices.first(where: { $0.helperKey == "LeftControl" })?.name, "Left Control")
        XCTAssertEqual(InputShortcut.choices.first(where: { $0.helperKey == "RightOption" })?.name, "Right Option")

        let keyNames = ["Space", "Return", "Backspace", "ForwardDelete", "ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight", "LeftCommand", "RightCommand", "LeftOption", "RightOption", "LeftControl", "RightControl", "LeftShift", "RightShift", "Fn"]
        for key in keyNames {
            assertCleanEnglish(ShortcutDefinition.localizedKeyLabel(for: key))
            assertCleanEnglish(ShortcutDefinition.compactKeySymbol(for: key))
        }
        let chord = try XCTUnwrap(ShortcutDefinition(keyName: "Space", modifiers: ["command", "shift"]))
        assertCleanEnglish(chord.displayString)

        for theme in RecordingSoundTheme.allCases {
            assertCleanEnglish(theme.title)
        }
        XCTAssertEqual(RecordingSoundTheme.crisp.title, "Crisp")
        XCTAssertEqual(RecordingSoundTheme.tap.title, "Tap")

        for button in RemoteButton.all {
            assertCleanEnglish(button.name)
        }
        for option in ActionCatalog.fixed {
            assertCleanEnglish(option.label)
        }
        assertCleanEnglish(try XCTUnwrap(MappingError.invalid.errorDescription))

        L10n.overrideLanguageForTesting = .zhHans
        XCTAssertEqual(InputShortcut.choices.first(where: { $0.helperKey == "LeftControl" })?.name, "左 Control")
        XCTAssertEqual(InputShortcut.choices.first(where: { $0.helperKey == "RightOption" })?.name, "右 Option")
        XCTAssertEqual(ShortcutDefinition.localizedKeyLabel(for: "Space"), "空格")
        XCTAssertEqual(RecordingSoundTheme.crisp.title, "清脆")
        XCTAssertEqual(RecordingSoundTheme.woodblock.title, "木鱼")
        XCTAssertEqual(RemoteButton.all.first(where: { $0.id == "03" })?.name, "方向上")
        XCTAssertEqual(ActionCatalog.fixed.first(where: { $0.target == "none" })?.label, "不操作")
        XCTAssertEqual(MappingError.invalid.errorDescription, "按键设置无效")
    }

    func testDriverInstallerUpdaterErrorsAndKeyboardStatus() throws {
        let driverErrors: [DriverInstallerError] = [
            .bundledDriverNotFound,
            .userCancelled,
            .executionFailed(""),
            .executionFailed("permission denied")
        ]
        let updaterErrors: [AppUpdaterError] = [
            .invalidReleaseResponse,
            .noDownloadAssetFound,
            .downloadFailed("HTTP 500"),
            .extractionFailed("corrupt zip"),
            .appBundleNotFoundInArchive,
            .bundleIdentifierMismatch(found: nil),
            .codeSignatureVerificationFailed("invalid"),
            .teamIdentifierMismatch(expected: "ABC", found: nil),
            .relaunchScriptFailed("exec failed")
        ]

        L10n.overrideLanguageForTesting = .en
        for err in driverErrors {
            assertCleanEnglish(try XCTUnwrap(err.errorDescription))
        }
        for err in updaterErrors {
            assertCleanEnglish(try XCTUnwrap(err.errorDescription))
        }

        var kbStatus = KeyboardListenerStatus()
        assertCleanEnglish(kbStatus.text)
        kbStatus.connecting(key: nil)
        assertCleanEnglish(kbStatus.text)
        kbStatus.connecting(key: "Fn")
        assertCleanEnglish(kbStatus.text)
        kbStatus.receive(["type": "keyboard_trigger_ready", "key": "Fn", "captureCancelOnly": false])
        assertCleanEnglish(kbStatus.text)
        kbStatus.receive(["type": "permission_required", "permission": "accessibility", "source": "keyboard-trigger"])
        assertCleanEnglish(kbStatus.text)
        kbStatus.receive(["type": "keyboard_trigger_error"])
        assertCleanEnglish(kbStatus.text)

        L10n.overrideLanguageForTesting = .zhHans
        XCTAssertEqual(DriverInstallerError.bundledDriverNotFound.errorDescription, "未找到内置的 kkMic 驱动，请重新下载完整应用。")
        XCTAssertEqual(DriverInstallerError.userCancelled.errorDescription, "已取消管理员授权。")
        XCTAssertEqual(DriverInstallerError.executionFailed("").errorDescription, "驱动操作失败。")
        XCTAssertEqual(DriverInstallerError.executionFailed("err").errorDescription, "驱动操作失败：err")
        XCTAssertEqual(kbStatus.text, "启动失败")
    }

    func testSetAppLanguagePersistsRefreshesCachedStringsAndFiresCallback() {
        let model = AppModel(autoRefreshDevices: false)
        var callbackCount = 0
        model.onLanguageChanged = {
            callbackCount += 1
        }

        model.setAppLanguage(.en)
        XCTAssertEqual(model.appLanguage, .en)
        XCTAssertEqual(UserDefaults.standard.string(forKey: L10n.userDefaultsKey), AppLanguage.en.rawValue)
        XCTAssertEqual(callbackCount, 1)
        assertCleanEnglish(model.statusText)
        assertCleanEnglish(model.keyboardStatusText)
        assertCleanEnglish(model.customWakeTitle)
        assertCleanEnglish(model.customInputTitle)
        assertCleanEnglish(model.emptyDevicePlaceholderTitle)
        assertCleanEnglish(model.selectedMacMicTitle)
        for title in model.wakeKeyTitles {
            assertCleanEnglish(title)
        }
        for title in model.inputKeyTitles {
            assertCleanEnglish(title)
        }
        for title in AppModel.voiceModeTitles {
            assertCleanEnglish(title)
        }

        model.setAppLanguage(.zhHans)
        XCTAssertEqual(model.appLanguage, .zhHans)
        XCTAssertEqual(UserDefaults.standard.string(forKey: L10n.userDefaultsKey), AppLanguage.zhHans.rawValue)
        XCTAssertEqual(callbackCount, 2)
        XCTAssertEqual(model.statusText, "未连接")
        XCTAssertEqual(model.customWakeTitle, "自定义…")
        XCTAssertEqual(model.customInputTitle, "自定义…")
        XCTAssertEqual(model.emptyDevicePlaceholderTitle, "无可用虚拟麦克风")
        XCTAssertEqual(model.selectedMacMicTitle, "系统默认")
    }

    func testInfoPlistLocalizationMetadataAndMigrationKeys() throws {
        XCTAssertTrue(LegacyPreferencesMigrator.keysToMigrate.contains(L10n.userDefaultsKey))

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let plist = try XCTUnwrap(
            NSDictionary(contentsOf: repoRoot.appendingPathComponent("Native/Info.plist")) as? [String: Any]
        )
        XCTAssertEqual(plist["CFBundleDevelopmentRegion"] as? String, "en")
        XCTAssertEqual(plist["CFBundleLocalizations"] as? [String], ["en", "zh-Hans"])
        XCTAssertEqual(plist["CFBundleIdentifier"] as? String, "local.kkvoice.app")
        XCTAssertEqual(plist["CFBundleName"] as? String, "kkMic")
        XCTAssertEqual(plist["CFBundleDisplayName"] as? String, "kkMic")
        assertCleanEnglish(try XCTUnwrap(plist["NSBluetoothAlwaysUsageDescription"] as? String))
        assertCleanEnglish(try XCTUnwrap(plist["NSMicrophoneUsageDescription"] as? String))
    }

    func testDefaultQuickNoteTagMacMicErrorsHelperMessagesAndDriverPollingLiveSwitch() {
        UserDefaults.standard.removeObject(forKey: "snapNoteTagName")
        let model = AppModel(autoRefreshDevices: false)

        // 1. Default Quick Note tag switches cleanly between EN and ZH when unset in UserDefaults.
        model.setAppLanguage(.en)
        XCTAssertEqual(AppModel.defaultQuickNoteTagName, "QuickNote")
        XCTAssertEqual(model.snapNoteTagName, "QuickNote")
        assertCleanEnglish(model.snapNoteTagName)

        model.setAppLanguage(.zhHans)
        XCTAssertEqual(AppModel.defaultQuickNoteTagName, "闪念")
        XCTAssertEqual(model.snapNoteTagName, "闪念")

        // When user explicitly saved a custom tag, switching language preserves it.
        UserDefaults.standard.set("Ideas", forKey: "snapNoteTagName")
        model.snapNoteTagName = "Ideas"
        model.setAppLanguage(.en)
        XCTAssertEqual(model.snapNoteTagName, "Ideas")
        UserDefaults.standard.removeObject(forKey: "snapNoteTagName")

        // 2. MacMicrophoneError descriptions have zero Chinese in EN mode and exact Chinese in ZH mode.
        let macMicErrors: [MacMicrophoneError] = [
            .permissionDenied,
            .noInputDeviceAvailable,
            .missingOutputDeviceUID,
            .alreadyRunning,
            .deviceNotFound("USB-Mic-1"),
            .unsupportedInputFormat("float64"),
            .system(operation: "start", status: -50)
        ]
        L10n.overrideLanguageForTesting = .en
        for err in macMicErrors {
            assertCleanEnglish(AppModel.localizedDescription(for: err))
        }
        L10n.overrideLanguageForTesting = .zhHans
        XCTAssertEqual(AppModel.localizedDescription(for: .permissionDenied), "需要麦克风权限")
        XCTAssertEqual(AppModel.localizedDescription(for: .noInputDeviceAvailable), "未找到可用的 Mac 麦克风")

        // 3. Helper action_done / action_error messages are cleanly mapped in EN and preserved in ZH.
        let sampleHelperMessages: [(String, Bool)] = [
            ("已新建备忘录并添加标签。", false),
            ("已向 ChatGPT 发送 ⌥+L。", false),
            ("找不到系统备忘录 App。", true),
            ("找不到应用 com.example.foo。请重新选择应用。", true),
            ("打开应用失败：Permission denied", true),
            ("文件不存在或不是文件：notes.txt", true),
            ("无法打开文件：notes.txt", true),
            ("未知中文助手提示", true),
            ("未知中文完成提示", false),
            ("Bluetooth connection timed out; retrying", true)
        ]
        L10n.overrideLanguageForTesting = .en
        for (raw, isError) in sampleHelperMessages {
            assertCleanEnglish(AppModel.localizedHelperMessage(raw, isError: isError))
        }
        model.handleHelperMessage(["type": "action_done", "message": "已新建备忘录并添加标签。"])
        XCTAssertEqual(model.statusText, "Created Apple Note with tag.")
        model.handleHelperMessage(["type": "action_error", "message": "找不到系统备忘录 App。"])
        XCTAssertEqual(model.statusText, "Apple Notes app not found.")

        L10n.overrideLanguageForTesting = .zhHans
        model.handleHelperMessage(["type": "action_done", "message": "已新建备忘录并添加标签。"])
        XCTAssertEqual(model.statusText, "已新建备忘录并添加标签。")

        // 4. setAppLanguage also translates driver-polling timeout driverInstallMessage and statusText.
        L10n.overrideLanguageForTesting = nil
        model.driverInstallMessage = "驱动文件已写入，但系统音频服务尚未加载完成，请点击「刷新」或重启电脑"
        model.statusText = "等待系统加载虚拟麦克风"
        model.setAppLanguage(.en)
        assertCleanEnglish(model.driverInstallMessage ?? "")
        assertCleanEnglish(model.statusText)
        XCTAssertTrue(model.driverInstallMessage?.contains("hasn't loaded") == true)

        model.setAppLanguage(.zhHans)
        XCTAssertEqual(
            model.driverInstallMessage,
            "驱动文件已写入，但系统音频服务尚未加载完成，请点击「刷新」或重启电脑"
        )
        XCTAssertEqual(model.statusText, "等待系统加载虚拟麦克风")
    }
}
