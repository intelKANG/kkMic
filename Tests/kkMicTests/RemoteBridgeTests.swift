import XCTest
@testable import kkMic

final class RemoteBridgeTests: XCTestCase {
    func testDecoderHandlesPartialMultipleAndMalformedLines() {
        var decoder = JSONLineDecoder()
        XCTAssertTrue(decoder.append(Data("{\"type\":\"rea".utf8)).isEmpty)
        let result = decoder.append(Data("dy\"}\nnot-json\n{\"type\":\"next\"}\n".utf8))
        XCTAssertEqual(result.compactMap { $0["type"] as? String }, ["ready", "next"])
    }

    func testOversizedFrameDropsAllFragmentsUntilNewline() {
        var decoder = JSONLineDecoder()
        let overLimit = Data(repeating: 65, count: 2 * 1024 * 1024 + 1)
        XCTAssertTrue(decoder.append(overLimit).isEmpty)
        let messages = decoder.append(Data(#"{"type":"partial"}"#.utf8) + Data("\n{\"type\":\"ready\"}\n".utf8))
        XCTAssertEqual(messages.compactMap { $0["type"] as? String }, ["ready"])
        _ = decoder.append(overLimit)
        decoder.reset()
        XCTAssertEqual(decoder.append(Data("{}\n".utf8)).count, 1)
    }

    func testHelperLifecycleWithFakeProcess() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let executable = directory.appendingPathComponent("fake-helper")
        let script = """
        #!/bin/sh
        while IFS= read -r line; do
          case "$line" in
            *configure*) printf '{"type":"configured"}\\n{"type":"late_press"}\\n' ;;
            *shutdown*) printf '{"type":"helper_stopped"}\\n'; exit 0 ;;
          esac
        done
        """
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let configured = expectation(description: "helper configured")
        let exited = expectation(description: "helper stopped")
        let bridge = RemoteBridge()
        bridge.onMessage = { message in
            switch message["type"] as? String {
            case "configured": configured.fulfill(); bridge.stop()
            case "late_press": XCTFail("Do not forward the rest of a batch after stopping")
            case "helper_process_exited": exited.fulfill()
            default: break
            }
        }
        try bridge.start(helperURL: executable)
        wait(for: [configured, exited], timeout: 4)
    }
    func testConfiguredKeyboardChordIsDeliveredToHelper() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let executable = directory.appendingPathComponent("fake-helper")
        let capture = directory.appendingPathComponent("config.json")
        let script = """
        #!/bin/sh
        while IFS= read -r line; do
          case "$line" in
            *configure*) printf '%s' "$line" > '\(capture.path)'; printf '{"type":"configured"}\\n' ;;
            *shutdown*) exit 0 ;;
          esac
        done
        """
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let configured = expectation(description: "configured")
        let exited = expectation(description: "exited")
        let bridge = RemoteBridge()
        bridge.onMessage = { message in
            switch message["type"] as? String {
            case "configured": configured.fulfill(); bridge.stop()
            case "helper_process_exited": exited.fulfill()
            default: break
            }
        }
        try bridge.start(helperURL: executable, keyboardKey: "K", keyboardModifiers: ["command", "shift"])
        wait(for: [configured, exited], timeout: 4)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: capture)) as? [String: Any])
        let config = try XCTUnwrap(object["config"] as? [String: Any])
        let trigger = try XCTUnwrap(config["keyboardTrigger"] as? [String: Any])
        XCTAssertEqual(trigger["enabled"] as? Bool, true)
        XCTAssertEqual(trigger["key"] as? String, "K")
        XCTAssertEqual(trigger["modifiers"] as? [String], ["command", "shift"])
    }

    func testEOFCleanupAndAudioFramePredecodingAndRapidRestart() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let executable = directory.appendingPathComponent("fake-helper")
        let samplePCM = Data([0x01, 0x02, 0x03, 0x04])
        let pcmB64 = samplePCM.base64EncodedString()
        let script = """
        #!/bin/sh
        while IFS= read -r line; do
          case "$line" in
            *configure*)
              printf '{"type":"configured"}\\n'
              printf '{"type":"audio_frame","sampleRate":16000,"pcmBase64":"\(pcmB64)"}\\n'
              ;;
            *shutdown*)
              exit 0
              ;;
          esac
        done
        """
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        let bridge = RemoteBridge()
        let firstAudio = expectation(description: "first audio_frame decoded")
        let secondConfigured = expectation(description: "second instance configured after rapid stop->start")
        var phase = 0
        var decodedPCM: Data?

        bridge.onMessage = { message in
            switch message["type"] as? String {
            case "audio_frame":
                if phase == 0 {
                    phase = 1
                    decodedPCM = message["_pcmData"] as? Data
                    firstAudio.fulfill()
                    // Rapid stop -> immediate start must work without being ignored
                    bridge.stop()
                    do {
                        try bridge.start(helperURL: executable)
                    } catch {
                        XCTFail("Rapid restart failed: \(error)")
                    }
                }
            case "configured":
                if phase == 1 {
                    phase = 2
                    secondConfigured.fulfill()
                }
            default:
                break
            }
        }

        try bridge.start(helperURL: executable)
        wait(for: [firstAudio, secondConfigured], timeout: 4)
        XCTAssertEqual(decodedPCM, samplePCM)

        // Synchronous stop terminates child cleanly without hanging
        bridge.stopSynchronously(timeout: 0.5)
    }

    func testEOFDoesNotSpinWhenHelperExitsImmediately() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let executable = directory.appendingPathComponent("immediate-eof-helper")
        let script = """
        #!/bin/sh
        printf '{"type":"hello"}\\n'
        exit 0
        """
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        let exited = expectation(description: "exited cleanly after EOF")
        let bridge = RemoteBridge()
        bridge.onMessage = { message in
            if message["type"] as? String == "helper_process_exited" {
                exited.fulfill()
            }
        }
        try? bridge.start(helperURL: executable)
        wait(for: [exited], timeout: 3)
    }

}
