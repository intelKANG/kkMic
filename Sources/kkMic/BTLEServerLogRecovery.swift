import Darwin
import Foundation

public enum BTLERecoveryState: Equatable, Sendable {
    case disabled
    case waitingForProfile
    case waitingForRemote
    case active
    case pausedPrivateDataRedacted
    case error(String)
}

public enum BTLERemoteReportLayout: String, Equatable, Sendable {
    case indexedReport1
    case consumerReport2
    case auto
}

public struct BTLERecoveryTarget: Equatable, Sendable {
    public let peripheralUUID: UUID
    public let layout: BTLERemoteReportLayout
    public let nativeSingleKeyConfirmed: Bool

    public init(
        peripheralUUID: UUID,
        layout: BTLERemoteReportLayout = .auto,
        nativeSingleKeyConfirmed: Bool = false
    ) {
        self.peripheralUUID = peripheralUUID
        self.layout = layout
        self.nativeSingleKeyConfirmed = nativeSingleKeyConfirmed
    }
}

public struct BTLERecoveredButtonEvent: Equatable, Sendable {
    public let buttonID: String
    public let isDown: Bool
    public let reportID: UInt8
    public let peripheralUUID: UUID
    public let timestamp: Date

    public init(
        buttonID: String,
        isDown: Bool,
        reportID: UInt8,
        peripheralUUID: UUID,
        timestamp: Date
    ) {
        self.buttonID = buttonID
        self.isDown = isDown
        self.reportID = reportID
        self.peripheralUUID = peripheralUUID
        self.timestamp = timestamp
    }
}

// MARK: - Pure Button Payload Decoder

public struct BTLEServerButtonDecoder: Sendable {
    /// Report ID 1 (1-based indexed Consumer Control slots 0x01..0x11) -> canonical kkMic button IDs.
    public static let indexedReport1Map: [UInt8: String] = [
        0x01: "01", // Power
        0x03: "03", // Up
        0x04: "04", // Down
        0x05: "05", // Left
        0x06: "06", // Right
        0x07: "07", // OK / Select
        0x08: "08", // Mute
        0x09: "09", // Voice / AC Search
        0x0A: "0A", // Home
        0x0B: "0B", // Back
        0x0C: "0C", // Vol +
        0x0D: "0D", // Vol -
        0x0E: "0E", // YouTube
        0x0F: "0F", // Netflix
        0x11: "11"  // Input
    ]

    /// Report ID 2 (16-bit little-endian Consumer Control usage) -> canonical kkMic button IDs.
    public static let consumerUsageMap: [UInt16: String] = [
        0x019E: "01", // Power (9E 01)
        0x0042: "03", // Up (42 00)
        0x0043: "04", // Down (43 00)
        0x0044: "05", // Left (44 00)
        0x0045: "06", // Right (45 00)
        0x0041: "07", // OK / Select (41 00)
        0x00E2: "08", // Mute (E2 00)
        0x0221: "09", // Voice / AC Search (21 02)
        0x0223: "0A", // Home (23 02)
        0x0224: "0B", // Back (24 02)
        0x00E9: "0C", // Vol + (E9 00)
        0x00EA: "0D", // Vol - (EA 00)
        0x0077: "0E", // YouTube (77 00)
        0x0078: "0F", // Netflix (78 00)
        0x0189: "11", // Input (89 01)
        0x0089: "11"  // Input alternate (89 00)
    ]

    public init() {}

    /// Decodes a raw HID report into canonical button IDs, returning `nil` if the report shape or
    /// usages do not match the expected Google-family short-report format.
    ///
    /// When `payloadOnly == true` (used for `BTLEServer` GATT log payloads), no leading Report ID
    /// byte is present in `payload`.
    public static func decode(
        reportID: UInt8,
        payload: Data,
        layout: BTLERemoteReportLayout = .auto,
        payloadOnly: Bool = true
    ) -> Set<String>? {
        switch reportID {
        case 1:
            guard layout == .auto || layout == .indexedReport1 else { return nil }
            return decodeReport1(payload, payloadOnly: payloadOnly)
        case 2:
            guard layout == .auto || layout == .consumerReport2 else { return nil }
            return decodeReport2(payload, payloadOnly: payloadOnly)
        default:
            return nil
        }
    }

    private static func decodeReport1(_ payload: Data, payloadOnly: Bool) -> Set<String>? {
        guard !payload.isEmpty else { return nil }

        let slots: [UInt8]
        if payloadOnly {
            guard payload.count == 1 || payload.count == 2 else { return nil }
            slots = Array(payload)
        } else {
            if payload.count == 1 && payload[0] == 0x00 {
                return []
            }
            if payload.count == 2 && payload[0] == 0x01 && payload[1] == 0x00 {
                // Shortened IOHID release report prefixed with Report ID 0x01; do not treat as Power.
                return []
            }
            if payload.count == 3 && payload[0] == 0x01 {
                slots = [payload[1], payload[2]]
            } else if payload.count == 1 || payload.count == 2 {
                slots = Array(payload)
            } else {
                return nil
            }
        }

        var buttons: Set<String> = []
        for byte in slots {
            if byte == 0x00 { continue }
            guard byte <= 0x11, let canonical = indexedReport1Map[byte] else {
                return nil
            }
            buttons.insert(canonical)
        }
        return buttons
    }

    private static func decodeReport2(_ payload: Data, payloadOnly: Bool) -> Set<String>? {
        guard !payload.isEmpty else { return nil }

        let bytes: [UInt8]
        if payloadOnly {
            guard payload.count == 2 else { return nil }
            bytes = Array(payload)
        } else {
            if payload.count % 2 == 1 && payload.first == 0x02 && payload.count >= 3 {
                bytes = Array(payload.dropFirst())
            } else if payload.count % 2 == 0 {
                bytes = Array(payload)
            } else {
                return nil
            }
        }

        guard bytes.count >= 2 && bytes.count % 2 == 0 else { return nil }

        var buttons: Set<String> = []
        var idx = 0
        while idx + 1 < bytes.count {
            let usage = UInt16(bytes[idx]) | (UInt16(bytes[idx + 1]) << 8)
            idx += 2
            if usage == 0x0000 { continue }
            guard let canonical = consumerUsageMap[usage] else {
                return nil
            }
            buttons.insert(canonical)
        }
        return buttons
    }
}

// MARK: - Pure NDJSON Log Parser

public enum BTLEServerLogEntry: Equatable, Sendable {
    case gattDispatch(peripheralUUID: UUID, timestamp: Date)
    case inputReport(reportID: UInt8, payload: Data, timestamp: Date)
    case redactedReport(reportID: UInt8, timestamp: Date)
}

public struct BTLEServerLogParser: Sendable {
    public static let subsystem = "com.apple.bluetooth"
    public static let maxPayloadLength = 16

    public static let streamPredicate: String =
        #"subsystem == "com.apple.bluetooth" AND ((process == "BTLEServer" AND eventMessage BEGINSWITH "Updated input report for ID #") OR (process == "bluetoothd" AND (eventMessage BEGINSWITH "Dispatching GATT indication for device" OR eventMessage BEGINSWITH "Dispatching GATT notification for device") AND eventMessage CONTAINS "BTLEServer"))"#

    private static let formatterLock = NSLock()
    private static let primaryTimestampFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSZ"
        return df
    }()

    private static let fallbackISOOffsetFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSXXXXX"
        return df
    }()

    public init() {}

    public static func parseTimestamp(_ value: String) -> Date? {
        formatterLock.lock()
        defer { formatterLock.unlock() }
        if let date = primaryTimestampFormatter.date(from: value) {
            return date
        }
        return fallbackISOOffsetFormatter.date(from: value)
    }

    public static func parseLine(_ line: String) -> BTLEServerLogEntry? {
        parseLine(Data(line.utf8))
    }

    public static func parseLine(_ data: Data) -> BTLEServerLogEntry? {
        guard !data.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (json["subsystem"] as? String) == subsystem,
              let timestampString = json["timestamp"] as? String,
              let timestamp = parseTimestamp(timestampString),
              let message = json["eventMessage"] as? String else {
            return nil
        }

        let processName = resolvedProcessName(from: json)

        if message.hasPrefix("Dispatching GATT indication for device \"")
            || message.hasPrefix("Dispatching GATT notification for device \"") {
            if let processName, processName != "bluetoothd" {
                return nil
            }
            guard let uuid = parseGATTDispatchUUID(from: message) else {
                return nil
            }
            return .gattDispatch(peripheralUUID: uuid, timestamp: timestamp)
        }

        if message.hasPrefix("Updated input report for ID #") {
            if let processName, processName != "BTLEServer" {
                return nil
            }
            return parseInputReportMessage(message, timestamp: timestamp)
        }

        return nil
    }

    private static func resolvedProcessName(from json: [String: Any]) -> String? {
        if let proc = json["process"] as? String, !proc.isEmpty {
            return proc
        }
        if let path = json["processImagePath"] as? String, !path.isEmpty {
            return (path as NSString).lastPathComponent
        }
        return nil
    }

    private static func parseGATTDispatchUUID(from message: String) -> UUID? {
        let prefixes = [
            "Dispatching GATT indication for device \"",
            "Dispatching GATT notification for device \""
        ]
        var remainder: Substring?
        for prefix in prefixes where message.hasPrefix(prefix) {
            remainder = message.dropFirst(prefix.count)
            break
        }
        guard let afterPrefix = remainder,
              let closingQuote = afterPrefix.firstIndex(of: "\"") else {
            return nil
        }

        let uuidSubstring = afterPrefix[..<closingQuote]
        guard uuidSubstring.count == 36,
              let uuid = UUID(uuidString: String(uuidSubstring)) else {
            return nil
        }

        let tail = afterPrefix[afterPrefix.index(after: closingQuote)...]
        guard tail.contains("to session \""), tail.contains("BTLEServer") else {
            return nil
        }
        return uuid
    }

    private static func parseInputReportMessage(_ message: String, timestamp: Date) -> BTLEServerLogEntry? {
        let prefix = "Updated input report for ID #"
        let rest = message.dropFirst(prefix.count)
        guard let colonRange = rest.range(of: ": ") else {
            return nil
        }
        let idString = String(rest[..<colonRange.lowerBound])
        guard !idString.isEmpty,
              idString.allSatisfy({ $0.isASCII && $0.isNumber }),
              let reportID = UInt8(idString) else {
            return nil
        }

        let body = rest[colonRange.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        if body == "<private>" {
            return .redactedReport(reportID: reportID, timestamp: timestamp)
        }

        let lengthPrefix = "{length = "
        guard body.hasPrefix(lengthPrefix),
              body.hasSuffix("}") else {
            return nil
        }

        let inner = body.dropFirst(lengthPrefix.count).dropLast()
        guard let bytesSeparator = inner.range(of: ", bytes = 0x") else {
            return nil
        }

        let lengthString = String(inner[..<bytesSeparator.lowerBound])
        guard !lengthString.isEmpty,
              lengthString.allSatisfy({ $0.isASCII && $0.isNumber }),
              let declaredLength = Int(lengthString),
              declaredLength >= 1,
              declaredLength <= maxPayloadLength else {
            return nil
        }

        let rawHex = inner[bytesSeparator.upperBound...]
        if rawHex.contains("...") {
            return nil
        }

        var cleanedHex: [UInt8] = []
        cleanedHex.reserveCapacity(declaredLength * 2)
        for byte in rawHex.utf8 {
            if byte == 0x20 { continue } // Foundation NSData groups bytes with spaces past 4 bytes
            guard hexNibble(byte) != nil else {
                return nil
            }
            cleanedHex.append(byte)
        }

        guard cleanedHex.count == declaredLength * 2 else {
            return nil
        }

        var payload = Data(capacity: declaredLength)
        var i = 0
        while i < cleanedHex.count {
            guard let hi = hexNibble(cleanedHex[i]),
                  let lo = hexNibble(cleanedHex[i + 1]) else {
                return nil
            }
            payload.append((hi << 4) | lo)
            i += 2
        }

        return .inputReport(reportID: reportID, payload: payload, timestamp: timestamp)
    }

    private static func hexNibble(_ ascii: UInt8) -> UInt8? {
        switch ascii {
        case 0x30...0x39: return ascii - 0x30
        case 0x41...0x46: return ascii - 0x41 + 10
        case 0x61...0x66: return ascii - 0x61 + 10
        default: return nil
        }
    }
}

// MARK: - Pure Report Correlator

public enum BTLEServerCorrelatorOutcome: Equatable, Sendable {
    case none
    case buttonEvents([BTLERecoveredButtonEvent])
    case validReportNoButtonChange(peripheralUUID: UUID, reportID: UInt8, timestamp: Date)
    case redacted(attributedPeripheralUUID: UUID?, reportID: UInt8, timestamp: Date)
}

public struct BTLEServerReportCorrelator: Sendable {
    public static let minAttributionDelta: TimeInterval = -0.005
    public static let maxAttributionDelta: TimeInterval = 0.100
    public static let activityWindow: TimeInterval = 0.100
    public static let maxHeldDuration: TimeInterval = 10.0

    private struct PendingDispatch: Sendable {
        let peripheralUUID: UUID
        let timestamp: Date
    }

    private struct HeldState: Sendable {
        let reportID: UInt8
        var buttons: Set<String>
        var maxLength: Int
        var pressedAt: Date
        var lastUpdatedAt: Date
        var tainted: Bool
    }

    public private(set) var targetsByUUID: [UUID: BTLERecoveryTarget] = [:]
    private var targetOrder: [UUID] = []

    public var targetPeripheralUUID: UUID? {
        if let active = targetOrder.first(where: { targetsByUUID[$0]?.nativeSingleKeyConfirmed == false }) {
            return active
        }
        return targetOrder.first
    }

    public var layout: BTLERemoteReportLayout {
        targetPeripheralUUID.flatMap { targetsByUUID[$0]?.layout } ?? .auto
    }

    public var nativeSingleKeyConfirmed: Bool {
        !targetsByUUID.isEmpty && targetsByUUID.values.allSatisfy(\.nativeSingleKeyConfirmed)
    }

    public var hasEligibleActiveTarget: Bool {
        targetsByUUID.values.contains(where: { !$0.nativeSingleKeyConfirmed })
    }

    private var pendingDispatches: [PendingDispatch] = []
    private var recentActivityByPeripheral: [UUID: [Date]] = [:]
    private var lastUnattributedReportAt: Date?
    private var heldByPeripheral: [UUID: HeldState] = [:]

    public init(targets: [BTLERecoveryTarget]) {
        updateTargets(targets)
    }

    public init(
        targetPeripheralUUID: UUID? = nil,
        layout: BTLERemoteReportLayout = .auto,
        nativeSingleKeyConfirmed: Bool = false
    ) {
        if let targetPeripheralUUID {
            let target = BTLERecoveryTarget(
                peripheralUUID: targetPeripheralUUID,
                layout: layout,
                nativeSingleKeyConfirmed: nativeSingleKeyConfirmed
            )
            self.targetsByUUID = [targetPeripheralUUID: target]
            self.targetOrder = [targetPeripheralUUID]
        }
    }

    public mutating func updateTarget(
        peripheralUUID: UUID?,
        layout: BTLERemoteReportLayout = .auto,
        nativeSingleKeyConfirmed: Bool = false
    ) {
        let previousSingle = targetPeripheralUUID
        let nextTargets: [BTLERecoveryTarget] = peripheralUUID.map {
            [BTLERecoveryTarget(
                peripheralUUID: $0,
                layout: layout,
                nativeSingleKeyConfirmed: nativeSingleKeyConfirmed
            )]
        } ?? []
        if previousSingle != peripheralUUID || nativeSingleKeyConfirmed {
            resetTransientState()
        }
        updateTargets(nextTargets)
    }

    public mutating func updateTargets(_ targets: [BTLERecoveryTarget]) {
        var nextMap: [UUID: BTLERecoveryTarget] = [:]
        var nextOrder: [UUID] = []
        for target in targets {
            if nextMap[target.peripheralUUID] == nil {
                nextOrder.append(target.peripheralUUID)
            }
            nextMap[target.peripheralUUID] = target
        }

        if nextMap.isEmpty {
            targetsByUUID.removeAll()
            targetOrder.removeAll()
            resetTransientState()
            return
        }

        for existingUUID in heldByPeripheral.keys {
            guard let updated = nextMap[existingUUID], !updated.nativeSingleKeyConfirmed else {
                heldByPeripheral.removeValue(forKey: existingUUID)
                continue
            }
        }

        targetsByUUID = nextMap
        targetOrder = nextOrder
    }

    public mutating func resetTransientState() {
        pendingDispatches.removeAll()
        recentActivityByPeripheral.removeAll()
        lastUnattributedReportAt = nil
        heldByPeripheral.removeAll()
    }

    public func heldButtons(for peripheralUUID: UUID) -> Set<String> {
        heldByPeripheral[peripheralUUID]?.buttons ?? []
    }

    public mutating func process(_ entry: BTLEServerLogEntry) -> BTLEServerCorrelatorOutcome {
        switch entry {
        case let .gattDispatch(uuid, timestamp):
            handleGATTDispatch(peripheralUUID: uuid, timestamp: timestamp)
            return .none
        case let .inputReport(reportID, payload, timestamp):
            return handleInputReport(reportID: reportID, payload: payload, timestamp: timestamp)
        case let .redactedReport(reportID, timestamp):
            return handleRedactedReport(reportID: reportID, timestamp: timestamp)
        }
    }

    private mutating func handleGATTDispatch(peripheralUUID: UUID, timestamp: Date) {
        pruneOldDispatchesAndActivity(referenceTime: timestamp)
        pendingDispatches.append(PendingDispatch(peripheralUUID: peripheralUUID, timestamp: timestamp))
        recentActivityByPeripheral[peripheralUUID, default: []].append(timestamp)

        for heldUUID in heldByPeripheral.keys where heldUUID != peripheralUUID {
            heldByPeripheral[heldUUID]?.tainted = true
        }
    }

    private mutating func handleInputReport(
        reportID: UInt8,
        payload: Data,
        timestamp: Date
    ) -> BTLEServerCorrelatorOutcome {
        pruneStaleHolds(referenceTime: timestamp)
        pruneOldDispatchesAndActivity(referenceTime: timestamp)

        guard hasEligibleActiveTarget else {
            return .none
        }

        let inWindowIndices = pendingDispatchIndicesInWindow(reportTimestamp: timestamp)
        let distinctUUIDs = Set(inWindowIndices.map { pendingDispatches[$0].peripheralUUID })

        if distinctUUIDs.count > 1 {
            pendingDispatches.removeAll()
            taintAllHeldStates()
            lastUnattributedReportAt = timestamp
            return .none
        }

        if let idx = inWindowIndices.first {
            let uuid = pendingDispatches[idx].peripheralUUID
            pendingDispatches.remove(at: idx)

            guard let target = targetsByUUID[uuid], !target.nativeSingleKeyConfirmed else {
                return .none
            }

            guard let decodedButtons = BTLEServerButtonDecoder.decode(
                reportID: reportID,
                payload: payload,
                layout: target.layout,
                payloadOnly: true
            ) else {
                taintAllHeldStates()
                lastUnattributedReportAt = timestamp
                return .none
            }

            if hasOtherPeripheralActivity(excluding: uuid, near: timestamp)
                || hasUnattributedActivity(near: timestamp) {
                taintAllHeldStates()
                return .none
            }
            return applyTransition(
                peripheralUUID: uuid,
                reportID: reportID,
                payloadLength: payload.count,
                newButtons: decodedButtons,
                timestamp: timestamp
            )
        }

        // Dispatch-less all-zero release fallback
        let activeHolds = heldByPeripheral.filter { !$0.value.buttons.isEmpty }
        if activeHolds.count == 1,
           let (heldUUID, held) = activeHolds.first,
           let target = targetsByUUID[heldUUID],
           !target.nativeSingleKeyConfirmed,
           let decodedButtons = BTLEServerButtonDecoder.decode(
               reportID: reportID,
               payload: payload,
               layout: target.layout,
               payloadOnly: true
           ),
           decodedButtons.isEmpty && payload.allSatisfy({ $0 == 0x00 }),
           !held.tainted,
           held.reportID == reportID,
           payload.count >= 1,
           payload.count <= held.maxLength {
            let elapsed = timestamp.timeIntervalSince(held.pressedAt)
            if elapsed >= 0 && elapsed <= Self.maxHeldDuration
                && !hasOtherPeripheralActivity(excluding: heldUUID, near: timestamp)
                && !hasUnattributedActivity(near: timestamp) {
                return applyTransition(
                    peripheralUUID: heldUUID,
                    reportID: reportID,
                    payloadLength: payload.count,
                    newButtons: [],
                    timestamp: timestamp
                )
            }
        }

        taintAllHeldStates()
        lastUnattributedReportAt = timestamp
        return .none
    }

    private mutating func handleRedactedReport(
        reportID: UInt8,
        timestamp: Date
    ) -> BTLEServerCorrelatorOutcome {
        pruneOldDispatchesAndActivity(referenceTime: timestamp)

        guard hasEligibleActiveTarget else {
            return .none
        }

        let inWindowIndices = pendingDispatchIndicesInWindow(reportTimestamp: timestamp)
        let distinctUUIDs = Set(inWindowIndices.map { pendingDispatches[$0].peripheralUUID })

        if distinctUUIDs.count > 1 {
            pendingDispatches.removeAll()
            return .none
        }

        if let idx = inWindowIndices.first {
            let uuid = pendingDispatches[idx].peripheralUUID
            pendingDispatches.remove(at: idx)
            if let target = targetsByUUID[uuid], !target.nativeSingleKeyConfirmed {
                return .redacted(attributedPeripheralUUID: uuid, reportID: reportID, timestamp: timestamp)
            }
            return .none
        }

        // Unattributed <private> (e.g. profile removed so bluetoothd also redacts device UUID)
        let eligibleTargets = targetsByUUID.values.filter { !$0.nativeSingleKeyConfirmed }
        let reportMatchesAnyLayout = eligibleTargets.contains { target in
            switch target.layout {
            case .auto:
                return reportID == 1 || reportID == 2
            case .indexedReport1:
                return reportID == 1
            case .consumerReport2:
                return reportID == 2
            }
        }
        guard reportMatchesAnyLayout else {
            return .none
        }
        let eligibleUUIDs = Set(eligibleTargets.map(\.peripheralUUID))
        for (uuid, timestamps) in recentActivityByPeripheral where !eligibleUUIDs.contains(uuid) {
            if timestamps.contains(where: { abs(timestamp.timeIntervalSince($0)) <= Self.activityWindow }) {
                return .none
            }
        }
        return .redacted(attributedPeripheralUUID: nil, reportID: reportID, timestamp: timestamp)
    }

    private mutating func applyTransition(
        peripheralUUID: UUID,
        reportID: UInt8,
        payloadLength: Int,
        newButtons: Set<String>,
        timestamp: Date
    ) -> BTLEServerCorrelatorOutcome {
        let previousButtons = heldByPeripheral[peripheralUUID]?.buttons ?? []
        let released = previousButtons.subtracting(newButtons).sorted()
        let pressed = newButtons.subtracting(previousButtons).sorted()

        if newButtons.isEmpty {
            heldByPeripheral.removeValue(forKey: peripheralUUID)
        } else if var existing = heldByPeripheral[peripheralUUID], existing.reportID == reportID {
            existing.buttons = newButtons
            existing.maxLength = max(existing.maxLength, payloadLength)
            existing.lastUpdatedAt = timestamp
            if previousButtons.isEmpty {
                existing.pressedAt = timestamp
                existing.tainted = false
            }
            heldByPeripheral[peripheralUUID] = existing
        } else {
            heldByPeripheral[peripheralUUID] = HeldState(
                reportID: reportID,
                buttons: newButtons,
                maxLength: payloadLength,
                pressedAt: timestamp,
                lastUpdatedAt: timestamp,
                tainted: false
            )
        }

        var events: [BTLERecoveredButtonEvent] = []
        events.reserveCapacity(released.count + pressed.count)
        for buttonID in released {
            events.append(BTLERecoveredButtonEvent(
                buttonID: buttonID,
                isDown: false,
                reportID: reportID,
                peripheralUUID: peripheralUUID,
                timestamp: timestamp
            ))
        }
        for buttonID in pressed {
            events.append(BTLERecoveredButtonEvent(
                buttonID: buttonID,
                isDown: true,
                reportID: reportID,
                peripheralUUID: peripheralUUID,
                timestamp: timestamp
            ))
        }

        if events.isEmpty {
            return .validReportNoButtonChange(
                peripheralUUID: peripheralUUID,
                reportID: reportID,
                timestamp: timestamp
            )
        }
        return .buttonEvents(events)
    }

    private func pendingDispatchIndicesInWindow(reportTimestamp: Date) -> [Int] {
        var result: [Int] = []
        for (idx, dispatch) in pendingDispatches.enumerated() {
            let delta = reportTimestamp.timeIntervalSince(dispatch.timestamp)
            if delta >= Self.minAttributionDelta && delta <= Self.maxAttributionDelta {
                result.append(idx)
            }
        }
        return result
    }

    private func hasOtherPeripheralActivity(excluding peripheralUUID: UUID, near timestamp: Date) -> Bool {
        for (uuid, timestamps) in recentActivityByPeripheral where uuid != peripheralUUID {
            if timestamps.contains(where: { abs(timestamp.timeIntervalSince($0)) <= Self.activityWindow }) {
                return true
            }
        }
        return false
    }

    private func hasUnattributedActivity(near timestamp: Date) -> Bool {
        guard let last = lastUnattributedReportAt else { return false }
        return abs(timestamp.timeIntervalSince(last)) <= Self.activityWindow
    }

    private mutating func taintAllHeldStates() {
        for key in heldByPeripheral.keys {
            heldByPeripheral[key]?.tainted = true
        }
    }

    private mutating func pruneStaleHolds(referenceTime: Date) {
        for (uuid, hold) in heldByPeripheral {
            let elapsed = referenceTime.timeIntervalSince(hold.pressedAt)
            if elapsed > Self.maxHeldDuration || elapsed < -Self.activityWindow {
                heldByPeripheral.removeValue(forKey: uuid)
            }
        }
    }

    private mutating func pruneOldDispatchesAndActivity(referenceTime: Date) {
        let cutoff = referenceTime.addingTimeInterval(-1.0)
        pendingDispatches.removeAll { $0.timestamp < cutoff }
        for (uuid, times) in recentActivityByPeripheral {
            let kept = times.filter { $0 >= cutoff }
            if kept.isEmpty {
                recentActivityByPeripheral.removeValue(forKey: uuid)
            } else {
                recentActivityByPeripheral[uuid] = kept
            }
        }
    }
}

// MARK: - Line Buffer for Streaming NDJSON

private struct NDJSONLineBuffer {
    private var buffer = Data()
    private let maxLineBytes: Int

    init(maxLineBytes: Int = 2 * 1024 * 1024) {
        self.maxLineBytes = maxLineBytes
    }

    mutating func append(_ chunk: Data) -> [Data] {
        buffer.append(chunk)
        var lines: [Data] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            var line = Data(buffer[..<newline])
            buffer.removeSubrange(...newline)
            if line.last == 0x0D {
                line.removeLast()
            }
            if !line.isEmpty && line.count <= maxLineBytes {
                lines.append(line)
            }
        }
        if buffer.count > maxLineBytes {
            buffer.removeAll(keepingCapacity: false)
        }
        return lines
    }

    mutating func reset() {
        buffer.removeAll(keepingCapacity: false)
    }
}

// MARK: - Live Process Manager

public final class BTLEServerLogRecovery {
    public static let defaultExecutableURL = URL(fileURLWithPath: "/usr/bin/log")
    public static let maxBackoffSeconds: TimeInterval = 30.0
    public static let defaultForceKillDelaySeconds: TimeInterval = 0.150
    public static let defaultUnattributedRedactedThrottleSeconds: TimeInterval = 10.0

    private var _onButtonEvent: ((BTLERecoveredButtonEvent) -> Void)?
    private var _onRedactedObserved: ((Bool) -> Void)?
    private var _onStateChange: ((BTLERecoveryState) -> Void)?

    public var onButtonEvent: ((BTLERecoveredButtonEvent) -> Void)? {
        get { queue.sync { _onButtonEvent } }
        set { queue.sync { _onButtonEvent = newValue } }
    }

    public var onRedactedObserved: ((Bool) -> Void)? {
        get { queue.sync { _onRedactedObserved } }
        set { queue.sync { _onRedactedObserved = newValue } }
    }

    public var onStateChange: ((BTLERecoveryState) -> Void)? {
        get { queue.sync { _onStateChange } }
        set { queue.sync { _onStateChange = newValue } }
    }

    private let queue = DispatchQueue(label: "local.kkvoice.btle-log-recovery")
    private let epochLock = NSLock()
    private var latestStopEpoch: UInt64 = 0
    private var activeStopEpoch: UInt64 = 0
    private let callbackQueue: DispatchQueue
    private let executableURL: URL
    private let argumentsBuilder: (String) -> [String]
    private let backoffUnitSeconds: TimeInterval
    private let forceKillDelaySeconds: TimeInterval
    private let unattributedRedactedThrottleSeconds: TimeInterval
    private let nowProvider: () -> Date

    private var correlator = BTLEServerReportCorrelator()
    private var lineBuffer = NDJSONLineBuffer()

    private var currentState: BTLERecoveryState = .disabled
    private var isStarted: Bool = false
    private var lastProfileStatus: BluetoothLoggingProfileStatus = .unknown
    private var redactedLatched: Bool = false
    private var lastUnattributedRedactedAt: Date?

    private var streamGeneration: UInt64 = 0
    private var restartCount: Int = 0
    private var restartWorkItem: DispatchWorkItem?
    private var process: Process?
    private var stdoutSource: DispatchSourceRead?
    private var stderrSource: DispatchSourceRead?
    private var stdoutReadFD: Int32 = -1

    private func currentStopEpoch() -> UInt64 {
        epochLock.lock()
        let value = latestStopEpoch
        epochLock.unlock()
        return value
    }

    private func incrementStopEpoch() -> UInt64 {
        epochLock.lock()
        latestStopEpoch &+= 1
        let value = latestStopEpoch
        epochLock.unlock()
        return value
    }

    public var state: BTLERecoveryState {
        queue.sync { currentState }
    }

    public var isRedactedLatched: Bool {
        queue.sync { redactedLatched }
    }

    public static func defaultArguments(for predicate: String) -> [String] {
        ["stream", "--style", "ndjson", "--level", "debug", "--predicate", predicate]
    }

    public init(
        executableURL: URL = BTLEServerLogRecovery.defaultExecutableURL,
        argumentsBuilder: @escaping (String) -> [String] = BTLEServerLogRecovery.defaultArguments,
        callbackQueue: DispatchQueue = .main,
        backoffUnitSeconds: TimeInterval = 1.0,
        forceKillDelaySeconds: TimeInterval = BTLEServerLogRecovery.defaultForceKillDelaySeconds,
        unattributedRedactedThrottleSeconds: TimeInterval = BTLEServerLogRecovery.defaultUnattributedRedactedThrottleSeconds,
        nowProvider: @escaping () -> Date = Date.init
    ) {
        self.executableURL = executableURL
        self.argumentsBuilder = argumentsBuilder
        self.callbackQueue = callbackQueue
        self.backoffUnitSeconds = backoffUnitSeconds
        self.forceKillDelaySeconds = forceKillDelaySeconds
        self.unattributedRedactedThrottleSeconds = unattributedRedactedThrottleSeconds
        self.nowProvider = nowProvider
    }

    deinit {
        streamGeneration &+= 1
        restartWorkItem?.cancel()
        restartWorkItem = nil
        stdoutSource?.cancel()
        stderrSource?.cancel()
        stdoutSource = nil
        stderrSource = nil
        stdoutReadFD = -1
        if let proc = process {
            process = nil
            Self.terminateProcessGracefully(proc, forceKillDelay: forceKillDelaySeconds)
        }
    }

    public func updateTarget(
        peripheralUUID: UUID?,
        layout: BTLERemoteReportLayout = .auto,
        nativeSingleKeyConfirmed: Bool = false
    ) {
        queue.async { [weak self] in
            guard let self else { return }
            self.correlator.updateTarget(
                peripheralUUID: peripheralUUID,
                layout: layout,
                nativeSingleKeyConfirmed: nativeSingleKeyConfirmed
            )
            if self.isStarted {
                self.reconcileLocked()
            }
        }
    }

    public func updateTargets(_ targets: [BTLERecoveryTarget]) {
        queue.async { [weak self] in
            guard let self else { return }
            self.correlator.updateTargets(targets)
            if self.isStarted {
                self.reconcileLocked()
            }
        }
    }

    public func start(profileStatus: BluetoothLoggingProfileStatus) {
        let epoch = currentStopEpoch()
        queue.async { [weak self] in
            guard let self else { return }
            self.activeStopEpoch = epoch
            self.isStarted = true
            self.lastProfileStatus = profileStatus
            self.reconcileLocked()
        }
    }

    public func stop(reasonState: BTLERecoveryState = .disabled) {
        let epoch = incrementStopEpoch()
        queue.async { [weak self] in
            guard let self else { return }
            self.activeStopEpoch = epoch
            self.isStarted = false
            self.restartCount = 0
            self.correlator.resetTransientState()
            self.teardownProcessLocked()
            self.transitionStateLocked(reasonState)
        }
    }

    public func clearRedactedLatch() {
        queue.async { [weak self] in
            guard let self else { return }
            self.redactedLatched = false
            self.lastUnattributedRedactedAt = nil
            if self.currentState == .pausedPrivateDataRedacted {
                if self.isStarted {
                    self.reconcileLocked()
                } else {
                    self.transitionStateLocked(.disabled)
                }
            }
        }
    }

    /// Feeds a single NDJSON line directly into the parser & correlator (useful for deterministic testing).
    public func ingestNDJSONLine(_ lineData: Data) {
        queue.async { [weak self] in
            self?.handleParsedLineLocked(lineData)
        }
    }

    // MARK: - Internal State Machine (runs on `queue`)

    private func reconcileLocked() {
        // Strictly fail-closed precondition gates
        if redactedLatched {
            teardownProcessLocked()
            transitionStateLocked(.pausedPrivateDataRedacted)
            return
        }

        guard lastProfileStatus == .installed else {
            teardownProcessLocked()
            transitionStateLocked(.waitingForProfile)
            return
        }

        if correlator.nativeSingleKeyConfirmed {
            teardownProcessLocked()
            transitionStateLocked(.disabled)
            return
        }

        guard correlator.hasEligibleActiveTarget else {
            teardownProcessLocked()
            transitionStateLocked(.waitingForRemote)
            return
        }

        if process?.isRunning == true {
            transitionStateLocked(.active)
            return
        }

        if restartWorkItem != nil {
            return
        }

        launchStreamLocked()
    }

    private func drainNonBlockingFDLocked(_ fd: Int32, onData: (Data) -> Void) -> Bool {
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while true {
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count > 0 {
                onData(Data(bytes: buffer, count: count))
                continue
            }
            if count == 0 {
                return true // EOF
            }
            if errno == EINTR {
                continue
            }
            if errno == EAGAIN || errno == EWOULDBLOCK {
                return false
            }
            return true // Treat fatal read error as EOF to stop source
        }
    }

    private func makePipeReadSourceLocked(
        readHandle: FileHandle,
        onData: @escaping (Data) -> Void,
        onCancel: @escaping () -> Void
    ) -> DispatchSourceRead {
        let fd = readHandle.fileDescriptor
        let flags = fcntl(fd, F_GETFL)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self, weak source] in
            guard let self, let source else { return }
            let reachedEOF = self.drainNonBlockingFDLocked(fd, onData: onData)
            if reachedEOF {
                source.cancel()
            }
        }
        source.setCancelHandler {
            try? readHandle.close()
            onCancel()
        }
        source.resume()
        return source
    }

    private func launchStreamLocked() {
        teardownProcessLocked()

        streamGeneration &+= 1
        let generation = streamGeneration
        lineBuffer.reset()

        let child = Process()
        let outPipe = Pipe()
        let errPipe = Pipe()
        child.executableURL = executableURL
        child.arguments = argumentsBuilder(BTLEServerLogParser.streamPredicate)
        child.standardOutput = outPipe
        child.standardError = errPipe

        child.terminationHandler = { [weak self] proc in
            self?.queue.async { [weak self] in
                guard let self, self.streamGeneration == generation else { return }
                if let outSource = self.stdoutSource, self.stdoutReadFD >= 0 {
                    let fd = self.stdoutReadFD
                    _ = self.drainNonBlockingFDLocked(fd) { chunk in
                        guard self.streamGeneration == generation else { return }
                        let lines = self.lineBuffer.append(chunk)
                        for line in lines {
                            self.handleParsedLineLocked(line)
                        }
                    }
                    self.stdoutSource = nil
                    self.stdoutReadFD = -1
                    outSource.cancel()
                }
                guard self.streamGeneration == generation else { return }
                self.stderrSource?.cancel()
                self.stderrSource = nil
                self.process = nil

                guard self.shouldKeepStreamingLocked() else { return }
                self.scheduleRestartLocked(reason: "log stream exited (\(proc.terminationStatus))")
            }
        }

        do {
            try child.run()
            try? outPipe.fileHandleForWriting.close()
            try? errPipe.fileHandleForWriting.close()

            let outReadHandle = outPipe.fileHandleForReading
            let errReadHandle = errPipe.fileHandleForReading
            let outFD = outReadHandle.fileDescriptor

            let outSource = makePipeReadSourceLocked(
                readHandle: outReadHandle,
                onData: { [weak self] chunk in
                    guard let self, self.streamGeneration == generation else { return }
                    let lines = self.lineBuffer.append(chunk)
                    for line in lines {
                        self.handleParsedLineLocked(line)
                    }
                },
                onCancel: { [weak self] in
                    guard let self, self.streamGeneration == generation else { return }
                    self.stdoutSource = nil
                    self.stdoutReadFD = -1
                }
            )

            let errSource = makePipeReadSourceLocked(
                readHandle: errReadHandle,
                onData: { _ in },
                onCancel: { [weak self] in
                    guard let self, self.streamGeneration == generation else { return }
                    self.stderrSource = nil
                }
            )

            process = child
            stdoutSource = outSource
            stderrSource = errSource
            stdoutReadFD = outFD
            transitionStateLocked(.active)
        } catch {
            try? outPipe.fileHandleForWriting.close()
            try? errPipe.fileHandleForWriting.close()
            try? outPipe.fileHandleForReading.close()
            try? errPipe.fileHandleForReading.close()
            scheduleRestartLocked(reason: error.localizedDescription)
        }
    }

    private func shouldKeepStreamingLocked() -> Bool {
        isStarted
            && !redactedLatched
            && lastProfileStatus == .installed
            && !correlator.nativeSingleKeyConfirmed
            && correlator.hasEligibleActiveTarget
    }

    private func scheduleRestartLocked(reason: String) {
        restartWorkItem?.cancel()
        restartCount += 1
        let delay = Self.restartBackoffDelay(forRestartCount: restartCount, unitSeconds: backoffUnitSeconds)
        transitionStateLocked(.error(reason))

        let expectedGeneration = streamGeneration
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.restartWorkItem = nil
            guard self.streamGeneration == expectedGeneration, self.shouldKeepStreamingLocked() else {
                return
            }
            self.launchStreamLocked()
        }
        restartWorkItem = item
        queue.asyncAfter(deadline: .now() + delay, execute: item)
    }

    public static func restartBackoffDelay(forRestartCount count: Int, unitSeconds: TimeInterval = 1.0) -> TimeInterval {
        guard count > 0 else { return 0 }
        return min(maxBackoffSeconds, Double(count) * unitSeconds)
    }

    private func teardownProcessLocked() {
        streamGeneration &+= 1
        restartWorkItem?.cancel()
        restartWorkItem = nil

        let outSource = stdoutSource
        let errSource = stderrSource
        stdoutSource = nil
        stderrSource = nil
        stdoutReadFD = -1

        let proc = process
        process = nil

        outSource?.cancel()
        errSource?.cancel()

        if let proc {
            Self.terminateProcessGracefully(proc, forceKillDelay: forceKillDelaySeconds)
        }
    }

    private static func terminateProcessGracefully(_ process: Process, forceKillDelay: TimeInterval) {
        let pid = process.processIdentifier
        if process.isRunning {
            process.terminate()
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + forceKillDelay) {
            if process.isRunning && pid > 0 {
                kill(pid, SIGKILL)
            }
            if process.isRunning {
                process.waitUntilExit()
            }
        }
    }

    private func handleParsedLineLocked(_ lineData: Data) {
        guard let entry = BTLEServerLogParser.parseLine(lineData) else { return }
        let outcome = correlator.process(entry)

        switch outcome {
        case .none:
            break
        case let .buttonEvents(events):
            restartCount = 0
            let callback = _onButtonEvent
            callbackQueue.async {
                for event in events {
                    callback?(event)
                }
            }
        case .validReportNoButtonChange:
            restartCount = 0
        case let .redacted(attributedUUID, _, _):
            if attributedUUID != nil {
                redactedLatched = true
                isStarted = false
                teardownProcessLocked()
                transitionStateLocked(.pausedPrivateDataRedacted)
                let callback = _onRedactedObserved
                callbackQueue.async {
                    callback?(true)
                }
            } else {
                let now = nowProvider()
                if let last = lastUnattributedRedactedAt,
                   now.timeIntervalSince(last) < unattributedRedactedThrottleSeconds {
                    return
                }
                lastUnattributedRedactedAt = now
                let callback = _onRedactedObserved
                callbackQueue.async {
                    callback?(false)
                }
            }
        }
    }

    private func transitionStateLocked(_ next: BTLERecoveryState) {
        guard currentState != next else { return }
        currentState = next
        let callback = _onStateChange
        let epoch = activeStopEpoch
        callbackQueue.async { [weak self] in
            guard let self, self.currentStopEpoch() == epoch else { return }
            callback?(next)
        }
    }
}
