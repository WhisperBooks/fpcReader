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
- The log is `build/logs/fpcReader.log` (owner, 2026-12-08: "easy to
  find"; the run before is fpcReader.old.log); uLog writes every line there
  and to the terminal.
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

## Seen on the Pi 5

- 0.0.2 (2026-12-08 22:39): builds, plays, the highlight in step with the
  sound. The first page of a first opening was blank: an `<svg>` cover
  page (lib/ skips svg, so the document has no blocks). 0.0.3: a document
  without words before the text that shows nothing gets the book's
  CoverPath, fitted to the view (TPageView.CoverPath).

- The Way of Kings (2.5 GB, one audio file, 385,864 words, 383,450 word
  clips), 0.0.4 (22:47): FIRST open 14.3 s - book (package + every SMIL)
  6.4 s, the text and the index 7.4 s, the clip map 0.5 s; then "very
  quick" from the index. 0.0.5: the open on a thread with a progress
  screen (as the Delphi reader's uProgressFrame: a title, the book, the
  step, a bar that creeps within a step).
- Epubunum 761 on the Pi (23:33, 0.0.5): The Way of Kings' first open
  15.0 s -> 11.8 s (book 6.9 -> 5.6 s, index 2.4 -> 0.42 s; text 5.2 s,
  the clip map 0.56 s unchanged); its audio (a 2.5 GB .m4b) read in place.
  0.0.6 keeps the clip map beside the index (.clipmap: first / last word
  of each clip, this machine's cache, used only when the book came from
  its index and the counts fit): 159 -> 4 ms here for 214,492 clips.
- Profiled (callgrind, a Moby-Dick with all 214,492 words timed - made
  with EpubConsole --overlay from a timings file of every word): a third
  of a first open was SaveIndex's PathIndex (TStringList.IndexOf, FPC's
  AnsiCompareStr, per clip), a tenth EpubClockValue (TryStrToFloat), a
  fifth freeing the XML trees (RTTI finalisation of every node). The
  first two fixed in an Epubunum zip (lib/Epub.Book.pas, its number from
  the owner): the same index bytes, the same clip times (a million clock
  values compared); 3.5 s -> 2.1 s here. Next, if wanted: the documents'
  text and the SMIL read on the Pi's four cores (lib/, a larger change).

- fpcReader 0.0.6 on the Pi (23:43): The Way of Kings opened from its
  caches in 349 ms (book 331 ms, clip map 12 ms from the cache); first
  open 11.8 s. Epubunum 762: the first open on every core (FPC only -
  EpubThreads, EpubCoreCount; the same index bytes at any thread count,
  x86-64 and arm64); 0.0.7 logs the cores and takes --threads N.

- 0.0.7 + Epubunum 762 on the Pi 5 (2026-12-09 00:04): The Way of
  Kings' FIRST open 4.2 s on 4 threads (book 1.69 s, text 1.53 s, index
  0.42 s, clip map 0.54 s) - 15.0 s with 0.0.5; then 0.38 s from the
  caches. Seen: "cores: 4".
- BLUETOOTH on the Pi 5 (00:11 - 00:16, the owner's headphones, PipeWire,
  mpv v0.40.0's default output): plays; "The highlight is accurate" (mpv
  allows for the output's delay); the headphones' play / pause works
  "- lot of lag though" (which control, how long, HDMI too - asked).
- 0.0.8: THE PLACE. The kept word is lit on opening (FPlaceWord,
  ShowPlace) and Space with nothing loaded plays from it when it is on
  the screen (the owner 00:16: "It's not starting on the last word" -
  0.0.7 played from the top of the page, and a quit without playing
  saved the top of the page: the place crept back each time). SavePlace:
  the word being read, else the kept place if on the screen, else the
  top of the page. The keys: the help shown once on the first run
  ("keysshown" in the ini), "H: keys" in the footer (the owner: "no
  control by keyboard I can see other than space").
- NO PI ZERO W (the owner 00:06): 64-bit Pis only (the Zero 2 W the
  smallest) - no 32-bit (armhf) build, so no pread64 for books over
  2 GB on 32-bit.

## Known, to do

- Gapless (0.0.6): when a file is loaded, the next audio file (from its
  first clip's time) is appended to mpv's playlist (gapless-audio,
  prefetch-playlist); TakeEnded follows playlist-pos, makes the next the
  loaded one and removes the old entry. Each file's start is its own
  loadfile option (a global 'start' would carry to the queued file);
  mpv 0.38 on takes an index before the options (the Pi's trixie: mpv
  v0.40.0; the workspace: 0.37.0) - seen on both. Before: 0.38 s between
  files (ao null).
- A deflated audio file is copied out on the window's thread when it is
  loaded or queued (EPUB audio is stored; a 2.5 GB deflated one would
  stop the window for minutes). Not done.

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
