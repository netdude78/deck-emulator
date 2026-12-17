import Foundation
import Network
import os

/// An emulated network deck that a controller (Companion, or another control system) connects to: a Stream Deck Studio, or an Elgato
/// Network Dock with one of the other models in it. The dock is on the port the user chose, and names a second port for the deck in it.
/// One controller at a time.
public final class DeckHost: DeckLink {
    public var onStatus: (LinkStatus) -> Void = { _ in }
    public var onState: (String, ControlState) -> Void = { _, _ in }
    public var onBrightness: (Int) -> Void = { _ in }
    public var onClear: () -> Void = {}

    private static let log = Logger(subsystem: "DeckEmulator", category: "native")
    private static let beat = 4.0, silence = 12.0

    /// One connection of a controller.
    private final class Peer {
        let conn: NWConnection, door: NativeDeck.Door, host: String
        var reader = FrameReader(), heard = Date(), beat = Date(), known = false
        init(_ c: NWConnection, _ d: NativeDeck.Door, _ h: String) { (conn, door, host) = (c, d, h) }
        func send(_ f: Frame) { conn.send(content: Data(f.bytes), completion: .idempotent) }
    }

    private let port: UInt16, wantedDeckPort: UInt16, dockSerial: String
    private let serial: (DeckModel) -> String
    private var model: DeckModel
    private var deck: NativeDeck?
    private var listeners: [NativeDeck.Door: NWListener] = [:]
    private var peers: [NativeDeck.Door: Peer] = [:]
    private var timer: Timer?
    private var running = false
    private var status = LinkStatus.off
    private var awake: NSObjectProtocol?
    private var deckPort: UInt16 = 0
    private var swap = 0

    /// deckPort: for the deck in the dock; another one is taken when it is in use.
    public init(port: UInt16, deckPort: UInt16, model: DeckModel, dockSerial: String, serial: @escaping (DeckModel) -> String) {
        (self.port, self.wantedDeckPort, self.model, self.dockSerial, self.serial) = (port, deckPort, model, dockSerial, serial)
    }

    public func start() {
        guard !running else { return }
        running = true
        set(.connecting)
        // A window in the background would otherwise be slowed down, and a controller gives up after 5 seconds of silence.
        awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "A controller may be connected")
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        // The deck's port first: the dock has to name it.
        listen(.deck, wantedDeckPort, tries: 1)
    }

    public func stop() {
        running = false
        timer?.invalidate()
        timer = nil
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        awake = nil
        for l in listeners.values {
            l.stateUpdateHandler = nil
            l.newConnectionHandler = nil
            l.cancel()
        }
        listeners = [:]
        for p in Array(peers.values) { drop(p) }
        set(.off)
    }

    /// Another deck is put into the dock. A Studio is a device of its own, so then the controller has to connect again.
    public func change(to m: DeckModel) {
        guard m != model, m.isNative else { return }
        let whole = !m.needsDock || !model.needsDock
        model = m
        swap += 1
        guard deckPort != 0 else { return }
        if whole {
            for p in Array(peers.values) { drop(p) }
            make()
            deck?.plugged = true
            return
        }
        if let p = peers[.deck] { drop(p) }
        make()
        deck?.plugged = false
        if let d = deck { peers[.first]?.send(d.child) }
        let n = swap
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self, self.running, self.swap == n, let d = self.deck else { return }
            d.plugged = true
            self.peers[.first]?.send(d.child)
        }
    }

    public func press(_ c: Control, _ down: Bool) { report([deck?.press(c, down)]) }
    public func rotate(_ c: Control, _ clicks: Int) { report(deck?.rotate(c, clicks) ?? []) }
    public func changePage(forward: Bool) { report([deck?.swipe(forward: forward)]) }

    private var door: NativeDeck.Door { model.needsDock ? .deck : .first }
    private func report(_ fs: [Frame?]) { for f in fs { if let f { peers[door]?.send(f) } } }

    // ---- the connections

    private func set(_ s: LinkStatus) {
        guard s != status else { return }
        status = s
        onStatus(s)
    }

    private func settle() {
        if let p = peers[door], p.known { return set(.controlled(p.host)) }
        if let p = peers[.first], p.known { return set(.docked(p.host)) }
        set(.listening)
    }

    private func make() {
        let d = NativeDeck(model: model, serial: serial(model), dockSerial: dockSerial, deckPort: deckPort)
        d.plugged = deck?.plugged ?? true
        d.onState = { [weak self] in self?.onState($0, $1) }
        d.onClear = { [weak self] in self?.onClear() }
        d.onBrightness = { [weak self] in self?.onBrightness($0) }
        d.onStrange = { Self.log.notice("a message this deck does not know: \($0.prefix(16).map { String(format: "%02x", $0) }.joined(), privacy: .public)") }
        deck = d
    }

    private func listen(_ door: NativeDeck.Door, _ port: UInt16, tries: Int) {
        guard running else { return }
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let failed: (NWError?) -> Void = { [weak self] e in
            guard let self, self.running else { return }
            self.listeners[door]?.cancel()
            self.listeners[door] = nil
            let used = e == .posix(.EADDRINUSE)
            if used, tries > 1 { // a window may just have let go of it
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.listen(door, port, tries: tries - 1) }
            } else if door == .deck, port != 0 {
                self.listen(door, 0, tries: 1) // any free one
            } else {
                self.stop()
                self.set(.refused(used ? "port \(port) is in use on this Mac" : "port \(port) cannot be opened: \(e?.localizedDescription ?? "")"))
            }
        }
        guard let l = try? NWListener(using: NWParameters(tls: nil, tcp: tcp), on: port == 0 ? .any : NWEndpoint.Port(rawValue: port)!) else { return failed(nil) }
        listeners[door] = l
        l.newConnectionHandler = { [weak self] c in self?.accept(c, door) }
        l.stateUpdateHandler = { [weak self, weak l] s in
            guard let self, let l, l === self.listeners[door] else { return }
            switch s {
            case .ready where door == .deck:
                self.deckPort = l.port?.rawValue ?? port
                self.make()
                self.listen(.first, self.port, tries: 5)
            case .ready: self.settle()
            case .waiting(let e), .failed(let e): failed(e)
            default: break
            }
        }
        l.start(queue: .main)
    }

    private func accept(_ c: NWConnection, _ door: NativeDeck.Door) {
        var host = "?"
        if case .hostPort(let h, _) = c.endpoint { host = "\(h)".split(separator: "%")[0].replacingOccurrences(of: "::ffff:", with: "") }
        // The same controller again: the old connection is dead. Another one has to wait.
        if let old = peers[door] {
            guard old.host == host else { return c.cancel() }
            drop(old)
        }
        guard let deck, door == .first || model.needsDock && deck.plugged else { return c.cancel() }
        let p = Peer(c, door, host)
        peers[door] = p
        c.stateUpdateHandler = { [weak self, weak p] s in
            guard let self, let p else { return }
            switch s {
            case .ready:
                p.send(NativeDeck.keepAlive) // the device speaks first
                p.beat = Date()
                self.receive(p)
            case .failed, .waiting: self.drop(p)
            default: break
            }
        }
        c.start(queue: .main)
    }

    private func receive(_ p: Peer) {
        p.conn.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self, weak p] data, _, end, err in
            guard let self, let p, p === self.peers[p.door] else { return }
            if let data, !data.isEmpty {
                p.heard = Date()
                guard let frames = try? p.reader.feed(data) else {
                    Self.log.notice("\(p.host, privacy: .public) does not speak the protocol of network Stream Decks")
                    return self.drop(p)
                }
                for f in frames {
                    if let a = self.deck?.take(f, at: p.door) { p.send(a) }
                }
                if !frames.isEmpty, !p.known {
                    p.known = true
                    self.settle()
                }
            }
            if end || err != nil { return self.drop(p) }
            self.receive(p)
        }
    }

    private func drop(_ p: Peer) {
        p.conn.stateUpdateHandler = nil
        p.conn.cancel()
        guard peers[p.door] === p else { return }
        peers[p.door] = nil
        if p.door == door { // nothing is held or shown any more
            make()
            deck?.clear()
        }
        if running { settle() }
    }

    private func tick() {
        for p in Array(peers.values) {
            if Date().timeIntervalSince(p.heard) > Self.silence { drop(p); continue }
            if Date().timeIntervalSince(p.beat) >= Self.beat - 0.25 {
                p.beat = Date()
                p.send(NativeDeck.keepAlive)
            }
        }
    }
}

/// The IPv4 addresses of this Mac that others can reach.
public func localAddresses() -> [String] {
    #if DEBUG
    if let a = ProcessInfo.processInfo.environment["DECK_ADDRESS"] { return [a] } // for pictures of the window
    #endif
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0 else { return [] }
    defer { freeifaddrs(list) }
    var out: [String] = []
    for i in sequence(first: list, next: { $0?.pointee.ifa_next }) {
        guard let a = i?.pointee, let sa = a.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET), a.ifa_flags & UInt32(IFF_UP) != 0, a.ifa_flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
        var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(sa, socklen_t(sa.pointee.sa_len), &name, socklen_t(name.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
        let s = String(cString: name)
        if !s.hasPrefix("169.254."), !out.contains(s) { out.append(s) }
    }
    return out
}
