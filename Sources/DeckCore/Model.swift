import Foundation

/// One control of a deck, at the row and column the real device reports.
public struct Control: Hashable, Identifiable, Sendable {
    public enum Kind: Hashable, Sendable {
        case key, cell, info // pictures: a key, a cell of the touch strip, the info strip of a Neo
        case touch // a color only: the touch points of a Neo
        case knob, ring // a knob, and one with a ring of LEDs
    }
    public let kind: Kind
    public let row: Int, column: Int
    public var width = 0, height = 0 // pixels of its picture
    public var id: String { "\(row)/\(column)" }
}

/// The decks this app can stand in for, as Companion Satellite describes the real ones.
public enum DeckModel: String, CaseIterable, Identifiable, Codable, Sendable {
    case mini, neo, plus, mk2, xl, plusXL, studio

    public var id: String { rawValue }
    public static let ledCount = 24

    public var name: String {
        switch self {
        case .mini: "Mini"
        case .neo: "Neo"
        case .plus: "+"
        case .mk2: "15 keys"
        case .xl: "XL"
        case .plusXL: "+ XL"
        case .studio: "Studio"
        }
    }
    public var product: String { "Stream Deck " + (self == .mk2 ? "MK.2" : name) }
    /// Its part of the serial number.
    public var code: String {
        switch self {
        case .plus: "PLUS"
        case .plusXL: "PLUSXL"
        case .mk2: "MK2"
        default: name.uppercased()
        }
    }
    public var columns: Int { [.mini: 3, .neo: 4, .plus: 4, .mk2: 5, .xl: 8, .plusXL: 9, .studio: 16][self]! }
    public var rows: Int { [.mini: 2, .neo: 2, .plus: 2, .mk2: 3, .xl: 4, .plusXL: 4, .studio: 2][self]! }
    public var pixels: (w: Int, h: Int) {
        switch self {
        case .mini: (80, 80)
        case .neo, .xl: (96, 96)
        case .plus: (120, 120)
        case .mk2: (72, 72)
        case .plusXL: (112, 112)
        case .studio: (144, 112)
        }
    }
    /// The columns the knobs are reported at.
    public var knobColumns: [Int] {
        switch self {
        case .plus: [0, 1, 2, 3]
        case .plusXL: [0, 2, 3, 5, 6, 8]
        case .studio: [0, 17]
        default: []
        }
    }
    public var hasStrip: Bool { self == .plus || self == .plusXL }

    public var keys: [Control] {
        let first = self == .studio ? 1 : 0 // a Studio has a knob to the left of its keys
        return (0..<rows).flatMap { r in (0..<columns).map { Control(kind: .key, row: r, column: $0 + first, width: pixels.w, height: pixels.h) } }
    }
    public var cells: [Control] { hasStrip ? knobColumns.map { Control(kind: .cell, row: rows, column: $0, width: 200, height: 100) } : [] }
    public var knobs: [Control] {
        self == .studio ? knobColumns.map { Control(kind: .ring, row: 0, column: $0) } : knobColumns.map { Control(kind: .knob, row: rows + 1, column: $0) }
    }
    public var extras: [Control] {
        self == .neo ? [Control(kind: .touch, row: 2, column: 0), Control(kind: .info, row: 2, column: 1, width: 248, height: 58), Control(kind: .touch, row: 2, column: 3)] : []
    }
    public var controls: [Control] { keys + cells + knobs + extras }

    /// LAYOUT_MANIFEST, before base64. leds: the server knows LED rings (protocol 1.13).
    public func manifest(leds: Bool) -> Data {
        var presets: [String: Any] = ["default": [String: Any](), "empty": [String: Any](), "rgb": ["colors": "hex"]]
        var out: [String: Any] = [:]
        for c in controls {
            var preset = "empty"
            switch c.kind {
            case .key, .cell, .info:
                preset = "\(c.kind == .key ? "btn" : "lcd")_\(c.width)x\(c.height)"
                presets[preset] = ["bitmap": ["w": c.width, "h": c.height]]
            case .touch: preset = "rgb"
            case .knob: break
            case .ring:
                preset = "ring"
                presets[preset] = leds ? ["colors": "hex", "leds": ["mode": "full-ring", "segments": Self.ledCount]] as [String: Any] : ["colors": "hex"]
            }
            out[c.id] = ["row": c.row, "column": c.column, "stylePreset": preset] as [String: Any]
        }
        return try! JSONSerialization.data(withJSONObject: ["stylePresets": presets, "controls": out], options: [.sortedKeys])
    }
}

/// What a finger did on the touch strip, by the rules Satellite uses for the real one.
public enum StripGesture: Equatable {
    case tap(cell: Int), turn(cell: Int, up: Bool), page(forward: Bool), none

    /// Positions in points from the strip's top left corner; tap: how far a finger may move and still tap.
    public static func of(from: CGPoint, to: CGPoint, width: CGFloat, cells: Int, tap: CGFloat = 8) -> StripGesture {
        func cell(_ x: CGFloat) -> Int { min(cells - 1, max(0, Int(x / width * CGFloat(cells)))) }
        let dx = to.x - from.x, dy = to.y - from.y
        if hypot(dx, dy) < tap { return .tap(cell: cell(from.x)) }
        let angle = atan2(abs(dy), abs(dx)) * 180 / .pi
        if angle >= 50, cell(from.x) == cell(to.x) { return .turn(cell: cell(from.x), up: dy < 0) }
        if angle <= 22.5 { return .page(forward: dx < 0) } // to the left: the next page, like paper under the finger
        return .none
    }
}
