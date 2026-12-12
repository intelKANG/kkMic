import Foundation
import CoreAudio
import AudioToolbox
import AVFoundation

public enum MacMicrophonePermissionStatus: Equatable, Sendable {
    case authorized
    case notDetermined
    case denied
    case restricted
}

public enum MacMicrophoneError: Error, LocalizedError, Equatable, CustomStringConvertible {
    case permissionDenied
    case noInputDeviceAvailable
    case missingOutputDeviceUID
    case alreadyRunning
    case deviceNotFound(String)
    case unsupportedInputFormat(String)
    case system(operation: String, status: OSStatus)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "需要麦克风权限"
        case .noInputDeviceAvailable:
            return "未找到可用的 Mac 麦克风"
        case .missingOutputDeviceUID:
            return "未选择虚拟麦克风"
        case .alreadyRunning:
            return "麦克风已在收音中"
        case let .deviceNotFound(uid):
            return "找不到 Mac 麦克风：\(uid)"
        case let .unsupportedInputFormat(detail):
            return "不支持的麦克风格式：\(detail)"
        case let .system(operation, status):
            return "Mac 麦克风启动失败（\(operation): \(status)）"
        }
    }

    public var description: String {
        errorDescription ?? "Mac 麦克风错误"
    }

    public var isPermissionDenied: Bool {
        if case .permissionDenied = self { return true }
        return false
    }
}

/// Lock-free seqlock box for sharing an updated `AudioStreamBasicDescription` from CoreAudio
/// property-listener callbacks to the real-time input IOProc without taking a lock.
internal final class AtomicInputFormatBox {
    private let seq = AtomicInt64(0)
    private let valid = AtomicInt64(0)
    private let storage: UnsafeMutablePointer<AudioStreamBasicDescription>

    init(_ initial: AudioStreamBasicDescription) {
        storage = .allocate(capacity: 1)
        storage.initialize(to: initial)
        valid.store(1)
    }

    deinit {
        storage.deinitialize(count: 1)
        storage.deallocate()
    }

    func store(_ format: AudioStreamBasicDescription) {
        seq.add(1) // odd = writing
        storage.pointee = format
        valid.store(1)
        seq.add(1) // even = published
    }

    func invalidate() {
        seq.add(1)
        valid.store(0)
        seq.add(1)
    }

    @inline(__always)
    func load() -> AudioStreamBasicDescription? {
        for _ in 0..<4 {
            let s1 = seq.load()
            if (s1 & 1) != 0 { continue }
            guard valid.load() == 1 else { return nil }
            let copy = storage.pointee
            if seq.load() == s1 {
                return copy
            }
        }
        return nil
    }
}

/// Bounded 48 kHz stereo Float32 lock-free SPSC circular buffer fed by a Mac physical microphone
/// at any input sample rate (e.g. 48 kHz, 44.1 kHz, 24 kHz, 16 kHz) and channel count.
/// Uses an exact integer phase accumulator for drift-free linear resampling with zero allocations
/// and zero locks on both the input and output real-time audio threads.
public final class MacMicrophonePCMBuffer {
    public static let outputRate = 48_000
    public static let channels = 2

    /// Serializes `start` and `stop` control transitions only. Never taken on RT audio threads.
    private let controlLock = NSLock()
    private let ring: LockFreeStereoRingBuffer
    // Producer-owned resampler state (reset under `controlLock` while `sessionSeq` is odd).
    private var previous: Float?
    private var inputRate: Int = 48_000
    private var phaseUnits: Int = 48_000

    public init(capacityFrames: Int = 48_000) {
        self.ring = LockFreeStereoRingBuffer(capacityFrames: capacityFrames)
    }

    public func start(session: UUID, inputSampleRate: Int = 48_000) {
        controlLock.lock(); defer { controlLock.unlock() }
        let rate = max(1, inputSampleRate)
        ring.beginSession(session) {
            self.inputRate = rate
            self.phaseUnits = min(rate, Self.outputRate)
            self.previous = nil
        }
    }

    @discardableResult
    public func stop(session: UUID) -> Bool {
        controlLock.lock(); defer { controlLock.unlock() }
        return ring.endSession(session) {
            self.previous = nil
            self.phaseUnits = min(self.inputRate, Self.outputRate)
        }
    }

    /// Appends mono Float32 samples at `sampleRate` (defaults to the rate configured at `start`).
    @discardableResult
    public func appendMonoFloats(_ mono: [Float], sampleRate: Int? = nil, session: UUID) -> Bool {
        guard let seq = ring.activeSequence(for: session) else { return false }
        if let sampleRate, sampleRate > 0, sampleRate != inputRate {
            inputRate = sampleRate
            phaseUnits = min(sampleRate, Self.outputRate)
            previous = nil
        }
        for sample in mono {
            guard pushResampledMonoSample(sample, expectedSeq: seq) else { return false }
        }
        return true
    }

    /// Extracts mono samples from a CoreAudio `AudioBufferList` (interleaved or planar, Float32 or Int16)
    /// and resamples them directly into 48 kHz stereo frames without heap allocation or locking.
    @discardableResult
    public func appendAudioBufferList(
        _ pointer: UnsafePointer<AudioBufferList>,
        format: AudioStreamBasicDescription,
        session: UUID
    ) -> Bool {
        guard let seq = ring.activeSequence(for: session) else { return false }
        guard Self.isSupportedInputFormat(format) else { return false }
        let rate = max(1, Int(format.mSampleRate.rounded()))
        if rate != inputRate {
            inputRate = rate
            phaseUnits = min(rate, Self.outputRate)
            previous = nil
        }
        var producedAny = false
        var active = true
        let ok = Self.forEachMonoFloat(in: pointer, format: format) { sample in
            guard active else { return }
            if pushResampledMonoSample(sample, expectedSeq: seq) {
                producedAny = true
            } else {
                active = false
            }
        }
        return ok && producedAny && active
    }

    /// Lock-free, zero-allocation real-time render directly into `destination` (`frameCount * 2` floats).
    public func render(into destination: UnsafeMutablePointer<Float>, frameCount: Int, session: UUID) {
        ring.render(into: destination, frameCount: frameCount, session: session)
    }

    /// Renders `frameCount` stereo frames (2 floats per frame). Underruns or stale sessions produce silence.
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

    internal static func isSupportedInputFormat(_ format: AudioStreamBasicDescription) -> Bool {
        guard format.mFormatID == kAudioFormatLinearPCM,
              format.mSampleRate.isFinite,
              format.mSampleRate > 0,
              format.mChannelsPerFrame >= 1 else {
            return false
        }
        let flags = format.mFormatFlags
        let isBigEndian = (flags & kAudioFormatFlagIsBigEndian) != 0
        let isPacked = (flags & kAudioFormatFlagIsPacked) != 0
        guard !isBigEndian, isPacked else { return false }
        let isFloat32 = (flags & kAudioFormatFlagIsFloat) != 0 && format.mBitsPerChannel == 32
        let isInt16 = (flags & kAudioFormatFlagIsFloat) == 0 &&
            (flags & kAudioFormatFlagIsSignedInteger) != 0 &&
            format.mBitsPerChannel == 16
        return isFloat32 || isInt16
    }

    /// Zero-allocation streaming downmix of an `AudioBufferList` (interleaved or multi-buffer/planar,
    /// Float32 or signed little-endian packed Int16) to mono Float32 frames.
    @discardableResult
    internal static func forEachMonoFloat(
        in pointer: UnsafePointer<AudioBufferList>,
        format: AudioStreamBasicDescription,
        body: (Float) -> Void
    ) -> Bool {
        guard isSupportedInputFormat(format) else { return false }
        let isFloat = (format.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        let sampleSize = isFloat ? 4 : 2

        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: pointer))
        guard !buffers.isEmpty else { return false }

        if buffers.count == 1 {
            let b = buffers[0]
            let channels = Int(b.mNumberChannels)
            guard channels >= 1, let data = b.mData, b.mDataByteSize > 0 else { return false }
            let bytesPerFrame = channels * sampleSize
            guard Int(b.mDataByteSize) >= bytesPerFrame else { return false }
            let frames = Int(b.mDataByteSize) / bytesPerFrame
            if isFloat {
                let src = data.assumingMemoryBound(to: Float.self)
                if channels == 1 {
                    for f in 0..<frames {
                        body(src[f])
                    }
                } else {
                    let scale = 1.0 / Float(channels)
                    for f in 0..<frames {
                        var sum: Float = 0
                        let base = f * channels
                        for c in 0..<channels {
                            sum += src[base + c]
                        }
                        body(sum * scale)
                    }
                }
            } else {
                let src = data.assumingMemoryBound(to: Int16.self)
                let scale = 1.0 / (32768.0 * Float(channels))
                for f in 0..<frames {
                    var sum: Float = 0
                    let base = f * channels
                    for c in 0..<channels {
                        sum += Float(Int16(littleEndian: src[base + c]))
                    }
                    body(sum * scale)
                }
            }
            return true
        } else {
            // Multi-buffer path (planar mono buffers OR multi-buffer multi-channel streams).
            var firstFrames = 0
            var totalChannels = 0
            for buf in buffers {
                let ch = Int(buf.mNumberChannels)
                guard ch >= 1, buf.mData != nil, buf.mDataByteSize > 0 else { continue }
                let bytesPerFrame = sampleSize * ch
                let bufFrames = Int(buf.mDataByteSize) / bytesPerFrame
                guard bufFrames > 0 else { continue }
                if firstFrames == 0 {
                    firstFrames = bufFrames
                }
                if bufFrames >= firstFrames {
                    totalChannels += ch
                }
            }
            guard firstFrames > 0, totalChannels > 0 else { return false }
            let invChannels: Float = totalChannels > 1 ? (1.0 / Float(totalChannels)) : 1.0
            for f in 0..<firstFrames {
                var sum: Float = 0
                for buf in buffers {
                    let ch = Int(buf.mNumberChannels)
                    guard ch >= 1, let data = buf.mData, buf.mDataByteSize > 0 else { continue }
                    let bytesPerFrame = sampleSize * ch
                    guard Int(buf.mDataByteSize) / bytesPerFrame >= firstFrames else { continue }
                    let base = f * ch
                    if isFloat {
                        let src = data.assumingMemoryBound(to: Float.self)
                        for c in 0..<ch {
                            sum += src[base + c]
                        }
                    } else {
                        let src = data.assumingMemoryBound(to: Int16.self)
                        for c in 0..<ch {
                            sum += Float(Int16(littleEndian: src[base + c])) / 32768.0
                        }
                    }
                }
                body(sum * invChannels)
            }
            return true
        }
    }

    internal static func extractMonoFloats(
        from pointer: UnsafePointer<AudioBufferList>,
        format: AudioStreamBasicDescription
    ) -> [Float]? {
        var result: [Float] = []
        guard forEachMonoFloat(in: pointer, format: format, body: { result.append($0) }),
              !result.isEmpty else {
            return nil
        }
        return result
    }

    @inline(__always)
    private func pushResampledMonoSample(_ current: Float, expectedSeq: Int64) -> Bool {
        let outRate = Self.outputRate
        let inRate = max(1, inputRate)
        let prior = previous ?? current
        while phaseUnits <= outRate {
            let frac = Float(phaseUnits) / Float(outRate)
            let value = prior + (current - prior) * frac
            guard ring.pushStereoFrame(value, expectedSeq: expectedSeq) else { return false }
            phaseUnits += inRate
        }
        phaseUnits -= outRate
        previous = current
        return true
    }
}

public protocol MacMicrophoneInputDriver: AnyObject {
    func start(
        deviceUID: String,
        onInput: @escaping (UnsafePointer<AudioBufferList>, AudioStreamBasicDescription) -> Void
    ) throws
    func stop()
    var lastStopError: String? { get }
}

/// Captures from a specific physical input device only while a session is active.
/// Never touches the system default device or creates aggregate devices.
public final class KKCoreAudioInputDriver: MacMicrophoneInputDriver {
    internal typealias IOProcStopper = (AudioDeviceID, AudioDeviceIOProcID) -> (stopStatus: OSStatus, destroyStatus: OSStatus)

    private let lock = NSLock()
    private let stopper: IOProcStopper
    private let listenerQueue = DispatchQueue(label: "local.kkmic.coreaudio.input.listener")
    private var activeDevice: AudioDeviceID?
    private var ioProc: AudioDeviceIOProcID?
    private var formatBox: AtomicInputFormatBox?
    private var sampleRateListener: AudioObjectPropertyListenerBlock?
    private var streamFormatListener: AudioObjectPropertyListenerBlock?
    public private(set) var lastStopError: String?

    public init() {
        self.stopper = { device, proc in
            let stopped = AudioDeviceStop(device, proc)
            let destroyed = AudioDeviceDestroyIOProcID(device, proc)
            return (stopped, destroyed)
        }
    }

    internal init(stopper: @escaping IOProcStopper) {
        self.stopper = stopper
    }

    deinit {
        stop()
    }

    internal var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        return activeDevice != nil && ioProc != nil
    }

    internal func installActiveHandleForTesting(device: AudioDeviceID, ioProc: AudioDeviceIOProcID) {
        lock.lock(); defer { lock.unlock() }
        self.activeDevice = device
        self.ioProc = ioProc
    }

    public func start(
        deviceUID: String,
        onInput: @escaping (UnsafePointer<AudioBufferList>, AudioStreamBasicDescription) -> Void
    ) throws {
        lock.lock(); defer { lock.unlock() }
        guard activeDevice == nil else { throw MacMicrophoneError.alreadyRunning }
        let device: AudioDeviceID
        do {
            device = try KKInputDeviceCatalog.resolveAudioDeviceID(forUID: deviceUID)
        } catch {
            throw MacMicrophoneError.deviceNotFound(deviceUID)
        }
        let initialFormat = try Self.readInputFormat(device: device)
        let box = AtomicInputFormatBox(initialFormat)
        var proc: AudioDeviceIOProcID?
        let create = AudioDeviceCreateIOProcIDWithBlock(&proc, device, nil) { _, inInputData, _, _, _ in
            guard let liveFormat = box.load() else { return }
            onInput(inInputData, liveFormat)
        }
        guard create == noErr, let proc else {
            if let proc {
                let destroy = AudioDeviceDestroyIOProcID(device, proc)
                if destroy != noErr { lastStopError = "destroy input after failed create: \(destroy)" }
            }
            throw MacMicrophoneError.system(operation: "create input callback", status: create)
        }
        let status = AudioDeviceStart(device, proc)
        guard status == noErr else {
            let destroy = AudioDeviceDestroyIOProcID(device, proc)
            if destroy != noErr { lastStopError = "destroy input after failed start: \(destroy)" }
            throw MacMicrophoneError.system(operation: "start input device", status: status)
        }

        let listenerBlock: AudioObjectPropertyListenerBlock = { [weak box] _, _ in
            guard let box else { return }
            if let updated = try? Self.readInputFormat(device: device) {
                box.store(updated)
            } else {
                box.invalidate()
            }
        }
        var sampleRateAddr = Self.nominalSampleRateAddress
        let rateReg = AudioObjectAddPropertyListenerBlock(device, &sampleRateAddr, listenerQueue, listenerBlock)
        var streamFormatAddr = Self.inputStreamFormatAddress
        let fmtReg = AudioObjectAddPropertyListenerBlock(device, &streamFormatAddr, listenerQueue, listenerBlock)

        lastStopError = nil
        activeDevice = device
        ioProc = proc
        formatBox = box
        sampleRateListener = (rateReg == noErr) ? listenerBlock : nil
        streamFormatListener = (fmtReg == noErr) ? listenerBlock : nil
    }

    public func stop() {
        lock.lock(); defer { lock.unlock() }
        guard let device = activeDevice, let proc = ioProc else { return }
        if let listener = sampleRateListener {
            var addr = Self.nominalSampleRateAddress
            _ = AudioObjectRemovePropertyListenerBlock(device, &addr, listenerQueue, listener)
            sampleRateListener = nil
        }
        if let listener = streamFormatListener {
            var addr = Self.inputStreamFormatAddress
            _ = AudioObjectRemovePropertyListenerBlock(device, &addr, listenerQueue, listener)
            streamFormatListener = nil
        }
        let (stopped, destroyed) = stopper(device, proc)
        if stopped != noErr || destroyed != noErr {
            lastStopError = "input stop=\(stopped), destroy=\(destroyed)"
        } else {
            lastStopError = nil
        }
        if KKCoreAudioHelpers.shouldClearIOProcAfterDestroy(destroyed) {
            activeDevice = nil
            ioProc = nil
            formatBox = nil
        }
    }

    private static var nominalSampleRateAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    private static var inputStreamFormatAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamFormat,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    private static func readInputFormat(device: AudioDeviceID) throws -> AudioStreamBasicDescription {
        var address = inputStreamFormatAddress
        var format = AudioStreamBasicDescription()
        var bytes = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &bytes, &format)
        guard status == noErr else {
            throw MacMicrophoneError.system(operation: "read input stream format", status: status)
        }
        guard MacMicrophonePCMBuffer.isSupportedInputFormat(format) else {
            throw MacMicrophoneError.unsupportedInputFormat("\(format)")
        }
        return format
    }
}

/// Bridges a physical Mac microphone to the selected virtual output device (`kkMic`)
/// strictly for the duration of a single voice session.
public final class MacMicrophoneSource {
    public typealias PermissionChecker = () -> MacMicrophonePermissionStatus
    public typealias PermissionRequester = (@escaping (Bool) -> Void) -> Void

    private let lifecycleLock = NSRecursiveLock()
    private let input: MacMicrophoneInputDriver
    private let output: RemoteAudioOutput
    private let buffer: MacMicrophonePCMBuffer
    private let permissionCheck: PermissionChecker
    private let permissionRequest: PermissionRequester
    private var session: UUID?

    public var lastStopError: String? {
        input.lastStopError
    }

    public init(
        input: MacMicrophoneInputDriver = KKCoreAudioInputDriver(),
        output: RemoteAudioOutput,
        capacityFrames: Int = 48_000,
        permissionCheck: @escaping PermissionChecker = MacMicrophoneSource.systemPermissionStatus,
        permissionRequest: @escaping PermissionRequester = MacMicrophoneSource.requestSystemPermission
    ) {
        self.input = input
        self.output = output
        self.buffer = MacMicrophonePCMBuffer(capacityFrames: capacityFrames)
        self.permissionCheck = permissionCheck
        self.permissionRequest = permissionRequest
    }

    public static func systemPermissionStatus() -> MacMicrophonePermissionStatus {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return .authorized
        case .notDetermined:
            return .notDetermined
        case .denied:
            return .denied
        case .restricted:
            return .restricted
        @unknown default:
            return .denied
        }
    }

    public static func requestSystemPermission(_ completion: @escaping (Bool) -> Void) {
        AVCaptureDevice.requestAccess(for: .audio) { granted in
            DispatchQueue.main.async {
                completion(granted)
            }
        }
    }

    @discardableResult
    public func start(
        inputDeviceUID: String,
        outputDeviceUID: String,
        onPermissionDenied: (() -> Void)? = nil
    ) throws -> UUID {
        lifecycleLock.lock(); defer { lifecycleLock.unlock() }
        let trimmedInput = inputDeviceUID.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedOutput = outputDeviceUID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedOutput.isEmpty else {
            throw MacMicrophoneError.missingOutputDeviceUID
        }
        guard !trimmedInput.isEmpty else {
            throw MacMicrophoneError.noInputDeviceAvailable
        }
        guard session == nil else {
            throw MacMicrophoneError.alreadyRunning
        }

        let authStatus = permissionCheck()
        switch authStatus {
        case .denied, .restricted:
            throw MacMicrophoneError.permissionDenied
        case .notDetermined:
            let pendingID = UUID()
            return try startCaptureLocked(
                id: pendingID,
                inputDeviceUID: trimmedInput,
                outputDeviceUID: trimmedOutput,
                requestingPermission: true,
                onPermissionDenied: onPermissionDenied
            )
        case .authorized:
            let id = UUID()
            return try startCaptureLocked(
                id: id,
                inputDeviceUID: trimmedInput,
                outputDeviceUID: trimmedOutput,
                requestingPermission: false,
                onPermissionDenied: nil
            )
        }
    }

    @discardableResult
    public func stop(session id: UUID) -> Bool {
        lifecycleLock.lock(); defer { lifecycleLock.unlock() }
        guard session == id else { return false }
        _ = buffer.stop(session: id)
        session = nil
        input.stop()
        output.stop()
        return true
    }

    private func startCaptureLocked(
        id: UUID,
        inputDeviceUID: String,
        outputDeviceUID: String,
        requestingPermission: Bool,
        onPermissionDenied: (() -> Void)?
    ) throws -> UUID {
        buffer.start(session: id, inputSampleRate: 48_000)
        session = id
        do {
            try output.start(
                deviceUID: outputDeviceUID,
                sampleRate: MacMicrophonePCMBuffer.outputRate,
                channels: MacMicrophonePCMBuffer.channels
            ) { [weak buffer] destination, frames in
                if let buffer {
                    buffer.render(into: destination, frameCount: frames, session: id)
                } else if frames > 0 {
                    destination.initialize(repeating: 0, count: frames * MacMicrophonePCMBuffer.channels)
                }
            }
            if requestingPermission {
                // Defer opening the physical microphone input until permission is granted.
                permissionRequest { [weak self] granted in
                    guard let self else { return }
                    self.lifecycleLock.lock()
                    guard self.session == id else {
                        self.lifecycleLock.unlock()
                        return
                    }
                    if granted {
                        do {
                            try self.input.start(deviceUID: inputDeviceUID) { [weak buffer = self.buffer] bufferList, format in
                                _ = buffer?.appendAudioBufferList(bufferList, format: format, session: id)
                            }
                            self.lifecycleLock.unlock()
                        } catch {
                            let stopped = self.stop(session: id)
                            self.lifecycleLock.unlock()
                            if stopped {
                                onPermissionDenied?()
                            }
                        }
                    } else {
                        let stopped = self.stop(session: id)
                        self.lifecycleLock.unlock()
                        if stopped {
                            onPermissionDenied?()
                        }
                    }
                }
            } else {
                try input.start(deviceUID: inputDeviceUID) { [weak buffer] bufferList, format in
                    _ = buffer?.appendAudioBufferList(bufferList, format: format, session: id)
                }
            }
            return id
        } catch {
            input.stop()
            output.stop()
            _ = buffer.stop(session: id)
            session = nil
            throw error
        }
    }
}
