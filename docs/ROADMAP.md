# Roadmap

## v0.1 (this version)
Address book, multiple worlds, ANSI/256/truecolor output, scrollback find (⌘F in the output),
input history and completion, highlights, triggers, aliases, spawns, keys, logging (text/HTML),
notifications, themes, telnet + MCCP2 + GMCP + MSDP + TLS, MOO MCP editing, world notes.

## Next
- **Full Atlantis event engine**: combinable conditions (timers, idle, connect/disconnect,
  world focus, variable matches) with the existing actions, plus timer-only events.
- **Importer for Atlantis settings**: read `~/Library/Application Support/Atlantis/worlds/*.awd`
  (NSKeyedArchiver) and bring over worlds, highlights, aliases, events and spawns.
- **MUSH tools**: the MUSH code editor (format/unformat), `/grab` with FugueEdit, file upload
  (`/quote`, `/ul`).
- **Toolbar buttons** that run commands; status bar text from GMCP/MSDP and triggers.
- **Scripting** in JavaScript (JavaScriptCore) with the Atlantis script API.
- **Session restore** and reconnect-on-drop with backoff.
- **App icon**, Sparkle-free update check, and a signed build.
