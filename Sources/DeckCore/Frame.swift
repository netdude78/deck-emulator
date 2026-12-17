import Foundation

/// One message of the protocol network Stream Decks speak: a header of 16 bytes, then what would go over USB. The format follows
/// @elgato-stream-deck/tcp (MIT License, Copyright (c) 2024 Julian Waller, see THIRD_PARTY_NOTICES.md), where it is called "cora".
public struct Frame: Equatable {
    /// for the deck itself, not for the dock or the network part of a Studio in front of it
    public static let verbatim: UInt16 = 0x8000
    /// the answer to a question for the deck
    public static let result: UInt16 = 0x0100
    public static let magic: [UInt8] = [0x43, 0x93, 0x8A, 0x41]
    static let head = 16, most = 64 << 10

    public enum Op { public static let write: UInt8 = 0, send: UInt8 = 1, get: UInt8 = 2 }

    public var flags: UInt16 = 0
    public var op: UInt8 = 0
    public var id: UInt32 = 0
    public var payload: [UInt8]

    public init(flags: UInt16 = 0, op: UInt8 = 0, id: UInt32 = 0, payload: [UInt8]) {
        (self.flags, self.op, self.id, self.payload) = (flags, op, id, payload)
    }

    public var bytes: [UInt8] { Self.magic + le(flags) + [op, 0] + le(id) + le(UInt32(payload.count)) + payload }
}

func le<T: FixedWidthInteger>(_ v: T) -> [UInt8] { withUnsafeBytes(of: v.littleEndian, Array.init) }

extension [UInt8] {
    /// 16 bits at i, 0 past the end.
    func word(_ i: Int) -> Int { i + 1 < count ? Int(self[i]) | Int(self[i + 1]) << 8 : 0 }
}

/// Splits what arrives into messages.
public struct FrameReader {
    public struct Strange: Error {}
    private var buf: [UInt8] = []
    public init() {}

    /// The messages that are whole now. An error is final: the other end does not speak this protocol.
    public mutating func feed(_ data: some Sequence<UInt8>) throws -> [Frame] {
        buf += data
        var out: [Frame] = [], at = 0
        defer { buf.removeFirst(at) }
        while buf.count - at >= Frame.head {
            let n = buf.word(at + 12) | buf.word(at + 14) << 16
            guard Array(buf[at..<at + 4]) == Frame.magic, n <= Frame.most else { throw Strange() }
            let end = at + Frame.head + n
            guard buf.count >= end else { break }
            out.append(Frame(flags: UInt16(buf.word(at + 4)), op: buf[at + 6], id: UInt32(buf.word(at + 8) | buf.word(at + 10) << 16), payload: Array(buf[at + Frame.head..<end])))
            at = end
        }
        return out
    }
}
