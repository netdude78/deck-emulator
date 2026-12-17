import DeckCore
import SwiftUI

/// The face of a deck, as large as fits.
struct DeckView: View {
    let s: Session

    // sizes in points of a deck drawn at its natural size
    private let keyW: CGFloat = 72, gap: CGFloat = 14, edge: CGFloat = 26, knob: CGFloat = 54, side: CGFloat = 84
    private var m: DeckModel { s.model }
    private var keyH: CGFloat { keyW * CGFloat(m.pixels.h) / CGFloat(m.pixels.w) }
    private var gridW: CGFloat { CGFloat(m.columns) * (keyW + gap) - gap }
    private var gridH: CGFloat { CGFloat(m.rows) * (keyH + gap) - gap }
    private var stripH: CGFloat { gridW / CGFloat(max(1, m.cells.count)) / 2 } // a cell is 200 x 100
    private var infoH: CGFloat { (2 * keyW + gap) * 58 / 248 }
    private var natural: CGSize {
        var h = gridH + 2 * edge
        if m.hasStrip { h += 2 * gap + stripH + knob + 22 }
        if m == .neo { h += gap + infoH }
        return CGSize(width: gridW + 2 * edge + (m == .studio ? 2 * side : 0), height: h)
    }

    var body: some View {
        GeometryReader { g in
            let u = min(g.size.width / natural.width, g.size.height / natural.height, 2.2)
            face(u)
                .frame(width: natural.width * u, height: natural.height * u)
                .background(LinearGradient(colors: [Color(white: 0.17), Color(white: 0.09)], startPoint: .top, endPoint: .bottom), in: .rect(cornerRadius: 22 * u))
                .overlay(RoundedRectangle(cornerRadius: 22 * u).strokeBorder(.white.opacity(0.12)))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .id(m)
    }

    private var light: Double { 0.25 + 0.75 * Double(s.brightness) / 100 }

    private func face(_ u: CGFloat) -> some View {
        HStack(spacing: 0) {
            if m == .studio { Knob(s: s, c: m.knobs[0], n: 1, size: knob * u).frame(width: side * u) }
            VStack(spacing: gap * u) {
                VStack(spacing: gap * u) {
                    ForEach(0..<m.rows, id: \.self) { r in
                        HStack(spacing: gap * u) {
                            ForEach(m.keys.filter { $0.row == r }) { c in
                                Key(s: s, c: c, light: light, radius: 9 * u).frame(width: keyW * u, height: keyH * u)
                            }
                        }
                    }
                }
                if m.hasStrip {
                    Strip(s: s, light: light, radius: 6 * u).frame(width: gridW * u, height: stripH * u)
                    HStack(spacing: 0) {
                        ForEach(Array(m.knobs.enumerated()), id: \.element) { i, c in Knob(s: s, c: c, n: i + 1, size: knob * u).frame(maxWidth: .infinity) }
                    }
                    .frame(width: gridW * u)
                }
                if m == .neo {
                    HStack(spacing: gap * u) {
                        touch(m.extras[0], "Previous page", u)
                        Picture(image: s.pictures[m.extras[1].id], light: light).frame(width: (2 * keyW + gap) * u, height: infoH * u).clipShape(.rect(cornerRadius: 5 * u))
                        touch(m.extras[2], "Next page", u)
                    }
                }
            }
            if m == .studio { Knob(s: s, c: m.knobs[1], n: 2, size: knob * u).frame(width: side * u) }
        }
    }

    private func touch(_ c: Control, _ label: String, _ u: CGFloat) -> some View {
        Pressable(label: label) { s.press(c, $0) } content: { down in
            RoundedRectangle(cornerRadius: 4 * u).fill(Color(hex: s.states[c.id]?.color) ?? .black)
                .overlay(RoundedRectangle(cornerRadius: 4 * u).strokeBorder(.white.opacity(down ? 0.6 : 0.2)))
                .frame(width: 40 * u, height: 12 * u)
                .frame(width: keyW * u, height: infoH * u)
                .contentShape(.rect)
        }
    }
}

struct Picture: View {
    let image: CGImage?
    let light: Double
    var body: some View {
        ZStack {
            Color.black
            if let image { Image(decorative: image, scale: 1).resizable().interpolation(.high).opacity(light) }
        }
    }
}

/// Down while the mouse is down, as a finger on a real key.
struct Pressable<Content: View>: View {
    let label: String
    let act: (Bool) -> Void
    @ViewBuilder let content: (Bool) -> Content
    @State private var down = false

    var body: some View {
        content(down)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in if !down { down = true; act(true) } }
                .onEnded { _ in release() })
            .onDisappear(perform: release)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { act(true); act(false) }
    }
    private func release() {
        if down { down = false; act(false) }
    }
}

struct Key: View {
    let s: Session
    let c: Control
    let light: Double
    let radius: CGFloat
    var body: some View {
        Pressable(label: "Row \(c.row + 1), key \(c.column + (s.model == .studio ? 0 : 1))") { s.press(c, $0) } content: { down in
            Picture(image: s.pictures[c.id], light: light)
                .clipShape(.rect(cornerRadius: radius))
                .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(.white.opacity(down ? 0.7 : 0.16), lineWidth: down ? 2 : 1))
                .scaleEffect(down ? 0.95 : 1)
        }
    }
}

/// The touch strip: tap a cell, swipe along it, or up and down on a cell.
struct Strip: View {
    let s: Session
    let light: Double
    let radius: CGFloat
    var body: some View {
        GeometryReader { g in
            HStack(spacing: 0) {
                ForEach(s.model.cells) { c in
                    Picture(image: s.pictures[c.id], light: light)
                        .accessibilityElement()
                        .accessibilityLabel("Touch strip, cell \(s.model.cells.firstIndex(of: c)! + 1)")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { s.tap(c) }
                }
            }
            .clipShape(.rect(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(.white.opacity(0.2)))
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onEnded { v in
                s.swipe(.of(from: v.startLocation, to: v.location, width: g.size.width, cells: s.model.cells.count))
            })
        }
        .help("Click a cell to tap it. Drag sideways to turn the page, up or down to turn the knob below.")
    }
}

/// The ridges around a knob. They turn with it and the light stays where it is, at the top left. A knob turns without end, so nothing on it
/// points anywhere. The number of ridges is no divisor of a click: otherwise every click would look like the one before.
struct Knurl: View, Animatable {
    var angle: Double
    nonisolated var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }
    static let ridges = 56

    var body: some View {
        Canvas { g, size in
            let r = size.width / 2, pitch = 2 * Double.pi / Double(Self.ridges), turned = angle * .pi / 180
            func at(_ a: Double, _ d: Double) -> CGPoint { CGPoint(x: r + CGFloat(cos(a) * d) * r, y: r + CGFloat(sin(a) * d) * r) }
            g.fill(Path(ellipseIn: CGRect(x: r * 0.06, y: r * 0.06, width: r * 1.88, height: r * 1.88)), with: .color(Color(white: 0.08)))
            for i in 0..<Self.ridges {
                let a = turned + Double(i) * pitch
                // a ridge has two faces, each leaning to its side
                for side in [-1.0, 1.0] {
                    let lit = max(0, cos(a + side * 1.0 + 3 * .pi / 4)) // the light comes from -135 degrees
                    var p = Path()
                    p.move(to: at(a, 0.7))
                    p.addLine(to: at(a, 1))
                    p.addLine(to: at(a + side * pitch * 0.5, 0.955))
                    p.addLine(to: at(a + side * pitch * 0.5, 0.7))
                    p.closeSubpath()
                    g.fill(p, with: .color(Color(white: (side < 0 ? 0.26 : 0.14) + 0.34 * lit)))
                }
            }
        }
    }
}

/// A knob: click to press, drag up or down or scroll to turn. The buttons beside it turn it one click.
struct Knob: View {
    let s: Session
    let c: Control
    let n: Int
    let size: CGFloat
    @State private var angle = 0.0
    @State private var sent = 0
    @State private var moved = false
    @State private var down = false

    var body: some View {
        VStack(spacing: size * (c.kind == .ring ? 0.24 : 0.08)) {
            ZStack {
                if c.kind == .ring { ring }
                Knurl(angle: angle)
                Circle().fill(LinearGradient(colors: [Color(white: 0.36), Color(white: 0.17)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(Circle().strokeBorder(.white.opacity(down ? 0.7 : 0.2), lineWidth: down ? 2 : 1))
                    .frame(width: size * 0.78, height: size * 0.78)
            }
            .frame(width: size, height: size)
            .scaleEffect(down && !moved ? 0.95 : 1)
            .contentShape(.circle)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    down = true
                    if !moved, abs(v.translation.height) < 5, abs(v.translation.width) < 5 { return }
                    moved = true
                    let want = Int((-v.translation.height + v.translation.width) / 10)
                    turn(want - sent)
                    sent = want
                }
                .onEnded { _ in
                    if !moved { s.tap(c) }
                    (down, moved, sent) = (false, false, 0)
                })
            .onHover { over in if over { s.hover = c } else if s.hover == c { s.hover = nil } }
            .help("Click to press. Drag or scroll up and down to turn.")
            .accessibilityElement()
            .accessibilityLabel("Knob \(n)")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { s.tap(c) }
            .accessibilityAdjustableAction { turn($0 == .increment ? 1 : -1) }
            HStack(spacing: size * 0.2) {
                step("minus", -1)
                step("plus", 1)
            }
        }
    }

    private func turn(_ clicks: Int) {
        guard clicks != 0 else { return }
        withAnimation(.linear(duration: 0.08)) { angle += Double(clicks) * 15 }
        s.rotate(c, clicks)
    }

    private func step(_ icon: String, _ by: Int) -> some View {
        Button { turn(by) } label: { Image(systemName: icon).font(.system(size: max(9, size * 0.17), weight: .bold)).frame(width: size * 0.36, height: size * 0.26).contentShape(.rect) }
            .buttonStyle(.plain)
            .foregroundStyle(.white.opacity(0.6))
            .accessibilityLabel("Knob \(n), one click \(by > 0 ? "up" : "down")")
    }

    private var ring: some View {
        let l = s.states[c.id]?.leds ?? []
        return ForEach(0..<DeckModel.ledCount, id: \.self) { i in
            let on = l.count >= (i + 1) * 3
            Circle()
                .fill(on ? Color(red: Double(l[i * 3]) / 255, green: Double(l[i * 3 + 1]) / 255, blue: Double(l[i * 3 + 2]) / 255) : .black)
                .overlay(Circle().strokeBorder(.white.opacity(0.15), lineWidth: 0.5))
                .frame(width: size * 0.08, height: size * 0.08)
                .offset(y: -size * 0.62)
                .rotationEffect(.degrees(Double(i) * 360 / Double(DeckModel.ledCount)))
        }
    }
}

extension Color {
    init?(hex: String?) {
        guard let hex, hex.hasPrefix("#"), hex.count == 7, let v = Int(hex.dropFirst(), radix: 16) else { return nil }
        self.init(red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
    }
}
