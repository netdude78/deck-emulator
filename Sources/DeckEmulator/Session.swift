import AppKit
import DeckCore
import Observation

struct Destination: Codable, Identifiable, Hashable {
    var id = UUID()
    var name = ""
    var host = ""
    var port = defaultPort
    static let defaultPort = 16622
    var title: String { name.isEmpty ? host : name }
    var address: String { port == Self.defaultPort ? host : "\(host):\(port)" }
}

/// What is kept between launches: the saved systems, and this Mac's part of the serial numbers.
@MainActor @Observable final class Library {
    static let shared = Library()
    var destinations: [Destination] { didSet { UserDefaults.standard.set(try? JSONEncoder().encode(destinations), forKey: "destinations") } }
    let mac: String

    private init() {
        let d = UserDefaults.standard
        destinations = d.data(forKey: "destinations").flatMap { try? JSONDecoder().decode([Destination].self, from: $0) } ?? []
        if let m = d.string(forKey: "macCode") { mac = m } else {
            mac = String(UUID().uuidString.prefix(6))
            d.set(mac, forKey: "macCode")
        }
    }
    /// The same deck type with the same number on this Mac always has the same serial number, so the server can keep its name and panel.
    func serial(_ m: DeckModel, _ number: Int) -> String { "EMU-\(m.code)-\(mac)" + (number == 1 ? "" : "-\(number)") }

    static let numbers = 1...16
    /// the numbers of the open windows
    private(set) var used: Set<Int> = []
    /// the ports on which windows let a controller connect, by the number of the window
    var ports: [Int: UInt16] = [:]
    /// the next port to offer for another window
    func freePort(_ number: Int) -> UInt16 {
        let taken = Set(ports.filter { $0.key != number }.values)
        return (DeckModel.nativePort...).first { !taken.contains($0) } ?? DeckModel.nativePort
    }
    var dockSerial: String { "EMU-DOCK-\(mac)" }
    func take(_ n: Int? = nil) -> Int? {
        guard let n = n ?? Self.numbers.first(where: { !used.contains($0) }), used.insert(n).inserted else { return nil }
        return n
    }
    func free(_ n: Int) {
        used.remove(n)
        ports[n] = nil
    }
}

/// One window: one emulated deck, and the system it connects to or the port on which it is connected to.
@MainActor @Observable final class Session {
    private(set) var model: DeckModel
    /// which of several decks this window is; 0 = not shown yet
    private(set) var number = 0
    private(set) var destination: Destination?
    private(set) var status = LinkStatus.off
    /// the port on which a controller may connect, as to a deck on the network; nil = this deck connects to a Satellite server
    private(set) var port: UInt16?
    /// ask the user for the port
    var asksPort = false
    /// ask the user for the way to connect, then for the rest
    var asksHow = false
    private(set) var pictures: [String: CGImage] = [:]
    private(set) var states: [String: ControlState] = [:]
    private(set) var brightness = 100
    /// the knob under the mouse: the scroll wheel turns it
    var hover: Control?
    private var client: DeckLink?
    private var scrolled = 0.0
    private let library = Library.shared

    init() {
        let d = UserDefaults.standard
        model = d.string(forKey: "model").flatMap(DeckModel.init) ?? .mk2
    }

    /// The window is there: it gets the lowest number no other window has, and connects to the last system.
    func begin() {
        guard number == 0 else { return }
        number = library.take() ?? 0
        let saved = UserDefaults.standard.integer(forKey: "port")
        if number > 0, let p = UInt16(exactly: saved), p > 0 {
            if library.used.count == 1 { // another window needs a port of its own, which the user chooses
                if !model.isNative { model = .mk2 }
                listen(p)
            } else { asksPort = true }
            return
        }
        if let id = UserDefaults.standard.string(forKey: "destination"), let dest = library.destinations.first(where: { $0.id.uuidString == id }) { connect(dest) }
    }

    var serial: String { number == 0 ? "" : library.serial(model, number) }

    func renumber(_ n: Int) {
        guard n != number, let new = library.take(n) else { return }
        let dest = isOn ? destination : nil, p = port
        client?.stop()
        client = nil
        library.free(number)
        number = new
        if let p { listen(p) } else if let dest { connect(dest) }
    }
    var isOn: Bool { client != nil }

    /// The decks that can be connected the way this one is.
    var models: [DeckModel] { port == nil ? DeckModel.allCases : DeckModel.allCases.filter(\.isNative) }

    func choose(_ m: DeckModel) {
        guard m != model, models.contains(m) else { return }
        model = m
        hover = nil
        UserDefaults.standard.set(m.rawValue, forKey: "model")
        clear()
        client?.change(to: m)
    }

    func connect(_ dest: Destination) {
        client?.stop()
        client = nil
        leavePort()
        destination = dest
        clear()
        UserDefaults.standard.set(dest.id.uuidString, forKey: "destination")
        guard let port = UInt16(exactly: dest.port), port > 0 else { return }
        guard number > 0 else { return status = .refused("16 decks are open already") }
        run(DeckClient(host: dest.host, port: port, model: model, serial: serials))
    }

    /// Lets a controller connect to this deck, as to a Stream Deck Studio or to a deck in a Network Dock.
    func listen(_ p: UInt16) {
        guard model.isNative else { return }
        client?.stop()
        client = nil
        destination = nil
        clear()
        guard number > 0 else { return status = .refused("16 decks are open already") }
        guard !library.ports.contains(where: { $0.key != number && $0.value == p }) else { return status = .refused("port \(p) is used by another window") }
        port = p
        library.ports[number] = p
        if number == 1 { // the next launch starts with one window
            UserDefaults.standard.removeObject(forKey: "destination")
            UserDefaults.standard.set(Int(p), forKey: "port")
        }
        run(DeckHost(port: p, deckPort: UInt16(20000 + number), model: model, dockSerial: library.dockSerial + (number == 1 ? "" : "-\(number)"), serial: serials))
    }

    /// Starts listening with this deck.
    func offer(_ m: DeckModel, _ p: UInt16) {
        guard m.isNative else { return }
        client?.stop()
        client = nil
        choose(m)
        listen(p)
    }

    private func leavePort() {
        guard port != nil else { return }
        port = nil
        library.ports[number] = nil
        if number == 1 { UserDefaults.standard.removeObject(forKey: "port") }
    }

    private var serials: (DeckModel) -> String {
        let s = Dictionary(uniqueKeysWithValues: DeckModel.allCases.map { ($0, library.serial($0, number)) })
        return { s[$0]! }
    }

    private func run(_ c: DeckLink) {
        // it works on the main queue
        c.onStatus = { [weak self] s in MainActor.assumeIsolated { self?.status = s } }
        c.onClear = { [weak self] in MainActor.assumeIsolated { self?.clear() } }
        c.onBrightness = { [weak self] v in MainActor.assumeIsolated { self?.brightness = v } }
        c.onState = { [weak self] id, s in MainActor.assumeIsolated { self?.show(id, s) } }
        client = c
        c.start()
    }

    func disconnect() {
        client?.stop()
        client = nil
        leavePort()
        destination = nil
        clear()
        status = .off
        UserDefaults.standard.removeObject(forKey: "destination")
    }

    /// The window closed; the next launch connects again.
    func end() {
        client?.stop()
        client = nil
        library.free(number)
        number = 0
    }

    private func clear() {
        pictures = [:]
        states = [:]
        brightness = 100
    }

    private func show(_ id: String, _ s: ControlState) {
        states[id] = s
        guard let c = model.controls.first(where: { $0.id == id }), c.width > 0 else { return }
        pictures[id] = s.image ?? s.picture.flatMap { Self.image($0, c.width, c.height) }
    }

    private static func image(_ d: Data, _ w: Int, _ h: Int) -> CGImage? {
        if d.starts(with: [0x89, 0x50, 0x4E, 0x47]) {
            return CGImageSourceCreateWithData(d as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        }
        guard d.count == w * h * 3, let p = CGDataProvider(data: d as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 24, bytesPerRow: w * 3, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: p, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    // ---- what the mouse does
    func press(_ c: Control, _ down: Bool) { client?.press(c, down) }
    func tap(_ c: Control) {
        client?.press(c, true)
        client?.press(c, false)
    }
    func rotate(_ c: Control, _ clicks: Int) { client?.rotate(c, clicks) }
    func swipe(_ g: StripGesture) {
        switch g {
        case .tap(let i): tap(model.cells[i])
        case .turn(let i, let up): client?.rotate(model.cells[i], up ? 1 : -1)
        case .page(let f): client?.changePage(forward: f)
        case .none: break
        }
    }
    /// Returns true when the wheel turned a knob.
    func scroll(_ e: NSEvent) -> Bool {
        guard let k = hover else { return false }
        if e.phase == .began { scrolled = 0 }
        guard e.momentumPhase.isEmpty else { return true } // a knob stops when the fingers do
        let dy = e.isDirectionInvertedFromDevice ? -e.scrollingDeltaY : e.scrollingDeltaY
        scrolled += e.hasPreciseScrollingDeltas ? dy / 12 : dy
        let n = Int(scrolled)
        scrolled -= Double(n)
        rotate(k, n)
        return true
    }
}
