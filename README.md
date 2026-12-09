# fpcReader - an Epubunum reader in Free Pascal

A reader for read-along EPUBs (EPUB 3 media overlays) for machines the
Delphi reader cannot go to - first the Raspberry Pi 5 with a monitor and a
keyboard, then the Pi Zero 2 W with a HyperPixel 4 touch screen. Free
Pascal only, no Lazarus: [Epubunum](https://github.com/WhisperBooks/Epubunum)'s
`lib/` reads the book, SDL2 + SDL2_ttf draw it, libmpv plays it, and the
words are lit as they are read.

Step 1: a book on the machine, read and played. Step 2 (0.0.10, being
tried): the HyperPixel 4 - the screen turned, touch, the backlight put out
when idle. Not yet: the library, BookManager and the Public library.

## On the Pi (Debian 13 / Raspberry Pi OS, 64-bit)

    sudo apt install fpc git libsdl2-2.0-0 libsdl2-ttf-2.0-0 libsdl2-image-2.0-0 libmpv2 fonts-dejavu-core fonts-dejavu-extra
    cd /home/simon/src
    git clone https://github.com/WhisperBooks/fpcReader.git
    cd fpcReader
    git submodule update --init      # Epubunum and fpcBookManager, in external/
    ./build.sh
    ./build/fpcReader /path/to/book.epub

No -dev packages: every library is loaded when the program starts, and a
missing one is named with the apt package that brings it. Without libmpv
the book is shown without its sound; without SDL2_image pictures are shown
as their descriptions.

Epubunum is a submodule: fpcReader builds with the Epubunum commit it
records. So is fpcBookManager (since 0.0.19, `external/fpcBookManager`):
its `common/` - the link's proofs, ids and nonces, the same code
bookmanagerd checks them with - is used as it is. `git submodule update --init` (not `--recursive`: Epubunum's own
submodule, FastMM5, is for Delphi on Windows) fetches it, and after a
`git pull` that moved it, brings it up to date. To take Epubunum's latest:
`git submodule update --remote external/Epubunum`, then commit the change.

`build.sh` is this line:

    fpc -O2 -Fuexternal/Epubunum/lib -Fiexternal/Epubunum/lib -Fusrc -FUbuild -FEbuild src/fpcReader.lpr

## Running

    fpcReader [options] [book.epub]        no book: the library

    -f, --fullscreen        full screen (F or F11 switches)
    --size WxH              the window's size (default 1280x800)
    --font-px N             text size in pixels
    --ao NAME               mpv's audio output (null = no sound)
    --play                  start playing at once
    --threads N             threads for a book's first open (0 = one a
                            core, the default; 1 = one thread)
    --word N                start at word N of the book
    --rotate 0|90|180|270   the screen turned (this run; the ini keeps one)
    --touch                 the touch layout (a mouse can try it)
    --backlight DIR         the backlight to put out (default: the first in
                            /sys/class/backlight; a test aid: any folder
                            with brightness and max_brightness files)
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
| T | the next theme |
| C | contents |
| M | the menu (below) |
| H, F1 | help |
| F, F11 / Esc | full screen / leave it |
| Backspace | the library |
| Q | quit |

The keyboard's media keys (play, next, previous) work too; a click on the
bar at the bottom plays / pauses.

### The library

Started without a book, the reader shows its library (Epubunum's
`notes/ui-design-1.md` 1 and 3): "Library : Downloaded - N Books" over
the covers in a grid - the book read last twice the size at the top
left, chosen. Downloaded is the .epub files in `~/Documents/EpubUnum/Books`
(the Delphi desktop reader's Books folder - made if it is not there - and
its folders) and every book opened before, wherever it is; more folders
in `[library] folders=` (`;` between them). The arrows choose a cover,
Enter or a click opens it, M the menu (Open book, Settings > Look and
Feel: Library order - Recent, Title, Author, Year, Genre -, Columns -
Auto or 3 to 12 -, Current book larger), Q quits. In a book, Backspace
(a touch screen: the menu's Library) comes back with that book chosen.
A book's title, authors and cover are read once and kept in
`~/.cache/fpcreader/library.ini` and `thumbs/`.

Select library (the library's menu) has Downloaded and **Private** - the
books of your own server, fpcBookManager's bookmanagerd (Epubunum's
`notes/Link-protocol.md`). Choosing Private the first time (or again
while it is shown) opens "Get books from BookManager": the BookManagers
heard on the network, and one on this machine (looked for on 127.0.0.1 -
bookmanagerd may run on the same Pi). Its first row, **Join with
link.epubunum.com**, joins your account there (Epubunum's link site -
the first way, as the other readers): the reader shows a code like
`ABCD-EFGH`; on link.epubunum.com, signed in, type it. From then on every
BookManager of your account is paired as soon as it is heard (the site
gives a ticket; the server checks it with the site; nothing to type) -
the Pi needs the internet for this, the books still come over your
network. Settings > Sign out of the link site leaves the account and
forgets the pairings it made. The second way, without an account or the
internet: choose a BookManager - it is asked for a code, which its admin
program shows on its Devices tab; type it here (a touch screen: a
keypad) - paired, its books are Private's. A book is
read from the server in pieces and its narration played from it (nothing
copied); a book whose file is on this machine (bookmanagerd on the same
Pi) is read from the file, labelled "Downloaded"; a server not heard for
a few seconds leaves its books faint, "Unavailable". A book that several
BookManagers have (or another edition of it - the same title by the same
author) is one cover: the copy on this machine when there is one, else
one that can be read now. The link is link 2:
the server proves the pairing before anything is sent, every call is
signed, the token never travels; a server of link 1 "needs updating".
The pairings are kept in the ini's `[linktokens]`, the link site's key
in `[site] key` (secrets: the file is yours); `[sitetokens]` lists the
pairings made by the account (what Sign out forgets). Public comes next.

### The menu, the themes, the highlighting

They follow Epubunum's design (`external/Epubunum/notes/ui-design.md`;
how fpcReader stands against it, section by section:
`notes/ui-design.md`). The menu's rows come from Epubunum's
`notes/reader-menu.json` and the themes from its `reader-themes.json`,
through `tools/gen_tables.py` (which writes `src/uReaderTables.pas` - run
it when Epubunum's tables change). M opens the menu, headed with the
book's title: Contents, Reading > (Speed, Text size), Highlighting >
(Highlight: Word, Phrase or Sentence; Highlight type: All or Trailing;
Highlight word: On / Off), Settings > (Look and Feel > Theme; Controls),
About, Exit - and on a touch screen Back to the book first. Up / Down a
row, Left / Right a value, Enter chooses (a value: the next), Esc,
Backspace or a right click go back a menu; M closes them all. Every box is
60 - 80 % of the screen's width.

The themes: Light, Dark (the first start's), Sepia, Black, High contrast,
E-ink light, E-ink dark (the sentence underlined, the word framed),
Colour e-ink, Colour e-ink dark. The highlighting starts as the SENTENCE
being read (a paragraph's end ends one) with the word in its own colour;
Phrase is the book's own clip; Word the word alone; Trailing lights only
up to the word.

### Touch

On a touch screen (found by itself; `touch=1` in the ini or `--touch` to
have it anyway) the bar at the bottom is a finger tall: the menu button at
its left, play / pause at its right; a tap on the rest of the bar opens the
menu too (or, when playing and scrolled away, goes back to the reading -
the bar says so). Tap a word: play from it. Drag: scroll; a flick goes on.
The menu (above), rows a finger tall: a tap chooses; a value row's left
side steps it down, the rest up; a tap beside it goes back. The contents
scroll by dragging; a tap on a row goes there. The text starts large:
3/40 of the screen's short side - 36 px on the HyperPixel's 480 (235 ppi:
about 3.9 mm, a printed book's size); Text size in the menu changes it.
The menus, the boxes and the bar start the same size (a menu's words 27
px there, its seven rows filling the 480) and keep it whatever the text's;
`uipx` in `[screen]` sets their size by hand (0: the screen's).

### The screen put out

Where there is a backlight (`/sys/class/backlight`: the HyperPixel 4 has
one, an HDMI monitor none) it is put out after `blankseconds` (120) without
a touch or a key while nothing plays; while playing, never
(`blankplayingseconds=0`; a number: after that long) - the sound goes on. The first tap, click or key only wakes it; a headset's or
keyboard's media keys work in the dark and leave it dark. It is lit again
when the reader ends.

The log: `build/logs/fpcReader.log` (the run before: `fpcReader.old.log`)
- each line timed: which build ran, the libraries and fonts found, the
window and its video driver, how long the book took to open (and why),
each chapter laid out, each audio file loaded and how it is read, play /
pause, mpv's own warnings. The same lines go to the terminal.

Kept between runs: `~/.config/fpcreader/fpcreader.ini` (`[view]` theme by
name, text size, `highlight`, `highlightTrailing`, `highlightWord`;
speed, the last book, each book's place). The text flows to the window's
width, whatever its size. Two sound settings there:
`keepalive=1` keeps the sound output open (silence) while paused, so a
Bluetooth receiver is not put to sleep and play resumes at once;
`keepaliveseconds=300` closes it after that long paused (Space then goes
on from the same word). `keepalive=0`: closed at every pause. The screen,
`[screen]`: `rotate` (0, 90, 180, 270 - degrees clockwise), `touchrotate`
(`same`, or the touches' own when the touch screen's driver turns them
already: then 0), `touch` (`auto`, 1, 0), `blankseconds`,
`blankplayingseconds`, `backlight` (`auto` or a folder). `~/.cache/fpcreader/`: each
book's index and laid-out chapters (Epubunum's own caches - the second
opening of a book skips the parse), its clip map (which clip reads which
words), and copies of audio that a book keeps
deflated (rare - EPUB audio is stored; one book's copies at a time).

## The Pi Zero 2 W with the HyperPixel 4 (not yet tried)

Step by step, from the Imager to the first run: `notes/pi-zero2w.md`.

A picture of any reader's screen without touching it (0.0.23): `pkill
-USR1 -x fpcReader` on its machine - a PNG, the right way up, in its
log's folder (`grab: ...` in the log).

64-bit Raspberry Pi OS Lite (no desktop: SDL draws with its KMS/DRM
driver). The same commands as above build it there; or the binary built on
the Pi 5 (aarch64) copied with the book.

In `/boot/firmware/config.txt`: I2C off (`#dtparam=i2c_arm=on`; the
HyperPixel uses those pins) and at the end, under `[all]`:

    dtoverlay=vc4-kms-dpi-hyperpixel4

The overlay is left unturned: the panel is 480x800 upright and SDL draws it
as it is, so the reader turns its own drawing - `rotate=90` or `270` in
`[screen]` of `~/.config/fpcreader/fpcreader.ini` for landscape (which
depends on how the case holds it: try one, then the other), 0 for
portrait. The touches are turned with it (`touchrotate=same`). If the
overlay's own `touchscreen-swapped-x-y` / `-inverted-` options are used
instead, `touchrotate=0`.

The backlight belongs to root; so the reader can put it out (the log says
so when it cannot):

    echo 'SUBSYSTEM=="backlight", RUN+="/bin/chgrp video /sys%p/brightness", RUN+="/bin/chmod g+w /sys%p/brightness"' | sudo tee /etc/udev/rules.d/90-backlight.rules
    sudo reboot

Run it from the Pi's console or over ssh (the user in the groups video,
render and input - Raspberry Pi OS's first user is):

    ./build/fpcReader -f /path/to/book.epub

The log's lines to look at: `window: 480x800 pixels; video driver
KMSDRM`, `touch: 1 touch device(s)`, `backlight: /sys/class/backlight/...`.

The HyperPixel's backlight stays on after the Pi is shut down (Pimoroni:
unplug it then).

Sound: no audio HAT (the HyperPixel takes the GPIO) - a USB sound dongle
(ALSA, nothing to set up) or Bluetooth, which on Lite wants PipeWire
(`sudo apt install pipewire pipewire-pulse wireplumber libspa-0.2-bluetooth`,
then `bluetoothctl`: `scan on`, `pair`, `trust`, `connect` the headphones'
address). The Zero 2 W's Wi-Fi and Bluetooth share one radio.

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
- `src/uBacklight.pas` - the backlight off and on (sysfs).
- `src/uLibrary.pas` - the libraries' books read on a thread (the Books
  folders; Private's through the link), each book's header (lib/'s
  CreateHeader) and cover thumbnail kept in the cache.
- `src/uLink.pas` - the link: BookManagers heard (UDP 47820) or found on
  127.0.0.1, pairing by a code, link 2's proofs and signed calls, /books,
  a book read by signed /book ranges, its audio by a signed /slice.
- `src/uReaderTables.pas` - GENERATED by `tools/gen_tables.py` from
  Epubunum's `reader-menu.json` and `reader-themes.json`: the menus' rows
  and conditions, the themes' colours and marks.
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

0.0.10 in the workspace only (2026-12-09, before the Zero 2 W): the touch
layout at 800x480 and 480x800, the drawing turned 90 / 270 on an upright
480x800 screen with clicks mapped back (the menu, a speed, a word, play),
the contents dragged and tapped, a flick, the screen put out and woken
with a stand-in backlight folder (idle, the menu's Screen off, a media
key in the dark, lit again after a SIGTERM) - x86-64, and the arm64 build
under qemu. Not on a touch screen yet: SDL's real touches arrive as
mouse events marked as touches, which is what was tried here.

0.0.20 in the workspace only (2026-12-09 08:4x): joining by the link
site's code and pairing by its ticket, against a real bookmanagerd 0.0.48
and a stand-in for link.epubunum.com's API on 127.0.0.1 (the reader's
`[site] url=` and bookmanagerd's `siteUrl` - for testing only): the code
shown, "typed" on the stand-in, joined, the server paired by ticket
within a second, its proof checked, then its pairing proved and its 11
books listed; kept after a restart; Sign out (the ticket's pairing
forgotten, the 6-digit code's kept); a refused ticket shown on the
server's row and tried once; the site unreachable; the 6-digit code
still the second way; 1280x800 and the HyperPixel's 800x480. NOT against
the real link.epubunum.com: the reader has not been joined to an
account there (it makes an install at the site, the owner's).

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
