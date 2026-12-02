import Foundation

/// The subset of MessagePack that NetworkTables 4 uses.
public enum MsgPackValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case uint(UInt64)
    case float(Float)
    case double(Double)
    case string(String)
    case binary(Data)
    case array([MsgPackValue])
    case map([MsgPackPair])
    case ext(Int8, Data)

    public var int64: Int64? {
        switch self {
        case .int(let v): return v
        case .uint(let v): return v <= UInt64(Int64.max) ? Int64(v) : nil
        case .double(let v): return Int64(exactly: v.rounded())
        case .float(let v): return Int64(exactly: Double(v).rounded())
        default: return nil
        }
    }

    public var double: Double? {
        switch self {
        case .double(let v): return v
        case .float(let v): return Double(v)
        case .int(let v): return Double(v)
        case .uint(let v): return Double(v)
        default: return nil
        }
    }

    public var bool: Bool? {
        if case .bool(let v) = self { return v }
        return nil
    }

    public var string: String? {
        if case .string(let v) = self { return v }
        return nil
    }

    public var data: Data? {
        if case .binary(let v) = self { return v }
        return nil
    }

    public var array: [MsgPackValue]? {
        if case .array(let v) = self { return v }
        return nil
    }
}

public struct MsgPackPair: Equatable, Sendable {
    public var key: MsgPackValue
    public var value: MsgPackValue
}

public enum MsgPackError: Error {
    case truncated
    case invalidString
}

public struct MsgPackReader {
    private let bytes: [UInt8]
    private(set) var index = 0

    public init(_ data: Data) {
        bytes = [UInt8](data)
    }

    public var isAtEnd: Bool { index >= bytes.count }

    /// Reads every top-level value (NT4 packs several messages into one frame).
    public static func readAll(_ data: Data) throws -> [MsgPackValue] {
        var r = MsgPackReader(data)
        var out: [MsgPackValue] = []
        while !r.isAtEnd { out.append(try r.read()) }
        return out
    }

    private mutating func byte() throws -> UInt8 {
        guard index < bytes.count else { throw MsgPackError.truncated }
        defer { index += 1 }
        return bytes[index]
    }

    private mutating func bigEndian(_ n: Int) throws -> UInt64 {
        guard index + n <= bytes.count else { throw MsgPackError.truncated }
        var v: UInt64 = 0
        for i in 0..<n { v = (v << 8) | UInt64(bytes[index + i]) }
        index += n
        return v
    }

    private mutating func raw(_ n: Int) throws -> Data {
        guard n >= 0, index + n <= bytes.count else { throw MsgPackError.truncated }
        defer { index += n }
        return Data(bytes[index..<index + n])
    }

    private mutating func str(_ n: Int) throws -> MsgPackValue {
        guard let s = String(data: try raw(n), encoding: .utf8) else { throw MsgPackError.invalidString }
        return .string(s)
    }

    private mutating func arr(_ n: Int) throws -> MsgPackValue {
        var a: [MsgPackValue] = []
        a.reserveCapacity(min(n, 4096))
        for _ in 0..<n { a.append(try read()) }
        return .array(a)
    }

    private mutating func map(_ n: Int) throws -> MsgPackValue {
        var m: [MsgPackPair] = []
        for _ in 0..<n { m.append(MsgPackPair(key: try read(), value: try read())) }
        return .map(m)
    }

    private mutating func ext(_ n: Int) throws -> MsgPackValue {
        let type = Int8(bitPattern: try byte())
        return .ext(type, try raw(n))
    }

    public mutating func read() throws -> MsgPackValue {
        let b = try byte()
        switch b {
        case 0x00...0x7f: return .int(Int64(b))
        case 0x80...0x8f: return try map(Int(b & 0x0f))
        case 0x90...0x9f: return try arr(Int(b & 0x0f))
        case 0xa0...0xbf: return try str(Int(b & 0x1f))
        case 0xc0: return .null
        case 0xc2: return .bool(false)
        case 0xc3: return .bool(true)
        case 0xc4: return .binary(try raw(Int(try bigEndian(1))))
        case 0xc5: return .binary(try raw(Int(try bigEndian(2))))
        case 0xc6: return .binary(try raw(Int(try bigEndian(4))))
        case 0xc7: return try ext(Int(try bigEndian(1)))
        case 0xc8: return try ext(Int(try bigEndian(2)))
        case 0xc9: return try ext(Int(try bigEndian(4)))
        case 0xca: return .float(Float(bitPattern: UInt32(try bigEndian(4))))
        case 0xcb: return .double(Double(bitPattern: try bigEndian(8)))
        case 0xcc: return .uint(try bigEndian(1))
        case 0xcd: return .uint(try bigEndian(2))
        case 0xce: return .uint(try bigEndian(4))
        case 0xcf: return .uint(try bigEndian(8))
        case 0xd0: return .int(Int64(Int8(truncatingIfNeeded: try bigEndian(1))))
        case 0xd1: return .int(Int64(Int16(truncatingIfNeeded: try bigEndian(2))))
        case 0xd2: return .int(Int64(Int32(truncatingIfNeeded: try bigEndian(4))))
        case 0xd3: return .int(Int64(bitPattern: try bigEndian(8)))
        case 0xd4: return try ext(1)
        case 0xd5: return try ext(2)
        case 0xd6: return try ext(4)
        case 0xd7: return try ext(8)
        case 0xd8: return try ext(16)
        case 0xd9: return try str(Int(try bigEndian(1)))
        case 0xda: return try str(Int(try bigEndian(2)))
        case 0xdb: return try str(Int(try bigEndian(4)))
        case 0xdc: return try arr(Int(try bigEndian(2)))
        case 0xdd: return try arr(Int(try bigEndian(4)))
        case 0xde: return try map(Int(try bigEndian(2)))
        case 0xdf: return try map(Int(try bigEndian(4)))
        default: return .int(Int64(Int8(bitPattern: b))) // negative fixint 0xe0...0xff
        }
    }
}

public enum MsgPackWriter {
    public static func encode(_ value: MsgPackValue) -> Data {
        var out: [UInt8] = []
        write(value, into: &out)
        return Data(out)
    }

    private static func be<T: FixedWidthInteger>(_ v: T, _ out: inout [UInt8]) {
        withUnsafeBytes(of: v.bigEndian) { out.append(contentsOf: $0) }
    }

    public static func write(_ value: MsgPackValue, into out: inout [UInt8]) {
        switch value {
        case .null: out.append(0xc0)
        case .bool(let b): out.append(b ? 0xc3 : 0xc2)
        case .int(let v):
            if v >= 0 && v <= 0x7f { out.append(UInt8(v)) }
            else if v < 0 && v >= -32 { out.append(UInt8(bitPattern: Int8(v))) }
            else { out.append(0xd3); be(v, &out) }
        case .uint(let v):
            if v <= 0x7f { out.append(UInt8(v)) } else { out.append(0xcf); be(v, &out) }
        case .float(let f): out.append(0xca); be(f.bitPattern, &out)
        case .double(let d): out.append(0xcb); be(d.bitPattern, &out)
        case .string(let s):
            let u = Array(s.utf8)
            if u.count <= 31 { out.append(0xa0 | UInt8(u.count)) }
            else if u.count <= 0xff { out.append(0xd9); out.append(UInt8(u.count)) }
            else if u.count <= 0xffff { out.append(0xda); be(UInt16(u.count), &out) }
            else { out.append(0xdb); be(UInt32(u.count), &out) }
            out.append(contentsOf: u)
        case .binary(let d):
            if d.count <= 0xff { out.append(0xc4); out.append(UInt8(d.count)) }
            else if d.count <= 0xffff { out.append(0xc5); be(UInt16(d.count), &out) }
            else { out.append(0xc6); be(UInt32(d.count), &out) }
            out.append(contentsOf: d)
        case .array(let a):
            if a.count <= 15 { out.append(0x90 | UInt8(a.count)) }
            else if a.count <= 0xffff { out.append(0xdc); be(UInt16(a.count), &out) }
            else { out.append(0xdd); be(UInt32(a.count), &out) }
            for v in a { write(v, into: &out) }
        case .map(let m):
            if m.count <= 15 { out.append(0x80 | UInt8(m.count)) }
            else if m.count <= 0xffff { out.append(0xde); be(UInt16(m.count), &out) }
            else { out.append(0xdf); be(UInt32(m.count), &out) }
            for p in m { write(p.key, into: &out); write(p.value, into: &out) }
        case .ext(let type, let d):
            out.append(0xc7); out.append(UInt8(d.count)); out.append(UInt8(bitPattern: type))
            out.append(contentsOf: d)
        }
    }
}
