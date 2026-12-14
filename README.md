# OsirisMU

A modern macOS client for MUSHes, MUDs and MOOs, inspired by
[Atlantis](https://github.com/OpenAtlantis/Atlantis). It's a fresh rewrite in Swift
and SwiftUI rather than a port of the old Objective-C code.

## What it does (v0.1)

- **Address book** of worlds (game + character), with passwords kept in the Keychain and optional auto-login and auto-connect.
- **Several worlds open at once**, with unread and highlight badges in the sidebar and on the Dock icon.
- **Colors**: ANSI, xterm 256-color and 24-bit truecolor, clickable links (including OSC 8), four themes, any monospaced font.
- **Spawns**: side panes that collect lines matching patterns (channels, pages…). Typing in a spawn adds its prefix, like `+pub `.
- **Highlights, triggers and aliases**: contains/wildcard/regex patterns; triggers can hide lines, keep them out of logs, send commands, copy to a spawn, notify, play sounds, speak, set variables or bounce the Dock icon.
- **Keys**: F-keys, the number keypad and ⌃/⌥/⌘ combos can send commands.
- **Input**: multi-line input, history (↑/↓), Tab completion from recent output, hidden password entry when the game asks.
- **Logging** to plain text or HTML that keeps colors, with timestamps.
- **Protocols**: telnet (NAWS, TTYPE/MTTS, CHARSET, EOR/GA prompts, ECHO), MCCP2 compression, GMCP, MSDP, TLS, and MOO MCP 2.1 with in-app editing (simpleedit).
- **Client commands**: `/help`, `/clear`, `/connect`, `/disconnect`, `/log start|stop`, `/wait`, `/echo`, `/raw`, `/set`, `/vars`, `/gmcp`. Start a line with `//` to send a slash.
- **Variables** in Atlantis syntax: `%{world.character}`, `%{regexp.1}`, `%{datetime.time}`, `%{worldtemp.x}`…

## Build and run

You need macOS 14 or later and Xcode 15.3+ (or its Command Line Tools).

```sh
./Scripts/build-app.sh        # builds build/OsirisMU.app
open build/OsirisMU.app
```

For development, open `Package.swift` in Xcode and run the **OsirisMU** scheme.

## Layout

- `Sources/OsirisCore`: the protocol and rules engine. Pure Swift with no UI, so it builds and tests on Linux too (`swift test`).
- `Sources/OsirisApp`: the SwiftUI app: windows, text views, settings, networking (Network.framework).
- `Tests/OsirisCoreTests`: tests for telnet, colors, compression, MCP, triggers, aliases and spawns.
- `docs/ROADMAP.md`: what's planned next.

Settings live in `~/Library/Application Support/OsirisMU/worlds.json`. Logs go to `~/Documents/OsirisMU Logs` unless a world says otherwise.
