import Foundation
import XCTest
@testable import kkMic

final class BTLEServerLogRecoveryTests: XCTestCase {
    private let targetUUID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
    private let otherUUID = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!
    private let baseTime = Date(timeIntervalSince1970: 1_764_580_000)

    // MARK: - NDJSON Log Parser Tests

    func testParserParsesGATTNotificationIndicationAndReports() throws {
        let ts = "2026-12-01 17:10:00.123456+0800"

        let notifJSON = makeNDJSON(
            timestamp: ts,
            processImagePath: "/usr/sbin/bluetoothd",
            message: "Dispatching GATT notification for device \"\(targetUUID.uuidString)\" to session \"com.apple.BTLEServer-123\""
        )
        let notifEntry = try XCTUnwrap(BTLEServerLogParser.parseLine(notifJSON))
        if case let .gattDispatch(uuid, date) = notifEntry {
            XCTAssertEqual(uuid, targetUUID)
            XCTAssertEqual(date, try XCTUnwrap(BTLEServerLogParser.parseTimestamp(ts)))
        } else {
            XCTFail("Expected gattDispatch")
        }

        let indJSON = makeNDJSON(
            timestamp: ts,
            process: "bluetoothd",
            message: "Dispatching GATT indication for device \"\(targetUUID.uuidString)\" to session \"BTLEServer\""
        )
        XCTAssertNotNil(BTLEServerLogParser.parseLine(indJSON))

        let report1JSON = makeNDJSON(
            timestamp: ts,
            processImagePath: "/System/Library/CoreServices/BTLEServer.app/Contents/MacOS/BTLEServer",
            message: "Updated input report for ID #1: {length = 2, bytes = 0x030b}"
        )
        let report1Entry = try XCTUnwrap(BTLEServerLogParser.parseLine(report1JSON))
        if case let .inputReport(id, payload, _) = report1Entry {
            XCTAssertEqual(id, 1)
            XCTAssertEqual(payload, Data([0x03, 0x0B]))
        } else {
            XCTFail("Expected inputReport")
        }

        // 8-byte Foundation NSData spaced hex format (within 1..16 bytes)
        let report8JSON = makeNDJSON(
            timestamp: ts,
            process: "BTLEServer",
            message: "Updated input report for ID #2: {length = 8, bytes = 0x01020304 05060708}"
        )
        let report8Entry = try XCTUnwrap(BTLEServerLogParser.parseLine(report8JSON))
        if case let .inputReport(id, payload, _) = report8Entry {
            XCTAssertEqual(id, 2)
            XCTAssertEqual(payload, Data([1, 2, 3, 4, 5, 6, 7, 8]))
        } else {
            XCTFail("Expected 8-byte inputReport")
        }

        // Redacted <private> report
        let redactedJSON = makeNDJSON(
            timestamp: ts,
            process: "BTLEServer",
            message: "Updated input report for ID #2: <private>"
        )
        let redactedEntry = try XCTUnwrap(BTLEServerLogParser.parseLine(redactedJSON))
        if case let .redactedReport(id, _) = redactedEntry {
            XCTAssertEqual(id, 2)
        } else {
            XCTFail("Expected redactedReport")
        }
    }

    func testParserRejectsInvalidSubsystemLengthsAndTruncatedEllipsis() {
        let ts = "2026-12-01 17:10:00.123456+0800"

        // Wrong subsystem
        let wrongSub = #"{"subsystem":"com.apple.other","timestamp":"\#(ts)","process":"BTLEServer","eventMessage":"Updated input report for ID #1: {length = 1, bytes = 0x03}"}"#
        XCTAssertNil(BTLEServerLogParser.parseLine(wrongSub))

        // Length 0 rejected
        XCTAssertNil(BTLEServerLogParser.parseLine(makeNDJSON(
            timestamp: ts,
            process: "BTLEServer",
            message: "Updated input report for ID #1: {length = 0, bytes = 0x}"
        )))

        // Length 17 (> 16) rejected
        XCTAssertNil(BTLEServerLogParser.parseLine(makeNDJSON(
            timestamp: ts,
            process: "BTLEServer",
            message: "Updated input report for ID #1: {length = 17, bytes = 0x0102030405060708090a0b0c0d0e0f1011}"
        )))

        // Truncated Foundation `...` rejected even if length <= 16
        XCTAssertNil(BTLEServerLogParser.parseLine(makeNDJSON(
            timestamp: ts,
            process: "BTLEServer",
            message: "Updated input report for ID #1: {length = 16, bytes = 0x01020304 ... 0d0e0f10}"
        )))

        // Hex count mismatch with declared length rejected
        XCTAssertNil(BTLEServerLogParser.parseLine(makeNDJSON(
            timestamp: ts,
            process: "BTLEServer",
            message: "Updated input report for ID #1: {length = 2, bytes = 0x03}"
        )))

        // Non-BTLEServer GATT session rejected
        XCTAssertNil(BTLEServerLogParser.parseLine(makeNDJSON(
            timestamp: ts,
            process: "bluetoothd",
            message: "Dispatching GATT notification for device \"\(targetUUID.uuidString)\" to session \"com.example.other\""
        )))
    }

    // MARK: - Button Decoder Tests (All 14+1 Buttons on Report ID 1 & Report ID 2)

    func testDecoderReport1AllButtonsChordsAndReleasesPayloadOnly() {
        let expected: [(UInt8, String)] = [
            (0x01, "01"), // Power
            (0x03, "03"), // Up
            (0x04, "04"), // Down
            (0x05, "05"), // Left
            (0x06, "06"), // Right
            (0x07, "07"), // OK / Select
            (0x08, "08"), // Mute
            (0x09, "09"), // Voice / AC Search
            (0x0A, "0A"), // Home
            (0x0B, "0B"), // Back
            (0x0C, "0C"), // Vol +
            (0x0D, "0D"), // Vol -
            (0x0E, "0E"), // YouTube
            (0x0F, "0F"), // Netflix
            (0x11, "11")  // Input
        ]

        for (index, buttonID) in expected {
            // 1B short report (FW 26.7 / 26.0)
            XCTAssertEqual(
                BTLEServerButtonDecoder.decode(reportID: 1, payload: Data([index]), layout: .indexedReport1, payloadOnly: true),
                Set([buttonID]),
                "Failed 1B Report ID 1 for index 0x\(String(index, radix: 16))"
            )
            // 2B payload-only report
            XCTAssertEqual(
                BTLEServerButtonDecoder.decode(reportID: 1, payload: Data([index, 0x00]), layout: .indexedReport1, payloadOnly: true),
                Set([buttonID]),
                "Failed 2B Report ID 1 for index 0x\(String(index, radix: 16))"
            )
        }

        // 2-key chord (Up + Back)
        XCTAssertEqual(
            BTLEServerButtonDecoder.decode(reportID: 1, payload: Data([0x03, 0x0B]), layout: .indexedReport1, payloadOnly: true),
            Set(["03", "0B"])
        )

        // Releases
        XCTAssertEqual(BTLEServerButtonDecoder.decode(reportID: 1, payload: Data([0x00]), payloadOnly: true), Set())
        XCTAssertEqual(BTLEServerButtonDecoder.decode(reportID: 1, payload: Data([0x00, 0x00]), payloadOnly: true), Set())

        // payloadOnly == false disambiguates shortened IOHID [0x01, 0x00] as release (NOT Power)
        XCTAssertEqual(BTLEServerButtonDecoder.decode(reportID: 1, payload: Data([0x01, 0x00]), payloadOnly: false), Set())
        XCTAssertEqual(BTLEServerButtonDecoder.decode(reportID: 1, payload: Data([0x01, 0x01, 0x00]), payloadOnly: false), Set(["01"]))

        // Unmapped / out-of-range rejected
        XCTAssertNil(BTLEServerButtonDecoder.decode(reportID: 1, payload: Data([0x02]), payloadOnly: true))
        XCTAssertNil(BTLEServerButtonDecoder.decode(reportID: 1, payload: Data([0x10]), payloadOnly: true))
        XCTAssertNil(BTLEServerButtonDecoder.decode(reportID: 1, payload: Data([0x12]), payloadOnly: true))
        XCTAssertNil(BTLEServerButtonDecoder.decode(reportID: 1, payload: Data([0x01, 0x03, 0x00]), payloadOnly: true))
    }

    func testDecoderReport2AllButtons2BLEConsumerUsages() {
        let expected: [([UInt8], String)] = [
            ([0x9E, 0x01], "01"), // Power
            ([0x42, 0x00], "03"), // Up
            ([0x43, 0x00], "04"), // Down
            ([0x44, 0x00], "05"), // Left
            ([0x45, 0x00], "06"), // Right
            ([0x41, 0x00], "07"), // OK / Select
            ([0xE2, 0x00], "08"), // Mute
            ([0x21, 0x02], "09"), // Voice
            ([0x23, 0x02], "0A"), // Home
            ([0x24, 0x02], "0B"), // Back
            ([0xE9, 0x00], "0C"), // Vol +
            ([0xEA, 0x00], "0D"), // Vol -
            ([0x77, 0x00], "0E"), // YouTube
            ([0x78, 0x00], "0F"), // Netflix
            ([0x89, 0x01], "11"), // Input (0x0189)
            ([0x89, 0x00], "11")  // Input alternate (0x0089)
        ]

        for (bytes, buttonID) in expected {
            XCTAssertEqual(
                BTLEServerButtonDecoder.decode(reportID: 2, payload: Data(bytes), layout: .consumerReport2, payloadOnly: true),
                Set([buttonID]),
                "Failed Report ID 2 for bytes \(bytes)"
            )
        }

        // Release
        XCTAssertEqual(
            BTLEServerButtonDecoder.decode(reportID: 2, payload: Data([0x00, 0x00]), layout: .consumerReport2, payloadOnly: true),
            Set()
        )

        // Layout mismatch and unknown usage rejected
        XCTAssertNil(BTLEServerButtonDecoder.decode(reportID: 2, payload: Data([0x42, 0x00]), layout: .indexedReport1, payloadOnly: true))
        XCTAssertNil(BTLEServerButtonDecoder.decode(reportID: 2, payload: Data([0xCD, 0x00]), layout: .consumerReport2, payloadOnly: true))
        XCTAssertNil(BTLEServerButtonDecoder.decode(reportID: 2, payload: Data([0x02, 0x42, 0x00]), layout: .consumerReport2, payloadOnly: true))
    }

    // MARK: - Correlator Attribution Window, Chords, Ambiguity & Fallback

    func testAttributionWindowBoundariesMinus5msToPlus100ms() {
        var correlator = BTLEServerReportCorrelator(targetPeripheralUUID: targetUUID, layout: .indexedReport1)

        // -5ms (report 5ms before dispatch timestamp) -> accepted
        _ = correlator.process(.gattDispatch(peripheralUUID: targetUUID, timestamp: baseTime))
        let atMinus5 = correlator.process(.inputReport(reportID: 1, payload: Data([0x03]), timestamp: baseTime.addingTimeInterval(-0.005)))
        XCTAssertEqual(atMinus5, .buttonEvents([
            BTLERecoveredButtonEvent(buttonID: "03", isDown: true, reportID: 1, peripheralUUID: targetUUID, timestamp: baseTime.addingTimeInterval(-0.005))
        ]))

        // +100ms -> accepted (release)
        let t2 = baseTime.addingTimeInterval(1.0)
        _ = correlator.process(.gattDispatch(peripheralUUID: targetUUID, timestamp: t2))
        let atPlus100 = correlator.process(.inputReport(reportID: 1, payload: Data([0x00]), timestamp: t2.addingTimeInterval(0.100)))
        XCTAssertEqual(atPlus100, .buttonEvents([
            BTLERecoveredButtonEvent(buttonID: "03", isDown: false, reportID: 1, peripheralUUID: targetUUID, timestamp: t2.addingTimeInterval(0.100))
        ]))

        // -6ms -> rejected
        let t3 = baseTime.addingTimeInterval(2.0)
        _ = correlator.process(.gattDispatch(peripheralUUID: targetUUID, timestamp: t3))
        XCTAssertEqual(
            correlator.process(.inputReport(reportID: 1, payload: Data([0x04]), timestamp: t3.addingTimeInterval(-0.006))),
            .none
        )

        // +101ms -> rejected
        let t4 = baseTime.addingTimeInterval(3.0)
        _ = correlator.process(.gattDispatch(peripheralUUID: targetUUID, timestamp: t4))
        XCTAssertEqual(
            correlator.process(.inputReport(reportID: 1, payload: Data([0x04]), timestamp: t4.addingTimeInterval(0.101))),
            .none
        )
    }

    func testChordTransitionsAndDispatchLessAllZeroReleaseFallback() {
        var correlator = BTLEServerReportCorrelator(targetPeripheralUUID: targetUUID, layout: .indexedReport1)

        // Press Up (1B)
        _ = correlator.process(.gattDispatch(peripheralUUID: targetUUID, timestamp: baseTime))
        let pressUp = correlator.process(.inputReport(reportID: 1, payload: Data([0x03]), timestamp: baseTime.addingTimeInterval(0.010)))
        XCTAssertEqual(pressUp, .buttonEvents([
            BTLERecoveredButtonEvent(buttonID: "03", isDown: true, reportID: 1, peripheralUUID: targetUUID, timestamp: baseTime.addingTimeInterval(0.010))
        ]))

        // Chord Up + Back (2B) -> emits ONLY Back down
        let tChord = baseTime.addingTimeInterval(0.200)
        _ = correlator.process(.gattDispatch(peripheralUUID: targetUUID, timestamp: tChord))
        let chord = correlator.process(.inputReport(reportID: 1, payload: Data([0x03, 0x0B]), timestamp: tChord.addingTimeInterval(0.012)))
        XCTAssertEqual(chord, .buttonEvents([
            BTLERecoveredButtonEvent(buttonID: "0B", isDown: true, reportID: 1, peripheralUUID: targetUUID, timestamp: tChord.addingTimeInterval(0.012))
        ]))

        // Dispatch-less 1B 0x00 release within 10s (1 <= count <= held.maxLength == 2) -> releases BOTH Up and Back
        let tRelease = baseTime.addingTimeInterval(1.500)
        let fallbackRelease = correlator.process(.inputReport(reportID: 1, payload: Data([0x00]), timestamp: tRelease))
        XCTAssertEqual(fallbackRelease, .buttonEvents([
            BTLERecoveredButtonEvent(buttonID: "03", isDown: false, reportID: 1, peripheralUUID: targetUUID, timestamp: tRelease),
            BTLERecoveredButtonEvent(buttonID: "0B", isDown: false, reportID: 1, peripheralUUID: targetUUID, timestamp: tRelease)
        ]))
        XCTAssertTrue(correlator.heldButtons(for: targetUUID).isEmpty)
    }

    func testDispatchLessReleaseRejectedAfter10sCeilingOrWrongLengthOrTaint() {
        var correlator = BTLEServerReportCorrelator(targetPeripheralUUID: targetUUID, layout: .indexedReport1)

        // 1) Wrong length: 1B press -> 2B dispatch-less 00 00 rejected (2 > held.maxLength 1)
        _ = correlator.process(.gattDispatch(peripheralUUID: targetUUID, timestamp: baseTime))
        _ = correlator.process(.inputReport(reportID: 1, payload: Data([0x03]), timestamp: baseTime.addingTimeInterval(0.010)))
        XCTAssertEqual(
            correlator.process(.inputReport(reportID: 1, payload: Data([0x00, 0x00]), timestamp: baseTime.addingTimeInterval(0.300))),
            .none
        )

        // 2) Tainted by another peripheral -> dispatch-less release rejected
        let t2 = baseTime.addingTimeInterval(2.0)
        correlator.resetTransientState()
        _ = correlator.process(.gattDispatch(peripheralUUID: targetUUID, timestamp: t2))
        _ = correlator.process(.inputReport(reportID: 1, payload: Data([0x03]), timestamp: t2.addingTimeInterval(0.010)))
        _ = correlator.process(.gattDispatch(peripheralUUID: otherUUID, timestamp: t2.addingTimeInterval(0.500)))
        XCTAssertEqual(
            correlator.process(.inputReport(reportID: 1, payload: Data([0x00]), timestamp: t2.addingTimeInterval(1.000))),
            .none
        )

        // 3) Stale > 10s hold ceiling -> dispatch-less release rejected
        let t3 = baseTime.addingTimeInterval(20.0)
        correlator.resetTransientState()
        _ = correlator.process(.gattDispatch(peripheralUUID: targetUUID, timestamp: t3))
        _ = correlator.process(.inputReport(reportID: 1, payload: Data([0x03]), timestamp: t3.addingTimeInterval(0.010)))
        XCTAssertEqual(
            correlator.process(.inputReport(reportID: 1, payload: Data([0x00]), timestamp: t3.addingTimeInterval(10.500))),
            .none
        )
    }

    func testMultiDeviceAmbiguityAndOtherDeviceWindowDropReports() {
        var correlator = BTLEServerReportCorrelator(targetPeripheralUUID: targetUUID, layout: .consumerReport2)

        // Two distinct peripherals dispatch in the same window -> ambiguous -> drop
        _ = correlator.process(.gattDispatch(peripheralUUID: targetUUID, timestamp: baseTime))
        _ = correlator.process(.gattDispatch(peripheralUUID: otherUUID, timestamp: baseTime.addingTimeInterval(0.005)))
        let ambiguous = correlator.process(.inputReport(reportID: 2, payload: Data([0x42, 0x00]), timestamp: baseTime.addingTimeInterval(0.015)))
        XCTAssertEqual(ambiguous, .none)

        // Other peripheral had activity within ±100ms even after its dispatch was consumed -> drop
        let t2 = baseTime.addingTimeInterval(1.0)
        _ = correlator.process(.gattDispatch(peripheralUUID: otherUUID, timestamp: t2))
        _ = correlator.process(.inputReport(reportID: 2, payload: Data([0xFF, 0xFF]), timestamp: t2.addingTimeInterval(0.005))) // consumes otherUUID dispatch
        _ = correlator.process(.gattDispatch(peripheralUUID: targetUUID, timestamp: t2.addingTimeInterval(0.050)))
        let nearOtherActivity = correlator.process(.inputReport(reportID: 2, payload: Data([0x42, 0x00]), timestamp: t2.addingTimeInterval(0.060)))
        XCTAssertEqual(nearOtherActivity, .none)
    }

    func testRedactedAttributedVsUnattributed() {
        var correlator = BTLEServerReportCorrelator(targetPeripheralUUID: targetUUID, layout: .auto)

        // Attributed <private> to target
        _ = correlator.process(.gattDispatch(peripheralUUID: targetUUID, timestamp: baseTime))
        let attributed = correlator.process(.redactedReport(reportID: 2, timestamp: baseTime.addingTimeInterval(0.010)))
        XCTAssertEqual(attributed, .redacted(attributedPeripheralUUID: targetUUID, reportID: 2, timestamp: baseTime.addingTimeInterval(0.010)))

        // Attributed <private> to OTHER peripheral -> ignored
        let t2 = baseTime.addingTimeInterval(1.0)
        _ = correlator.process(.gattDispatch(peripheralUUID: otherUUID, timestamp: t2))
        XCTAssertEqual(correlator.process(.redactedReport(reportID: 2, timestamp: t2.addingTimeInterval(0.010))), .none)

        // Unattributed <private> on report ID 1 or 2 with no non-target activity -> emitted with nil peripheral
        let t3 = baseTime.addingTimeInterval(2.0)
        let unattributed = correlator.process(.redactedReport(reportID: 1, timestamp: t3))
        XCTAssertEqual(unattributed, .redacted(attributedPeripheralUUID: nil, reportID: 1, timestamp: t3))

        // Unattributed <private> on unrelated report ID 8 -> ignored
        XCTAssertEqual(correlator.process(.redactedReport(reportID: 8, timestamp: t3.addingTimeInterval(0.2))), .none)
    }

    // MARK: - Live Process Manager, Fail-Closed Guards, Latch & Backoff

    func testFailClosedGuardsAndNativeIsolation() {
        let recovery = BTLEServerLogRecovery(
            executableURL: URL(fileURLWithPath: "/usr/bin/false"),
            callbackQueue: DispatchQueue(label: "test.callbacks")
        )

        // Profile not installed -> waitingForProfile
        recovery.updateTarget(peripheralUUID: targetUUID, layout: .consumerReport2, nativeSingleKeyConfirmed: false)
        recovery.start(profileStatus: .notInstalled)
        XCTAssertEqual(recovery.state, .waitingForProfile)

        recovery.start(profileStatus: .unknown)
        XCTAssertEqual(recovery.state, .waitingForProfile)

        // Native single key confirmed -> disabled (never spawns log stream)
        recovery.updateTarget(peripheralUUID: targetUUID, layout: .indexedReport1, nativeSingleKeyConfirmed: true)
        recovery.start(profileStatus: .installed)
        XCTAssertEqual(recovery.state, .disabled)

        // No target UUID -> waitingForRemote
        recovery.updateTarget(peripheralUUID: nil, layout: .auto, nativeSingleKeyConfirmed: false)
        recovery.start(profileStatus: .installed)
        XCTAssertEqual(recovery.state, .waitingForRemote)

        recovery.stop()
        XCTAssertEqual(recovery.state, .disabled)
    }

    func testAttributedRedactedLatchesAndStopsUntilCleared() {
        let callbackQueue = DispatchQueue(label: "test.redacted.callbacks")
        let redactedExp = expectation(description: "attributed redacted")
        let pausedExp = expectation(description: "pausedPrivateDataRedacted")

        let recovery = BTLEServerLogRecovery(
            executableURL: URL(fileURLWithPath: "/bin/sleep"),
            argumentsBuilder: { _ in ["10"] },
            callbackQueue: callbackQueue
        )

        recovery.onRedactedObserved = { attributed in
            if attributed {
                redactedExp.fulfill()
            }
        }
        recovery.onStateChange = { state in
            if state == .pausedPrivateDataRedacted {
                pausedExp.fulfill()
            }
        }

        recovery.updateTarget(peripheralUUID: targetUUID, layout: .consumerReport2, nativeSingleKeyConfirmed: false)
        recovery.start(profileStatus: .installed)
        XCTAssertEqual(recovery.state, .active)

        let ts1 = "2026-12-01 17:10:00.100000+0800"
        let ts2 = "2026-12-01 17:10:00.110000+0800"
        recovery.ingestNDJSONLine(Data(makeNDJSON(
            timestamp: ts1,
            process: "bluetoothd",
            message: "Dispatching GATT notification for device \"\(targetUUID.uuidString)\" to session \"BTLEServer\""
        ).utf8))
        recovery.ingestNDJSONLine(Data(makeNDJSON(
            timestamp: ts2,
            process: "BTLEServer",
            message: "Updated input report for ID #2: <private>"
        ).utf8))

        wait(for: [redactedExp, pausedExp], timeout: 3.0)
        XCTAssertTrue(recovery.isRedactedLatched)
        XCTAssertEqual(recovery.state, .pausedPrivateDataRedacted)

        // Sticky even if start(.installed) is called again
        recovery.start(profileStatus: .installed)
        XCTAssertEqual(recovery.state, .pausedPrivateDataRedacted)

        // Clearing latch unlocks recovery
        recovery.clearRedactedLatch()
        XCTAssertFalse(recovery.isRedactedLatched)
        recovery.stop()
    }

    func testUnattributedRedactedCallbackIsThrottled() {
        let callbackQueue = DispatchQueue(label: "test.unattributed.callbacks")
        var fakeNow = baseTime
        let countLock = NSLock()
        var callbackCount = 0
        let firstExp = expectation(description: "first unattributed redacted")
        let secondExp = expectation(description: "second unattributed redacted after throttle")

        let recovery = BTLEServerLogRecovery(
            executableURL: URL(fileURLWithPath: "/bin/sleep"),
            argumentsBuilder: { _ in ["10"] },
            callbackQueue: callbackQueue,
            unattributedRedactedThrottleSeconds: 10.0,
            nowProvider: { fakeNow }
        )

        recovery.onRedactedObserved = { attributed in
            XCTAssertFalse(attributed)
            countLock.lock()
            callbackCount += 1
            let count = callbackCount
            countLock.unlock()
            if count == 1 { firstExp.fulfill() }
            if count == 2 { secondExp.fulfill() }
        }

        recovery.updateTarget(peripheralUUID: targetUUID, layout: .auto, nativeSingleKeyConfirmed: false)
        let line1 = Data(makeNDJSON(timestamp: "2026-12-01 17:10:00.100000+0800", process: "BTLEServer", message: "Updated input report for ID #2: <private>").utf8)
        let line2 = Data(makeNDJSON(timestamp: "2026-12-01 17:10:02.100000+0800", process: "BTLEServer", message: "Updated input report for ID #2: <private>").utf8)
        let line3 = Data(makeNDJSON(timestamp: "2026-12-01 17:10:12.100000+0800", process: "BTLEServer", message: "Updated input report for ID #2: <private>").utf8)

        recovery.ingestNDJSONLine(line1)
        wait(for: [firstExp], timeout: 2.0)

        // Within 10s throttle -> suppressed
        fakeNow = baseTime.addingTimeInterval(2.0)
        recovery.ingestNDJSONLine(line2)

        // Past 10s throttle -> emitted
        fakeNow = baseTime.addingTimeInterval(11.0)
        recovery.ingestNDJSONLine(line3)
        wait(for: [secondExp], timeout: 2.0)

        countLock.lock()
        XCTAssertEqual(callbackCount, 2)
        countLock.unlock()
        XCTAssertFalse(recovery.isRedactedLatched)
    }

    func testFakeLogStreamProcessEmitsButtonPressAndReleaseAndCleansUp() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fakeLog = dir.appendingPathComponent("fake-log")
        let dispatch1 = makeNDJSON(
            timestamp: "2026-12-01 17:10:00.100000+0800",
            processImagePath: "/usr/sbin/bluetoothd",
            message: "Dispatching GATT notification for device \"\(targetUUID.uuidString)\" to session \"BTLEServer\""
        )
        let pressUp = makeNDJSON(
            timestamp: "2026-12-01 17:10:00.108000+0800",
            processImagePath: "/System/Library/CoreServices/BTLEServer.app/Contents/MacOS/BTLEServer",
            message: "Updated input report for ID #2: {length = 2, bytes = 0x4200}"
        )
        let dispatch2 = makeNDJSON(
            timestamp: "2026-12-01 17:10:00.200000+0800",
            processImagePath: "/usr/sbin/bluetoothd",
            message: "Dispatching GATT notification for device \"\(targetUUID.uuidString)\" to session \"BTLEServer\""
        )
        let releaseUp = makeNDJSON(
            timestamp: "2026-12-01 17:10:00.209000+0800",
            processImagePath: "/System/Library/CoreServices/BTLEServer.app/Contents/MacOS/BTLEServer",
            message: "Updated input report for ID #2: {length = 2, bytes = 0x0000}"
        )

        let script = """
        #!/bin/sh
        cat <<'EOF'
        \(dispatch1)
        \(pressUp)
        \(dispatch2)
        \(releaseUp)
        EOF
        sleep 10
        """
        try script.write(to: fakeLog, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fakeLog.path)

        let downExp = expectation(description: "Up down")
        let upExp = expectation(description: "Up release")
        var events: [BTLERecoveredButtonEvent] = []
        let eventsLock = NSLock()

        let recovery = BTLEServerLogRecovery(
            executableURL: fakeLog,
            callbackQueue: DispatchQueue(label: "test.stream.callbacks")
        )
        recovery.onButtonEvent = { event in
            eventsLock.lock()
            events.append(event)
            eventsLock.unlock()
            if event.buttonID == "03" && event.isDown {
                downExp.fulfill()
            } else if event.buttonID == "03" && !event.isDown {
                upExp.fulfill()
            }
        }

        recovery.updateTarget(peripheralUUID: targetUUID, layout: .consumerReport2, nativeSingleKeyConfirmed: false)
        recovery.start(profileStatus: .installed)
        wait(for: [downExp, upExp], timeout: 4.0)

        eventsLock.lock()
        XCTAssertEqual(events.map(\.buttonID), ["03", "03"])
        XCTAssertEqual(events.map(\.isDown), [true, false])
        XCTAssertEqual(events.map(\.reportID), [2, 2])
        eventsLock.unlock()

        recovery.stop()
        XCTAssertEqual(recovery.state, .disabled)
    }

    func testLinearRestartBackoffSchedule() {
        XCTAssertEqual(BTLEServerLogRecovery.restartBackoffDelay(forRestartCount: 0), 0)
        XCTAssertEqual(BTLEServerLogRecovery.restartBackoffDelay(forRestartCount: 1), 1)
        XCTAssertEqual(BTLEServerLogRecovery.restartBackoffDelay(forRestartCount: 5), 5)
        XCTAssertEqual(BTLEServerLogRecovery.restartBackoffDelay(forRestartCount: 30), 30)
        XCTAssertEqual(BTLEServerLogRecovery.restartBackoffDelay(forRestartCount: 100), 30)
    }

    func testUnexpectedExitRestartsWithBackoffAndRecoversAfterValidReport() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let counterFile = dir.appendingPathComponent("launches.txt")
        let fakeLog = dir.appendingPathComponent("flaky-log")
        let dispatchLine = makeNDJSON(
            timestamp: "2026-12-01 17:10:00.100000+0800",
            process: "bluetoothd",
            message: "Dispatching GATT notification for device \"\(targetUUID.uuidString)\" to session \"BTLEServer\""
        )
        let pressLine = makeNDJSON(
            timestamp: "2026-12-01 17:10:00.110000+0800",
            process: "BTLEServer",
            message: "Updated input report for ID #1: {length = 1, bytes = 0x07}"
        )

        let script = """
        #!/bin/sh
        printf 'x' >> '\(counterFile.path)'
        count=$(wc -c < '\(counterFile.path)' | tr -d ' ')
        if [ "$count" -eq 1 ]; then
          exit 1
        fi
        cat <<'EOF'
        \(dispatchLine)
        \(pressLine)
        EOF
        sleep 10
        """
        try script.write(to: fakeLog, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fakeLog.path)

        let eventExp = expectation(description: "recovered after restart")
        let recovery = BTLEServerLogRecovery(
            executableURL: fakeLog,
            callbackQueue: DispatchQueue(label: "test.restart.callbacks"),
            backoffUnitSeconds: 0.05
        )
        recovery.onButtonEvent = { event in
            if event.buttonID == "07" && event.isDown {
                eventExp.fulfill()
            }
        }

        recovery.updateTarget(peripheralUUID: targetUUID, layout: .indexedReport1, nativeSingleKeyConfirmed: false)
        recovery.start(profileStatus: .installed)
        wait(for: [eventExp], timeout: 4.0)

        let launches = try String(contentsOf: counterFile, encoding: .utf8).count
        XCTAssertEqual(launches, 2)
        recovery.stop()
    }

    func testStopForceKillsChildThatIgnoresSIGTERM() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let pidFile = dir.appendingPathComponent("child.pid")
        let stubbornLog = dir.appendingPathComponent("stubborn-log")
        let script = """
        #!/bin/sh
        trap '' TERM
        printf '%s' "$$" > '\(pidFile.path)'
        sleep 30
        """
        try script.write(to: stubbornLog, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: stubbornLog.path)

        let recovery = BTLEServerLogRecovery(
            executableURL: stubbornLog,
            callbackQueue: DispatchQueue(label: "test.sigkill.callbacks"),
            forceKillDelaySeconds: 0.15
        )
        recovery.updateTarget(peripheralUUID: targetUUID, layout: .auto, nativeSingleKeyConfirmed: false)
        recovery.start(profileStatus: .installed)

        let deadline = Date().addingTimeInterval(2.0)
        var pid: pid_t = 0
        while Date() < deadline {
            if let text = try? String(contentsOf: pidFile, encoding: .utf8),
               let parsed = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)),
               parsed > 0 {
                pid = parsed
                break
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        XCTAssertGreaterThan(pid, 0, "Expected child pid to be written")

        recovery.stop()

        // Wait up to 1.5s for SIGKILL + reap
        let killDeadline = Date().addingTimeInterval(1.5)
        var exited = false
        while Date() < killDeadline {
            if kill(pid, 0) != 0 && errno == ESRCH {
                exited = true
                break
            }
            Thread.sleep(forTimeInterval: 0.03)
        }
        XCTAssertTrue(exited, "Expected stubborn child \(pid) to be force-killed and reaped")
    }

    func testDeinitWhileQueueActiveDoesNotDeadlockAndTerminatesRunningChild() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let pidFile = dir.appendingPathComponent("deinit-child.pid")
        let fakeLog = dir.appendingPathComponent("deinit-log")
        let script = """
        #!/bin/sh
        printf '%s' "$$" > '\(pidFile.path)'
        sleep 30
        """
        try script.write(to: fakeLog, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fakeLog.path)

        // 1) Release last strong reference immediately while async work is active on internal queue
        let sampleLine = Data(makeNDJSON(
            timestamp: "2026-12-01 17:10:00.100000+0800",
            process: "bluetoothd",
            message: "Dispatching GATT notification for device \"\(targetUUID.uuidString)\" to session \"BTLEServer\""
        ).utf8)
        for _ in 0..<25 {
            var recovery: BTLEServerLogRecovery? = BTLEServerLogRecovery(
                executableURL: URL(fileURLWithPath: "/bin/sleep"),
                argumentsBuilder: { _ in ["5"] },
                callbackQueue: DispatchQueue(label: "test.deinit.callbacks")
            )
            recovery?.updateTarget(peripheralUUID: targetUUID, layout: .auto, nativeSingleKeyConfirmed: false)
            recovery?.start(profileStatus: .installed)
            recovery?.ingestNDJSONLine(sampleLine)
            recovery?.stop()
            recovery = nil
        }

        // 2) Release last strong reference while child is running (without calling stop())
        var pid: pid_t = 0
        do {
            let recovery = BTLEServerLogRecovery(
                executableURL: fakeLog,
                callbackQueue: DispatchQueue(label: "test.deinit.child"),
                forceKillDelaySeconds: 0.15
            )
            recovery.updateTarget(peripheralUUID: targetUUID, layout: .auto, nativeSingleKeyConfirmed: false)
            recovery.start(profileStatus: .installed)

            let deadline = Date().addingTimeInterval(2.0)
            while Date() < deadline {
                if let text = try? String(contentsOf: pidFile, encoding: .utf8),
                   let parsed = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)),
                   parsed > 0 {
                    pid = parsed
                    break
                }
                Thread.sleep(forTimeInterval: 0.02)
            }
            XCTAssertGreaterThan(pid, 0, "Expected deinit test child pid to be written")
            // Enqueue one more async operation right before dropping the last external reference
            recovery.ingestNDJSONLine(sampleLine)
        }

        let killDeadline = Date().addingTimeInterval(2.0)
        var exited = false
        while Date() < killDeadline {
            if kill(pid, 0) != 0 && errno == ESRCH {
                exited = true
                break
            }
            Thread.sleep(forTimeInterval: 0.03)
        }
        XCTAssertTrue(exited, "Expected child \(pid) to be terminated on deinit without SIGTRAP")
    }

    func testMultiTargetSimultaneousRecoveryFor011BAndReport1AndMixedNativeIsolation() {
        let uuid011B = UUID(uuidString: "690F292C-5D2F-EACA-C5A0-667766094BA7")!
        let uuid267 = UUID(uuidString: "42A28F52-48BA-2379-FDBF-0FA6B612ED58")!

        var correlator = BTLEServerReportCorrelator()
        correlator.updateTargets([
            BTLERecoveryTarget(peripheralUUID: uuid011B, layout: .consumerReport2, nativeSingleKeyConfirmed: false),
            BTLERecoveryTarget(peripheralUUID: uuid267, layout: .indexedReport1, nativeSingleKeyConfirmed: false)
        ])

        // 1) Sequential presses on 0x011B (Report 2, Consumer 0x0043 -> "04" Down) and FW 26.7 (Report 1, 0x03 -> "03" Up)
        let t0 = baseTime
        XCTAssertEqual(correlator.process(.gattDispatch(peripheralUUID: uuid011B, timestamp: t0)), .none)
        let down011B = correlator.process(.inputReport(reportID: 2, payload: Data([0x43, 0x00]), timestamp: t0.addingTimeInterval(0.010)))
        XCTAssertEqual(down011B, .buttonEvents([
            BTLERecoveredButtonEvent(buttonID: "04", isDown: true, reportID: 2, peripheralUUID: uuid011B, timestamp: t0.addingTimeInterval(0.010))
        ]))

        let t1 = t0.addingTimeInterval(0.200)
        XCTAssertEqual(correlator.process(.gattDispatch(peripheralUUID: uuid267, timestamp: t1)), .none)
        let down267 = correlator.process(.inputReport(reportID: 1, payload: Data([0x03]), timestamp: t1.addingTimeInterval(0.010)))
        XCTAssertEqual(down267, .buttonEvents([
            BTLERecoveredButtonEvent(buttonID: "03", isDown: true, reportID: 1, peripheralUUID: uuid267, timestamp: t1.addingTimeInterval(0.010))
        ]))

        // Release both independently
        let t2 = t0.addingTimeInterval(0.400)
        _ = correlator.process(.gattDispatch(peripheralUUID: uuid011B, timestamp: t2))
        let release011B = correlator.process(.inputReport(reportID: 2, payload: Data([0x00, 0x00]), timestamp: t2.addingTimeInterval(0.010)))
        XCTAssertEqual(release011B, .buttonEvents([
            BTLERecoveredButtonEvent(buttonID: "04", isDown: false, reportID: 2, peripheralUUID: uuid011B, timestamp: t2.addingTimeInterval(0.010))
        ]))

        let t3 = t0.addingTimeInterval(0.600)
        _ = correlator.process(.gattDispatch(peripheralUUID: uuid267, timestamp: t3))
        let release267 = correlator.process(.inputReport(reportID: 1, payload: Data([0x00]), timestamp: t3.addingTimeInterval(0.010)))
        XCTAssertEqual(release267, .buttonEvents([
            BTLERecoveredButtonEvent(buttonID: "03", isDown: false, reportID: 1, peripheralUUID: uuid267, timestamp: t3.addingTimeInterval(0.010))
        ]))

        // 2) Confirm native HID on uuid267 -> uuid267 reports are dropped, while uuid011B keeps recovering!
        correlator.updateTargets([
            BTLERecoveryTarget(peripheralUUID: uuid011B, layout: .consumerReport2, nativeSingleKeyConfirmed: false),
            BTLERecoveryTarget(peripheralUUID: uuid267, layout: .indexedReport1, nativeSingleKeyConfirmed: true)
        ])

        let t4 = t0.addingTimeInterval(1.000)
        _ = correlator.process(.gattDispatch(peripheralUUID: uuid267, timestamp: t4))
        let dropped267 = correlator.process(.inputReport(reportID: 1, payload: Data([0x03]), timestamp: t4.addingTimeInterval(0.010)))
        XCTAssertEqual(dropped267, .none, "Native-confirmed target must not emit BTLE log events")

        let t5 = t0.addingTimeInterval(1.250)
        _ = correlator.process(.gattDispatch(peripheralUUID: uuid011B, timestamp: t5))
        let kept011B = correlator.process(.inputReport(reportID: 2, payload: Data([0x41, 0x00]), timestamp: t5.addingTimeInterval(0.010)))
        XCTAssertEqual(kept011B, .buttonEvents([
            BTLERecoveredButtonEvent(buttonID: "07", isDown: true, reportID: 2, peripheralUUID: uuid011B, timestamp: t5.addingTimeInterval(0.010))
        ]))
    }

    // MARK: - Helpers

    private func makeNDJSON(
        timestamp: String,
        process: String? = nil,
        processImagePath: String? = nil,
        message: String
    ) -> String {
        var obj: [String: Any] = [
            "subsystem": "com.apple.bluetooth",
            "timestamp": timestamp,
            "eventMessage": message
        ]
        if let process {
            obj["process"] = process
        }
        if let processImagePath {
            obj["processImagePath"] = processImagePath
        }
        let data = try! JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
        return String(data: data, encoding: .utf8)!
    }
}
