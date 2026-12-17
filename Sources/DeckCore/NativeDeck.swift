import CoreGraphics
import Foundation
import ImageIO

// The device side of Elgato's network protocol: what a Stream Deck Studio, or an Elgato Network Dock with a deck in it, answers, shows and
// reports. Written from a packet capture of a real Network Dock with an XL, and from the controller side in @elgato-stream-deck/tcp and
// /core (https://github.com/Julusian/node-elgato-stream-deck), MIT License, Copyright (c) 2021, 2024 Julian Waller. See THIRD_PARTY_NOTICES.md.

extension DeckModel {
    /// Where a Studio and a Network Dock listen.
    public static let nativePort: UInt16 = 5343

    /// The USB product number; nil = it cannot be reached over the network. A Mini speaks an older protocol with other pictures.
    var product16: UInt16? {
        switch self {
        case .mini: nil
        case .neo: 0x9A
        case .plus: 0x84
        case .mk2: 0x80
        case .xl: 0x6C
        case .plusXL: 0xC6
        case .studio: 0xAA
        }
    }
    public var isNative: Bool { product16 != nil }
    /// A Studio has its own network port. The others need a dock.
    public var needsDock: Bool { self != .studio }

    /// The pixels of the whole screen behind the keys.
    fileprivate var panel: (w: Int, h: Int) {
        switch self {
        case .mini: (320, 240)
        case .neo: (480, 320)
        case .plus: (800, 480)
        case .mk2: (480, 272)
        case .xl: (1024, 600)
        case .plusXL: (1280, 800)
        case .studio: (2304, 224)
        }
    }
    fileprivate enum Turned { case upright, half, left }
    /// How pictures are turned when they arrive: these decks have their screens built in upside down, or sideways.
    fileprivate var turned: Turned {
        switch self {
        case .plus, .studio: .upright
        case .plusXL: .left
        default: .half
        }
    }
}

/// What a network deck says and shows. It does no networking: DeckHost carries its messages.
public final class NativeDeck {
    /// The first port is that of the dock or the Studio, the other one that of the deck in the dock.
    public enum Door { case first, deck }

    static let elgato: UInt16 = 0x0FD9, dock: UInt16 = 0xFFFF
    static let firmware = Array("1.01.013".utf8), deckFirmware = Array("1.01.000".utf8)

    public let model: DeckModel
    public let serial: String, dockSerial: String, deckPort: UInt16
    /// false = the dock says that it is empty
    public var plugged = true
    public var onState: (String, ControlState) -> Void = { _, _ in }
    public var onBrightness: (Int) -> Void = { _ in }
    public var onClear: () -> Void = {}
    /// a message that it does not know
    public var onStrange: ([UInt8]) -> Void = { _ in }

    private var partial: [UInt8: [UInt8]] = [:] // the pages so far, by the kind of picture
    private var strip: CGContext?
    private var lights: [Int: ControlState] = [:] // of a Studio's knobs: the ring and the middle come in messages of their own
    private var down: Set<Int> = [], knobsDown: Set<Int> = []

    public init(model: DeckModel, serial: String, dockSerial: String, deckPort: UInt16) {
        (self.model, self.serial, self.dockSerial, self.deckPort) = (model, serial, dockSerial, deckPort)
    }

    // ---- what it says

    private static func block(_ p: [UInt8], _ n: Int = 512) -> [UInt8] { p + [UInt8](repeating: 0, count: max(0, n - p.count)) }

    /// Sent at once, and every 4 seconds. The controller gives up after 5 seconds without it.
    public static let keepAlive = Frame(payload: block([1, 0x0A, 2, 0, 1, 0]))

    /// Rows, columns, the pixels of a key and of the whole screen. The last six bytes are those of an XL.
    private var shape: [UInt8] {
        [UInt8(model.rows), UInt8(model.columns)] + le(UInt16(model.pixels.w)) + le(UInt16(model.pixels.h)) + le(UInt16(model.panel.w)) + le(UInt16(model.panel.h)) + [2, 2, 0, 1, 4, 4]
    }

    /// Which deck is in the dock and on which port it is. Also sent when one is plugged in or out. A Studio has nothing plugged in.
    public var child: Frame {
        var p = Self.block([1, 0x0B, 0x7C, 0])
        if model.needsDock, plugged, let product = model.product16 {
            p[4] = 2
            p.replaceSubrange(5..<5 + shape.count, with: shape)
            p.replaceSubrange(26..<30, with: le(Self.elgato) + le(product))
            p.replaceSubrange(30..<36, with: Array("Elgato".utf8))
            let s = Array(serial.utf8.prefix(31))
            p.replaceSubrange(94..<94 + s.count, with: s)
            p.replaceSubrange(126..<128, with: le(deckPort))
        }
        return Frame(payload: p)
    }

    /// Takes a message and returns the answer, if there is one.
    public func take(_ f: Frame, at door: Door) -> Frame? {
        let p = f.payload
        guard !p.isEmpty else { return nil }
        if f.op == Frame.Op.get { return answer(f, door) }
        if p.count > 2, p[0] == 3, p[1] == 0x1A { return nil } // the answer to the keep-alive
        guard f.flags & Frame.verbatim != 0, door == .deck || !model.needsDock else { // a dock shows nothing itself
            onStrange(p)
            return nil
        }
        show(p)
        return nil
    }

    private func answer(_ f: Frame, _ door: Door) -> Frame? {
        let p = f.payload
        if f.flags & Frame.verbatim != 0 {
            // The controller tells by the answer to 08 that this is the port of a deck, so the first port does not answer.
            guard door == .deck else { return nil }
            func say(_ b: [UInt8]) -> Frame { Frame(flags: Frame.verbatim | Frame.result, id: f.id, payload: Self.block(b, 32)) }
            switch p[0] {
            case 0x08: return say([8] + shape.prefix(2) + shape.dropFirst(2))
            case 0x06: return say([6, UInt8(serial.utf8.count)] + serial.utf8)
            case 0x05: return say([5, 12, 0, 0, 0, 0] + Self.deckFirmware)
            default: return nil
            }
        }
        guard p.count > 1, p[0] == 3 else { return nil }
        if p[1] == 0x1C { return child }
        guard door == .first else { return nil }
        let name = model.needsDock ? dockSerial : serial
        switch p[1] {
        case 0x80: return Frame(payload: Self.block([3, 0x80] + [UInt8](repeating: 0, count: 10) + le(Self.elgato) + le(model.needsDock ? Self.dock : model.product16 ?? 0)))
        case 0x83, 0x86, 0x8A: return Frame(payload: Self.block([3, p[1], 0, 0, 0, 0, 0, 0] + Self.firmware)) // its own, and that of a Studio's knobs
        case 0x84: return Frame(payload: Self.block([3, 0x84, 0, UInt8(name.utf8.count)] + name.utf8))
        case 0x85: // a hardware address, marked as made up
            let h = name.utf8.reduce(UInt64(5381)) { ($0 &* 33) ^ UInt64($1) }
            return Frame(payload: Self.block([3, 0x85, 0, 6, 2] + le(h).prefix(5)))
        default: return nil
        }
    }

    // ---- what it shows

    private func show(_ p: [UInt8]) {
        switch (p[0], p.count > 1 ? p[1] : 0) {
        case (2, 0x07), (2, 0x0B): picture(p, last: p.count > 3 && p[3] == 1, page: p.word(6), size: p.word(4), head: 8)
        case (2, 0x0C): picture(p, last: p.count > 10 && p[10] == 1, page: p.word(11), size: p.word(13), head: 16)
        case (2, 0x0F) where p.count >= 3 + 3 * DeckModel.ledCount: ring(Int(p[2]), p)
        case (2, 0x10) where p.count > 5:
            light(Int(p[2])) { $0.color = Self.hex(p, 3) }
        case (3, 0x02): clear()
        case (3, 0x05) where p.count > 5: // a whole screen: the Studio has two, side by side
            let wide = model == .studio ? model.columns / 2 : model.columns
            let mine = model.keys.enumerated().filter { $0.offset % model.columns / wide == Int(p[2]) }.map(\.element)
            for c in mine + (p[2] == 0 ? model.cells + model.extras.filter { $0.kind == .info } : []) { fill(c, p, 3) }
            if p[2] == 0 { strip = nil }
        case (3, 0x06) where p.count > 5:
            if let c = key(Int(p[2])) { c.kind == .touch ? onState(c.id, ControlState(color: Self.hex(p, 3))) : fill(c, p, 3) }
        case (3, 0x08) where p.count > 2: onBrightness(min(100, Int(p[2])))
        default: onStrange(p)
        }
    }

    public func clear() {
        partial = [:]
        strip = nil
        lights = [:]
        onClear()
    }

    /// The keys by their number, and after them the touch points of a Neo.
    private var numbered: [Control] { model.keys + model.extras.filter { $0.kind == .touch } }
    private func key(_ i: Int) -> Control? { numbered.dropFirst(i).first }

    private static func hex(_ p: [UInt8], _ i: Int) -> String { String(format: "#%02x%02x%02x", p[i], p[i + 1], p[i + 2]) }

    private func fill(_ c: Control, _ p: [UInt8], _ i: Int) {
        guard let g = Self.canvas(1, 1) else { return }
        g.setFillColor(CGColor(srgbRed: CGFloat(p[i]) / 255, green: CGFloat(p[i + 1]) / 255, blue: CGFloat(p[i + 2]) / 255, alpha: 1))
        g.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        onState(c.id, ControlState(image: g.makeImage()))
    }

    /// Pictures are JPEG, in pages.
    private func picture(_ p: [UInt8], last: Bool, page: Int, size: Int, head: Int) {
        guard p.count >= head + size else { return onStrange(p) }
        var data = page == 0 ? [] : partial[p[1]] ?? []
        data += p[head..<head + size]
        partial[p[1]] = last || data.count > 4 << 20 ? nil : data
        guard last else { return }
        guard let src = CGImageSourceCreateWithData(Data(data) as CFData, nil), let raw = CGImageSourceCreateImageAtIndex(src, 0, nil), let img = upright(raw) else { return onStrange(p) }
        switch p[1] {
        case 0x07: if let c = key(Int(p[2])), c.kind == .key { onState(c.id, ControlState(image: img)) }
        case 0x0B: if let c = model.extras.first(where: { $0.kind == .info }) { onState(c.id, ControlState(image: img)) }
        default: draw(img, CGRect(x: p.word(2), y: p.word(4), width: p.word(6), height: p.word(8)))
        }
    }

    /// Any part of the touch strip may be drawn, so it is kept whole and cut into its cells.
    private func draw(_ img: CGImage, _ r: CGRect) {
        guard let one = model.cells.first else { return }
        if strip == nil { strip = Self.canvas(one.width * model.cells.count, one.height) }
        guard let g = strip else { return }
        g.draw(img, in: CGRect(x: r.minX, y: CGFloat(one.height) - r.maxY, width: r.width, height: r.height))
        guard let whole = g.makeImage() else { return }
        for (i, c) in model.cells.enumerated() {
            let cell = CGRect(x: i * c.width, y: 0, width: c.width, height: c.height)
            if cell.intersects(r) { onState(c.id, ControlState(image: whole.cropping(to: cell))) }
        }
    }

    private static func canvas(_ w: Int, _ h: Int) -> CGContext? {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    }

    private func upright(_ img: CGImage) -> CGImage? {
        let w = img.width, h = img.height
        let g: CGContext?
        switch model.turned {
        case .upright: return img
        case .half:
            g = Self.canvas(w, h)
            g?.translateBy(x: CGFloat(w), y: CGFloat(h))
            g?.rotate(by: .pi)
        case .left: // it was turned counterclockwise
            g = Self.canvas(h, w)
            g?.translateBy(x: 0, y: CGFloat(w))
            g?.rotate(by: -.pi / 2)
        }
        g?.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return g?.makeImage()
    }

    /// The lights around a knob of a Studio. Controllers start at the 13th light, the right knob is built in the other way up, and the
    /// values are dimmed for lights that are far brighter than a screen. All that is undone here.
    private func ring(_ i: Int, _ p: [UInt8]) {
        let n = DeckModel.ledCount, first = 13 + (i == 1 ? n / 2 : 0)
        var out = [UInt8](repeating: 0, count: 3 * n)
        for l in 0..<n {
            for j in 0..<3 { out[(l + first) % n * 3 + j] = UInt8((255 * pow(Double(p[3 + l * 3 + j]) / 255, 1 / 2.5)).rounded()) }
        }
        light(i) { $0.leds = out }
    }

    private func light(_ i: Int, _ change: (inout ControlState) -> Void) {
        guard let c = model.knobs.dropFirst(i).first, c.kind == .ring else { return }
        change(&lights[i, default: ControlState()])
        onState(c.id, lights[i]!)
    }

    // ---- what is done on it

    private static func input(_ kind: UInt8, _ p: [UInt8]) -> Frame { Frame(flags: Frame.verbatim, payload: block([1, kind] + le(UInt16(p.count)) + p)) }

    /// What to report when a key, a knob or a cell of the strip goes down or up.
    public func press(_ c: Control, _ on: Bool) -> Frame? {
        switch c.kind {
        case .key, .touch:
            guard let i = numbered.firstIndex(of: c) else { return nil }
            if on { down.insert(i) } else { down.remove(i) }
            return Self.input(0, numbered.indices.map { down.contains($0) ? 1 : 0 })
        case .knob, .ring:
            guard let i = model.knobs.firstIndex(of: c) else { return nil }
            if on { knobsDown.insert(i) } else { knobsDown.remove(i) }
            return Self.input(3, [0] + model.knobs.indices.map { knobsDown.contains($0) ? 1 : 0 })
        case .cell: // the strip reports a tap once
            guard on, let i = model.cells.firstIndex(of: c) else { return nil }
            return touch(1, CGPoint(x: i * c.width + c.width / 2, y: c.height / 2))
        case .info: return nil
        }
    }

    /// Clicks of a knob, clockwise positive. On a cell of the strip: a swipe up or down.
    public func rotate(_ c: Control, _ clicks: Int) -> [Frame] {
        if let i = model.cells.firstIndex(of: c) {
            let x = i * c.width + c.width / 2
            return [touch(3, CGPoint(x: x, y: clicks > 0 ? 85 : 15), CGPoint(x: x, y: clicks > 0 ? 15 : 85))]
        }
        guard let i = model.knobs.firstIndex(of: c) else { return [] }
        var left = clicks, out: [Frame] = []
        while left != 0 {
            let n = max(-127, min(127, left))
            out.append(Self.input(3, [1] + model.knobs.indices.map { $0 == i ? UInt8(bitPattern: Int8(n)) : 0 }))
            left -= n
        }
        return out
    }

    /// A swipe along the strip. To the left is forward.
    public func swipe(forward: Bool) -> Frame? {
        guard let c = model.cells.first else { return nil }
        let w = c.width * model.cells.count, a = CGPoint(x: w * 3 / 4, y: 50), b = CGPoint(x: w / 4, y: 50)
        return forward ? touch(3, a, b) : touch(3, b, a)
    }

    private func touch(_ kind: UInt8, _ a: CGPoint, _ b: CGPoint = .zero) -> Frame {
        Self.input(2, [kind, 0] + [a.x, a.y, b.x, b.y].flatMap { le(UInt16($0)) })
    }
}
