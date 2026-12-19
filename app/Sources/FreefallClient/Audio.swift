import AudioToolbox
import AVFoundation
import Combine
import CoreAudio
import Foundation

/// Converts any PCM buffer to 24 kHz mono 16-bit little-endian samples.
public final class PCMConverter {
    public static let outputFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 24_000, channels: 1, interleaved: true)!
    public let inputFormat: AVAudioFormat
    let converter: AVAudioConverter

    public init?(from input: AVAudioFormat) {
        guard let c = AVAudioConverter(from: input, to: Self.outputFormat) else { return nil }
        inputFormat = input
        // A discrete microphone layout has no speaker positions for a mono
        // downmix. Core Audio may return full buffers of zeros in that case.
        // Take the first input channel, leaving standard layouts unchanged.
        if input.channelCount > 1,
           input.channelLayout?.layoutTag == (kAudioChannelLayoutTag_DiscreteInOrder | input.channelCount) {
            c.channelMap = [0]
        }
        converter = c
    }

    public func convert(_ buffer: AVAudioPCMBuffer) -> [Int16] {
        let ratio = Self.outputFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 32)
        guard let out = AVAudioPCMBuffer(pcmFormat: Self.outputFormat, frameCapacity: capacity) else { return [] }
        var fed = false
        var err: NSError?
        converter.convert(to: out, error: &err) { _, status in
            if fed {
                status.pointee = .noDataNow
                return nil
            }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        guard err == nil, let p = out.int16ChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: p[0], count: Int(out.frameLength)))
    }
}

/// Collects samples and emits fixed-size chunks (default 40 ms at 24 kHz).
public struct PCMChunker {
    public let samplesPerChunk: Int
    var pending: [Int16] = []

    public init(chunkMs: Int = 40, sampleRate: Int = 24_000) {
        precondition((20...40).contains(chunkMs), "chunks are 20-40 ms")
        samplesPerChunk = sampleRate * chunkMs / 1000
    }

    /// Little-endian PCM16 chunks ready to send.
    public mutating func push(_ samples: [Int16]) -> [Data] {
        pending += samples
        var out: [Data] = []
        while pending.count >= samplesPerChunk {
            let chunk = pending.withUnsafeBytes { Data($0.prefix(samplesPerChunk * 2)) }
            pending.removeFirst(samplesPerChunk)
            out.append(chunk)
        }
        return out
    }

    public mutating func flush() -> Data? {
        guard !pending.isEmpty else { return nil }
        defer { pending.removeAll() }
        return Self.littleEndian(pending)
    }

    public static func littleEndian(_ s: [Int16]) -> Data {
        // Both supported Mac architectures are little endian.
        s.withUnsafeBytes { Data($0) }
    }
}

/// RMS level in 0...1 (dBFS -50...0 mapped linearly), drives the listening rings.
public enum AudioLevel {
    public static func rms(_ s: [Int16]) -> Double {
        guard !s.isEmpty else { return 0 }
        var sum = 0.0
        for v in s { let f = Double(v) / 32768; sum += f * f }
        return (sum / Double(s.count)).squareRoot()
    }

    public static func level(_ s: [Int16]) -> Double {
        let r = rms(s)
        guard r > 0 else { return 0 }
        let db = 20 * log10(r)
        return min(1, max(0, (db + 50) / 50))
    }
}

/// Request access without opening an audio stream.
@MainActor
public final class MicrophonePermission: ObservableObject {
    @Published public private(set) var status: AVAuthorizationStatus
    @Published public private(set) var requesting = false
    private let readStatus: () -> AVAuthorizationStatus
    private let request: () async -> Bool

    public convenience init() {
        self.init(readStatus: { MicStreamer.permission },
                  request: { await AVCaptureDevice.requestAccess(for: .audio) })
    }

    init(readStatus: @escaping () -> AVAuthorizationStatus, request: @escaping () async -> Bool) {
        self.readStatus = readStatus
        self.request = request
        status = readStatus()
    }

    public func refresh() {
        let current = readStatus()
        if current != status { status = current }
    }

    public func resolve(openSettings: () -> Void) async {
        guard !requesting else { return }
        refresh()
        guard status == .notDetermined else {
            openSettings()
            return
        }
        requesting = true
        defer { requesting = false }
        _ = await request()
        refresh()
    }
}

/// The microphone stream `AppState` drives. `MicStreamer` is the real one;
/// tests substitute a fake that records calls and feeds synthetic PCM.
public protocol MicrophoneStreaming: AnyObject {
    var onChunk: ((Data) -> Void)? { get set }
    var onLevel: ((Double) -> Void)? { get set }
    var deviceID: UInt32? { get set }
    func start() throws
    func stop()
}

/// Microphone -> 24 kHz mono PCM16 chunks. Starting it opens the mic (and may
/// prompt for permission). Push to talk, Live and optional wake detection
/// take turns owning this one stream.
public final class MicStreamer: MicrophoneStreaming {
    let engine = AVAudioEngine()
    private let stateLock = NSLock()
    private let engineLock = NSRecursiveLock()
    private let deliveryQueue = DispatchQueue(label: "ai.freefall.mic.delivery", qos: .userInitiated)
    private var configObserver: NSObjectProtocol?

    private var _converter: PCMConverter?
    private var _chunker = PCMChunker()
    private var _onChunk: ((Data) -> Void)?
    private var _onLevel: ((Double) -> Void)?
    private var _onRouteChange: (() -> Void)?
    private var _running = false
    private var _deviceID: UInt32?
    private var _avoidBluetoothForAlwaysOn = false

    var converter: PCMConverter? {
        get { stateLock.withLock { _converter } }
        set { stateLock.withLock { _converter = newValue } }
    }
    var chunker: PCMChunker {
        get { stateLock.withLock { _chunker } }
        set { stateLock.withLock { _chunker = newValue } }
    }
    public var onChunk: ((Data) -> Void)? {
        get { stateLock.withLock { _onChunk } }
        set { stateLock.withLock { _onChunk = newValue } }
    }
    public var onLevel: ((Double) -> Void)? {
        get { stateLock.withLock { _onLevel } }
        set { stateLock.withLock { _onLevel = newValue } }
    }
    public var onRouteChange: (() -> Void)? {
        get { stateLock.withLock { _onRouteChange } }
        set { stateLock.withLock { _onRouteChange = newValue } }
    }
    public private(set) var running: Bool {
        get { stateLock.withLock { _running } }
        set { stateLock.withLock { _running = newValue } }
    }
    /// Core Audio device to open; nil = the system default input.
    public var deviceID: UInt32? {
        get { stateLock.withLock { _deviceID } }
        set { stateLock.withLock { _deviceID = newValue } }
    }
    /// When true and `deviceID == nil`, prefer the built-in mic over Bluetooth
    /// so always-on wake detection never switches AirPods into mono HFP mode.
    public var avoidBluetoothForAlwaysOn: Bool {
        get { stateLock.withLock { _avoidBluetoothForAlwaysOn } }
        set { stateLock.withLock { _avoidBluetoothForAlwaysOn = newValue } }
    }

    public init() {}

    deinit {
        removeConfigObserver()
    }

    public static var permission: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .audio) }

    public func start() throws {
        try engineLock.withLock {
            guard !running else { return }
            removeConfigObserver()
            engine.reset()
            let (requestedID, avoidBT) = stateLock.withLock { (_deviceID, _avoidBluetoothForAlwaysOn) }
            let input = engine.inputNode
            let chosenID = Self.selectInputDevice(
                requested: requestedID,
                avoidBluetooth: avoidBT,
                defaultID: Self.defaultInputDeviceID,
                transportType: Self.deviceTransportType,
                builtInInput: Self.builtInInputDeviceID
            )
            if var id = chosenID, let unit = input.audioUnit {
                // Explicitly bind the device (even when deviceID == nil) so a
                // previously selected microphone does not remain sticky.
                _ = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                         &id, UInt32(MemoryLayout<UInt32>.size))
            }
            let fmt = Self.tapFormat(hardware: input.inputFormat(forBus: 0), node: input.outputFormat(forBus: 0))
            stateLock.withLock {
                _chunker = PCMChunker()
                _converter = PCMConverter(from: fmt)
            }
            input.installTap(onBus: 0, bufferSize: 1024, format: fmt) { [weak self] buf, _ in
                self?.processBuffer(buf, asyncDelivery: true)
            }
            do {
                try engine.start()
            } catch {
                // Left in place, this tap makes the next start install a second
                // one on bus 0, and AVAudioEngine raises an uncaught exception.
                input.removeTap(onBus: 0)
                throw error
            }
            running = true
            installConfigObserver()
        }
    }

    /// Pure device-selection rule so AirPods HFP protection is unit-testable.
    static func selectInputDevice(
        requested: UInt32?,
        avoidBluetooth: Bool,
        defaultID: () -> UInt32?,
        transportType: (UInt32) -> UInt32?,
        builtInInput: () -> UInt32?
    ) -> UInt32? {
        if let requested { return requested }
        guard let current = defaultID() else { return nil }
        if avoidBluetooth,
           let transport = transportType(current),
           transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE,
           let builtIn = builtInInput() {
            return builtIn
        }
        return current
    }

    private static func defaultInputDeviceID() -> UInt32? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr,
              id != AudioDeviceID(kAudioObjectUnknown) else { return nil }
        return id
    }

    private static func deviceTransportType(_ id: UInt32) -> UInt32? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &transport) == noErr else { return nil }
        return transport
    }

    private static func hasInputChannels(_ id: UInt32) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return false }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, raw) == noErr else { return false }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.contains { $0.mNumberChannels > 0 }
    }

    private static func builtInInputDeviceID() -> UInt32? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr,
              size > 0 else { return nil }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else {
            return nil
        }
        return ids.first { deviceTransportType($0) == kAudioDeviceTransportTypeBuiltIn && hasInputChannels($0) }
    }

    private func installConfigObserver() {
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: nil
        ) { [weak self] _ in
            self?.deliveryQueue.async { [weak self] in
                self?.handleConfigurationChange()
            }
        }
    }

    private func removeConfigObserver() {
        if let observer = configObserver {
            NotificationCenter.default.removeObserver(observer)
            configObserver = nil
        }
    }

    private func handleConfigurationChange() {
        var callback: (() -> Void)?
        engineLock.withLock {
            guard running else { return }
            removeConfigObserver()
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            let (tail, onChunk) = stateLock.withLock { () -> (Data?, ((Data) -> Void)?) in
                _running = false
                _converter = nil
                return (_chunker.flush(), _onChunk)
            }
            if let tail, let onChunk {
                deliveryQueue.async { onChunk(tail) }
            }
            try? start()
            callback = stateLock.withLock { _onRouteChange }
        }
        callback?()
    }

    /// The format the microphone tap is installed with: the input hardware's
    /// own (public #1207). After a switch to the saved device, the node's
    /// output format can still carry the output device's rate (44.1 kHz with
    /// the input at 48 kHz), and installTap then raises "format mismatch" and
    /// the mic never starts. `PCMConverter` resamples either way. The node's
    /// format stays the fallback when the hardware reports none.
    static func tapFormat(hardware: AVAudioFormat, node: AVAudioFormat) -> AVAudioFormat {
        hardware.sampleRate > 0 && hardware.channelCount > 0 ? hardware : node
    }

    public func stop() {
        let flush: (Data?, ((Data) -> Void)?) = engineLock.withLock {
            guard running else { return (nil, nil) }
            removeConfigObserver()
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            return stateLock.withLock {
                _running = false
                _converter = nil
                return (_chunker.flush(), _onChunk)
            }
        }
        if let tail = flush.0, let onChunk = flush.1 {
            deliveryQueue.async { onChunk(tail) }
        }
    }

    /// Public so tests can feed generated buffers without a microphone.
    public func handle(_ buf: AVAudioPCMBuffer) {
        processBuffer(buf, asyncDelivery: false)
    }

    private func processBuffer(_ buf: AVAudioPCMBuffer, asyncDelivery: Bool) {
        let payload: (Double, [Data], ((Double) -> Void)?, ((Data) -> Void)?)? = stateLock.withLock {
            if _converter == nil ||
                _converter?.inputFormat.sampleRate != buf.format.sampleRate ||
                _converter?.inputFormat.channelCount != buf.format.channelCount {
                _converter = PCMConverter(from: buf.format)
            }
            guard let samples = _converter?.convert(buf), !samples.isEmpty else { return nil }
            let level = AudioLevel.level(samples)
            let chunks = _chunker.push(samples)
            return (level, chunks, _onLevel, _onChunk)
        }
        guard let (level, chunks, onLevel, onChunk) = payload else { return }
        if asyncDelivery {
            deliveryQueue.async {
                onLevel?(level)
                for c in chunks { onChunk?(c) }
            }
        } else {
            onLevel?(level)
            for c in chunks { onChunk?(c) }
        }
    }
}

/// Watches whether PCM is still arriving while capture is active. Pure and
/// clock-injected so tests can drive stalls and recoveries without waiting.
/// Any PCM counts, including silence: only missing callbacks are a stall.
public struct MicrophoneAudioWatch: Equatable, Sendable {
    public static let defaultTimeout: TimeInterval = 2.0
    public let timeout: TimeInterval
    private var startedAt: TimeInterval?
    private var lastPCM: TimeInterval?
    private var warned = false

    public init(timeout: TimeInterval = Self.defaultTimeout) { self.timeout = timeout }

    public var isActive: Bool { startedAt != nil }

    public mutating func start(now: TimeInterval) {
        startedAt = now
        lastPCM = nil
        warned = false
    }

    public mutating func stop() {
        startedAt = nil
        lastPCM = nil
        warned = false
    }

    /// A PCM callback arrived. Returns true when this ends a stall that was
    /// already warned about, so the caller can clear the warning once.
    @discardableResult
    public mutating func pcm(now: TimeInterval) -> Bool {
        guard startedAt != nil else { return false }
        lastPCM = now
        let recovered = warned
        warned = false
        return recovered
    }

    /// While a warned stall goes on: seconds since the last PCM (or since
    /// capture started). nil when there is no warned stall.
    public func stalledFor(now: TimeInterval) -> TimeInterval? {
        guard let start = startedAt, warned else { return nil }
        return now - (lastPCM ?? start)
    }

    /// True once per stall, when no PCM arrived for `timeout` seconds since
    /// capture started or the last callback.
    public mutating func check(now: TimeInterval) -> Bool {
        guard let start = startedAt, !warned else { return false }
        guard now - (lastPCM ?? start) >= timeout else { return false }
        warned = true
        return true
    }
}
