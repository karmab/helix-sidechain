# Terminal-only toolchain (predecessor of the GUI app)

The original command-line version, kept for people who prefer a terminal.

- `helix-pc-listener.swift` — CoreMIDI daemon: reacts to Program Change on
  all inputs and runs the fix script (compile with the command in its
  header comment)
- `helix-sidechain.applescript` — one-shot fix script (always re-applies
  Input 3)

The GUI app bundles the same fix logic (`fix.applescript` in the repo root)
and runs it in-process.
