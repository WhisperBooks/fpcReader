# fpcReader - notes for Claude

An Epubunum reader in Free Pascal for the Raspberry Pi (WhisperBooks/fpcReader).
README.md says what it is, how it is built and what has been seen working.
This file keeps what a session needs that the README does not.

## The owner and how work goes

- The owner applies the zips, builds, runs and pushes. NEVER commit or push.
- Zips are `fpcReader-NN-topic.zip` (NN from 01), unpacked at the repository's
  root with `unzip -o`: only the files changed since the zip before, each
  zip saying what it goes on top of.
- A command given to the owner is given in full, with his real folders:
  the Pi 5's repository is `/home/simon/src/fpcReader`, Epubunum in it as
  the submodule `external/Epubunum`.
- The log first: the program's first line says which build ran
  (`fpcReader 0.0.N - built <date> <time> with Free Pascal ... for ...`).
  Ask which build ran before looking for a fault. Every zip sets VERSION
  in src/fpcReader.lpr.
- Say in each delivery what is not known until it runs, once.
- Build clean: no warnings, notes or hints from src/ (`fpc -vwnh`).

## The machines

- Raspberry Pi 5 8 GB, Debian 13 (trixie) aarch64, fpc 3.2.2 from apt
  (it also runs fpcBookManager's bookmanagerd) - an HD HDMI monitor and a
  keyboard. Step 1's machine.
- Raspberry Pi Zero 2 W (512 MB) with a Pimoroni HyperPixel 4 (800x480,
  4", capacitive touch, DPI - takes nearly all GPIO: no DAC HAT, so sound
  by Bluetooth or a USB dongle on its one USB port; its Wi-Fi and
  Bluetooth share one 2.4 GHz radio). Arrives 2026-12-09. The same
  aarch64 binary, built on the Pi 5. Probably Pi OS Lite: SDL2's
  KMS/DRM driver, no desktop.

## Rules of the code

- Epubunum's lib/ is used as it is, from the submodule external/Epubunum
  (never copied in; since zip 02). build.sh also takes ../Epubunum or
  EPUBUNUM=... (a working copy of Epubunum's own).
  A fault in lib/ goes to Epubunum (its own zips), not around it here.
- Every C library is loaded at run time (dynlibs): only runtime packages
  on the Pi. Bindings are written from the libraries' own headers
  (SDL 2.30's SDL_events.h; mpv 0.37's client.h and stream_cb.h).
- FPU exceptions are masked at the start (C libraries do floating point
  that FPC's traps turn into EInvalidOp).
- mpv's stream callbacks run on mpv's threads: no Pascal heap, string or
  exception in them - fixed tables filled on the main thread, pread.
- cthreads first in the program's uses.
- Big key codes (SDLK_RIGHT = $4000004F) are never in a Pascal set
  (`Sym in [...]` holds 0..255 only).

## Known, to do

- lib/'s CSS matches only the last part of a selector: `div.photo p
  { font-style: italic }` makes every <p> italic (the IDPF Moby-Dick
  sample: italic, centred paragraphs, a 20pt left margin). The Delphi
  reader the same. An Epubunum matter.
- A long document is laid out whole when shown (Children's Literature's
  54,620-word document: 100 - 145 ms on the workspace's x86-64). On the
  Zero 2 W this wants laying out near the screen first, as TEpubView does.
- Next (proposed): the owner's first run on the Pi 5; then the Zero 2 W
  with the HyperPixel (touch: tap a word, flick, a play button; the
  screen blanked when idle; Bluetooth sound); then the library and
  BookManager (Epubunum's notes/Link-protocol.md).

## Test aids

- `--ao null --screenshot FILE.ppm --after S` with Xvfb: a picture of the
  screen without a display or sound. xdotool drives the keys.
- EpubConsole (Epubunum's demos) builds with FPC: `--clip-timings` and
  `--overlay ... --audio A --audio B` make a book whose narration is in
  several audio files (how the multi-file case was tested).
- The IDPF samples (github.com/IDPF/epub3-samples, 30/moby-dick-mo,
  30/childrens-literature) - packed with `zip -X0 mimetype` first.
