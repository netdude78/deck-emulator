import XCTest
@testable import DeckCore

final class DeckCoreTests: XCTestCase {
    func testLines() {
        let l = Line(parsing: #"ADD-DEVICE OK DEVICEID="a \"b\" \\c" N=3 E="" "#)
        XCTAssertEqual(l.command, "ADD-DEVICE")
        XCTAssertEqual(l.params, ["DEVICEID": #"a "b" \c"#, "N": "3", "E": ""])
        XCTAssertTrue(l.flags.contains("OK") && l.truthy("N") && !l.truthy("E"))
        XCTAssertEqual(Line(parsing: Line.format("X", ["A": "q\"\\ \nz"]).dropLast()).params["A"], "q\"\\ z")
        XCTAssertTrue(apiVersion("1.14.0", atLeast: "1.9") && !apiVersion("1.8.3", atLeast: "1.9"))
    }

    func testModels() throws {
        let counts: [DeckModel: (Int, Int)] = [.mini: (6, 6), .neo: (8, 11), .plus: (8, 16), .mk2: (15, 15), .xl: (32, 32), .plusXL: (36, 48), .studio: (32, 34)]
        for m in DeckModel.allCases {
            XCTAssertEqual(m.keys.count, counts[m]!.0, m.name)
            XCTAssertEqual(Set(m.controls.map(\.id)).count, counts[m]!.1, "\(m.name): ids")
            let j = try JSONSerialization.jsonObject(with: m.manifest(leds: true)) as! [String: Any]
            let presets = j["stylePresets"] as! [String: Any]
            for c in (j["controls"] as! [String: [String: Any]]).values { XCTAssertNotNil(presets[c["stylePreset"] as! String]) }
        }
        XCTAssertEqual(Set(DeckModel.allCases.map(\.code)).count, 7)
    }

    func testStrip() {
        func g(_ x: CGFloat, _ y: CGFloat, _ x2: CGFloat, _ y2: CGFloat) -> StripGesture { .of(from: .init(x: x, y: y), to: .init(x: x2, y: y2), width: 400, cells: 4) }
        XCTAssertEqual(g(150, 20, 152, 21), .tap(cell: 1))
        XCTAssertEqual(g(350, 40, 352, 5), .turn(cell: 3, up: true))
        XCTAssertEqual(g(350, 5, 350, 40), .turn(cell: 3, up: false))
        XCTAssertEqual(g(300, 20, 100, 25), .page(forward: true))
        XCTAssertEqual(g(100, 20, 300, 25), .page(forward: false))
        XCTAssertEqual(g(100, 0, 130, 25), .none)
    }

    /// Every deck type against a running server: DECK_LIVE=host:port. It only plugs decks in; it presses nothing.
    func testLive() throws {
        guard let live = ProcessInfo.processInfo.environment["DECK_LIVE"]?.split(separator: ":"), live.count == 2 else { throw XCTSkip("DECK_LIVE is not set") }
        let c = DeckClient(host: String(live[0]), port: UInt16(live[1])!, model: .mini) { "EMU-TEST-\($0.code)" }
        var seen: [String: ControlState] = [:], on = false, bright = -1
        c.onState = { seen[$0] = $1 }
        c.onStatus = { on = $0 == .connected; print("status", $0) }
        c.onBrightness = { bright = $0 }
        c.start()
        for m in DeckModel.allCases {
            if m != .mini { seen = [:]; c.change(to: m) }
            let end = Date().addingTimeInterval(5)
            while seen.count < m.controls.count, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            XCTAssertEqual(Set(seen.keys), Set(m.controls.map(\.id)), m.name)
            for k in m.controls where k.width > 0 { XCTAssertNotNil(seen[k.id]?.picture, "\(m.name) \(k.id)") }
            for k in m.knobs where k.kind == .ring { XCTAssertEqual(seen[k.id]?.leds?.count, 72) }
        }
        XCTAssertTrue(on && bright > 0)
        RunLoop.main.run(until: Date().addingTimeInterval(8)) // pings keep it connected
        XCTAssertTrue(on)
        c.stop()
    }
}
