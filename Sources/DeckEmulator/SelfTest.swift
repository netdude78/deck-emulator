#if DEBUG
import AppKit
import DeckCore

/// Debug builds only. With DECK_SCRIPT set, the window draws itself to files and clicks on itself, so that the interface can be checked
/// without a screen. One step a line: connect host port | listen xl port (the newest window) | ask (for the port) | start (the first dialog) | about (takes its picture) | status | model xl | wait 0.5 | shot name | window-shot name (with its title bar) | click x y | drag x y x2 y2 | tap row/column | turn row/column clicks | page forward | window (opens another;
/// connect then connects all) | number n
@MainActor enum SelfTest {
    private static var windows: [Session] = []
    static func run(_ s: Session) {
        windows.append(s)
        guard windows.count == 1 else { return } // the first window runs the script
        guard let path = ProcessInfo.processInfo.environment["DECK_SCRIPT"], let text = try? String(contentsOfFile: path, encoding: .utf8) else { return }
        let dir = (path as NSString).deletingLastPathComponent
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            guard let w = NSApp.windows.first(where: { $0.contentView != nil && $0.isVisible }), let v = w.contentView else { return exit(1) }
            if let sheet = w.attachedSheet { w.endSheet(sheet) }
            @MainActor func mouse(_ t: NSEvent.EventType, _ x: Double, _ y: Double) { // from the top left corner
                let e = NSEvent.mouseEvent(with: t, location: NSPoint(x: x, y: v.frame.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                w.sendEvent(e)
            }
            for line in text.split(separator: "\n") {
                let a = line.split(separator: " ").map(String.init), n = a.dropFirst().map { Double($0) ?? 0 }
                switch a[0] {
                case "connect": for s in windows { s.connect(Destination(name: "Demo", host: a[1], port: Int(a[2])!)) }
                case "ask": s.asksPort = true
                case "start": s.asksHow = true
                case "about":
                    About.show()
                    try? await Task.sleep(for: .seconds(1))
                    if let v = NSApp.windows.first(where: { $0 !== w && $0.isVisible && $0.sheetParent == nil && $0.contentView != nil && $0.title != w.title })?.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                        v.cacheDisplay(in: v.bounds, to: r)
                        try? r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(dir)/about.png"))
                    }
                case "listen": windows.last!.offer(DeckModel(rawValue: a[1])!, UInt16(a[2])!)
                case "tap": if let c = s.model.controls.first(where: { $0.id == a[1] }) { s.tap(c) }
                case "turn": if let c = s.model.controls.first(where: { $0.id == a[1] }) { s.rotate(c, Int(a[2])!) }
                case "page": s.swipe(.page(forward: a[1] == "forward"))
                case "status": for s in windows { print(s.number, s.model, s.port ?? 0, s.asksPort ? "asks for a port" : "", s.status, s.pictures.count, s.brightness) }
                case "window":
                    let item = NSApp.mainMenu?.items.compactMap(\.submenu).lazy.compactMap { m in m.items.firstIndex { $0.keyEquivalent == "n" && $0.keyEquivalentModifierMask == .command }.map { (m, $0) } }.first
                    guard let (m, i) = item else { print("no New Window"); return exit(1) }
                    m.performActionForItem(at: i)
                case "number": s.renumber(Int(a[1])!)
                case "serials": print(windows.map(\.serial))
                case "model": s.choose(DeckModel(rawValue: a[1])!)
                case "size": w.setContentSize(NSSize(width: n[0], height: n[1]))
                case "wait": try? await Task.sleep(for: .seconds(n[0]))
                case "shot", "window-shot":
                    let v = a[0] == "shot" ? w.attachedSheet?.contentView ?? v : v.superview ?? v
                    let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
                    v.cacheDisplay(in: v.bounds, to: r)
                    try? r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(dir)/\(a[1]).png"))
                case "click", "drag":
                    let to = a[0] == "drag" ? (n[2], n[3]) : (n[0], n[1])
                    mouse(.leftMouseDown, n[0], n[1])
                    for i in 1...10 {
                        try? await Task.sleep(for: .milliseconds(15))
                        if a[0] == "drag" { mouse(.leftMouseDragged, n[0] + (to.0 - n[0]) * Double(i) / 10, n[1] + (to.1 - n[1]) * Double(i) / 10) }
                    }
                    mouse(.leftMouseUp, to.0, to.1)
                default: break
                }
            }
            exit(0)
        }
    }
}
#endif
