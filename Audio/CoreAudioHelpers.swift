import Foundation
import CoreAudio
import AudioToolbox
import Darwin

/// Shared internal CoreAudio inventory, property, atomic, and lock-free SPSC ring-buffer helpers.
internal enum KKCoreAudioHelpers {
    /// Returns true when a CoreAudio IOProc destroy status means the device/object no longer exists
    /// and the handle must be cleared to avoid permanently bricking the driver.
    static func shouldClearIOProcAfterDestroy(_ status: OSStatus) -> Bool {
        status == noErr ||
        status == kAudioHardwareBadObjectError ||
        status == kAudioHardwareBadDeviceError
    }

    /// Lock-free, real-time-safe monotonic uptime in seconds matching `ProcessInfo.systemUptime`.
    @inline(__always)
    static func monotonicUptimeNsec() -> UInt64 {
        clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    }

    @inline(__always)
    static func monotonicUptimeSeconds() -> TimeInterval {
        Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1_000_000_000.0
    }

    static func allDeviceIDs(operationPrefix: String) throws -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var bytes: UInt32 = 0
        var status = AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &bytes
        )
        guard status == noErr else {
            throw KKCoreAudioError.system(operation: "list \(operationPrefix) devices", status: status)
        }
        guard bytes % UInt32(MemoryLayout<AudioDeviceID>.stride) == 0 else {
            throw KKCoreAudioError.unsupportedFormat("Invalid CoreAudio device inventory size")
        }
        let count = Int(bytes) / MemoryLayout<AudioDeviceID>.stride
        if count == 0 { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: count)
        status = ids.withUnsafeMutableBytes { raw in
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                0,
                nil,
                &bytes,
                raw.baseAddress!
            )
        }
        guard status == noErr else {
            throw KKCoreAudioError.system(operation: "read \(operationPrefix) devices", status: status)
        }
        return Array(ids.prefix(min(ids.count, Int(bytes) / MemoryLayout<AudioDeviceID>.stride)))
    }

    static func stringProperty(
        _ id: AudioObjectID,
        _ selector: AudioObjectPropertySelector,
        operation: String = "read device property"
    ) throws -> String {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value)
        guard status == noErr else {
            throw KKCoreAudioError.system(operation: operation, status: status)
        }
        guard let text = value?.takeRetainedValue() as String? else {
            throw KKCoreAudioError.unsupportedFormat("Missing device identity")
        }
        return text
    }

    static func transportType(_ id: AudioDeviceID) -> UInt32 {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        _ = AudioObjectGetPropertyData(id, &address, 0, nil, &size, &transport)
        return transport
    }

    static func channelCount(
        _ id: AudioDeviceID,
        scope: AudioObjectPropertyScope,
        operationPrefix: String
    ) throws -> UInt32 {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        var status = AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size)
        guard status == noErr else {
            throw KKCoreAudioError.system(operation: "read \(operationPrefix) channel size", status: status)
        }
        guard size >= MemoryLayout<AudioBufferList>.size else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { raw.deallocate() }
        status = AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw)
        guard status == noErr else {
            throw KKCoreAudioError.system(operation: "read \(operationPrefix) channels", status: status)
        }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + $1.mNumberChannels }
    }

    /// Splits a UUID into two Int64 halves without heap allocation.
    @inline(__always)
    static func uuidWords(_ uuid: UUID) -> (Int64, Int64) {
        var bytes = uuid.uuid
        return withUnsafeBytes(of: &bytes) { raw in
            let lo = raw.load(fromByteOffset: 0, as: Int64.self)
            let hi = raw.load(fromByteOffset: 8, as: Int64.self)
            return (lo, hi)
        }
    }
}

/// Heap-pinned 64-bit atomic integer using OSAtomic barriers (RT-safe, zero allocation after init).
internal final class AtomicInt64 {
    private let storage: UnsafeMutablePointer<Int64>

    init(_ initial: Int64 = 0) {
        storage = .allocate(capacity: 1)
        storage.initialize(to: initial)
    }

    deinit {
        storage.deinitialize(count: 1)
        storage.deallocate()
    }

    @inline(__always)
    func load() -> Int64 {
        OSAtomicAdd64Barrier(0, storage)
    }

    @inline(__always)
    func store(_ newValue: Int64) {
        while true {
            let current = OSAtomicAdd64Barrier(0, storage)
            if OSAtomicCompareAndSwap64Barrier(current, newValue, storage) {
                return
            }
        }
    }

    @inline(__always)
    @discardableResult
    func add(_ delta: Int64) -> Int64 {
        OSAtomicAdd64Barrier(delta, storage)
    }

    @inline(__always)
    @discardableResult
    func compareAndSwap(expected: Int64, desired: Int64) -> Bool {
        OSAtomicCompareAndSwap64Barrier(expected, desired, storage)
    }
}

/// Lock-free single-producer / single-consumer stereo Float32 ring buffer with drop-oldest overflow
/// and lock-free atomic session isolation. All RT paths perform zero heap allocations and take no locks.
internal final class LockFreeStereoRingBuffer {
    let capacityFrames: Int
    private let storageFrames: Int
    private let storage: UnsafeMutableBufferPointer<Float>
    private let readPos = AtomicInt64(0)
    private let writePos = AtomicInt64(0)
    private let sessionSeq = AtomicInt64(0)
    private let sessionActive = AtomicInt64(0)
    private let sessionLo = AtomicInt64(0)
    private let sessionHi = AtomicInt64(0)

    init(capacityFrames: Int) {
        precondition(capacityFrames > 0)
        self.capacityFrames = capacityFrames
        // Double the physical slot count so consumer copies cannot overlap producer overflow writes
        // within a full logical capacity window.
        let slots = max(capacityFrames * 2, capacityFrames + 1)
        self.storageFrames = slots
        let ptr = UnsafeMutablePointer<Float>.allocate(capacity: slots * 2)
        ptr.initialize(repeating: 0, count: slots * 2)
        self.storage = UnsafeMutableBufferPointer(start: ptr, count: slots * 2)
    }

    deinit {
        storage.baseAddress?.deinitialize(count: storage.count)
        storage.baseAddress?.deallocate()
    }

    /// Publishes a fresh session, clearing all prior audio. Must be serialized by caller's control lock.
    func beginSession(_ session: UUID, beforePublish: () -> Void = {}) {
        let (lo, hi) = KKCoreAudioHelpers.uuidWords(session)
        sessionSeq.add(1) // odd = transitioning
        sessionActive.store(0)
        resetStorageAndIndices()
        beforePublish()
        sessionLo.store(lo)
        sessionHi.store(hi)
        sessionActive.store(1)
        sessionSeq.add(1) // even = published
    }

    /// Stops and clears the buffer if `session` matches the active session.
    /// Must be serialized by caller's control lock.
    @discardableResult
    func endSession(_ session: UUID, whileStopped: () -> Void = {}) -> Bool {
        let (lo, hi) = KKCoreAudioHelpers.uuidWords(session)
        guard sessionActive.load() == 1,
              sessionLo.load() == lo,
              sessionHi.load() == hi else {
            return false
        }
        sessionSeq.add(1) // odd = transitioning
        sessionActive.store(0)
        sessionLo.store(0)
        sessionHi.store(0)
        resetStorageAndIndices()
        whileStopped()
        sessionSeq.add(1) // even = idle
        return true
    }

    /// Checks whether `session` is currently active and returns its even sequence number, or `nil`.
    @inline(__always)
    func activeSequence(for session: UUID) -> Int64? {
        let seq = sessionSeq.load()
        guard (seq & 1) == 0, sessionActive.load() == 1 else { return nil }
        let (lo, hi) = KKCoreAudioHelpers.uuidWords(session)
        guard sessionLo.load() == lo, sessionHi.load() == hi else { return nil }
        return seq
    }

    @inline(__always)
    func currentSequence() -> Int64 {
        sessionSeq.load()
    }

    /// Pushes one stereo frame (L=value, R=value), dropping the oldest frame on overflow.
    /// RT-safe, lock-free, zero allocation.
    @inline(__always)
    func pushStereoFrame(_ value: Float, expectedSeq: Int64) -> Bool {
        guard sessionSeq.load() == expectedSeq else { return false }
        let w = writePos.load()
        var r = readPos.load()
        let cap = Int64(capacityFrames)
        while w - r >= cap {
            let targetR = w - cap + 1
            if readPos.compareAndSwap(expected: r, desired: targetR) {
                break
            }
            r = readPos.load()
        }
        let slot = Int(w % Int64(storageFrames)) * 2
        storage[slot] = value
        storage[slot + 1] = value
        guard sessionSeq.load() == expectedSeq else { return false }
        writePos.add(1)
        return true
    }

    /// Reads up to `frameCount` stereo frames into `destination` (zeroing any remainder or on
    /// inactive/stale session). RT-safe, lock-free, zero allocation.
    @inline(__always)
    func render(into destination: UnsafeMutablePointer<Float>, frameCount: Int, session: UUID) {
        guard frameCount > 0 else { return }
        let totalSamples = frameCount * 2
        guard let seq1 = activeSequence(for: session) else {
            destination.initialize(repeating: 0, count: totalSamples)
            return
        }

        var framesCopied = 0
        for _ in 0..<4 {
            let r = readPos.load()
            let w = writePos.load()
            let available = Int(max(0, min(w - r, Int64(capacityFrames))))
            if available == 0 {
                framesCopied = 0
                break
            }
            let take = min(frameCount, available)
            for i in 0..<take {
                let slot = Int((r + Int64(i)) % Int64(storageFrames)) * 2
                destination[i * 2] = storage[slot]
                destination[i * 2 + 1] = storage[slot + 1]
            }
            if readPos.compareAndSwap(expected: r, desired: r + Int64(take)) {
                framesCopied = take
                break
            }
        }

        if sessionSeq.load() != seq1 {
            destination.initialize(repeating: 0, count: totalSamples)
            return
        }

        let remainingSamples = totalSamples - framesCopied * 2
        if remainingSamples > 0 {
            destination.advanced(by: framesCopied * 2).initialize(repeating: 0, count: remainingSamples)
        }
    }

    private func resetStorageAndIndices() {
        writePos.store(0)
        readPos.store(0)
        if let base = storage.baseAddress {
            base.initialize(repeating: 0, count: storage.count)
        }
    }
}
