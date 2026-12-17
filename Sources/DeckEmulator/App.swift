import DeckCore
import SwiftUI

@main struct DeckEmulatorApp: App {
    @FocusedValue(\.session) private var session
    var body: some Scene {
        WindowGroup("Deck") { DeckWindow() }
            .defaultSize(width: 900, height: 560)
            .commands {
                CommandGroup(replacing: .appInfo) { Button("About Deck Emulator") { About.show() } }
                CommandMenu("Deck") {
                    ForEach(Array(DeckModel.allCases.enumerated()), id: \.element) { i, m in
                        Button(m.product) { session?.choose(m) }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
                            .disabled(session?.models.contains(m) != true)
                    }
                    .disabled(session == nil)
                }
            }
    }
}

/// The version comes from Info.plist, which build.sh writes.
@MainActor enum About {
    static let github = URL(string: "https://github.com/netdude78")!
    static func show() {
        let center = NSMutableParagraphStyle()
        center.alignment = .center
        center.paragraphSpacing = 6
        let plain: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor, .paragraphStyle: center]
        let text = NSMutableAttributedString(string: "By David Stoll\n", attributes: plain)
        text.append(NSAttributedString(string: "github.com/netdude78\n", attributes: plain.merging([.link: github]) { $1 }))
        text.append(NSAttributedString(string: "Free to use, change and share under the MIT License.\n", attributes: plain))
        text.append(NSAttributedString(string: "Made with reference to Bitfocus Companion, Companion Satellite and node-elgato-stream-deck by Julian Waller (MIT License). Not affiliated with Bitfocus or Elgato.", attributes: plain.merging([.foregroundColor: NSColor.secondaryLabelColor]) { $1 }))
        NSApp.orderFrontStandardAboutPanel(options: [.applicationName: "Deck Emulator", .credits: text, .version: "", .init(rawValue: "Copyright"): "Copyright © 2026 David Stoll"])
        NSApp.activate(ignoringOtherApps: true)
    }
}

extension FocusedValues { @Entry var session: Session? }

struct DeckWindow: View {
    @State private var s = Session()
    @State private var editing: Destination?
    @State private var wheel: Any?
    private let library = Library.shared

    var body: some View {
        VStack(spacing: 0) {
            DeckView(s: s).padding(20)
            HStack(spacing: 8) {
                Circle().fill(light).frame(width: 9, height: 9)
                Text(words).lineLimit(2)
                Spacer()
                Menu("Deck \(s.number)") {
                    ForEach(Library.numbers, id: \.self) { n in
                        Button { s.renumber(n) } label: { if n == s.number { Label("Deck \(n)", systemImage: "checkmark") } else { Text("Deck \(n)") } }
                            .disabled(n != s.number && library.used.contains(n))
                    }
                }
                .menuStyle(.borderlessButton).fixedSize().help("Every window is a deck of its own. Each number has its own serial number")
                Text(s.serial).font(.callout.monospaced()).foregroundStyle(.secondary).textSelection(.enabled).help("The serial number your control system or Companion lists this deck under")
            }
            .font(.callout)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.bar)
        }
        .frame(minWidth: 480, minHeight: 320)
        .navigationTitle(s.number > 1 ? "\(s.model.product) (\(s.number))" : s.model.product)
        .navigationSubtitle(s.port.map { "port \($0)" } ?? s.destination?.title ?? "")
        .focusedSceneValue(\.session, s)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Deck", selection: Binding(get: { s.model }, set: { s.choose($0) })) {
                    ForEach(s.models) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                .help(s.port == nil ? "" : "The decks that have a network port or fit a Network Dock")
            }
            ToolbarItem(placement: .primaryAction) { destinations }
        }
        .sheet(isPresented: $s.asksHow) { StartSheet(s: s, port: portSheet, save: save) }
        .sheet(item: $editing) { d in
            DestinationSheet(d: d, isNew: !library.destinations.contains { $0.id == d.id }, save: save) {
                if s.destination?.id == d.id { s.disconnect() }
                library.destinations.removeAll { $0.id == d.id }
            }
        }
        .sheet(isPresented: $s.asksPort) { portSheet }
        .onAppear {
            s.begin()
            wheel = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in s.scroll(e) ? nil : e }
            #if DEBUG
            if ProcessInfo.processInfo.environment["DECK_SCRIPT"] != nil { return SelfTest.run(s) }
            #endif
            if library.destinations.isEmpty, s.port == nil, !s.asksPort { s.asksHow = true }
        }
        .onDisappear {
            if let wheel { NSEvent.removeMonitor(wheel) }
            s.end()
        }
    }

    private var portSheet: PortSheet { PortSheet(s: s, model: s.model.isNative ? s.model : .mk2, port: Int(s.port ?? library.freePort(s.number))) }

    private func save(_ d: Destination) {
        if let i = library.destinations.firstIndex(where: { $0.id == d.id }) { library.destinations[i] = d } else { library.destinations.append(d) }
        s.connect(d)
    }

    private var destinations: some View {
        Menu {
            ForEach(library.destinations) { d in
                Button { s.connect(d) } label: {
                    if s.isOn, s.destination?.id == d.id { Label("\(d.title)  (\(d.address))", systemImage: "checkmark") } else { Text("\(d.title)  (\(d.address))") }
                }
            }
            Divider()
            Button("Add a System…") { editing = Destination() }
            if let d = s.destination, library.destinations.contains(d) { Button("Edit “\(d.title)”…") { editing = d } }
            Divider()
            Button(s.port == nil ? "Listen for a Connection…" : "Change the Port…") { s.asksPort = true }
            if s.isOn { Button(s.port == nil ? "Disconnect" : "Stop") { s.disconnect() } }
        } label: {
            Label(s.port.map { "Port \($0)" } ?? (s.isOn ? s.destination?.title ?? "" : "Connect"), systemImage: "network").labelStyle(.titleAndIcon)
        }
    }

    private var addresses: String {
        let a = localAddresses()
        return (a.isEmpty ? ["this Mac"] : a).map { "\($0):\(s.port ?? 0)" }.joined(separator: " or ")
    }

    private var light: Color {
        switch s.status {
        case .connected, .controlled: .green
        case .connecting, .waiting, .docked: .orange
        case .listening: .blue
        case .refused: .red
        case .off: .gray
        }
    }
    private var words: String {
        let d = s.destination?.title ?? ""
        return switch s.status {
        case .connected: "Connected to \(d)"
        case .connecting: s.port == nil ? "Connecting to \(d)…" : "Opening the port…"
        case .listening: "\(s.model.role): connect to \(addresses)"
        case .docked(let who): "\(who) reached the dock, but not yet the deck in it"
        case .controlled(let who): "Controlled by \(who)"
        case .waiting(let why): "\(d): \(why). Trying again."
        case .refused(let why): d.isEmpty ? "Not connected: \(why)" : "\(d) refused: \(why)"
        case .off: "Not connected"
        }
    }
}

extension DeckModel {
    /// What it is on the network.
    var role: String { needsDock ? "In a Network Dock" : "As a Studio" }
}

/// The first thing a new user sees: the two ways to connect.
struct StartSheet: View {
    let s: Session
    let port: PortSheet
    let save: (Destination) -> Void
    @State var listens = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Text("How should this deck connect?").font(.title3.bold())
                Picker("How should this deck connect?", selection: $listens) {
                    Text("Connect to a System").tag(false)
                    Text("Listen for a Connection").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden()
                Text(listens ? "Companion or your control system connects to this deck, as to a Stream Deck Studio or an Elgato Network Dock."
                    : "This deck connects to Companion or your control system, with the Satellite protocol.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding([.horizontal, .top], 20)
            if listens { port } else { DestinationSheet(d: Destination(), isNew: true, save: save, delete: {}) }
        }
        .frame(width: 420)
    }
}

/// Asks on which port a controller may connect. Every window needs a port of its own.
struct PortSheet: View {
    let s: Session
    @State var model: DeckModel
    @State var port: Int
    @Environment(\.dismiss) private var dismiss

    private var problem: String? {
        guard (1024...65535).contains(port) else { return "The port is 1024 to 65535." }
        if let n = Library.shared.ports.first(where: { $0.key != s.number && Int($0.value) == port })?.key { return "Deck \(n) uses this port. Choose another one." }
        return nil
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Listen for a Connection").font(.headline)
            Form {
                Picker("Deck", selection: $model) { ForEach(DeckModel.allCases.filter(\.isNative)) { Text($0.product).tag($0) } }
                TextField("Port", value: $port, format: .number.grouping(.never))
            }
            Text(model.needsDock ? "Acts as an Elgato Network Dock with this deck in it." : "Acts as a Stream Deck Studio on the network.").font(.callout)
            Text("In Companion or your control system, add a network Stream Deck at \(localAddresses().first ?? "the address of this Mac"), port \(String(port)). Elgato’s port is \(String(DeckModel.nativePort)); every window needs a port of its own. Anyone on your network can connect.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let problem { Label(problem, systemImage: "exclamationmark.triangle").font(.callout) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Start") {
                    s.offer(model, UInt16(port))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction).disabled(problem != nil)
            }
        }
        .padding(20).frame(width: 420)
    }
}

struct DestinationSheet: View {
    @State var d: Destination
    let isNew: Bool
    let save: (Destination) -> Void
    let delete: () -> Void
    @Environment(\.dismiss) private var dismiss

    private var ok: Bool { !d.host.trimmingCharacters(in: .whitespaces).isEmpty && (1...65535).contains(d.port) }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(isNew ? "Add a System" : "Edit the System").font(.headline)
            Form {
                TextField("Name", text: $d.name, prompt: Text("optional"))
                TextField("Address", text: $d.host, prompt: Text("10.0.0.10 or a host name"))
                TextField("Port", value: $d.port, format: .number.grouping(.never))
            }
            Text("The address of your control system or Companion, and its Satellite port.").font(.callout).foregroundStyle(.secondary)
            HStack {
                if !isNew { Button("Delete", role: .destructive) { delete(); dismiss() } }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Connect") {
                    d.host = d.host.trimmingCharacters(in: .whitespaces)
                    d.name = d.name.trimmingCharacters(in: .whitespaces)
                    save(d)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction).disabled(!ok)
            }
        }
        .padding(20).frame(width: 420)
    }
}
