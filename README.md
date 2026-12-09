# fpcReader - an Epubunum reader in Free Pascal

A reader for read-along EPUBs (EPUB 3 media overlays) for machines the
Delphi reader cannot go to - first the Raspberry Pi 5 with a monitor and a
keyboard, then the Pi Zero 2 W with a HyperPixel 4 touch screen. Free
Pascal only, no Lazarus: [Epubunum](https://github.com/WhisperBooks/Epubunum)'s
`lib/` reads the book, SDL2 + SDL2_ttf draw it, libmpv plays it, and the
words are lit as they are read.

Step 1 (this): a book on the machine, read and played. Not yet: the
library, BookManager and the Public library, touch gestures, the HyperPixel.

## On the Pi (Debian 13 / Raspberry Pi OS, 64-bit)

    sudo apt install fpc git libsdl2-2.0-0 libsdl2-ttf-2.0-0 libsdl2-image-2.0-0 libmpv2 fonts-dejavu-core fonts-dejavu-extra
    cd /home/simon/src
    git clone https://github.com/WhisperBooks/fpcReader.git
    cd fpcReader
    git submodule update --init      # Epubunum, in external/Epubunum
    ./build.sh
    ./build/fpcReader /path/to/book.epub

No -dev packages: every library is loaded when the program starts, and a
missing one is named with the apt package that brings it. Without libmpv
the book is shown without its sound; without SDL2_image pictures are shown
as their descriptions.

Epubunum is a submodule: fpcReader builds with the Epubunum commit it
records. `git submodule update --init` (not `--recursive`: Epubunum's own
submodule, FastMM5, is for Delphi on Windows) fetches it, and after a
`git pull` that moved it, brings it up to date. To take Epubunum's latest:
`git submodule update --remote external/Epubunum`, then commit the change.

`build.sh` is this line:

    fpc -O2 -Fuexternal/Epubunum/lib -Fiexternal/Epubunum/lib -Fusrc -FUbuild -FEbuild src/fpcReader.lpr

## Running

    fpcReader [options] [book.epub]        no book: the last one read

    -f, --fullscreen        full screen (F or F11 switches)
    --size WxH              the window's size (default 1280x800)
    --font-px N             text size in pixels
    --ao NAME               mpv's audio output (null = no sound)
    --play                  start playing at once
    --threads N             threads for a book's first open (0 = one a
                            core, the default; 1 = one thread)
    --word N                start at word N of the book
    --screenshot FILE.ppm   a picture of the screen after --after seconds, then quit
    --after SECONDS         (a test aid)

| Key | |
|---|---|
| Space | play / pause (nothing playing yet: from the top of the page) |
| click a word | play from it |
| Enter | play from the top of the page |
| Left / Right | the clip before / after (twice Left quickly: one more back) |
| Up / Down, PgUp / PgDn, wheel, drag | scroll; PgDn at a chapter's end goes on to the next |
| [ / ] | chapter before / after |
| Home / End | top / bottom of the chapter |
| G | back to the narration (after scrolling away from it) |
| - / = (0) | slower / faster (normal) - 0.5x to 3x, the voice's pitch kept |
| Ctrl - / Ctrl = (Ctrl 0) | smaller / larger text (as it was) |
| T | theme: light, sepia, dark |
| C | contents |
| H, F1 | help |
| F, F11 / Esc | full screen / leave it |
| Q | quit |

The keyboard's media keys (play, next, previous) work too; a click on the
bar at the bottom plays / pauses.

The log: `build/logs/fpcReader.log` (the run before: `fpcReader.old.log`)
- each line timed: which build ran, the libraries and fonts found, the
window and its video driver, how long the book took to open (and why),
each chapter laid out, each audio file loaded and how it is read, play /
pause, mpv's own warnings. The same lines go to the terminal.

Kept between runs: `~/.config/fpcreader/fpcreader.ini` (theme, text size,
speed, the last book, each book's place). Two sound settings there:
`keepalive=1` keeps the sound output open (silence) while paused, so a
Bluetooth receiver is not put to sleep and play resumes at once;
`keepaliveseconds=300` closes it after that long paused (Space then goes
on from the same word). `keepalive=0`: closed at every pause. `~/.cache/fpcreader/`: each
book's index and laid-out chapters (Epubunum's own caches - the second
opening of a book skips the parse), its clip map (which clip reads which
words), and copies of audio that a book keeps
deflated (rare - EPUB audio is stored; one book's copies at a time).

## How it works

- `src/uPage.pas` - one document on the screen: Epubunum's layout model
  (blocks, styled runs, each word's place) broken into lines with
  SDL2_ttf, drawn, scrolled; the clip being read pale, the word strong.
  The same model `TEpubView` draws with Skia. Under Free Pascal a block's
  text is UTF-8 and the word spans are byte offsets.
- `src/uMpv.pas` - libmpv. Stored audio is played where it lies inside
  the .epub (mpv's stream callbacks + pread): nothing is unpacked.
- `src/uSdl.pas` - the part of SDL2 / SDL2_ttf / SDL2_image used, loaded
  at run time.
- `src/fpcReader.lpr` - the reader: the book, following the narration,
  keys, the contents, help, places.

A book whose narration is in several audio files (a LibriVox book's
chapters) plays straight through: the next file is queued in mpv while
one plays.

A clip may be a whole sentence (the IDPF Moby-Dick sample) or one word
(books made by EpubBuilder): inside a sentence the word is estimated by
its length, both for the highlight and for where a clicked word starts.

## Seen working

ON THE PI 5 (2026-12-08 22:39, the owner; 0.0.2): built, a book played
with the words lit in step with the sound. Its first page was blank on a
book's first opening (no place kept yet): the cover page drew its picture
with `<svg>`, which lib/'s layout leaves out - 0.0.3 shows the book's cover
there.

In the workspace (2026-12-08, before the Pi):

In the cloud workspace, x86-64 Ubuntu 24.04, Free Pascal 3.2.2, under Xvfb:
the IDPF Moby-Dick sample (214,492 words) and a copy written by
EpubConsole with its narration in two audio files, stored and deflated;
the IDPF Children's Literature sample (a cover picture, no narration) at
800x480. Play, the highlight following across chapters and across audio
files, click a word, Left / Right, speed, text size, themes, contents,
help, a place kept. Built for ARM64 too: Debian 13 (trixie) arm64 with
its own fpc 3.2.2 and libraries, run under qemu - the page, the sound
across two audio files read in place, the highlight.

The first opening of a book reads all of it and saves an index; every
opening after that reads the index (The Way of Kings, 2.5 GB, word-level:
14 s the first time on the Pi 5, then about a second). From 0.0.5 the
window shows how far the first opening is.
