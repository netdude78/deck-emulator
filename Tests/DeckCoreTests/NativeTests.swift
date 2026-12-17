import CoreGraphics
import ImageIO
import Network
import XCTest
@testable import DeckCore

final class NativeTests: XCTestCase {
    private func hex(_ s: String, _ n: Int = 0) -> [UInt8] {
        let c = Array(s.filter { $0 != " " })
        let b = stride(from: 0, to: c.count, by: 2).map { UInt8(String(c[$0...$0 + 1]), radix: 16)! }
        return b + [UInt8](repeating: 0, count: max(0, n - b.count))
    }
    private func xl() -> NativeDeck { NativeDeck(model: .xl, serial: "CL00A0A00000", dockSerial: "ABCDE12345F67G", deckPort: 20001) }
    private let plain = "43938a41 0000 0000 00000000 00020000", deck = "43938a41 0080 0000 00000000 00020000"

    /// What a real Network Dock with an XL sent when Companion asked, from a packet capture (the serial numbers are invented).
    func testSameAsTheCapture() throws {
        let d = xl()
        func ask(_ s: String, _ door: NativeDeck.Door) throws -> [UInt8]? {
            var r = FrameReader()
            return d.take(try XCTUnwrap(r.feed(hex(s)).first), at: door)?.bytes
        }
        XCTAssertEqual(NativeDeck.keepAlive.bytes, hex(plain + "010a02000100", 528))
        let who = "43938a41 0000 0200 54af3b00 02000000 0380", shape = "43938a41 0080 0200 78462100 01000000 08"
        XCTAssertEqual(try ask(who, .first), hex(plain + "0380 00000000000000000000 d90f ffff", 528))
        XCTAssertNil(try ask(shape, .first)) // only the port of the deck answers this, and not the other one
        XCTAssertNil(try ask(who, .deck))
        XCTAssertEqual(try ask("43938a41 0080 0200 18543100 01000000 08", .deck), hex("43938a41 0081 0000 18543100 20000000 08 04 08 6000 6000 0004 5802 020200010404", 48))
        XCTAssertEqual(try ask("43938a41 0000 0200 01000000 02000000 0384", .first), hex(plain + "0384000e" + "ABCDE12345F67G".utf8.map { String(format: "%02x", $0) }.joined(), 528))
        XCTAssertEqual(try ask("43938a41 0080 0200 3dd42f00 01000000 06", .deck), hex("43938a41 0081 0000 3dd42f00 20000000 060c" + "CL00A0A00000".utf8.map { String(format: "%02x", $0) }.joined(), 48))
        let fw = try XCTUnwrap(ask("43938a41 0000 0200 01000000 02000000 0383", .first))
        XCTAssertEqual(String(decoding: fw[24..<32], as: UTF8.self), "1.01.013")

        var child = hex(plain + "010b7c00 02 0408 6000 6000 0004 5802 020200010404", 528)
        child.replaceSubrange(16 + 26..<16 + 36, with: hex("d90f 6c00 456c6761746f"))
        child.replaceSubrange(16 + 94..<16 + 106, with: Array("CL00A0A00000".utf8))
        child.replaceSubrange(16 + 126..<16 + 128, with: hex("214e"))
        XCTAssertEqual(try ask("43938a41 0000 0200 01000000 02000000 031c", .first), child)
        XCTAssertEqual(try ask("43938a41 0000 0200 01000000 02000000 031c", .deck), child)
        d.plugged = false
        XCTAssertEqual(d.child.payload[4], 0)

        let key = d.model.keys[10]
        XCTAssertEqual(d.press(key, true)?.bytes, hex(deck + "01002000 00000000 00000000 000001", 528))
        XCTAssertEqual(d.press(key, false)?.bytes, hex(deck + "01002000", 528))
    }

    func testReader() throws {
        let all = Frame(id: 1, payload: [1, 2, 3]).bytes + Frame(flags: 0x8000, op: 2, id: 0xFFEEDD, payload: [UInt8](repeating: 7, count: 600)).bytes
        var r = FrameReader(), got: [Frame] = []
        for b in all { got += try r.feed([b]) }
        XCTAssertEqual(got.map(\.payload.count), [3, 600])
        XCTAssertEqual(got[1].id, 0xFFEEDD)
        for bad in [Array("GET / HTTP/1.1\r\n\r\n".utf8), hex("43938a41 00000000 00000000 ffffffff")] {
            var r = FrameReader()
            XCTAssertThrowsError(try r.feed(bad))
        }
    }

    func testOnlyDecksWithANetworkPortOrADock() {
        XCTAssertEqual(DeckModel.allCases.filter { !$0.isNative }, [.mini])
        XCTAssertEqual(DeckModel.allCases.filter { $0.isNative && !$0.needsDock }, [.studio])
    }

    func testInput() {
        func deck(_ m: DeckModel) -> NativeDeck { NativeDeck(model: m, serial: "S", dockSerial: "D", deckPort: 1) }
        let plus = deck(.plus), m = DeckModel.plus
        XCTAssertEqual(plus.press(m.knobs[2], true)?.payload.prefix(9), [1, 3, 5, 0, 0, 0, 0, 1, 0])
        XCTAssertEqual(plus.rotate(m.knobs[1], -2).map { Array($0.payload.prefix(9)) }, [[1, 3, 5, 0, 1, 0, 254, 0, 0]])
        XCTAssertEqual(plus.rotate(m.knobs[0], 300).count, 3)
        XCTAssertEqual(plus.press(m.cells[1], true)?.payload.prefix(10), [1, 2, 10, 0, 1, 0, 44, 1, 50, 0])
        XCTAssertNil(plus.press(m.cells[1], false))
        let up = plus.rotate(m.cells[3], 1)[0].payload
        XCTAssertEqual([up.word(6), up.word(8), up.word(10), up.word(12)], [700, 85, 700, 15])
        let on = plus.swipe(forward: true)!.payload
        XCTAssertGreaterThan(on.word(6), on.word(10))
        let neo = deck(.neo)
        XCTAssertEqual(neo.press(DeckModel.neo.extras[2], true)?.payload.prefix(14), [1, 0, 10, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1])
        XCTAssertEqual(deck(.studio).press(DeckModel.studio.keys[16], true)?.payload[20], 1) // the first key of the second row
    }

    /// The lights of a ring come out as they were before the controller turned and dimmed them.
    func testRing() {
        let d = NativeDeck(model: .studio, serial: "S", dockSerial: "D", deckPort: 1)
        for knob in 0...1 {
            var want = [UInt8](repeating: 0, count: 72), p = [UInt8](repeating: 0, count: 1024), got: [UInt8]?
            (want[0], want[4], want[71]) = (255, 255, 255)
            p.replaceSubrange(0..<3, with: [2, 0x0F, UInt8(knob)])
            for i in 0..<24 { for j in 0..<3 { p[3 + i * 3 + j] = want[(i + 13 + knob * 12) % 24 * 3 + j] } }
            d.onState = { got = $0 == DeckModel.studio.knobs[knob].id ? $1.leds : nil }
            _ = d.take(Frame(flags: Frame.verbatim, payload: p), at: .first)
            XCTAssertEqual(got, want)
            _ = d.take(Frame(flags: Frame.verbatim, payload: [2, 0x10, UInt8(knob), 0, 0, 255]), at: .first)
            XCTAssertEqual(got, want, "the light in the middle leaves the ring alone")
        }
    }

    /// A controller over TCP: it finds the dock and the deck in it, shows something, gets a key, and is told when another deck is put in.
    func testOverTCP() throws {
        let host = DeckHost(port: 45343, deckPort: 45344, model: .xl, dockSerial: "DOCK") { "EMU-\($0.code)" }
        var status = LinkStatus.off, bright = 0, shown: [String: ControlState] = [:]
        host.onStatus = { status = $0 }
        host.onBrightness = { bright = $0 }
        host.onState = { shown[$0] = $1 }
        func wait(_ what: String, _ ok: () -> Bool) {
            let end = Date().addingTimeInterval(8)
            while !ok(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            XCTAssertTrue(ok(), what)
        }
        final class Caller {
            let c: NWConnection
            var r = FrameReader(), got: [Frame] = [], open = true
            init(_ port: UInt16) {
                c = NWConnection(host: "127.0.0.1", port: .init(rawValue: port)!, using: .tcp)
                c.start(queue: .main)
                read()
            }
            func read() {
                c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] d, _, end, e in
                    guard let self else { return }
                    for f in (try? self.r.feed(d ?? Data())) ?? [] {
                        self.got.append(f)
                        if f.payload.prefix(2) == [1, 10] { self.send(Frame(flags: 0x200, payload: [3, 26] + [UInt8](repeating: 0, count: 30))) }
                    }
                    if end || e != nil { self.open = false } else { self.read() }
                }
            }
            func send(_ f: Frame) { c.send(content: Data(f.bytes), completion: .idempotent) }
            func last(_ a: UInt8, _ b: UInt8) -> Frame? { got.last { $0.payload.prefix(2) == [a, b] } }
        }
        host.start()
        wait("listening") { status == .listening }
        let dock = Caller(45343)
        wait("the dock speaks first") { dock.last(1, 10) != nil }
        wait("docked") { status == .docked("127.0.0.1") }
        dock.send(Frame(op: 2, id: 5, payload: [3, 0x1C]))
        wait("the deck in it") { dock.last(1, 11)?.payload.word(28) == 0x6C && dock.last(1, 11)?.payload.word(126) == 45344 }
        let deck = Caller(45344)
        wait("controlled") { status == .controlled("127.0.0.1") }
        deck.send(Frame(flags: 0x8000, op: 1, payload: [3, 8, 64] + [UInt8](repeating: 0, count: 29)))
        deck.send(Frame(flags: 0x8000, op: 1, payload: [3, 6, 9, 255, 0, 0]))
        wait("shown") { bright == 64 && shown["1/1"]?.image != nil }
        host.press(DeckModel.xl.keys[31], true)
        wait("a key") { deck.got.contains { $0.flags == 0x8000 && $0.payload.prefix(2) == [1, 0] && $0.payload[35] == 1 } }
        host.change(to: .mini)
        XCTAssertTrue(deck.open) // a Mini does not fit
        host.change(to: .plus)
        wait("taken out") { !deck.open && dock.last(1, 11)?.payload[4] == 0 }
        wait("another one") { dock.last(1, 11)?.payload.word(28) == 0x84 }
        let before = dock.got.filter { $0.payload.prefix(2) == [1, 10] }.count
        wait("the keep-alive goes on") { dock.got.filter { $0.payload.prefix(2) == [1, 10] }.count > before }

        let other = DeckHost(port: 45343, deckPort: 45346, model: .xl, dockSerial: "D2") { _ in "X" }
        var why = LinkStatus.off
        other.onStatus = { why = $0 }
        other.start()
        wait("the port is taken") { why == .refused("port 45343 is in use on this Mac") }
        host.change(to: .studio)
        wait("a Studio is a device of its own") { !dock.open }
        host.stop()
        XCTAssertEqual(status, .off)
        host.start()
        wait("the same port again") { status == .listening }
        host.stop()
    }
}
