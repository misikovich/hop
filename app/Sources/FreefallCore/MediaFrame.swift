import Foundation

/// Binary media frame: `[1 byte kind][8 bytes float64 ts][4 bytes uint32 seq][payload]`.
/// Header fields are big-endian (network order, Python `struct.pack(">BdI", ...)`).
/// PCM16 audio samples inside the payload stay little-endian.
public struct MediaFrame: Equatable, Sendable {
    public enum Kind: UInt8, Sendable {
        case jpeg = 0x01
        case pcm16 = 0x02
        /// Brain -> client: the live agent's voice, PCM16 24 kHz mono.
        case voice = 0x03
        /// Client -> brain: a JPEG screen frame with its FrameMeta in the same
        /// message: `[4 bytes uint32 BE meta length][meta JSON UTF-8][JPEG]`.
        case jpegMeta = 0x04
    }

    public static let headerSize = 13

    public var kind: Kind
    public var ts: Double
    public var seq: UInt32
    public var payload: Data

    public init(kind: Kind, ts: Double, seq: UInt32, payload: Data) {
        self.kind = kind
        self.ts = ts
        self.seq = seq
        self.payload = payload
    }

    private static let metaEncoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        return e
    }()

    /// Encode a complete kind-4 screen wire frame in a single buffer allocation
    /// (13-byte header + 4-byte meta length + meta JSON + JPEG) to avoid copying
    /// the JPEG payload twice.
    public static func encodedScreen(ts: Double, seq: UInt32, jpeg: Data, meta: FrameMeta) -> Data? {
        guard let metaData = try? Self.metaEncoder.encode(meta) else { return nil }
        var out = Data(capacity: Self.headerSize + 4 + metaData.count + jpeg.count)
        out.append(Kind.jpegMeta.rawValue)
        var tsBits = ts.bitPattern.bigEndian
        withUnsafeBytes(of: &tsBits) { out.append(contentsOf: $0) }
        var seqBE = seq.bigEndian
        withUnsafeBytes(of: &seqBE) { out.append(contentsOf: $0) }
        var length = UInt32(metaData.count).bigEndian
        withUnsafeBytes(of: &length) { out.append(contentsOf: $0) }
        out.append(metaData)
        out.append(jpeg)
        return out
    }

    public func encoded() -> Data {
        var out = Data(capacity: Self.headerSize + payload.count)
        out.append(kind.rawValue)
        var tsBits = ts.bitPattern.bigEndian
        withUnsafeBytes(of: &tsBits) { out.append(contentsOf: $0) }
        var seqBE = seq.bigEndian
        withUnsafeBytes(of: &seqBE) { out.append(contentsOf: $0) }
        out.append(payload)
        return out
    }

    public enum DecodeError: Error, Equatable { case tooShort, unknownKind(UInt8) }

    public static func decode(_ data: Data) throws -> MediaFrame {
        guard data.count >= headerSize else { throw DecodeError.tooShort }
        let bytes = [UInt8](data.prefix(headerSize))
        guard let kind = Kind(rawValue: bytes[0]) else { throw DecodeError.unknownKind(bytes[0]) }
        var tsBits: UInt64 = 0
        for i in 1...8 { tsBits = (tsBits << 8) | UInt64(bytes[i]) }
        var seq: UInt32 = 0
        for i in 9...12 { seq = (seq << 8) | UInt32(bytes[i]) }
        return MediaFrame(kind: kind, ts: Double(bitPattern: tsBits), seq: seq, payload: Data(data.dropFirst(headerSize)))
    }
}
