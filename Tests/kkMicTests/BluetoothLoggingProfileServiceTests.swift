import Foundation
import XCTest
@testable import kkMic

final class BluetoothLoggingProfileServiceTests: XCTestCase {

    // MARK: - Bundled .mobileconfig Validation

    func testBundledMobileconfigExistsAndHasStrictMinimalPrivacyScope() throws {
        let service = BluetoothLoggingProfileService()
        let url = try XCTUnwrap(service.bundledProfileURL(), "Expected bundled kkMic-Bluetooth-Logging.mobileconfig")
        XCTAssertEqual(url.lastPathComponent, BluetoothLoggingProfileService.profileFilename)

        let data = try Data(contentsOf: url)
        let plist = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        )

        XCTAssertEqual(plist["PayloadType"] as? String, "Configuration")
        XCTAssertEqual(plist["PayloadScope"] as? String, "System")
        XCTAssertEqual(plist["PayloadRemovalDisallowed"] as? Bool, false)
        XCTAssertEqual(plist["PayloadVersion"] as? Int, 1)
        XCTAssertEqual(plist["PayloadIdentifier"] as? String, BluetoothLoggingProfileService.profilePayloadIdentifier)
        XCTAssertNotNil(UUID(uuidString: try XCTUnwrap(plist["PayloadUUID"] as? String)))

        let content = try XCTUnwrap(plist["PayloadContent"] as? [[String: Any]])
        XCTAssertEqual(content.count, 1)

        let payload = content[0]
        XCTAssertEqual(payload["PayloadType"] as? String, "com.apple.system.logging")
        XCTAssertEqual(payload["PayloadVersion"] as? Int, 1)
        XCTAssertEqual(payload["PayloadEnabled"] as? Bool, true)
        XCTAssertEqual(payload["PayloadIdentifier"] as? String, "local.kkvoice.bluetooth-logging.payload")
        XCTAssertNotNil(UUID(uuidString: try XCTUnwrap(payload["PayloadUUID"] as? String)))
        XCTAssertNotEqual(payload["PayloadUUID"] as? String, plist["PayloadUUID"] as? String)

        // Must NOT set global System private data logging
        XCTAssertNil(payload["System"])

        let subsystems = try XCTUnwrap(payload["Subsystems"] as? [String: Any])
        XCTAssertEqual(Array(subsystems.keys), ["com.apple.bluetooth"])

        let bt = try XCTUnwrap(subsystems["com.apple.bluetooth"] as? [String: Any])
        XCTAssertEqual(Array(bt.keys), ["DEFAULT-OPTIONS"])

        let defaults = try XCTUnwrap(bt["DEFAULT-OPTIONS"] as? [String: Any])
        XCTAssertEqual(defaults["Enable-Private-Data"] as? Bool, true)

        let level = try XCTUnwrap(defaults["Level"] as? [String: Any])
        XCTAssertEqual(level["Enable"] as? String, "Debug")
        // Zero disk persistence
        XCTAssertNil(level["Persist"])
    }

    func testBundledMobileconfigPassesPlutilLint() throws {
        let service = BluetoothLoggingProfileService()
        let url = try XCTUnwrap(service.bundledProfileURL())

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/plutil")
        process.arguments = ["-lint", url.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "plutil -lint failed for \(url.path)")
    }

    // MARK: - system_profiler XML Parsing (Dictionary & OpenStep / XML String Payloads)

    func testSystemProfilerDetectsInstalledFromDictionaryPayload() throws {
        let payloadDict: [String: Any] = [
            "Subsystems": [
                "com.apple.bluetooth": [
                    "DEFAULT-OPTIONS": [
                        "Enable-Private-Data": true,
                        "Level": ["Enable": "Debug"]
                    ]
                ]
            ]
        ]
        let xml = try makeSystemProfilerXML(payloadData: payloadDict)
        XCTAssertEqual(BluetoothLoggingProfileService.parseSystemProfilerXML(xml), .installed)
    }

    func testSystemProfilerDetectsInstalledFromOpenStepPlistStringAndBTLEServerCategory() throws {
        let openStep = """
        {
            Subsystems = {
                "com.apple.bluetooth" = {
                    BTLEServer = {
                        "Enable-Private-Data" = 1;
                        Level = {
                            Enable = debug;
                        };
                    };
                };
            };
        }
        """
        let xml = try makeSystemProfilerXML(payloadData: openStep)
        XCTAssertEqual(BluetoothLoggingProfileService.parseSystemProfilerXML(xml), .installed)
    }

    func testSystemProfilerDetectsInstalledFromEmbeddedXMLPlistStringWithStringTruthy() throws {
        let innerDict: [String: Any] = [
            "Subsystems": [
                "com.apple.bluetooth": [
                    "DEFAULT-OPTIONS": [
                        "Enable-Private-Data": "yes",
                        "Level": ["Enable": "DEBUG"]
                    ]
                ]
            ]
        ]
        let innerXMLData = try PropertyListSerialization.data(fromPropertyList: innerDict, format: .xml, options: 0)
        let innerXMLString = try XCTUnwrap(String(data: innerXMLData, encoding: .utf8))

        let xml = try makeSystemProfilerXML(payloadData: innerXMLString)
        XCTAssertEqual(BluetoothLoggingProfileService.parseSystemProfilerXML(xml), .installed)
    }

    func testSystemProfilerReturnsNotInstalledWhenPrivateDataOrDebugMissing() throws {
        let missingPrivateData: [String: Any] = [
            "Subsystems": [
                "com.apple.bluetooth": [
                    "DEFAULT-OPTIONS": [
                        "Enable-Private-Data": false,
                        "Level": ["Enable": "Debug"]
                    ]
                ]
            ]
        ]
        let xml1 = try makeSystemProfilerXML(payloadData: missingPrivateData)
        XCTAssertEqual(BluetoothLoggingProfileService.parseSystemProfilerXML(xml1), .notInstalled)

        let wrongLevel: [String: Any] = [
            "Subsystems": [
                "com.apple.bluetooth": [
                    "DEFAULT-OPTIONS": [
                        "Enable-Private-Data": true,
                        "Level": ["Enable": "Info"]
                    ]
                ]
            ]
        ]
        let xml2 = try makeSystemProfilerXML(payloadData: wrongLevel)
        XCTAssertEqual(BluetoothLoggingProfileService.parseSystemProfilerXML(xml2), .notInstalled)

        // Empty profiles list in SPConfigurationProfileDataType
        let empty: [[String: Any]] = [
            ["_dataType": "SPConfigurationProfileDataType", "_items": []]
        ]
        let xml3 = try PropertyListSerialization.data(fromPropertyList: empty, format: .xml, options: 0)
        XCTAssertEqual(BluetoothLoggingProfileService.parseSystemProfilerXML(xml3), .notInstalled)
    }

    func testSystemProfilerReturnsUnknownOnMalformedPayloadData() throws {
        let xml = try makeSystemProfilerXML(payloadData: "not a valid plist {{{")
        XCTAssertEqual(BluetoothLoggingProfileService.parseSystemProfilerXML(xml), .unknown)

        XCTAssertEqual(BluetoothLoggingProfileService.parseSystemProfilerXML(Data("garbage".utf8)), .unknown)

        let unexpectedShape: [[String: Any]] = [
            ["_dataType": "SPConfigurationProfileDataType", "_items": "not-an-array"]
        ]
        let xmlBadShape = try PropertyListSerialization.data(fromPropertyList: unexpectedShape, format: .xml, options: 0)
        XCTAssertEqual(BluetoothLoggingProfileService.parseSystemProfilerXML(xmlBadShape), .unknown)
    }

    // MARK: - profiles list Fallback & Non-Root _computerlevel Rule

    func testProfilesListEnforcesNonRootComputerLevelRule() throws {
        // Non-root `profiles list -output stdout-xml` omits `_computerlevel` when unprivileged
        let withoutComputerLevel: [String: Any] = [
            "user501": []
        ]
        let dataMissing = try PropertyListSerialization.data(fromPropertyList: withoutComputerLevel, format: .xml, options: 0)
        XCTAssertEqual(BluetoothLoggingProfileService.parseProfilesListXML(dataMissing), .unknown)

        // When `_computerlevel` is present and no matching logging payload exists -> `.notInstalled`
        let withEmptyComputerLevel: [String: Any] = [
            "_computerlevel": []
        ]
        let dataPresent = try PropertyListSerialization.data(fromPropertyList: withEmptyComputerLevel, format: .xml, options: 0)
        XCTAssertEqual(BluetoothLoggingProfileService.parseProfilesListXML(dataPresent), .notInstalled)
    }

    func testProfilesListDetectsInstalledPayload() throws {
        let plist: [String: Any] = [
            "_computerlevel": [
                [
                    "ProfileIdentifier": "local.kkvoice.bluetooth-logging",
                    "ProfileItems": [
                        [
                            "PayloadType": "com.apple.system.logging",
                            "PayloadContent": [
                                "Subsystems": [
                                    "com.apple.bluetooth": [
                                        "DEFAULT-OPTIONS": [
                                            "Enable-Private-Data": true,
                                            "Level": ["Enable": "Debug"]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        XCTAssertEqual(BluetoothLoggingProfileService.parseProfilesListXML(data), .installed)
    }

    // MARK: - Service Check Orchestration & Fallback

    func testCheckStatusFallsBackToProfilesWhenSystemProfilerTimesOutOrUnknown() async throws {
        let profilesPlist: [String: Any] = [
            "_computerlevel": [
                [
                    "ProfileItems": [
                        [
                            "PayloadType": "com.apple.system.logging",
                            "PayloadContent": [
                                "Subsystems": [
                                    "com.apple.bluetooth": [
                                        "DEFAULT-OPTIONS": [
                                            "Enable-Private-Data": "true",
                                            "Level": ["Enable": "Debug"]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
        let profilesData = try PropertyListSerialization.data(fromPropertyList: profilesPlist, format: .xml, options: 0)

        let commandsRun = LockedBox<[String]>([])
        let service = BluetoothLoggingProfileService(
            commandRunner: { executable, _, _, _ in
                commandsRun.withLock { $0.append(executable) }
                if executable == "/usr/sbin/system_profiler" {
                    return BluetoothLoggingProfileCommandResult(exitCode: -1, stdout: Data(), timedOut: true)
                }
                return BluetoothLoggingProfileCommandResult(exitCode: 0, stdout: profilesData)
            }
        )

        let status = await service.checkStatus()
        XCTAssertEqual(status, .installed)
        XCTAssertEqual(commandsRun.value, ["/usr/sbin/system_profiler", "/usr/bin/profiles"])
    }

    func testCheckStatusDoesNotCallFallbackWhenSystemProfilerReturnsNotInstalled() async throws {
        let empty: [[String: Any]] = [
            ["_dataType": "SPConfigurationProfileDataType", "_items": []]
        ]
        let xml = try PropertyListSerialization.data(fromPropertyList: empty, format: .xml, options: 0)
        let commandsRun = LockedBox<[String]>([])

        let service = BluetoothLoggingProfileService(
            commandRunner: { executable, _, _, _ in
                commandsRun.withLock { $0.append(executable) }
                return BluetoothLoggingProfileCommandResult(exitCode: 0, stdout: xml)
            }
        )

        let status = await service.checkStatus()
        XCTAssertEqual(status, .notInstalled)
        XCTAssertEqual(commandsRun.value, ["/usr/sbin/system_profiler"])
    }

    // MARK: - Open Profile & Device Management Settings

    func testOpenBundledProfileStagesCopyAndOpensSettingsWithFallback() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let source = tempDir.appendingPathComponent("source.mobileconfig")
        try Data("<plist/>".utf8).write(to: source)
        let stagingDir = tempDir.appendingPathComponent("staging", isDirectory: true)

        let openedURLs = LockedBox<[URL]>([])
        let service = BluetoothLoggingProfileService(
            profileURLProvider: { source },
            urlOpener: { url in
                openedURLs.withLock { $0.append(url) }
                // Simulate primary System Settings URL failing so fallback is exercised
                if url.absoluteString == BluetoothLoggingProfileService.primarySettingsURLString {
                    return false
                }
                return true
            },
            stagingDirectoryURL: stagingDir
        )

        XCTAssertTrue(service.openBundledProfile())
        let urls = openedURLs.value
        XCTAssertEqual(urls.count, 3)
        XCTAssertEqual(urls[0].lastPathComponent, BluetoothLoggingProfileService.profileFilename)
        XCTAssertTrue(FileManager.default.fileExists(atPath: urls[0].path))
        XCTAssertEqual(urls[1].absoluteString, BluetoothLoggingProfileService.primarySettingsURLString)
        XCTAssertEqual(urls[2].absoluteString, BluetoothLoggingProfileService.fallbackSettingsURLString)
    }

    func testDefaultCommandRunnerEnforcesTimeoutAndOutputCap() async {
        let timeoutResult = await BluetoothLoggingProfileService.defaultRunCommand(
            executablePath: "/bin/sleep",
            arguments: ["5"],
            timeout: 0.2,
            maxOutputBytes: 1024
        )
        XCTAssertTrue(timeoutResult.timedOut)

        let capResult = await BluetoothLoggingProfileService.defaultRunCommand(
            executablePath: "/bin/sh",
            arguments: ["-c", "dd if=/dev/zero bs=1024 count=32 2>/dev/null"],
            timeout: 2.0,
            maxOutputBytes: 4096
        )
        XCTAssertTrue(capResult.exceededLimit)
    }

    // MARK: - Helpers

    private func makeSystemProfilerXML(payloadData: Any) throws -> Data {
        let plist: [[String: Any]] = [
            [
                "_dataType": "SPConfigurationProfileDataType",
                "_items": [
                    [
                        "_name": "spconfigprofile_section_device",
                        "_items": [
                            [
                                "_name": "kkMic Bluetooth Logging",
                                "_items": [
                                    [
                                        "_name": "com.apple.system.logging",
                                        "spconfigprofile_payload_data": payloadData
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
        return try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    }
}

private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Value

    init(_ value: Value) {
        self.storage = value
    }

    var value: Value {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func withLock(_ body: (inout Value) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        body(&storage)
    }
}
