import Foundation
import CoreGraphics

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else { fatalError(message) }
}
func beginID(_ effects: [VoiceSession.Effect]) -> UUID {
    guard effects.count == 1, case .begin(let id) = effects[0] else { fatalError("expected begin") }
    return id
}
func endMatches(_ effects: [VoiceSession.Effect], _ id: UUID) -> Bool { effects == [.end(id)] }

// Remote short press toggles on; one long release stays active, second press-release ends.
do {
    var s = VoiceSession(); let id = beginID(s.press(.remote, at: 0))
    expect(s.press(.remote, at: 0.01).isEmpty, "duplicate press")
    expect(s.didStart(id).isEmpty, "start")
    expect(s.release(.remote, at: 0.2).isEmpty, "short release keeps running")
    expect(s.phase == .recording(id), "short press must remain recording")
    expect(s.press(.remote, at: 0.3).isEmpty, "second remote down is pending stop")
    expect(endMatches(s.release(.remote, at: 0.4), id), "second release stops")
    expect(s.phase == .stopping(id), "stopping pending cleanup")
    s.didStop(id); expect(s.phase == .idle, "completed cleanup")
}
do {
    var s = VoiceSession(); let id = beginID(s.press(.remote, at: 0))
    _ = s.didStart(id)
    _ = s.release(.remote, at: 0.1)
    expect(s.press(.remote, at: 1).isEmpty, "second remote down does not stop before up")
    expect(s.phase == .recording(id), "second gesture remains recording while held")
    expect(endMatches(s.release(.remote, at: 2), id), "second remote up ends toggle session")
}
// In default toggle mode, a delayed release must not end the session.
do {
    var s = VoiceSession(); let id = beginID(s.press(.remote, at: 1))
    expect(s.release(.remote, at: 3).isEmpty, "delayed release preserves toggle session")
    _ = s.didStart(id)
    expect(s.phase == .recording(id), "delayed device stop does not end recording")
    expect(s.press(.remote, at: 4).isEmpty, "second press waits for release")
    expect(endMatches(s.release(.remote, at: 4.1), id), "second press stops")
    s.didStop(id)
}
// Explicit hybrid mode preserves the legacy hold-to-talk gesture.
do {
    var s = VoiceSession(remoteGesture: .hybrid); let id = beginID(s.press(.remote, at: 1))
    expect(endMatches(s.release(.remote, at: 1.5), id), "hybrid long press stops pending start")
    expect(endMatches(s.didStart(id), id), "late start must be stopped")
    s.didStop(id); expect(s.phase == .idle, "pending start cleanup")
}
// Keyboard toggles on press regardless of duration; autorepeat is suppressed.
do {
    var s = VoiceSession(); let id = beginID(s.press(.keyboard, at: 0))
    expect(s.press(.keyboard, at: 5).isEmpty, "autorepeat")
    _ = s.didStart(id); expect(s.release(.keyboard, at: 6).isEmpty, "keyboard release")
    expect(endMatches(s.press(.keyboard, at: 7), id), "keyboard second press")
    expect(s.release(.keyboard, at: 7.1).isEmpty, "keyboard release cleanup")
    s.didStop(id)
}
// Cross-source start/stop and stale release cannot stop newer session.
do {
    var s = VoiceSession(); let a = beginID(s.press(.remote, at: 0))
    _ = s.didStart(a)
    expect(endMatches(s.press(.keyboard, at: 0.1), a), "remote to keyboard")
    s.didStop(a); _ = s.release(.keyboard, at: 0.2)
    let b = beginID(s.press(.keyboard, at: 0.3)); _ = s.didStart(b)
    expect(s.release(.remote, at: 2).isEmpty, "old release must not stop new session")
    _ = s.release(.keyboard, at: 2)
    expect(s.press(.remote, at: 2.1).isEmpty, "cross-source remote press")
    expect(endMatches(s.release(.remote, at: 2.2), b), "keyboard to remote")
    s.didStop(b)
}
// Errors/disconnect close capture; old callbacks cannot alter new session.
do {
    var s = VoiceSession(); let a = beginID(s.press(.keyboard, at: 0))
    expect(endMatches(s.cancel(), a), "cancel")
    s.didStop(a)
    let b = beginID(s.press(.remote, at: 1))
    s.didStop(a); expect(s.phase == .starting(b), "old stop")
    expect(endMatches(s.didStart(a), a), "old late start")
    expect(s.phase == .starting(b), "old start preserves current state")
    _ = s.didStart(b); expect(endMatches(s.cancel(), b), "disconnect while running")
    expect(s.cancel().isEmpty, "duplicate cancellation")
    s.didStop(b); expect(s.phase == .idle, "disconnect cleanup")
}
print("PASS: kkMic session state machine")

// Left Control uses explicit left keycode and correctly releases modifier.
do {
    let shortcut = SystemShortcut(modifiers: [.leftControl], key: nil)!
    expect(shortcut.events.count == 2, "left control pair")
    expect(shortcut.events[0].keyCode == 0x3B && shortcut.events[0].isDown && shortcut.events[0].flags.contains(.maskControl), "left control down")
    expect((shortcut.events[0].flags.rawValue & 0x0001) == 0x0001, "left control includes IOKit device-side flag for WeType")
    expect(shortcut.events[1].keyCode == 0x3B && !shortcut.events[1].isDown && shortcut.events[1].flags.isEmpty, "left control up")
    expect(SystemShortcut(modifiers: [], key: nil) == nil, "empty shortcut invalid")
    expect(SystemShortcut(modifiers: [.leftControl, .leftControl], key: nil) == nil, "duplicate modifiers invalid")
    expect(SystemShortcut(modifiers: [.leftControl], key: 0x3B) == nil, "modifier as main key invalid")
}
// Relay: remote starts only after audio ready; physical passthrough never doubles.
do {
    var voice = VoiceSession(); var relay = ShortcutRelay()
    let first = voice.press(.remote, at: 0); let id = beginID(first)
    expect(relay.handle(first, origin: .remote) == [.capture(.begin(id))], "no premature shortcut")
    _ = voice.didStart(id)
    expect(relay.audioReady(id) == [.sendToggle(id)], "ready starts target")
    expect(relay.audioReady(id).isEmpty, "duplicate ready ignored")
    _ = voice.release(.remote, at: 0.1)
    let physicalStop = voice.press(.keyboard, at: 1)
    expect(relay.handle(physicalStop, origin: .keyboardDelivered) == [.capture(.end(id))], "physical stop is never duplicated")
    voice.didStop(id); _ = voice.release(.keyboard, at: 1.1)
    let physicalStart = voice.press(.keyboard, at: 2); let id2 = beginID(physicalStart)
    expect(relay.handle(physicalStart, origin: .keyboardDelivered) == [.capture(.begin(id2))], "physical start is never duplicated")
    _ = voice.didStart(id2); expect(relay.audioReady(id2).isEmpty, "physical start already delivered")
    _ = voice.release(.keyboard, at: 2.1)
    _ = voice.press(.remote, at: 2.2)
    expect(relay.handle(voice.release(.remote, at: 2.3), origin: .remote) == [.capture(.end(id2)), .sendToggle(id2)], "remote stops physical start")
}
// Cancel before capture ready must not turn on target afterwards.
do {
    var voice = VoiceSession(remoteGesture: .hybrid); var relay = ShortcutRelay()
    let start = voice.press(.remote, at: 0); let id = beginID(start)
    _ = relay.handle(start, origin: .remote)
    let stop = voice.release(.remote, at: 1)
    expect(relay.handle(stop, origin: .remote) == [.capture(.end(id))], "no stop toggle before start")
    expect(relay.audioReady(id).isEmpty, "late readiness cannot start target")
    expect(voice.didStart(id) == [.end(id)], "late physical capture is stopped")
}
print("PASS: shortcut relay and left Control")
// A failed stop shortcut is still surfaced even after the relay forgot its session.
do {
    var relay = ShortcutRelay(); let id = UUID()
    _ = relay.handle([.begin(id)], origin: .keyboardDelivered)
    _ = relay.handle([.end(id)], origin: .remote)
    expect(relay.failed(id) == [.synchronizationUncertain(id)], "failed stop surfaced")
}

// All upstream key names resolve and produce complete balanced event pairs.
do {
    expect(Set(ShortcutDefinition.supportedKeyNames).count == ShortcutDefinition.supportedKeyNames.count, "keys unique")
    for key in ShortcutDefinition.supportedKeyNames {
        guard let definition = ShortcutDefinition(keyName: key) else { fatalError("missing key \(key)") }
        let events = definition.systemShortcut.events
        expect(events.count == 2 && events.first!.isDown && !events.last!.isDown, "balanced \(key)")
        expect(events.first!.keyCode == events.last!.keyCode, "same key on up \(key)")
        expect(ShortcutDefinition(encoded: definition.encoded) == definition, "round trip \(key)")
    }
    expect(ShortcutDefinition(encoded: "key:a")?.keyName == "A", "legacy key")
    expect(ShortcutDefinition(encoded: "shortcut:none:LeftControl")?.systemShortcut.events.first?.keyCode == 0x3B, "left control")
    expect(ShortcutDefinition(encoded: "shortcut:none:RightControl")?.systemShortcut.events.first?.keyCode == 0x3E, "right control")
    let chord = ShortcutDefinition(encoded: "shortcut:command+shift:K")!
    let events = chord.systemShortcut.events
    expect(events.map(\.keyCode) == [0x37,0x38,0x28,0x28,0x38,0x37], "full modifier order")
    expect(events.map(\.isDown) == [true,true,true,false,false,false], "modifier release order")
    expect(events[2].flags.contains(.maskCommand) && events[2].flags.contains(.maskShift), "chord flags")
    expect(events.last!.flags.isEmpty, "release clears flags")
    let sided = ShortcutDefinition(encoded: "shortcut:rightControl+leftShift:F12")!
    expect(sided.systemShortcut.events.map(\.keyCode) == [0x3E,0x38,0x6F,0x6F,0x38,0x3E], "sided chord")
    expect(ShortcutDefinition(encoded: "shortcut:ctrl:K") == nil, "unknown modifier")
    expect(ShortcutDefinition(encoded: "shortcut:control+leftControl:K") == nil, "duplicate modifier flags")
    expect(ShortcutDefinition(encoded: "shortcut:control++shift:K") == nil, "empty modifier")
    expect(ShortcutDefinition(encoded: "shortcut:command:LeftControl") == nil, "modifier as main in chord")
    expect(ShortcutDefinition(encoded: "shortcut:none:NoSuchKey") == nil, "unknown key")
    expect(!ShortcutDefinition(keyName: "A")!.suitableForGlobalTrigger, "unsafe global letter")
    expect(ShortcutDefinition(keyName: "A", modifiers: ["control"])!.suitableForGlobalTrigger, "modified global letter")
    let saved = try! JSONEncoder().encode(sided)
    expect(try! JSONDecoder().decode(ShortcutDefinition.self, from: saved) == sided, "codable roundtrip")
    let invalid = Data(#"{"keyName":"Bad","modifiers":[]}"#.utf8)
    expect((try? JSONDecoder().decode(ShortcutDefinition.self, from: invalid)) == nil, "invalid saved config rejected")
}
print("PASS: complete shortcut catalog and serialization")
do {
    expect(ShortcutDefinition(encoded: "shortcut:command+shift:K")!.legacyHelperEncoding == "shortcut:command+shift:K", "generic helper encoding")
    expect(ShortcutDefinition(encoded: "shortcut:rightControl+shift:K")!.legacyHelperEncoding == nil, "cannot silently lose modifier side")
    expect(ShortcutDefinition(encoded: "shortcut:none:RightControl")!.supportedByLegacyKeyboardTrigger, "standalone right control wake supported")
    expect(!ShortcutDefinition(encoded: "shortcut:none:ArrowLeft")!.supportedByLegacyKeyboardTrigger, "helper trigger has narrower key set")
    expect(!ShortcutDefinition(encoded: "shortcut:none:K")!.supportedByLegacyKeyboardTrigger, "plain global letter rejected")
}

// ShortcutRelay in .hold delivery mode.
do {
    expect(ShortcutRelay().deliveryMode == .toggle, "default delivery mode is toggle")
    let encodedMode = try! JSONEncoder().encode(ShortcutRelay.DeliveryMode.hold)
    expect(try! JSONDecoder().decode(ShortcutRelay.DeliveryMode.self, from: encodedMode) == .hold, "delivery mode codable roundtrip")

    // Remote press -> audioReady emits .holdDown; .end emits .capture(.end) + .holdUp.
    var relay = ShortcutRelay(deliveryMode: .hold)
    let id1 = UUID()
    expect(relay.handle([.begin(id1)], origin: .remote) == [.capture(.begin(id1))], "hold begin waits for audio")
    expect(relay.audioReady(id1) == [.holdDown(id1)], "hold audioReady presses down")
    expect(relay.audioReady(id1).isEmpty, "duplicate hold audioReady ignored")
    expect(relay.handle([.end(id1)], origin: .remote) == [.capture(.end(id1)), .holdUp(id1)], "hold end releases")

    // cancelAndRelease while active emits .holdUp and removes session.
    let id2 = UUID()
    _ = relay.handle([.begin(id2)], origin: .remote)
    expect(relay.audioReady(id2) == [.holdDown(id2)], "hold active before cancel")
    expect(relay.cancelAndRelease(id2) == [.holdUp(id2)], "cancelAndRelease releases active hold")
    expect(relay.cancelAndRelease(id2).isEmpty, "duplicate cancelAndRelease is empty")

    // failed while active emits .holdUp + .synchronizationUncertain; while waiting only .synchronizationUncertain.
    let id3 = UUID()
    _ = relay.handle([.begin(id3)], origin: .remote)
    _ = relay.audioReady(id3)
    expect(relay.failed(id3) == [.holdUp(id3), .synchronizationUncertain(id3)], "failed active hold releases and warns")
    let id4 = UUID()
    _ = relay.handle([.begin(id4)], origin: .remote)
    expect(relay.failed(id4) == [.synchronizationUncertain(id4)], "failed waiting hold warns without release")

    // keyboardDelivered never emits .holdDown or .holdUp.
    let id5 = UUID()
    expect(relay.handle([.begin(id5)], origin: .keyboardDelivered) == [.capture(.begin(id5))], "keyboardDelivered begin")
    expect(relay.audioReady(id5).isEmpty, "keyboardDelivered skips holdDown")
    expect(relay.handle([.end(id5)], origin: .keyboardDelivered) == [.capture(.end(id5))], "keyboardDelivered skips holdUp")

    // keyboardDelivered end while still waiting flags synchronizationUncertain.
    let id6 = UUID()
    _ = relay.handle([.begin(id6)], origin: .remote)
    expect(relay.handle([.end(id6)], origin: .keyboardDelivered) == [.capture(.end(id6)), .synchronizationUncertain(id6)], "keyboardDelivered end while waiting uncertain")

    // cancel before audioReady returns [] and late audioReady returns [].
    let id7 = UUID()
    _ = relay.handle([.begin(id7)], origin: .remote)
    expect(relay.cancelAndRelease(id7).isEmpty, "cancel before audioReady emits nothing")
    expect(relay.audioReady(id7).isEmpty, "late audioReady after cancel emits nothing")

    // cancelled(_:) source compatibility in hold and toggle modes.
    let id8 = UUID()
    _ = relay.handle([.begin(id8)], origin: .remote)
    relay.cancelled(id8)
    expect(relay.audioReady(id8).isEmpty, "cancelled removes waiting session")
    var toggleRelay = ShortcutRelay(deliveryMode: .toggle)
    let id9 = UUID()
    _ = toggleRelay.handle([.begin(id9)], origin: .remote)
    _ = toggleRelay.audioReady(id9)
    expect(toggleRelay.cancelAndRelease(id9).isEmpty, "toggle cancelAndRelease emits nothing")

    // Cross-origin .hold stop: .remote start -> audioReady (.holdDown) -> .keyboardDelivered stop MUST still emit .holdUp.
    var crossRelay = ShortcutRelay(deliveryMode: .hold)
    let id10 = UUID()
    expect(crossRelay.handle([.begin(id10)], origin: .remote) == [.capture(.begin(id10))], "cross-origin hold begin")
    expect(crossRelay.audioReady(id10) == [.holdDown(id10)], "cross-origin hold down")
    expect(crossRelay.handle([.end(id10)], origin: .keyboardDelivered) == [.capture(.end(id10)), .holdUp(id10)], "cross-origin keyboardDelivered end releases held key")

    // Mid-session deliveryMode change (.hold -> .toggle) still emits .holdUp on end, cancelAndRelease, and failed.
    var switchedRelay = ShortcutRelay(deliveryMode: .hold)
    let id11 = UUID()
    _ = switchedRelay.handle([.begin(id11)], origin: .remote)
    expect(switchedRelay.audioReady(id11) == [.holdDown(id11)], "mid-session hold down before switch")
    switchedRelay.deliveryMode = .toggle
    expect(switchedRelay.handle([.end(id11)], origin: .remote) == [.capture(.end(id11)), .holdUp(id11)], "mid-session switch to toggle still releases held key on end")

    switchedRelay.deliveryMode = .hold
    let id12 = UUID()
    _ = switchedRelay.handle([.begin(id12)], origin: .remote)
    _ = switchedRelay.audioReady(id12)
    switchedRelay.deliveryMode = .toggle
    expect(switchedRelay.cancelAndRelease(id12) == [.holdUp(id12)], "mid-session switch to toggle still releases held key on cancel")

    switchedRelay.deliveryMode = .hold
    let id13 = UUID()
    _ = switchedRelay.handle([.begin(id13)], origin: .remote)
    _ = switchedRelay.audioReady(id13)
    switchedRelay.deliveryMode = .toggle
    expect(switchedRelay.failed(id13) == [.holdUp(id13), .synchronizationUncertain(id13)], "mid-session switch to toggle still releases held key on failure")

    // Mid-session deliveryMode change (.toggle -> .hold) still emits .sendToggle (not .holdUp).
    switchedRelay.deliveryMode = .toggle
    let id14 = UUID()
    _ = switchedRelay.handle([.begin(id14)], origin: .remote)
    expect(switchedRelay.audioReady(id14) == [.sendToggle(id14)], "toggle start before switch")
    switchedRelay.deliveryMode = .hold
    expect(switchedRelay.handle([.end(id14)], origin: .remote) == [.capture(.end(id14)), .sendToggle(id14)], "mid-session switch to hold still sends toggle on end")
}
print("PASS: shortcut relay hold delivery mode")

// HeldSystemShortcut: LeftCommand, chord, partial failure unwind, idempotent release, deinit auto-release.
do {
    struct PostedEvent: Equatable {
        let keyCode: CGKeyCode
        let isDown: Bool
        let flags: CGEventFlags
    }

    // 1. LeftCommand (0x37, maskCommand | 0x0008 down -> [] up) + no-op repeat press + idempotent release.
    do {
        var log: [PostedEvent] = []
        let held = HeldSystemShortcut { keyCode, isDown, flags in
            log.append(PostedEvent(keyCode: keyCode, isDown: isDown, flags: flags))
        }
        let leftCmd = SystemShortcut(modifiers: [.leftCommand], key: nil)!
        let expectedCmdFlags = CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | 0x0008)

        expect(!held.isHeld, "initially not held")
        held.release()
        expect(log.isEmpty, "release when idle posts nothing")

        try! held.press(leftCmd)
        expect(held.isHeld, "held after press")
        try! held.press(leftCmd)
        expect(log == [PostedEvent(keyCode: 0x37, isDown: true, flags: expectedCmdFlags)], "duplicate press is no-op")

        held.release()
        expect(!held.isHeld, "not held after release")
        held.release()
        expect(log == [
            PostedEvent(keyCode: 0x37, isDown: true, flags: expectedCmdFlags),
            PostedEvent(keyCode: 0x37, isDown: false, flags: [])
        ], "LeftCommand down and idempotent up")
    }

    // 2. Chord Ctrl+Shift+K down & reverse-up, and switching shortcuts releases prior shortcut first.
    do {
        var log: [PostedEvent] = []
        let held = HeldSystemShortcut { keyCode, isDown, flags in
            log.append(PostedEvent(keyCode: keyCode, isDown: isDown, flags: flags))
        }
        let chord = SystemShortcut(modifiers: [.leftControl, .leftShift], key: 0x28)!
        let ctrlFlag = SystemShortcut.Modifier.leftControl.flag
        let ctrlShiftFlags: CGEventFlags = [ctrlFlag, SystemShortcut.Modifier.leftShift.flag]

        try! held.press(chord)
        expect(held.isHeld, "chord held")
        expect(log == [
            PostedEvent(keyCode: 0x3B, isDown: true, flags: ctrlFlag),
            PostedEvent(keyCode: 0x38, isDown: true, flags: ctrlShiftFlags),
            PostedEvent(keyCode: 0x28, isDown: true, flags: ctrlShiftFlags)
        ], "chord down sequence")

        held.release()
        expect(!held.isHeld, "chord released")
        expect(log == [
            PostedEvent(keyCode: 0x3B, isDown: true, flags: ctrlFlag),
            PostedEvent(keyCode: 0x38, isDown: true, flags: ctrlShiftFlags),
            PostedEvent(keyCode: 0x28, isDown: true, flags: ctrlShiftFlags),
            PostedEvent(keyCode: 0x28, isDown: false, flags: ctrlShiftFlags),
            PostedEvent(keyCode: 0x38, isDown: false, flags: ctrlFlag),
            PostedEvent(keyCode: 0x3B, isDown: false, flags: [])
        ], "chord reverse-up sequence")

        // Pressing a different shortcut while holding releases the old one first.
        log.removeAll()
        let leftCmd = SystemShortcut(modifiers: [.leftCommand], key: nil)!
        let rightCtrl = SystemShortcut(modifiers: [.rightControl], key: nil)!
        try! held.press(leftCmd)
        try! held.press(rightCtrl)
        expect(log == [
            PostedEvent(keyCode: 0x37, isDown: true, flags: SystemShortcut.Modifier.leftCommand.flag),
            PostedEvent(keyCode: 0x37, isDown: false, flags: []),
            PostedEvent(keyCode: 0x3E, isDown: true, flags: SystemShortcut.Modifier.rightControl.flag)
        ], "switching shortcut releases previous first")
        held.release()
    }

    // 3. Partial failure unwinds already-posted keys in reverse order and rethrows.
    do {
        var log: [PostedEvent] = []
        let held = HeldSystemShortcut { keyCode, isDown, flags in
            if keyCode == 0x28 && isDown {
                throw SystemShortcutSender.SendError.eventCreationFailed
            }
            log.append(PostedEvent(keyCode: keyCode, isDown: isDown, flags: flags))
        }
        let chord = SystemShortcut(modifiers: [.leftControl, .leftShift], key: 0x28)!
        let ctrlFlag = SystemShortcut.Modifier.leftControl.flag
        let ctrlShiftFlags: CGEventFlags = [ctrlFlag, SystemShortcut.Modifier.leftShift.flag]

        var didThrow = false
        do {
            try held.press(chord)
        } catch {
            didThrow = true
        }
        expect(didThrow, "partial failure must rethrow")
        expect(!held.isHeld, "not held after partial failure")
        expect(log == [
            PostedEvent(keyCode: 0x3B, isDown: true, flags: ctrlFlag),
            PostedEvent(keyCode: 0x38, isDown: true, flags: ctrlShiftFlags),
            PostedEvent(keyCode: 0x38, isDown: false, flags: ctrlFlag),
            PostedEvent(keyCode: 0x3B, isDown: false, flags: [])
        ], "partial failure unwinds modifiers in reverse")
    }

    // 4. Release retries once on transient error and never throws.
    do {
        var attempts: [PostedEvent] = []
        var failFirstUp = true
        let held = HeldSystemShortcut { keyCode, isDown, flags in
            attempts.append(PostedEvent(keyCode: keyCode, isDown: isDown, flags: flags))
            if !isDown && failFirstUp {
                failFirstUp = false
                throw SystemShortcutSender.SendError.eventCreationFailed
            }
        }
        let leftCmd = SystemShortcut(modifiers: [.leftCommand], key: nil)!
        try! held.press(leftCmd)
        held.release()
        expect(!held.isHeld, "release clears held state even after retry")
        expect(attempts == [
            PostedEvent(keyCode: 0x37, isDown: true, flags: SystemShortcut.Modifier.leftCommand.flag),
            PostedEvent(keyCode: 0x37, isDown: false, flags: []),
            PostedEvent(keyCode: 0x37, isDown: false, flags: [])
        ], "release retries once on first throw")
    }

    // 5. deinit auto-releases held shortcut so modifiers cannot stay stuck.
    do {
        var log: [PostedEvent] = []
        let leftCmd = SystemShortcut(modifiers: [.leftCommand], key: nil)!
        let expectedCmdFlags = CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | 0x0008)
        do {
            let held = HeldSystemShortcut { keyCode, isDown, flags in
                log.append(PostedEvent(keyCode: keyCode, isDown: isDown, flags: flags))
            }
            try! held.press(leftCmd)
            expect(held.isHeld, "held before deinit")
        }
        expect(log == [
            PostedEvent(keyCode: 0x37, isDown: true, flags: expectedCmdFlags),
            PostedEvent(keyCode: 0x37, isDown: false, flags: [])
        ], "deinit auto-releases held shortcut")
    }

    // 6. Persistent release failure retains failed entries in heldStack for subsequent retry.
    do {
        var failUp = true
        var upAttempts = 0
        let held = HeldSystemShortcut { _, isDown, _ in
            if !isDown {
                upAttempts += 1
                if failUp {
                    throw SystemShortcutSender.SendError.eventCreationFailed
                }
            }
        }
        let leftCmd = SystemShortcut(modifiers: [.leftCommand], key: nil)!
        try! held.press(leftCmd)
        held.release()
        expect(held.isHeld, "failed release retains stuck entry in heldStack")
        expect(upAttempts == 2, "failed release attempted initial + 1 retry")
        failUp = false
        held.release()
        expect(!held.isHeld, "subsequent release clears retained stuck entry")
        expect(upAttempts == 3, "subsequent release posted key-up")
    }
}
print("PASS: held system shortcut engine")
