import Foundation

/// Implementations must output 48 kHz interleaved stereo floats to the explicitly selected
/// output device. They must never substitute the system default if the device is unavailable.
public protocol RemoteAudioOutput: AnyObject {
    func start(deviceUID: String, sampleRate: Int, channels: Int,
               render: @escaping (Int) -> [Float]) throws
    /// Zero-allocation real-time render callback writing `frameCount * channels` interleaved floats
    /// directly into `destination`.
    func start(deviceUID: String, sampleRate: Int, channels: Int,
               renderInto: @escaping (UnsafeMutablePointer<Float>, Int) -> Void) throws
    /// Must stop callbacks and release the output device before returning.
    func stop()
}

public extension RemoteAudioOutput {
    func start(deviceUID: String, sampleRate: Int, channels: Int,
               renderInto: @escaping (UnsafeMutablePointer<Float>, Int) -> Void) throws {
        try start(deviceUID: deviceUID, sampleRate: sampleRate, channels: channels) { frames in
            let safeFrames = max(0, frames)
            var output = [Float](repeating: 0, count: safeFrames * channels)
            if safeFrames > 0 {
                output.withUnsafeMutableBufferPointer { buf in
                    if let base = buf.baseAddress {
                        renderInto(base, safeFrames)
                    }
                }
            }
            return output
        }
    }
}

public enum RemoteAudioBridgeError: Error {
    case missingDeviceUID
    case alreadyRunning
}

/// Routes only the remote's PCM. This object never captures a Mac microphone.
public final class RemoteAudioBridge {
    private let lifecycleLock = NSLock()
    private let buffer: RemotePCMBuffer
    private let output: RemoteAudioOutput
    private var session: UUID?

    public init(output: RemoteAudioOutput, capacityFrames: Int = 48_000) {
        self.output = output
        self.buffer = RemotePCMBuffer(capacityFrames: capacityFrames)
    }

    /// The UUID must accompany each packet and stop to guard against late device events.
    @discardableResult public func start(deviceUID: String) throws -> UUID {
        lifecycleLock.lock(); defer { lifecycleLock.unlock() }
        guard !deviceUID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RemoteAudioBridgeError.missingDeviceUID
        }
        guard session == nil else { throw RemoteAudioBridgeError.alreadyRunning }
        let id = UUID()
        buffer.start(session: id)
        session = id
        do {
            try output.start(deviceUID: deviceUID, sampleRate: RemotePCMBuffer.outputRate,
                             channels: RemotePCMBuffer.channels) { [weak buffer] destination, frames in
                if let buffer {
                    buffer.render(into: destination, frameCount: frames, session: id)
                } else if frames > 0 {
                    destination.initialize(repeating: 0, count: frames * RemotePCMBuffer.channels)
                }
            }
            return id
        } catch {
            // The output may have partially started before throwing.
            output.stop()
            _ = buffer.stop(session: id)
            session = nil
            throw error
        }
    }

    @discardableResult public func receive(_ pcm16LE: Data, session id: UUID) -> Bool {
        buffer.appendPCM16LE(pcm16LE, session: id)
    }

    public func holdPlayback(for duration: TimeInterval) {
        guard duration > 0 else { return }
        lifecycleLock.lock()
        let active = (session != nil)
        lifecycleLock.unlock()
        guard active else { return }
        buffer.holdRender(until: KKCoreAudioHelpers.monotonicUptimeSeconds() + duration)
    }

    /// An obsolete stop cannot close an active later session.
    @discardableResult public func stop(session id: UUID) -> Bool {
        lifecycleLock.lock(); defer { lifecycleLock.unlock() }
        guard session == id else { return false }
        // Invalidate and silence first, including while output is shutting down.
        _ = buffer.stop(session: id)
        session = nil
        output.stop()
        return true
    }
}
