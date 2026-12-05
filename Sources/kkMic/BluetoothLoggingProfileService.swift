import AppKit
import Foundation

public enum BluetoothLoggingProfileStatus: String, Equatable, Sendable {
    case installed
    case notInstalled
    case unknown
}

public struct BluetoothLoggingProfileCommandResult: Equatable, Sendable {
    public let exitCode: Int32
    public let stdout: Data
    public let stderr: Data
    public let timedOut: Bool
    public let exceededLimit: Bool

    public init(
        exitCode: Int32,
        stdout: Data,
        stderr: Data = Data(),
        timedOut: Bool = false,
        exceededLimit: Bool = false
    ) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.timedOut = timedOut
        self.exceededLimit = exceededLimit
    }
}

public final class BluetoothLoggingProfileService: Sendable {
    public static let profileFilename = "kkMic-Bluetooth-Logging.mobileconfig"
    public static let profilePayloadIdentifier = "local.kkvoice.bluetooth-logging"
    public static let commandTimeoutSeconds: TimeInterval = 5.0
    public static let maxStdoutBytes: Int = 8 * 1024 * 1024

    public static let primarySettingsURLString = "x-apple.systempreferences:com.apple.Profiles-Settings.extension"
    public static let fallbackSettingsURLString = "x-apple.systempreferences:com.apple.preference.profiles"

    public var profileFilename: String { Self.profileFilename }
    public var profilePayloadIdentifier: String { Self.profilePayloadIdentifier }

    public typealias CommandRunner = @Sendable (
        _ executablePath: String,
        _ arguments: [String],
        _ timeout: TimeInterval,
        _ maxOutputBytes: Int
    ) async -> BluetoothLoggingProfileCommandResult

    private let profileURLProvider: @Sendable () -> URL?
    private let commandRunner: CommandRunner
    private let urlOpener: @Sendable (URL) -> Bool
    private let stagingDirectoryURL: URL?

    public init(
        profileURLProvider: @escaping @Sendable () -> URL? = BluetoothLoggingProfileService.defaultBundledProfileURL,
        commandRunner: @escaping CommandRunner = BluetoothLoggingProfileService.defaultRunCommand,
        urlOpener: @escaping @Sendable (URL) -> Bool = { url in NSWorkspace.shared.open(url) },
        stagingDirectoryURL: URL? = nil
    ) {
        self.profileURLProvider = profileURLProvider
        self.commandRunner = commandRunner
        self.urlOpener = urlOpener
        self.stagingDirectoryURL = stagingDirectoryURL
    }

    public func bundledProfileURL() -> URL? {
        profileURLProvider()
    }

    public func checkStatus() async -> BluetoothLoggingProfileStatus {
        let primary = await commandRunner(
            "/usr/sbin/system_profiler",
            ["SPConfigurationProfileDataType", "-xml"],
            Self.commandTimeoutSeconds,
            Self.maxStdoutBytes
        )
        if !primary.timedOut && !primary.exceededLimit && primary.exitCode == 0 && !primary.stdout.isEmpty {
            let status = Self.parseSystemProfilerXML(primary.stdout)
            if status != .unknown {
                return status
            }
        }

        let fallback = await commandRunner(
            "/usr/bin/profiles",
            ["list", "-output", "stdout-xml"],
            Self.commandTimeoutSeconds,
            Self.maxStdoutBytes
        )
        if !fallback.timedOut && !fallback.exceededLimit && fallback.exitCode == 0 && !fallback.stdout.isEmpty {
            return Self.parseProfilesListXML(fallback.stdout)
        }

        return .unknown
    }

    @discardableResult
    public func openBundledProfile() -> Bool {
        guard let sourceURL = bundledProfileURL() else {
            return false
        }
        let targetURL = stageProfileCopyIfPossible(from: sourceURL)
        let openedProfile = urlOpener(targetURL)
        if openedProfile {
            _ = openDeviceManagementSettings()
        }
        return openedProfile
    }

    @discardableResult
    public func openDeviceManagementSettings() -> Bool {
        if let primary = URL(string: Self.primarySettingsURLString), urlOpener(primary) {
            return true
        }
        if let fallback = URL(string: Self.fallbackSettingsURLString), urlOpener(fallback) {
            return true
        }
        return false
    }

    // MARK: - Default Resource Resolution

    @Sendable
    public static func defaultBundledProfileURL() -> URL? {
        let fm = FileManager.default
        if let resourceURL = Bundle.main.resourceURL {
            let bundled = resourceURL.appendingPathComponent(profileFilename)
            if fm.fileExists(atPath: bundled.path) {
                return bundled
            }
        }

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let candidates = [
            repoRoot.appendingPathComponent("Native/Assets/\(profileFilename)"),
            repoRoot.appendingPathComponent("dist/kkMic.app/Contents/Resources/\(profileFilename)")
        ]
        for candidate in candidates where fm.fileExists(atPath: candidate.path) {
            return candidate
        }
        return nil
    }

    private func stageProfileCopyIfPossible(from sourceURL: URL) -> URL {
        let fm = FileManager.default
        let baseDir = stagingDirectoryURL ?? fm.temporaryDirectory.appendingPathComponent("kkMic-Profiles", isDirectory: true)
        do {
            try fm.createDirectory(at: baseDir, withIntermediateDirectories: true)
            let destination = baseDir.appendingPathComponent(Self.profileFilename)
            if sourceURL.standardizedFileURL == destination.standardizedFileURL {
                return sourceURL
            }
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.copyItem(at: sourceURL, to: destination)
            return destination
        } catch {
            return sourceURL
        }
    }

    // MARK: - Plist Parsing (Non-Root Detection)

    private enum PayloadEvaluation {
        case enabled
        case notEnabled
        case indeterminate
    }

    public static func parseSystemProfilerXML(_ data: Data) -> BluetoothLoggingProfileStatus {
        guard let root = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let entries = root as? [Any] else {
            return .unknown
        }

        var sawProfileSection = false
        var sawIndeterminate = false

        for entryObj in entries {
            guard let entry = entryObj as? [String: Any] else {
                sawIndeterminate = true
                continue
            }
            guard (entry["_dataType"] as? String) == "SPConfigurationProfileDataType" else {
                continue
            }
            sawProfileSection = true

            guard let rawScopes = entry["_items"] else {
                continue
            }
            guard let scopes = rawScopes as? [Any] else {
                sawIndeterminate = true
                continue
            }

            for scopeObj in scopes {
                guard let scope = scopeObj as? [String: Any] else {
                    sawIndeterminate = true
                    continue
                }
                guard let rawProfiles = scope["_items"] else {
                    continue
                }
                guard let profiles = rawProfiles as? [Any] else {
                    sawIndeterminate = true
                    continue
                }

                for profileObj in profiles {
                    guard let profile = profileObj as? [String: Any] else {
                        sawIndeterminate = true
                        continue
                    }
                    guard let rawPayloads = profile["_items"] else {
                        continue
                    }
                    guard let payloads = rawPayloads as? [Any] else {
                        sawIndeterminate = true
                        continue
                    }

                    for payloadObj in payloads {
                        guard let payload = payloadObj as? [String: Any] else {
                            sawIndeterminate = true
                            continue
                        }
                        let payloadName = (payload["_name"] as? String)
                            ?? (payload["spconfigprofile_payload_type"] as? String)
                        guard payloadName == "com.apple.system.logging" else {
                            continue
                        }

                        guard let payloadDict = decodePayloadDictionary(payload["spconfigprofile_payload_data"]) else {
                            sawIndeterminate = true
                            continue
                        }

                        switch evaluateLoggingPayload(payloadDict) {
                        case .enabled:
                            return .installed
                        case .notEnabled:
                            break
                        case .indeterminate:
                            sawIndeterminate = true
                        }
                    }
                }
            }
        }

        if !sawProfileSection || sawIndeterminate {
            return .unknown
        }
        return .notInstalled
    }

    public static func parseProfilesListXML(_ data: Data) -> BluetoothLoggingProfileStatus {
        guard let root = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = root as? [String: Any] else {
            return .unknown
        }

        let hasComputerLevel = dict["_computerlevel"] != nil
        var sawIndeterminate = false

        for (key, value) in dict {
            guard let profiles = value as? [Any] else {
                if key == "_computerlevel" {
                    sawIndeterminate = true
                }
                continue
            }

            for profileObj in profiles {
                guard let profile = profileObj as? [String: Any] else {
                    sawIndeterminate = true
                    continue
                }
                guard let rawItems = profile["ProfileItems"] else {
                    continue
                }
                guard let items = rawItems as? [Any] else {
                    sawIndeterminate = true
                    continue
                }

                for itemObj in items {
                    guard let item = itemObj as? [String: Any] else {
                        sawIndeterminate = true
                        continue
                    }
                    guard (item["PayloadType"] as? String) == "com.apple.system.logging" else {
                        continue
                    }
                    guard let payloadDict = decodePayloadDictionary(item["PayloadContent"]) else {
                        sawIndeterminate = true
                        continue
                    }
                    switch evaluateLoggingPayload(payloadDict) {
                    case .enabled:
                        return .installed
                    case .notEnabled:
                        break
                    case .indeterminate:
                        sawIndeterminate = true
                    }
                }
            }
        }

        if sawIndeterminate {
            return .unknown
        }
        return hasComputerLevel ? .notInstalled : .unknown
    }

    private static func decodePayloadDictionary(_ raw: Any?) -> [String: Any]? {
        if let dict = raw as? [String: Any] {
            return dict
        }
        if let text = raw as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  let data = trimmed.data(using: .utf8),
                  let parsed = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
                  let dict = parsed as? [String: Any] else {
                return nil
            }
            return dict
        }
        if let rawData = raw as? Data {
            guard let parsed = try? PropertyListSerialization.propertyList(from: rawData, options: [], format: nil),
                  let dict = parsed as? [String: Any] else {
                return nil
            }
            return dict
        }
        return nil
    }

    private static func evaluateLoggingPayload(_ dict: [String: Any]) -> PayloadEvaluation {
        guard let rawSubsystems = dict["Subsystems"] else {
            return .notEnabled
        }
        guard let subsystems = rawSubsystems as? [String: Any] else {
            return .indeterminate
        }
        guard let rawBluetooth = subsystems["com.apple.bluetooth"] else {
            return .notEnabled
        }
        guard let bluetooth = rawBluetooth as? [String: Any] else {
            return .indeterminate
        }

        var sawIndeterminate = false
        for categoryKey in ["DEFAULT-OPTIONS", "BTLEServer"] {
            guard let rawCategory = bluetooth[categoryKey] else {
                continue
            }
            guard let category = rawCategory as? [String: Any] else {
                sawIndeterminate = true
                continue
            }

            let privateEnabled = isTruthy(category["Enable-Private-Data"])
            guard let rawLevel = category["Level"] else {
                continue
            }
            guard let level = rawLevel as? [String: Any] else {
                sawIndeterminate = true
                continue
            }
            let enableLevel = (level["Enable"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()

            if privateEnabled && enableLevel == "debug" {
                return .enabled
            }
        }

        return sawIndeterminate ? .indeterminate : .notEnabled
    }

    private static func isTruthy(_ value: Any?) -> Bool {
        if let boolValue = value as? Bool {
            return boolValue
        }
        if let number = value as? NSNumber {
            return number.intValue != 0
        }
        if let string = value as? String {
            switch string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "1", "true", "yes":
                return true
            default:
                return false
            }
        }
        return false
    }

    // MARK: - Default Bounded Subprocess Runner

    private final class CommandStateBox: @unchecked Sendable {
        private let lock = NSLock()
        private var stdout = Data()
        private var stderr = Data()
        private var timedOut = false
        private var exceededLimit = false
        private var finished = false
        private var continuation: CheckedContinuation<BluetoothLoggingProfileCommandResult, Never>?

        func setContinuation(_ cont: CheckedContinuation<BluetoothLoggingProfileCommandResult, Never>) {
            lock.lock()
            continuation = cont
            lock.unlock()
        }

        func appendStdout(_ chunk: Data, limit: Int) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !finished else { return false }
            if stdout.count + chunk.count > limit {
                exceededLimit = true
                return true
            }
            stdout.append(chunk)
            return false
        }

        func appendStderr(_ chunk: Data, limit: Int) {
            lock.lock()
            defer { lock.unlock() }
            guard !finished, stderr.count < limit else { return }
            let remaining = limit - stderr.count
            stderr.append(chunk.prefix(remaining))
        }

        func markTimedOut() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if finished { return false }
            timedOut = true
            return true
        }

        func finish(exitCode: Int32, trailingStdout: Data = Data(), limit: Int) {
            let cont: CheckedContinuation<BluetoothLoggingProfileCommandResult, Never>?
            let result: BluetoothLoggingProfileCommandResult
            lock.lock()
            if finished {
                lock.unlock()
                return
            }
            finished = true
            if !trailingStdout.isEmpty && !exceededLimit {
                if stdout.count + trailingStdout.count > limit {
                    exceededLimit = true
                } else {
                    stdout.append(trailingStdout)
                }
            }
            result = BluetoothLoggingProfileCommandResult(
                exitCode: exitCode,
                stdout: stdout,
                stderr: stderr,
                timedOut: timedOut,
                exceededLimit: exceededLimit
            )
            cont = continuation
            continuation = nil
            lock.unlock()
            cont?.resume(returning: result)
        }
    }

    @Sendable
    public static func defaultRunCommand(
        executablePath: String,
        arguments: [String],
        timeout: TimeInterval,
        maxOutputBytes: Int
    ) async -> BluetoothLoggingProfileCommandResult {
        await withCheckedContinuation { continuation in
            let state = CommandStateBox()
            state.setContinuation(continuation)

            let process = Process()
            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.executableURL = URL(fileURLWithPath: executablePath)
            process.arguments = arguments
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            let timeoutWork = DispatchWorkItem { [weak process] in
                guard state.markTimedOut(), let process else { return }
                let pid = process.processIdentifier
                if process.isRunning {
                    process.terminate()
                }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.15) {
                    if process.isRunning && pid > 0 {
                        kill(pid, SIGKILL)
                    }
                }
            }

            stdoutPipe.fileHandleForReading.readabilityHandler = { [weak process] handle in
                let chunk = handle.availableData
                if chunk.isEmpty {
                    handle.readabilityHandler = nil
                    return
                }
                if state.appendStdout(chunk, limit: maxOutputBytes) {
                    handle.readabilityHandler = nil
                    if let process, process.isRunning {
                        process.terminate()
                    }
                }
            }

            stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                if chunk.isEmpty {
                    handle.readabilityHandler = nil
                    return
                }
                state.appendStderr(chunk, limit: 256 * 1024)
            }

            process.terminationHandler = { proc in
                timeoutWork.cancel()
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                let remaining = (try? stdoutPipe.fileHandleForReading.readToEnd()) ?? Data()
                try? stdoutPipe.fileHandleForReading.close()
                try? stderrPipe.fileHandleForReading.close()
                state.finish(exitCode: proc.terminationStatus, trailingStdout: remaining, limit: maxOutputBytes)
            }

            do {
                try process.run()
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: timeoutWork)
            } catch {
                timeoutWork.cancel()
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                state.finish(exitCode: -1, limit: maxOutputBytes)
            }
        }
    }
}
