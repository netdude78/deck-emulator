import Foundation

/// How a connection is doing.
public enum LinkStatus: Equatable {
    case off, connecting, waiting(String), connected, refused(String)
    case listening // nobody connected to this deck yet
    case docked(String) // a controller reached the dock, not yet the deck in it
    case controlled(String) // by a controller at this address
}

/// An emulated deck's connection, whichever side opens it: DeckClient connects to a Satellite server, DeckHost is connected to.
/// Used on the main queue only.
public protocol DeckLink: AnyObject {
    var onStatus: (LinkStatus) -> Void { get set }
    var onState: (String, ControlState) -> Void { get set }
    var onBrightness: (Int) -> Void { get set }
    var onClear: () -> Void { get set }
    func start()
    func stop()
    func change(to m: DeckModel)
    func press(_ c: Control, _ down: Bool)
    /// Clicks of a knob, clockwise positive.
    func rotate(_ c: Control, _ clicks: Int)
    func changePage(forward: Bool)
}
