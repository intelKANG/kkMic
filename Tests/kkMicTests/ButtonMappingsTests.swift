import XCTest
@testable import kkMic

final class ButtonMappingsTests: XCTestCase {
    func testDefaultsCoverAllButtonsAndSwitcherOverride() {
        XCTAssertEqual(RemoteButton.all.count, 15)
        XCTAssertTrue(RemoteButton.all.contains(where: { $0.id == "09" }))
        XCTAssertEqual(Set(ButtonMappings.defaults.buttons.keys), Set(RemoteButton.all.map(\.id)))
        XCTAssertEqual(Set(ButtonMappings.jieli011BDefaults.buttons.keys), Set(RemoteButton.all.map(\.id)))
        XCTAssertFalse(ButtonMappings.defaults.appSwitcherNavigation)
        XCTAssertEqual(ButtonMappings.defaults.buttons["05"], .init(target: "appSwitcherLeft"))
        XCTAssertEqual(ButtonMappings.defaults.buttons["06"], .init(target: "appSwitcherRight"))
        XCTAssertEqual(ButtonMappings.defaults.buttons["07"], .init(target: "sendEnter"))
        XCTAssertEqual(ButtonMappings.defaults.buttons["09"], .init(target: "toggleVoiceRecording"))
        XCTAssertEqual(ButtonMappings.jieli011BDefaults.buttons["07"], .init(target: "toggleVoiceRecording"))
        XCTAssertEqual(ButtonMappings.jieli011BDefaults.buttons["09"], .init(target: "sendEnter"))
        XCTAssertEqual(ButtonMappings.defaults(for: .standard), .defaults)
        XCTAssertEqual(ButtonMappings.defaults(for: .jieli011B), .jieli011BDefaults)

        var sent: [[String: Any]] = []
        let dispatcher = ButtonActionDispatcher(mappings: .defaults, send: { sent.append($0) }, cancelVoice: {}, status: { _ in })
        dispatcher.down("05"); dispatcher.down("05")
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.first?["target"] as? String, "appSwitcherLeft")
        XCTAssertTrue(dispatcher.switcherActive)
        dispatcher.up("05"); dispatcher.down("06")
        XCTAssertEqual(sent.count, 2)
        XCTAssertEqual(sent.last?["target"] as? String, "appSwitcherRight")
        XCTAssertTrue(dispatcher.switcherActive)
        dispatcher.up("06"); dispatcher.down("07")
        XCTAssertEqual(sent.last?["type"] as? String, "app_switcher_commit")
        XCTAssertFalse(dispatcher.switcherActive)
        dispatcher.up("07")

        // Left button ("05") is unlocked and can be remapped freely.
        dispatcher.mappings.buttons["05"] = .init(target: "arrowLeft")
        dispatcher.down("05")
        XCTAssertEqual(sent.last?["target"] as? String, "arrowLeft")
        dispatcher.up("05")

        // On 0x011B where "07" is mapped to toggleVoiceRecording, "07" still commits App Switcher when active.
        var voiceToggles = 0
        var jieliSent: [[String: Any]] = []
        let jieliDispatcher = ButtonActionDispatcher(
            mappings: .jieli011BDefaults,
            send: { jieliSent.append($0) },
            cancelVoice: {},
            status: { _ in }
        )
        jieliDispatcher.toggleVoice = { voiceToggles += 1 }
        jieliDispatcher.down("05"); jieliDispatcher.up("05")
        XCTAssertTrue(jieliDispatcher.switcherActive)
        jieliDispatcher.down("07"); jieliDispatcher.up("07")
        XCTAssertEqual(jieliSent.last?["type"] as? String, "app_switcher_commit")
        XCTAssertFalse(jieliDispatcher.switcherActive)
        XCTAssertEqual(voiceToggles, 0)
        jieliDispatcher.down("07"); jieliDispatcher.up("07")
        XCTAssertEqual(voiceToggles, 1)
    }

    func testBuiltInAndCustomRoutingAndHoldDebounce() {
        var sent: [[String: Any]] = []; var shortcuts: [String] = []; var cancels = 0; var messages: [String] = []
        var mappings = ButtonMappings.defaults
        mappings.appSwitcherNavigation = false
        mappings.buttons["0E"] = .init(target: "typeText", text: "测试文字")
        mappings.buttons["0F"] = .init(target: "shortcut:command+shift:K")
        mappings.buttons["11"] = .init(target: "openApp:com.example.app")
        mappings.buttons["01"] = .init(target: "openFile:/tmp/test file")
        let dispatcher = ButtonActionDispatcher(mappings: mappings, send: { sent.append($0) }, sendShortcut: { shortcuts.append($0.encoded) }, cancelVoice: { cancels += 1 }, status: { messages.append($0) })
        dispatcher.down("0E"); dispatcher.down("0E")
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent[0]["target"] as? String, "typeTextAndEnter")
        XCTAssertEqual(sent[0]["text"] as? String, "测试文字")
        dispatcher.up("0E"); dispatcher.down("0E")
        dispatcher.down("0F"); dispatcher.down("11"); dispatcher.down("01")
        XCTAssertEqual(shortcuts, ["shortcut:command+shift:K"])
        XCTAssertEqual(sent.suffix(2).compactMap { $0["target"] as? String }, ["openApp:com.example.app", "openFile:/tmp/test file"])
        dispatcher.down("0B"); XCTAssertEqual(cancels, 1)
        dispatcher.down("FF"); XCTAssertTrue(messages.isEmpty)
    }

    func testInvalidTargetsAndSnapshotsCannotExecute() {
        XCTAssertFalse(ActionCatalog.isValid(.init(target: "openApp:bad;command")))
        XCTAssertFalse(ActionCatalog.isValid(.init(target: "shortcut:control:LeftControl")))
        XCTAssertFalse(ActionCatalog.isValid(.init(target: "typeText", text: "one\ntwo")))
        XCTAssertFalse(ActionCatalog.isValid(.init(target: "openFile:relative")))
        XCTAssertEqual(ActionCatalog.shortcut(key: "K", modifiers: ["shift", "command"]), "shortcut:command+shift:K")
        var mappings = ButtonMappings.defaults; mappings.buttons["0E"] = .init(target: "snapnoteNewNote")
        var calls = 0; var messages: [String] = []
        let dispatcher = ButtonActionDispatcher(mappings: mappings, send: { _ in calls += 1 }, cancelVoice: {}, status: { messages.append($0) })
        dispatcher.down("0E"); XCTAssertEqual(calls, 0); XCTAssertFalse(messages.isEmpty)
    }

    func testPersistenceAndCorruptionFallback() throws {
        let suite = "local.kkmic.test.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ButtonMappingStore(defaults: defaults)
        XCTAssertEqual(store.load(), .defaults)
        var mappings = ButtonMappings.defaults
        mappings.appSwitcherNavigation = false
        mappings.buttons["0E"] = .init(target: "shortcut:none:LeftControl")
        try store.save(mappings)
        XCTAssertEqual(store.load(), mappings)
        mappings.buttons["0E"] = .init(target: "openFile:relative")
        XCTAssertThrowsError(try store.save(mappings))
        defaults.set(Data("{not-json".utf8), forKey: "remoteButtonMappings.v1")
        XCTAssertEqual(store.load(), .defaults)
    }
    func testHIDDisconnectCancelsSwitcherBeforeClearingState() {
        var sent: [String] = []
        let dispatcher = ButtonActionDispatcher(mappings: .defaults,
            send: { sent.append($0["type"] as? String ?? "") }, cancelVoice: {}, status: { _ in })
        dispatcher.down("05")
        XCTAssertTrue(dispatcher.switcherActive)
        dispatcher.deviceDisconnected()
        XCTAssertEqual(sent, ["post_key", "app_switcher_cancel"])
        XCTAssertFalse(dispatcher.switcherActive)
    }

    func testLongPressAndShortPressRoutingAndPersistence() throws {
        let suite = "local.kkmic.longpress.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ButtonMappingStore(defaults: defaults)

        var mappings = ButtonMappings.defaults
        mappings.buttons["08"] = .init(target: "mute")
        mappings.doubleTapButtons["08"] = .init(target: "showDesktop")
        mappings.longPressButtons["08"] = .init(target: "lockScreen")
        try store.save(mappings)
        let loaded = store.load()
        XCTAssertEqual(loaded.doubleTapButtons["08"], .init(target: "showDesktop"))
        XCTAssertEqual(loaded.longPressButtons["08"], .init(target: "lockScreen"))

        var sentTargets: [String] = []
        let dispatcher = ButtonActionDispatcher(
            mappings: loaded,
            send: { sentTargets.append($0["target"] as? String ?? "") },
            cancelVoice: {},
            status: { _ in },
            longPressThreshold: 0.08,
            doubleTapWindow: 0.06
        )

        // 1) Single tap (release quickly and wait past doubleTapWindow) -> fires "mute".
        let singleExp = expectation(description: "single tap fired")
        dispatcher.down("08")
        dispatcher.up("08")
        XCTAssertTrue(sentTargets.isEmpty)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) {
            singleExp.fulfill()
        }
        wait(for: [singleExp], timeout: 1.0)
        XCTAssertEqual(sentTargets, ["mute"])

        // 2) Double tap (two quick presses within doubleTapWindow) -> fires "showDesktop" immediately on 2nd down.
        dispatcher.down("08")
        dispatcher.up("08")
        dispatcher.down("08")
        dispatcher.up("08")
        XCTAssertEqual(sentTargets, ["mute", "showDesktop"])

        // 3) Long press (hold past longPressThreshold) -> fires "lockScreen", release does not double-fire.
        let longExp = expectation(description: "long press fired")
        dispatcher.down("08")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            dispatcher.up("08")
            longExp.fulfill()
        }
        wait(for: [longExp], timeout: 1.0)
        XCTAssertEqual(sentTargets, ["mute", "showDesktop", "lockScreen"])
    }

    func testLegacySwitcherMigrationAndProfileIsolation() throws {
        let suite = "local.kkmic.profile.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ButtonMappingStore(defaults: defaults)

        // Legacy v1 JSON with appSwitcherNavigation == true and no "09" migrates "05"/"06" to appSwitcherLeft/Right.
        let legacyJSON = """
        {
          "appSwitcherNavigation": true,
          "buttons": {
            "03": { "target": "arrowUp" },
            "04": { "target": "arrowDown" },
            "05": { "target": "arrowLeft" },
            "06": { "target": "arrowRight" },
            "07": { "target": "sendEnter" },
            "0E": { "target": "openURL:https://example.com" }
          },
          "doubleTapButtons": {
            "08": { "target": "showDesktop" }
          }
        }
        """
        defaults.set(Data(legacyJSON.utf8), forKey: "remoteButtonMappings.v1")

        let migratedStandard = store.load(profile: .standard)
        XCTAssertFalse(migratedStandard.appSwitcherNavigation)
        XCTAssertEqual(migratedStandard.buttons["05"], .init(target: "appSwitcherLeft"))
        XCTAssertEqual(migratedStandard.buttons["06"], .init(target: "appSwitcherRight"))
        XCTAssertEqual(migratedStandard.buttons["07"], .init(target: "sendEnter"))
        XCTAssertEqual(migratedStandard.buttons["09"], .init(target: "toggleVoiceRecording"))
        XCTAssertEqual(migratedStandard.buttons["0E"], .init(target: "openURL:https://example.com"))
        XCTAssertEqual(migratedStandard.doubleTapButtons["08"], .init(target: "showDesktop"))

        // First-time 0x011B load inherits non-07/09 customizations from standard while forcing 07=voice and 09=sendEnter.
        let initialJieLi = store.load(profile: .jieli011B)
        XCTAssertEqual(initialJieLi.buttons["07"], .init(target: "toggleVoiceRecording"))
        XCTAssertEqual(initialJieLi.buttons["09"], .init(target: "sendEnter"))
        XCTAssertEqual(initialJieLi.buttons["0E"], .init(target: "openURL:https://example.com"))
        XCTAssertEqual(initialJieLi.doubleTapButtons["08"], .init(target: "showDesktop"))
        XCTAssertNil(defaults.data(forKey: "remoteButtonMappings.jieli011b.v1"))

        // Saving into 0x011B profile must not modify standard profile.
        var editedJieLi = initialJieLi
        editedJieLi.buttons["0F"] = .init(target: "pasteText", text: "你好")
        try store.save(editedJieLi, profile: .jieli011B)
        XCTAssertEqual(store.load(profile: .jieli011B).buttons["0F"], .init(target: "pasteText", text: "你好"))
        XCTAssertEqual(store.load(profile: .standard).buttons["0F"], ButtonAction.none)
        XCTAssertEqual(store.load(profile: .standard).buttons["07"], .init(target: "sendEnter"))
        XCTAssertEqual(store.load(profile: .standard).buttons["09"], .init(target: "toggleVoiceRecording"))

        // Legacy JSON with appSwitcherNavigation == false preserves explicit arrowLeft/arrowRight.
        let legacyOffJSON = """
        {
          "appSwitcherNavigation": false,
          "buttons": {
            "05": { "target": "arrowLeft" },
            "06": { "target": "arrowRight" }
          }
        }
        """
        defaults.set(Data(legacyOffJSON.utf8), forKey: "remoteButtonMappings.v1")
        let preservedStandard = store.load(profile: .standard)
        XCTAssertEqual(preservedStandard.buttons["05"], .init(target: "arrowLeft"))
        XCTAssertEqual(preservedStandard.buttons["06"], .init(target: "arrowRight"))
    }

    func testExpandedActionsValidationPassthroughAndNativeVoiceSkip() {
        XCTAssertEqual(ActionCatalog.sections.count, 6)
        XCTAssertNotNil(ActionCatalog.label(for: "appSwitcherLeft"))
        XCTAssertNotNil(ActionCatalog.label(for: "focusInput"))
        XCTAssertTrue(ActionCatalog.isValid(.init(target: "openAppFocus:com.anthropic.claudefordesktop")))
        XCTAssertTrue(ActionCatalog.isValid(.init(target: "openURL:https://example.com")))
        XCTAssertTrue(ActionCatalog.isValid(.init(target: "openURL:raycast://extensions")))
        XCTAssertFalse(ActionCatalog.isValid(.init(target: "openURL:not a url")))
        XCTAssertFalse(ActionCatalog.isValid(.init(target: "openURL:123://bad")))
        XCTAssertTrue(ActionCatalog.isValid(.init(target: "pasteText", text: "hello")))
        XCTAssertFalse(ActionCatalog.isValid(.init(target: "pasteText", text: "line1\nline2")))
        XCTAssertTrue(ActionCatalog.isValid(.init(target: "passthrough:space")))

        var sent: [[String: Any]] = []
        var voiceToggles = 0
        var mappings = ButtonMappings.defaults
        mappings.buttons["0E"] = .init(target: "pasteText", text: "hello")
        mappings.buttons["0F"] = .init(target: "passthrough:space")
        let dispatcher = ButtonActionDispatcher(mappings: mappings, send: { sent.append($0) }, cancelVoice: {}, status: { _ in })
        dispatcher.toggleVoice = { voiceToggles += 1 }
        dispatcher.skipNativeVoiceButtonSingleTap = true

        // skipNativeVoiceButtonSingleTap skips "09" when single-tap is toggleVoiceRecording without double/long press.
        dispatcher.down("09"); dispatcher.up("09")
        XCTAssertEqual(voiceToggles, 0)

        // pasteText routes to typeTextOnly.
        dispatcher.down("0E"); dispatcher.up("0E")
        XCTAssertEqual(sent.last?["target"] as? String, "typeTextOnly")
        XCTAssertEqual(sent.last?["text"] as? String, "hello")

        // passthrough sends post_key_down on down and post_key_up on up and disconnect.
        dispatcher.down("0F")
        XCTAssertEqual(sent.last?["type"] as? String, "post_key_down")
        XCTAssertEqual(sent.last?["target"] as? String, "space")
        dispatcher.up("0F")
        XCTAssertEqual(sent.last?["type"] as? String, "post_key_up")
        XCTAssertEqual(sent.last?["target"] as? String, "space")

        dispatcher.down("0F")
        dispatcher.deviceDisconnected()
        XCTAssertEqual(sent.last?["type"] as? String, "post_key_up")
        XCTAssertEqual(sent.last?["target"] as? String, "space")
    }

    func testSecurityValidationRejectsDangerousURLSchemesAndFiles() {
        // Blocked URL schemes
        for scheme in ["file", "FILE", "smb", "afp", "nfs", "vnc", "ssh", "applescript", "javascript", "data"] {
            XCTAssertFalse(
                ActionCatalog.isValid(.init(target: "openURL:\(scheme)://example.com/payload")),
                "Scheme \(scheme) must be rejected"
            )
        }
        XCTAssertFalse(ActionCatalog.isValid(.init(target: "openURL:javascript:alert(1)")))
        XCTAssertFalse(ActionCatalog.isValid(.init(target: "openURL:data:text/html,hi")))

        // Safe URL schemes still allowed
        XCTAssertTrue(ActionCatalog.isValid(.init(target: "openURL:https://example.com/path")))
        XCTAssertTrue(ActionCatalog.isValid(.init(target: "openURL:raycast://extensions")))

        // Blocked openFile paths: CR, NUL, traversal, executable script extensions
        XCTAssertFalse(ActionCatalog.isValid(.init(target: "openFile:/tmp/a\rb")))
        XCTAssertFalse(ActionCatalog.isValid(.init(target: "openFile:/tmp/a\0b")))
        XCTAssertFalse(ActionCatalog.isValid(.init(target: "openFile:/tmp/../etc/passwd")))
        XCTAssertFalse(ActionCatalog.isValid(.init(target: "openFile:/Users/test/..")))
        XCTAssertFalse(ActionCatalog.isValid(.init(target: "openFile:/tmp/run.command")))
        XCTAssertFalse(ActionCatalog.isValid(.init(target: "openFile:/tmp/run.COMMAND")))
        XCTAssertFalse(ActionCatalog.isValid(.init(target: "openFile:/tmp/run.tool")))
        XCTAssertFalse(ActionCatalog.isValid(.init(target: "openFile:/tmp/run.terminal")))
        XCTAssertFalse(ActionCatalog.isValid(.init(target: "openFile:/tmp/run.workflow")))
        XCTAssertFalse(ActionCatalog.isValid(.init(target: "openFile:/tmp/run.workflow/")))

        // Safe files still allowed
        XCTAssertTrue(ActionCatalog.isValid(.init(target: "openFile:/Users/test/notes.md")))
        XCTAssertTrue(ActionCatalog.isValid(.init(target: "openFile:/tmp/version..2.txt")))
    }

}
