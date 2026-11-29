import XCTest
import VoiceSessions
@testable import kkMic

final class KeyboardSettingsTests: XCTestCase {
    func testShortcutsPersistByIdentifierAndDisabledRemainsDisabled() throws {
        let suite = "local.kkmic.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = KeyboardSettings(defaults: defaults)
        let choices = InputShortcut.choices
        XCTAssertEqual(first.wakeSelection(choices: choices), 0)
        XCTAssertEqual(first.inputSelection(choices: choices), 0)
        XCTAssertNil(first.wakeDefinition())
        XCTAssertEqual(first.inputDefinition().keyName, "Fn")
        first.saveWake(selection: 1, choices: choices)
        first.saveInput(selection: 2, choices: choices)
        let restored = KeyboardSettings(defaults: defaults)
        XCTAssertEqual(restored.wakeSelection(choices: choices), 1)
        XCTAssertEqual(restored.inputSelection(choices: choices), 2)
        let reordered = Array(choices.reversed())
        XCTAssertEqual(reordered[restored.wakeSelection(choices: reordered) - 1].helperKey, choices[0].helperKey)
        XCTAssertEqual(reordered[restored.inputSelection(choices: reordered)].helperKey, choices[2].helperKey)
        restored.saveWake(selection: 0, choices: choices)
        XCTAssertEqual(restored.wakeSelection(choices: choices), 0)
        XCTAssertNil(restored.wakeDefinition())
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
        XCTAssertEqual(settings.wakeSelection(choices: InputShortcut.choices), InputShortcut.choices.count + 1)
        XCTAssertEqual(settings.inputSelection(choices: InputShortcut.choices), InputShortcut.choices.count)
        let invalid = try XCTUnwrap(ShortcutDefinition(keyName: "K"))
        settings.saveWakeDefinition(invalid)
        XCTAssertEqual(settings.wakeDefinition(), chord)
        defaults.set("shortcut:none:K", forKey: "keyboardWakeKey")
        XCTAssertNil(settings.wakeDefinition())
        XCTAssertEqual(settings.wakeSelection(choices: InputShortcut.choices), 0)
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
