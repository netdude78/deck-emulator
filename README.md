# Deck Emulator

A Mac app that stands in for a Stream Deck, to test a control system without the hardware. It shows what the system draws, and sends key
presses, knob turns and swipes. It works both ways a Stream Deck can be connected:

- **Satellite:** the app uses the Stream Deck Satellite protocol to connect to
  [Bitfocus Companion](https://github.com/bitfocus/companion) or any other system that uses the Satellite API (version 1.9 or later).
- **Network deck:** Companion or another system connects to the app with Elgato's own network protocol, as to a Stream Deck Studio or to a
  deck in an Elgato Network Dock.

| Deck | Satellite | Network deck |
|---|---|---|
| Neo, +, 15 keys (MK.2), XL, + XL | yes | in a Network Dock |
| Studio | yes | directly |
| Mini | yes | no |

> **On a live system, a click here does what a press on a real deck does.**

![The app as a 15-key Stream Deck](docs/15-keys.png)

## Install

You need a Mac with macOS 14 or later, Apple silicon or Intel.

1. Download `Deck-Emulator.zip` from the [latest release](../../releases/latest) and unzip it.
2. Move **Deck Emulator** to your Applications folder and open it.

## First start

The app asks how the deck should connect.

<img src="docs/first-dialog.png" width="480" alt="The first dialog: Connect to a System, or Listen for a Connection">

| Choose | When |
|---|---|
| **Connect to a System** | You want the quickest way to use a deck with Companion, or your control system has a Satellite server. |
| **Listen for a Connection** | You want to test how a system works with a Stream Deck Studio or an Elgato Network Dock. |

You can change this at any time in the menu at the top right of the window. The app remembers it for the next start.

## Connect to a system (Satellite)

1. Choose **Connect to a System**.
2. Enter the **address** of the computer that runs Companion or your control system. If it runs on this Mac, enter `127.0.0.1`.
3. Leave the **port** at 16622, unless your system uses another one. Companion always uses 16622.
4. Press **Connect**. If macOS asks whether the app may find devices on your local network, allow it.

The light at the bottom left turns green. In Companion, the deck is now in the list on the **Surfaces** page, under the serial number shown at
the bottom right of the window.

## Listen for a connection (network deck)

<img src="docs/listen-dialog.png" width="480" alt="The dialog for listening, with the deck and the port">

1. Choose **Listen for a Connection**.
2. Choose the **deck**. A Studio is connected to directly, the others as a deck in a Network Dock.
3. Leave the **port** at 5343, the port of the real devices, unless another window or app uses it.
4. Press **Start**. If the macOS firewall asks, allow incoming connections. The light turns blue, and the line next to it says which address
   to connect to.
5. Add the deck in the system that is to use it:
   - **Companion** (4.3 or later): on the **Surfaces** page, in the part for remote surfaces, press **Add Remote Surface Connection** and choose
     the Stream Deck integration. Enter the address and the port.
   - **Another system:** add a network Stream Deck, or a Network Dock, with the address and the port.

The light turns green when the system is connected.

![A Stream Deck Neo, listening on port 5343 and controlled by another system](docs/neo-listening.png)

Good to know:

- A Network Dock uses a second port for the deck in it: 20001 for the first window, 20002 for the second, and so on. A firewall between the
  two computers has to let both ports through.
- One system at a time can use a deck. There is no password, as on the real devices, so use this on a network you trust.
- The app does not announce itself on the network, so the address is always entered by hand.

## Use the deck

| To | Do this |
|---|---|
| Press a key | Click it. Hold the mouse button to hold the key. |
| Press a knob | Click it. |
| Turn a knob | Drag it up or down, scroll over it, or click **−** and **+** below it. |
| Tap the touch strip | Click it. |
| Swipe the touch strip | Drag sideways to change the page, up or down to turn the knob below. |
| Use another deck | Choose it at the top of the window, or in the **Deck** menu (⌘1 to ⌘7). |

| Stream Deck + | Stream Deck XL |
|---|---|
| ![Stream Deck + with touch strip and knobs](docs/plus.png) | ![Stream Deck XL with 32 keys](docs/xl.png) |

![Stream Deck Studio with two knobs](docs/studio.png)

### Several decks at once

Choose **File, New Window** (⌘N). Every window is a deck with a number and a serial number of its own, up to 16. The menu at the bottom right
changes the number.

When decks listen for a connection, every window needs a port of its own. A new window suggests the next free one: 5343, 5344, and so on.

### Serial numbers

A serial number is `EMU-<deck>-<code of this Mac>`, with `-2`, `-3` and so on for more windows. It stays the same, so your system can remember
the settings of each deck.

## When it does not work

| The window says | What to do |
|---|---|
| nothing listens there | Check the address and the port, and that Companion or your control system is running. |
| no answer, or cannot be reached | Check the address and the firewall. In System Settings, Privacy & Security, Local Network, turn on Deck Emulator. |
| the connection was closed | Your system may only accept computers on its list. Add this Mac. |
| port … is in use on this Mac | Another app uses the port. Choose another one under **Change the Port** in the menu at the top right. |
| the light stays blue | Nothing has connected yet. Check the address and the port in the other system, and the firewall of this Mac. |
| reached the dock, but not yet the deck in it | A firewall blocks the second port (20001 for the first window). |

A Mini is not offered when listening: this app can only emulate it over Satellite.

## Build it yourself

You need Xcode.

- `./build.sh` makes `dist/Deck Emulator.app`. It signs with a Developer ID if the keychain has one and is unlocked, else for this Mac only.
- `swift test` runs the tests. With `DECK_LIVE=host:port` it also plugs every deck type into a running server (it presses nothing).
- `Sources/DeckCore` has the protocol, models and connection. `Sources/DeckEmulator` is the app. `SelfTest.swift` (debug builds only)
  clicks and takes pictures of the window from a script.

## Credits

- [Companion Satellite](https://github.com/bitfocus/companion-satellite), MIT License: the reference for the protocol, the deck layouts
  and the touch strip gestures.
- [Bitfocus Companion](https://github.com/bitfocus/companion), MIT License: the server side of the Satellite API.
- [node-elgato-stream-deck](https://github.com/Julusian/node-elgato-stream-deck) by Julian Waller, MIT License: the library Companion uses
  for Stream Decks. Its `@elgato-stream-deck/tcp` and `/core` packages are the reference for the network protocol of the Studio and the
  Network Dock.
- [companion-surface-elgato-stream-deck](https://github.com/bitfocus/companion-surface-elgato-stream-deck), MIT License: how Companion draws
  the LED rings of a Studio.

The network protocol was tested against a real Elgato Network Dock with a Stream Deck XL, and verified against packet captures of them: the
tests compare what this app sends with what the real dock sent. The other decks follow the library and were not compared with real hardware.

The notices of these projects are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). The app bundles no third-party libraries: it uses only Swift and Apple's system
frameworks.

## License

Copyright (c) 2026 David Stoll. Free to use, change and share under the [MIT License](LICENSE).

This is an independent project, not affiliated with or endorsed by Bitfocus or Elgato. Stream Deck is a trademark of its owner.
