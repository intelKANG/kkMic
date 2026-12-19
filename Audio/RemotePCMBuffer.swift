import Foundation

/// A bounded 48 kHz stereo buffer fed with 16 kHz mono signed 16-bit samples.
/// Uses a lock-free SPSC ring buffer so the real-time CoreAudio render path performs zero
/// allocations and takes no locks. No microphone or audio device is opened by this type.
public final class RemotePCMBuffer {
    public static let inputRate = 16_000
    public static let outputRate = 48_000
    public static let channels = 2

    /// Serializes control-plane and producer calls (`start`, `stop`, `appendPCM16LE`).
    /// Never acquired on the real-time `render` path.
    private let producerLock = NSLock()
    private let ring: LockFreeStereoRingBuffer
    private let holdUntilUptimeNsec = AtomicInt64(0)
    private var previous: Float?

    /// Capacity is measured in output stereo frames; oldest frames are dropped on overflow.
    public init(capacityFrames: Int = 48_000) {
        self.ring = LockFreeStereoRingBuffer(capacityFrames: capacityFrames)
    }

    public func start(session: UUID) {
        producerLock.lock(); defer { producerLock.unlock() }
        ring.beginSession(session) {
            self.previous = nil
            self.holdUntilUptimeNsec.store(0)
        }
    }

    /// Stale stop requests cannot cancel a newer recording.
    @discardableResult public func stop(session: UUID) -> Bool {
        producerLock.lock(); defer { producerLock.unlock() }
        return ring.endSession(session) {
            self.previous = nil
            self.holdUntilUptimeNsec.store(0)
        }
    }

    /// Converts PCM to interleaved float stereo, preserving interpolation across packets.
    /// Returns false for stale packets or non-whole little-endian samples.
    @discardableResult public func appendPCM16LE(_ data: Data, session: UUID) -> Bool {
        guard data.count.isMultiple(of: 2) else { return false }
        producerLock.lock(); defer { producerLock.unlock() }
        guard let seq = ring.activeSequence(for: session) else { return false }
        data.withUnsafeBytes { raw in
            let byteCount = raw.count
            guard byteCount >= 2, let base = raw.baseAddress else { return }
            let bytes = base.assumingMemoryBound(to: UInt8.self)
            var offset = 0
            while offset + 1 < byteCount {
                let bits = UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
                let current = Float(Int16(bitPattern: bits)) / 32768.0
                let prior = previous ?? current
                // Three 48 kHz frames for each 16 kHz sample. Resampling has one-sample latency.
                for phase in 1...3 {
                    let value = prior + (current - prior) * (Float(phase) / 3.0)
                    _ = ring.pushStereoFrame(value, expectedSeq: seq)
                }
                previous = current
                offset += 2
            }
        }
        return true
    }

    /// Holds draining queued PCM until the given monotonic uptime while continuing to buffer incoming frames.
    public func holdRender(until uptime: TimeInterval) {
        guard uptime.isFinite, uptime > 0 else { return }
        let nanoseconds = uptime * 1_000_000_000.0
        let targetNsec = nanoseconds >= Double(Int64.max) ? Int64.max : Int64(nanoseconds)
        while true {
            let current = holdUntilUptimeNsec.load()
            if targetNsec <= current { return }
            if holdUntilUptimeNsec.compareAndSwap(expected: current, desired: targetNsec) {
                return
            }
        }
    }

    /// Lock-free, zero-allocation real-time render directly into `destination` (`frameCount * 2` floats).
    /// Underruns, stale sessions, or active pre-roll holds write silence.
    public func render(into destination: UnsafeMutablePointer<Float>, frameCount: Int, session: UUID) {
        guard frameCount > 0 else { return }
        let holdNsec = holdUntilUptimeNsec.load()
        if holdNsec > 0 {
            let nowNsec = KKCoreAudioHelpers.monotonicUptimeNsec()
            if nowNsec < UInt64(holdNsec) {
                destination.initialize(repeating: 0, count: frameCount * Self.channels)
                return
            }
            _ = holdUntilUptimeNsec.compareAndSwap(expected: holdNsec, desired: 0)
        }
        ring.render(into: destination, frameCount: frameCount, session: session)
    }

    /// Always returns the requested number of interleaved samples; underruns are silent.
    public func render(frameCount: Int, session: UUID) -> [Float] {
        precondition(frameCount >= 0)
        var output = Array(repeating: Float.zero, count: frameCount * Self.channels)
        if frameCount > 0 {
            output.withUnsafeMutableBufferPointer { buf in
                if let base = buf.baseAddress {
                    render(into: base, frameCount: frameCount, session: session)
                }
            }
        }
        return output
    }
}
