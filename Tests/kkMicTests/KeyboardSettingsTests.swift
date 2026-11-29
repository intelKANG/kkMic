import XCTest
import VoiceSessions
@testable import kkMic

final class KeyboardSettingsTests: XCTestCase {
    func testShortcutsPersistByIdentifierAndWakeFollowsInputByDefault() throws {
        let suite = "local.kkmic.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = KeyboardSettings(defaults: defaults)
        let choices = InputShortcut.choices

        // Fresh install: input defaults to Fn, wake defaults to following input (Fn).
        XCTAssertEqual(first.inputSelection(choices: choices), 0)
        XCTAssertEqual(first.inputDefinition().keyName, "Fn")
        XCTAssertTrue(first.isWakeFollowingInput)
        XCTAssertEqual(first.wakeSelection(choices: choices), KeyboardSettings.followInputSelectionIndex)
        XCTAssertEqual(first.wakeDefinition()?.keyName, "Fn")

        // Changing input shortcut while following automatically updates wake definition.
        first.saveInput(selection: 2, choices: choices)
        XCTAssertTrue(first.isWakeFollowingInput)
        XCTAssertEqual(first.wakeDefinition()?.keyName, choices[2].helperKey)

        // Manually selecting a specific wake key detaches from follow mode and persists by identifier.
        let firstManualIndex = KeyboardSettings.firstChoiceSelectionIndex
        first.saveWake(selection: firstManualIndex, choices: choices)
        let restored = KeyboardSettings(defaults: defaults)
        XCTAssertFalse(restored.isWakeFollowingInput)
        XCTAssertEqual(restored.wakeSelection(choices: choices), firstManualIndex)
        XCTAssertEqual(restored.inputSelection(choices: choices), 2)
        let reordered = Array(choices.reversed())
        XCTAssertEqual(
            reordered[restored.wakeSelection(choices: reordered) - KeyboardSettings.firstChoiceSelectionIndex].helperKey,
            choices[0].helperKey
        )
        XCTAssertEqual(reordered[restored.inputSelection(choices: reordered)].helperKey, choices[2].helperKey)

        // Changing input again does NOT overwrite manually adjusted wake key.
        restored.saveInput(selection: 3, choices: choices)
        XCTAssertEqual(restored.wakeDefinition()?.keyName, choices[0].helperKey)

        // Explicitly choosing disabled persists as disabled even across input changes.
        restored.saveWake(selection: KeyboardSettings.disabledSelectionIndex, choices: choices)
        XCTAssertFalse(restored.isWakeFollowingInput)
        XCTAssertEqual(restored.wakeSelection(choices: choices), KeyboardSettings.disabledSelectionIndex)
        XCTAssertNil(restored.wakeDefinition())
        restored.saveInput(selection: 1, choices: choices)
        XCTAssertNil(restored.wakeDefinition())

        // Switching wake back to follow re-syncs with current input shortcut.
        restored.saveWake(selection: KeyboardSettings.followInputSelectionIndex, choices: choices)
        XCTAssertTrue(restored.isWakeFollowingInput)
        XCTAssertEqual(restored.wakeDefinition()?.keyName, choices[1].helperKey)
    }

    func testMigrateSameKeyWakeToFollowOnlyMigratesMatchingKeys() throws {
        let sameSuite = "local.kkmic.tests.same.\(UUID().uuidString)"
        let diffSuite = "local.kkmic.tests.diff.\(UUID().uuidString)"
        let sameDefaults = try XCTUnwrap(UserDefaults(suiteName: sameSuite))
        let diffDefaults = try XCTUnwrap(UserDefaults(suiteName: diffSuite))
        defer {
            sameDefaults.removePersistentDomain(forName: sameSuite)
            diffDefaults.removePersistentDomain(forName: diffSuite)
        }

        sameDefaults.set("LeftControl", forKey: "inputShortcutKey")
        sameDefaults.set("LeftControl", forKey: "keyboardWakeKey")
        let sameSettings = KeyboardSettings(defaults: sameDefaults)
        sameSettings.migrateSameKeyWakeToFollowIfNeeded()
        XCTAssertTrue(sameSettings.isWakeFollowingInput)
        XCTAssertEqual(sameSettings.wakeDefinition()?.keyName, "LeftControl")

        diffDefaults.set("LeftControl", forKey: "inputShortcutKey")
        diffDefaults.set("RightOption", forKey: "keyboardWakeKey")
        let diffSettings = KeyboardSettings(defaults: diffDefaults)
        diffSettings.migrateSameKeyWakeToFollowIfNeeded()
        XCTAssertFalse(diffSettings.isWakeFollowingInput)
        XCTAssertEqual(diffSettings.wakeDefinition()?.keyName, "RightOption")
    }

    func testKeyboardStatusIsIndependentOfDeviceStatus() {
        var status = KeyboardListenerStatus()
        status.connecting(key: "LeftControl")
        XCTAssertEqual(status.state, .starting)
        status.receive(["type": "keyboard_trigger_ready", "key": "LeftControl", "captureCancelOnly": false])
        XCTAssertEqual(status.state, .ready("LeftControl"))
        status.receive(["type": "device_ready"])
        status.receive(["type": "audio_start"])
        XCTAssertEqual(status.state, .ready("LeftControl"))
        status.receive(["type": "permission_required", "permission": "accessibility", "source": "keyboard-trigger"])
        XCTAssertEqual(status.state, .permissionRequired)
        status.receive(["type": "device_ready"])
        XCTAssertEqual(status.state, .permissionRequired)
        status.receive(["type": "helper_process_exited"])
        XCTAssertEqual(status.state, .stopped)
        status.connecting(key: nil)
        XCTAssertEqual(status.state, .disabled)
    }
}

extension KeyboardSettingsTests {
    func testCustomChordPersistenceAndLegacyWakeValidation() throws {
        let suite = "local.kkmic.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = KeyboardSettings(defaults: defaults)
        let chord = try XCTUnwrap(ShortcutDefinition(keyName: "K", modifiers: ["command", "shift"]))
        settings.saveWakeDefinition(chord); settings.saveInputDefinition(chord)
        XCTAssertEqual(settings.wakeDefinition(), chord)
        XCTAssertEqual(settings.inputDefinition(), chord)
        XCTAssertEqual(
            settings.wakeSelection(choices: InputShortcut.choices),
            KeyboardSettings.customSelectionIndex(choicesCount: InputShortcut.choices.count)
        )
        XCTAssertEqual(settings.inputSelection(choices: InputShortcut.choices), InputShortcut.choices.count)
        let invalid = try XCTUnwrap(ShortcutDefinition(keyName: "K"))
        settings.saveWakeDefinition(invalid)
        XCTAssertEqual(settings.wakeDefinition(), chord)
        defaults.set("shortcut:none:K", forKey: "keyboardWakeKey")
        XCTAssertNil(settings.wakeDefinition())
        XCTAssertEqual(settings.wakeSelection(choices: InputShortcut.choices), KeyboardSettings.disabledSelectionIndex)
    }

    func testLegacyPreferencesMigrationCopiesOnceAndPreservesExistingKeys() throws {
        let legacySuite = "local.kkmic.legacy-src.\(UUID().uuidString)"
        let destSuite = "local.kkmic.dest.\(UUID().uuidString)"
        let legacyDefaults = try XCTUnwrap(UserDefaults(suiteName: legacySuite))
        let destDefaults = try XCTUnwrap(UserDefaults(suiteName: destSuite))
        defer {
            legacyDefaults.removePersistentDomain(forName: legacySuite)
            destDefaults.removePersistentDomain(forName: destSuite)
        }

        // Populate legacy preferences
        legacyDefaults.set("RightOption", forKey: "keyboardWakeKey")
        legacyDefaults.set("LeftControl", forKey: "inputShortcutKey")
        legacyDefaults.set(false, forKey: "playRecordingSounds")
        legacyDefaults.set("soft", forKey: "recordingSoundTheme")
        legacyDefaults.set("snapNote", forKey: "quickNoteProvider")
        legacyDefaults.set("灵感", forKey: "snapNoteTagName")
        legacyDefaults.set("shortcut:command+shift:N", forKey: "snapNoteNewShortcut")
        legacyDefaults.set("dark", forKey: "appAppearanceMode")
        legacyDefaults.set(true, forKey: "hasEverConnectedRemote")
        legacyDefaults.set(true, forKey: "hasSeenIMEOnboardingGuide")
        legacyDefaults.set("USB-Mic-1", forKey: "macMicrophoneUID")
        legacyDefaults.set(Data("{\"v\":1}".utf8), forKey: "remoteButtonMappings.v1")
        legacyDefaults.synchronize()

        // Pre-set one destination key to verify migration never overwrites user's newer preference
        destDefaults.set("light", forKey: "appAppearanceMode")

        let migratedFirst = LegacyPreferencesMigrator.migrateIfNeeded(
            fromSuiteName: legacySuite,
            to: destDefaults
        )
        XCTAssertTrue(migratedFirst)
        XCTAssertTrue(destDefaults.bool(forKey: LegacyPreferencesMigrator.migrationDoneKey))
        XCTAssertEqual(destDefaults.string(forKey: "keyboardWakeKey"), "RightOption")
        XCTAssertEqual(destDefaults.string(forKey: "inputShortcutKey"), "LeftControl")
        XCTAssertEqual(destDefaults.object(forKey: "playRecordingSounds") as? Bool, false)
        XCTAssertEqual(destDefaults.string(forKey: "recordingSoundTheme"), "soft")
        XCTAssertEqual(destDefaults.string(forKey: "quickNoteProvider"), "snapNote")
        XCTAssertEqual(destDefaults.string(forKey: "snapNoteTagName"), "灵感")
        XCTAssertEqual(destDefaults.string(forKey: "snapNoteNewShortcut"), "shortcut:command+shift:N")
        XCTAssertEqual(destDefaults.string(forKey: "appAppearanceMode"), "light")
        XCTAssertTrue(destDefaults.bool(forKey: "hasEverConnectedRemote"))
        XCTAssertTrue(destDefaults.bool(forKey: "hasSeenIMEOnboardingGuide"))
        XCTAssertEqual(destDefaults.string(forKey: "macMicrophoneUID"), "USB-Mic-1")
        XCTAssertEqual(destDefaults.data(forKey: "remoteButtonMappings.v1"), Data("{\"v\":1}".utf8))

        // Second run is a one-time no-op even if legacy values change later
        legacyDefaults.set("Fn", forKey: "keyboardWakeKey")
        destDefaults.removeObject(forKey: "keyboardWakeKey")
        let migratedSecond = LegacyPreferencesMigrator.migrateIfNeeded(
            fromSuiteName: legacySuite,
            to: destDefaults
        )
        XCTAssertFalse(migratedSecond)
        XCTAssertNil(destDefaults.string(forKey: "keyboardWakeKey"))
    }
}
