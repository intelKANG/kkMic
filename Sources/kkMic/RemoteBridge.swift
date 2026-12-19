import Darwin
import Foundation

/// Newline-delimited JSON emitted by the existing remote helper. Partial pipe
/// reads and multiple messages in one read are both normal.
struct JSONLineDecoder {
    private var pending = Data()
    private var discardingLine = false
    private let maximumLineBytes = 2 * 1024 * 1024

    mutating func append(_ bytes: Data) -> [[String: Any]] {
        if discardingLine {
            guard let end = bytes.firstIndex(of: 0x0a) else { return [] }
            discardingLine = false
            pending.append(contentsOf: bytes[bytes.index(after: end)...])
        } else {
            pending.append(bytes)
        }
        var messages: [[String: Any]] = []
        while let newline = pending.firstIndex(of: 0x0a) {
            let line = Data(pending[..<newline])
            pending.removeSubrange(...newline)
            guard line.count <= maximumLineBytes,
                  let value = try? JSONSerialization.jsonObject(with: line),
                  let object = value as? [String: Any] else { continue }
            messages.append(object)
        }
        // A malformed or unbounded stream cannot grow memory indefinitely.
        if pending.count > maximumLineBytes {
            pending.removeAll()
            discardingLine = true
        }
        return messages
    }

    mutating func reset() {
        discardingLine = false
        pending.removeAll(keepingCapacity: false)
    }
}

/// Owns exactly one helper process. It does not begin audio capture; a future
/// session coordinator may send ensure_capture/stop_capture explicitly.
final class RemoteBridge {
    var onMessage: (([String: Any]) -> Void)?
    var onStatus: ((String) -> Void)?
    private var process: Process?
    private var input: Pipe?
    private var output: Pipe?
    private var decoder = JSONLineDecoder()
    private let readingQueue = DispatchQueue(label: "local.kkmic.helper-output")
    private let generationLock = NSLock()
    private var activeGeneration: UInt64 = 0

    private func bumpGeneration() -> UInt64 {
        generationLock.lock()
        activeGeneration &+= 1
        let next = activeGeneration
        generationLock.unlock()
        return next
    }

    private func currentGeneration() -> UInt64 {
        generationLock.lock()
        let current = activeGeneration
        generationLock.unlock()
        return current
    }

    func start(helperURL: URL, keyboardKey: String? = nil, keyboardModifiers: [String] = [], keyboardPassThrough: Bool = false) throws {
        guard process == nil else { return }
        guard FileManager.default.isExecutableFile(atPath: helperURL.path) else {
            throw NSError(domain: "kkMic.RemoteBridge", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: L10n.t("找不到后台助手，请重新构建", "Background helper not found. Please rebuild the app.")])
        }
        let gen = bumpGeneration()
        readingQueue.sync {
            decoder.reset()
        }
        let child = Process()
        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        child.executableURL = helperURL
        child.standardInput = stdinPipe
        child.standardOutput = stdoutPipe
        child.standardError = FileHandle.standardError
        child.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async {
                guard let self else { return }
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                if self.process === proc {
                    _ = self.bumpGeneration()
                    self.process = nil
                    self.input = nil
                    self.output = nil
                }
                // An intentional stop still needs its exit acknowledgement.
                guard self.process == nil, self.currentGeneration() == gen &+ 1 else { return }
                self.onStatus?(L10n.t("未连接", "Disconnected"))
                self.onMessage?(["type": "helper_process_exited"])
            }
        }
        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] file in
            let bytes = file.availableData
            if bytes.isEmpty {
                file.readabilityHandler = nil
                return
            }
            self?.readingQueue.async { [weak self] in
                guard let self, self.currentGeneration() == gen else { return }
                var messages = self.decoder.append(bytes)
                for idx in messages.indices {
                    if messages[idx]["type"] as? String == "audio_frame",
                       let encoded = messages[idx]["pcmBase64"] as? String,
                       let pcm = Data(base64Encoded: encoded) {
                        messages[idx]["_pcmData"] = pcm
                    }
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    for message in messages {
                        guard self.currentGeneration() == gen else { return }
                        self.onMessage?(message)
                    }
                }
            }
        }
        do { try child.run() } catch {
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            throw error
        }
        process = child
        input = stdinPipe
        output = stdoutPipe
        onStatus?(L10n.t("正在连接…", "Connecting…"))
        // Stage 1 enables device discovery only. It does not seize a keyboard
        // trigger or configure key actions until the user explicitly opts in.
        try send(["type": "configure", "config": [
            "hidSource": "iokit",
            "keyboardTrigger": ["enabled": keyboardKey != nil, "key": keyboardKey ?? "Fn", "modifiers": keyboardModifiers, "captureCancelOnly": false, "passThrough": keyboardPassThrough],
            "buttonMappings": [:]
        ]])
    }

    func send(_ message: [String: Any]) throws {
        guard let input, process?.isRunning == true else {
            throw NSError(domain: "kkMic.RemoteBridge", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: L10n.t("后台助手未运行", "Background helper is not running.")])
        }
        var line = try JSONSerialization.data(withJSONObject: message, options: [.sortedKeys])
        line.append(0x0a)
        try input.fileHandleForWriting.write(contentsOf: line)
    }

    func stop() {
        guard let child = process else { return }
        let stdinPipe = input
        let stdoutPipe = output
        try? send(["type": "shutdown"])
        try? stdinPipe?.fileHandleForWriting.close()
        stdoutPipe?.fileHandleForReading.readabilityHandler = nil
        process = nil
        input = nil
        output = nil
        _ = bumpGeneration()
        readingQueue.async { [weak self] in
            self?.decoder.reset()
        }
        onStatus?(L10n.t("正在断开…", "Disconnecting…"))
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            guard child.isRunning else { return }
            child.terminate()
        }
    }

    func stopSynchronously(timeout: TimeInterval = 0.5) {
        guard let child = process else { return }
        let stdinPipe = input
        let stdoutPipe = output
        child.terminationHandler = nil
        try? send(["type": "shutdown"])
        try? stdinPipe?.fileHandleForWriting.close()
        stdoutPipe?.fileHandleForReading.readabilityHandler = nil
        process = nil
        input = nil
        output = nil
        _ = bumpGeneration()
        readingQueue.sync {
            decoder.reset()
        }

        let gracefulDeadline = Date().addingTimeInterval(min(max(timeout, 0.05), 0.35))
        while child.isRunning && Date() < gracefulDeadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        if child.isRunning {
            child.terminate()
            let termDeadline = Date().addingTimeInterval(0.2)
            while child.isRunning && Date() < termDeadline {
                Thread.sleep(forTimeInterval: 0.01)
            }
        }
        if child.isRunning {
            let pid = child.processIdentifier
            if pid > 0 {
                kill(pid, SIGKILL)
            }
            child.waitUntilExit()
        }
        try? stdoutPipe?.fileHandleForReading.close()
    }
}
