import CoreGraphics
import Foundation
import Network

/// What the server told a control to show.
public struct ControlState: Equatable {
    public var picture: Data? // PNG, or raw RGB
    public var color: String?
    public var leds: [UInt8]? // red, green, blue of each LED
    public var image: CGImage? // the picture, when it is decoded already
}

/// One emulated deck on one connection to a Satellite server (Companion, or another control system). Used on the main queue only, which also
/// carries the connection.
public final class DeckClient: DeckLink {
    public var onStatus: (LinkStatus) -> Void = { _ in }
    public var onState: (String, ControlState) -> Void = { _, _ in }
    public var onBrightness: (Int) -> Void = { _ in }
    public var onClear: () -> Void = {}

    public private(set) var model: DeckModel
    private let serial: (DeckModel) -> String
    private let host: String, port: UInt16
    private var conn: NWConnection?
    private var buffer = Data()
    private var timer: Timer?
    private var lastHeard = Date()
    private var retryAt: Date?
    private var running = false
    private var ready = false // the server said what it can do
    private var added = false
    private var status = LinkStatus.off
    private var api = "", png = false, steps = false

    public init(host: String, port: UInt16, model: DeckModel, serial: @escaping (DeckModel) -> String) {
        (self.host, self.port, self.model, self.serial) = (host, port, model, serial)
    }

    public func start() {
        guard !running else { return }
        running = true
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common) // also while the mouse is held down
        timer = t
        open()
    }

    public func stop() {
        running = false
        timer?.invalidate()
        timer = nil
        if let c = conn, ready { // the server learns at once that the deck is gone
            c.stateUpdateHandler = nil
            c.send(content: Data("QUIT\n".utf8), completion: .contentProcessed { _ in c.cancel() })
            conn = nil
        }
        close()
        set(.off)
    }

    /// Unplug this deck and plug in another, on the same connection.
    public func change(to m: DeckModel) {
        guard m != model else { return }
        if added { send("REMOVE-DEVICE", ["DEVICEID": serial(model)]) }
        added = false
        model = m
        if ready { add() }
    }

    public func press(_ c: Control, _ down: Bool) {
        send("KEY-PRESS", ["CONTROLID": c.id, "KEY": c.id, "PRESSED": down ? "1" : "0"], device: true)
    }

    /// Clicks of a knob, clockwise positive.
    public func rotate(_ c: Control, _ clicks: Int) {
        guard clicks != 0 else { return }
        if steps {
            send("KEY-ROTATE", ["CONTROLID": c.id, "KEY": c.id, "DIRECTION": String(clicks)], device: true)
        } else {
            for _ in 0..<min(20, abs(clicks)) { send("KEY-ROTATE", ["CONTROLID": c.id, "KEY": c.id, "DIRECTION": clicks > 0 ? "1" : "0"], device: true) }
        }
    }

    public func changePage(forward: Bool) { send("CHANGE-PAGE", ["DIRECTION": forward ? "1" : "0"], device: true) }

    // ---- the connection

    private func set(_ s: LinkStatus) {
        guard s != status else { return }
        status = s
        onStatus(s)
    }

    private func open() {
        close()
        retryAt = nil
        lastHeard = Date()
        if case .waiting = status {} else { set(.connecting) }
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 5
        let c = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: NWParameters(tls: nil, tcp: tcp))
        conn = c
        c.stateUpdateHandler = { [weak self, weak c] s in
            guard let self, let c, c === self.conn else { return }
            switch s {
            case .ready: self.receive(c)
            case .waiting(let e), .failed(let e): self.lost(Self.words(e))
            default: break
            }
        }
        c.start(queue: .main)
    }

    private static func words(_ e: NWError) -> String {
        switch e {
        case .posix(.ECONNREFUSED): "nothing listens there"
        case .posix(.ETIMEDOUT): "no answer"
        case .posix(.EHOSTUNREACH), .posix(.ENETUNREACH), .posix(.ENETDOWN): "cannot be reached (is Local Network allowed in System Settings, Privacy?)"
        case .dns: "the name is not known"
        default: e.localizedDescription
        }
    }

    private func close() {
        conn?.stateUpdateHandler = nil
        conn?.cancel()
        conn = nil
        buffer = Data()
        ready = false
        added = false
    }

    private func lost(_ why: String) {
        close()
        guard running else { return }
        retryAt = Date().addingTimeInterval(2)
        onClear()
        set(.waiting(why))
    }

    private func tick() {
        if let at = retryAt { return Date() >= at ? open() : () }
        if conn != nil, Date().timeIntervalSince(lastHeard) > 6 { return lost("no answer") }
        if ready { send("PING", [:]) }
    }

    private func receive(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, end, err in
            guard let self, c === self.conn else { return }
            if let data, !data.isEmpty {
                self.lastHeard = Date()
                self.buffer.append(data)
                var from = self.buffer.startIndex
                while let nl = self.buffer[from...].firstIndex(of: 10) {
                    self.handle(Line(parsing: String(decoding: self.buffer[from..<nl], as: UTF8.self).trimmingCharacters(in: .newlines)))
                    guard c === self.conn else { return }
                    from = self.buffer.index(after: nl)
                }
                self.buffer = Data(self.buffer[from...])
                if self.buffer.count > 8 << 20 { return self.lost("it does not speak the Satellite protocol") }
            }
            if let err { return self.lost(Self.words(err)) }
            if end { return self.lost("the connection was closed (is this Mac on the allow list?)") }
            self.receive(c)
        }
    }

    private func send(_ cmd: String, _ args: KeyValuePairs<String, String>, device: Bool = false) {
        guard let conn, ready, !device || added else { return }
        var line = Line.format(cmd, args)
        if device { line = String(Line.format(cmd, ["DEVICEID": serial(model)]).dropLast()) + line.dropFirst(cmd.count) }
        conn.send(content: Data(line.utf8), completion: .idempotent)
    }

    private func add() {
        let id = serial(model)
        let layout = model.manifest(leds: apiVersion(api, atLeast: "1.13")).base64EncodedString()
        var args: [(String, String)] = [("DEVICEID", id), ("LAYOUT_MANIFEST", layout), ("PRODUCT_NAME", model.product), ("BRIGHTNESS", "1"), ("SERIAL", id), ("SERIAL_IS_UNIQUE", "1")]
        if model.hasStrip { args.append(("CAN_CHANGE_PAGE", "Horizontal Swipe Changes Page")) }
        if png { args.append(("BITMAP_FORMAT", "png")) }
        onClear()
        conn?.send(content: Data(("ADD-DEVICE" + args.map { Line.format("", [$0.0: $0.1]).dropLast() }.joined() + "\n").utf8), completion: .idempotent)
    }

    private func handle(_ l: Line) {
        switch l.command {
        case "BEGIN":
            api = l.params["ApiVersion"] ?? "0"
            guard apiVersion(api, atLeast: "1.9") else {
                stop()
                return set(.refused("the server is too old: protocol \(api), 1.9 is needed"))
            }
            if !apiVersion(api, atLeast: "1.10") { ready = true; add() } // no CAPS will follow
        case "CAPS":
            png = (l.params["BITMAP_FORMATS"] ?? "").split(separator: ",").contains { $0.trimmingCharacters(in: .whitespaces).lowercased() == "png" }
            steps = l.truthy("ROTARY_AMOUNT")
            if !ready { ready = true; add() }
        case "PING":
            conn?.send(content: Data("PONG\n".utf8), completion: .idempotent)
        case "ADD-DEVICE":
            guard l.params["DEVICEID"] == nil || l.params["DEVICEID"] == serial(model) else { return }
            if l.flags.contains("OK") {
                added = true
                set(.connected)
            } else {
                set(.refused(l.params["MESSAGE"] ?? "the server refused the deck"))
            }
        case "KEY-STATE":
            guard l.params["DEVICEID"] == serial(model), let id = l.params["CONTROLID"] ?? l.params["KEY"] else { return }
            var s = ControlState(color: l.params["COLOR"])
            if let b = l.params["BITMAP"] { s.picture = Data(base64Encoded: b.hasPrefix("data:") ? String(b[(b.firstIndex(of: ",") ?? b.startIndex)...].dropFirst()) : b) }
            if let b = l.params["LEDS"] { s.leds = Data(base64Encoded: b).map(Array.init) }
            onState(id, s)
        case "KEYS-CLEAR": if l.params["DEVICEID"] == serial(model) { onClear() }
        case "BRIGHTNESS": if l.params["DEVICEID"] == serial(model), let v = l.params["VALUE"].flatMap(Double.init) { onBrightness(min(100, max(0, Int(v)))) }
        default: break
        }
    }
}
