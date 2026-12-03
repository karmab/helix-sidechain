# Helix Sidechain

![Helix Sidechain](screenshot.png)

A tiny macOS app that keeps the **side chain** of the **Helix Stadium Native**
plug-in in **Logic Pro** locked to a chosen input (default: **Input 3**).

## The problem

**Helix Stadium Native has no native MIDI Program Change handling.**
Program Change is *the* common way to switch presets from a foot
controller, but the plug-in itself ignores PC messages. In Logic you are
left with two workarounds:

- switch **snapshots** inside the plug-in via CC messages, or
- assign **channel strip performances** (each carrying its preset) to
  program change numbers, and switch presets with PC that way

The performance route is the flexible one — but swapping a performance
via MIDI Program Change silently resets the plug-in's side chain to
*None*, while the plug-in window keeps displaying the old value. You only
find out when the signal is gone. That is what this app fixes.

## What it does

The app watches every connected MIDI input. Each incoming Program Change
triggers a re-apply of the side chain about 0.1 seconds later (after Logic
has loaded the new performance), and the result is verified by reading the
control back. Rapid PC bursts are coalesced into one fix.

Works with any MIDI gear that sends Program Change messages (Helix, Ampero,
any controller).

## The Logic rig this was built for

A two-track setup, tested with an **Ampero Control** (with an expression
pedal plugged in) and an RME Fireface interface:

### 1. MIDI track — Helix Stadium Native + the side chain

- Create a **software instrument track** and insert **Helix Stadium
  Native** on it.
- Point the track's MIDI input at your controller (e.g. **Ampero
  Control**). Program Changes from the controller switch presets, and the
  expression pedal (a plain CC message) drives parameters in the plug-in.
- In the plug-in window header, set **Side Chain = Input → Input 3**: the
  guitar is connected to interface **Input 3**, and this is how the
  signal feeds the plug-in on an instrument track. Set it once by hand —
  after that, this app keeps it enforced.
- Add a **send** from this track to a bus (e.g. Bus 1).

### 2. Audio track — record the wet signal

- Create an **audio track** with its input set to that bus.
- Arm it and it records the processed (wet) signal coming out of the
  plug-in.

### 3. Preset switching via Program Change (channel strip performances)

- In Logic's Library, assign your **channel strip performances** (each
  carrying its Helix Stadium Native preset) to **program change
  numbers**.
- Sending a PC from the controller swaps the performance. Logic resets
  the plug-in's side chain to *None* during the swap (while the plug-in
  window keeps displaying the old value — the bug this app works around),
  and the app restores **Input 3** about 0.1 s later.
- Program Changes that only toggle things **inside** the plug-in (e.g. a
  wah on/off mapped to PC 45) should go on the app's **ignore list**
  (*Never react to these*) so they don't trigger a side chain re-apply.

### The rig in pictures

![Channel strip of the MIDI track: Helix Stadium Native, side chain Input 3, send to the bus](channel-strip.png)

![Performance 1 assigned to a program change](channel-performance-01.png)

![Performance 2 assigned to a program change](channel-performance-02.png)

## Install

1. Download `HelixSidechain-0.1.zip` from the [releases] page and unzip it
2. Move **Helix Sidechain** to your Applications folder
3. The app is not notarized: **right-click it → Open** the first time
4. Grant **Accessibility** permission when the app asks for it
   (System Settings → Privacy & Security → Accessibility → add
   *Helix Sidechain*, and launch the app *after* granting)
5. Launch it, set your side chain input number, leave it running

Requirements: macOS 13+, Logic Pro, and the Helix Stadium Native plug-in
window open.

### Notes

- Each fix briefly brings Logic to the front: AppleScript can only reach
  Logic's windows while Logic is frontmost.
- The app is ad-hoc signed. If you rebuild it from source, remove and
  re-add the Accessibility permission once (every build gets a new
  signature — this is a macOS behavior, not a bug in the app).

## Build from source

```bash
./build.sh
```

Requires Xcode command line tools (`swiftc`). The app icon is generated
from `make-icon.swift` automatically if it does not exist yet.

## How it works

- `HelixSidechain.swift` — SwiftUI app + CoreMIDI listener
- `fix.applescript` — the AppleScript fix engine executed in-process via
  NSAppleScript (activates Logic, finds the plug-in window, re-applies the
  side chain, validates)
- `make-icon.swift` — CoreGraphics renderer for the app icon

## Terminal-only variant

See `cli/` for the earlier command-line toolchain (MIDI PC listener +
one-shot fix script) that does the same job without a GUI.

## License

MIT — see [LICENSE](LICENSE).

[releases]: https://github.com/karmab/helix-sidechain/releases
