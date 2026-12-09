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
  Bluetooth share one 2.4 GHz radio). Arrives 2026-12-09 about 12:40
  (the owner 00:42: "about 12 hours"). The same
  aarch64 binary, built on the Pi 5. Probably Pi OS Lite: SDL2's
  KMS/DRM driver, no desktop. ARRIVED 2026-12-09 14:00 (the owner: "Pi Zero 2W
  just arrived"): set up by notes/pi-zero2w.md (in zip 21). 14:13 ssh
  "Connection refused" = its first boot (cloud-init on Trixie) not done;
  14:15 in (kernel 6.18.65+rpt-rpi-v8, aarch64, 192.168.1.169); the
  setup's commands run before the HyperPixel was fitted (the overlay is
  harmless without it); a 128 GB card ("lots of book space for server" -
  bookmanagerd on the Zero offered as an fpcBookManager matter, later).
  14:52 the owner: "We have a functional Pi Zero 2W". 14:55 FIRST RUN
  (0.0.21, --rotate 90): `window: 480x800 pixels; video driver KMSDRM`,
  `touch: 1 touch device(s)` (the touch layout), `backlight:
  /sys/class/backlight/backlight (brightness 1 of 1)` (on / off only; the
  udev rule took), `size: 800x480 pixels (window 480x800, turned 90),
  text 36 px`, cores 4, mpv v0.40.0, both BookManagers heard within a
  second (the Pi 5 at 192.168.1.128, the Mac). The start was slow: mpv
  loaded in 3.9 s, the window in 3.5 s - 7.6 s to the library (a first,
  cold start?). The owner: "Going to start again with 270" (90 was the
  wrong way up for how he holds it).
  The second start (14:56, --rotate 270): 1.5 s to the library (mpv 1.1 s,
  the window 0.35 s) - the first's 7.6 s was a cold start. No input in
  two minutes, then "screen off (idle 120 s): the backlight".
  14:58 "tap's doing nothing", 15:00 "the screen went off cos touch isn't
  working": SDL 2's evdev (KMS/DRM, no desktop) sends a touch with a NULL
  window, and SDL_SendTouch makes mouse events of a touch only with a
  window - so only SDL_FINGER* came, and fpcReader took only the mouse
  (the touches were not input either: the backlight went off at 120 s).
- 0.0.22 (15:0x): FingerAsMouse - SDL_FINGERDOWN / MOTION / UP of the
  first finger made the mouse event SDL makes under a desktop (left
  button, which = SDL_TOUCH_MOUSEID, x / y = the finger's fraction of
  FWinW x FWinH), first in the event loop, so every tap, drag, flick and
  wake is as before; a second finger left out; SDL_TOUCH_MOUSE_EVENTS=0
  so a desktop's touches are not taken twice; the log's "touch: the
  first finger at u, v of the panel - window pixel x, y" once. SEEN in
  the workspace: the mouse's taps as before (800x480 touch layout), and
  finger events (SDL_MOUSE_TOUCH_EVENTS=1 - a test only) read right
  (0.038, 0.052 -> pixel 30, 25); arm64 built. NOT on the panel.
- 0.0.22 SEEN on the Zero (15:08 - 15:13, the owner 15:16: "Not bad at
  all"): TOUCH WORKS ("the first finger at 0.008, 0.150 of the panel -
  window pixel 3, 120", the menu by a finger); JOINED link.epubunum.com
  from the Zero and paired by ticket with the Mac (31 books) and the Pi 5
  (30) - 61 books, "7 copies of a book shown once"; the FIRST reading of
  Private's headers over the Zero's Wi-Fi was slow: 31 in 29.3 s, 61 in
  76.7 s (cached after); the Pi 5 "is gone" twice (15:10:29, 15:10:42)
  and proved again within 1.5 s - announcements missed (Wi-Fi power
  saving? the headers' reading?); Ender's Shadow (440 MB) opened
  STREAMED in 11.6 s (book 5.3 s, text 3.6 s, index 1.1 s, clip map
  1.5 s), document 7 laid out in 284 ms; "play from word -1: clip 0" (no
  place yet); NO SOUND: ao/alsa "Playback open error: Unknown error 524"
  - the Zero has no output but the mini HDMI's (a USB dongle or
  Bluetooth); screen off at 120 s and on again by a touch. The owner:
  "I feel a bit scared moving the thing around ... How can I grab?"
- 0.0.23 (15:1x): THE GRAB - kill -USR1 (pkill -USR1 -x fpcReader):
  GrabSignal sets GGrab; the loop draws a frame, turns it onto the panel
  without presenting (EndFrameNoPresent), GrabScreen reads it
  (SDL_RenderReadPixels), turns it back UPRIGHT (FRotate 90 / 180 / 270)
  and writes logs/screen-YYYYMMDD-HHNNSS.png (IMG_SavePNG_RW - uSdl,
  optional; else .ppm); "grab: ..." in the log. notes/pi-zero2w.md: the
  grab (5a), why there is no sound (7), Wi-Fi power saving off (7a - a
  guess, not tried). SEEN in the workspace: 480x800 turned 270 and 90,
  both grabs upright 800x480; arm64 built. A BUILD BEFORE 0.0.23 DIES of
  the signal (its default).
- 0.0.23 SEEN on the Zero (15:24 - 15:29, the owner 15:32 with eight
  grabs):
  THE GRAB WORKS on KMS/DRM (upright 800x480; the one at 15:26:46 black
  - the screen had just gone off); Private 61 -> 54 covers from the cache
  in 254 ms; Ender's Shadow streamed from its index in 1.6 s; the menus,
  Contents, Settings (Sign out shown, joined), Look and Feel (Theme only
  in a book), Controls; the backlight off at 120 s, on by a touch. FOUND:
  (1) no sound device - the foot said Playing and a tap's seek failed
  ("mpv: seek: error running command" - mpv had dropped the file); (2)
  the touch help's two spaces read as a missing word ("Tap a word  play
  from it"); (3) the terminal had PipeWire's / JACK's / ALSA's own
  stderr lines ("can't load config client.conf", "jack server is not
  running") - the libraries print them themselves, not through mpv's
  log, so they are NOT in the log file (mpv's own lines are). FileZilla
  (SFTP, port 22) on the Pi 5 for copying (15:22).
- 0.0.24 (15:3x): uMpv TakeNoSound (cplayer's "Could not open/initialize
  audio device -> no sound"); UpdateReading: stopped, the word kept as
  the place (FPlaceWord, ShowPlace), the log's "no sound output here",
  a toast for 6 s (Toast's AMs, 1.8 s by default); the touch help with
  colons and Library. notes/pi-zero2w.md: FileZilla, a new file's run
  bit. SEEN in the workspace: --ao alsa (no ALSA device here) - Space
  stopped at word 3711 with the message, the play button back; the help
  as above; arm64 built.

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
- FPC 3.2.2 -O2 MISCOMPILED a nested `Max(a, Min(b, Max(c, d)))` in a
  method (0.0.10's LayoutMenu, x86-64: BtnW came out 0, -O1 right; a small
  program alone did not show it). Sizes are worked out step by step with
  ifs; a layout that looks wrong: log its numbers first.
- fpcBookManager's common/ (uLinkCommon, uSha256: the link's constants,
  ids, nonces, URL coding, every link-2 proof - one definition with
  bookmanagerd's) is used as it is from the submodule
  external/fpcBookManager (since 0.0.19; build.sh also takes
  ../fpcBookManager or FPCBOOKMANAGER=...), as Epubunum's lib/ is. A
  fault there goes to fpcBookManager.
- THE UI FOLLOWS EPUBUNUM'S notes/ui-design.md (the owner 2026-12-09
  01:05; keys excepted, his choice): the menus' rows / conditions / order
  and the themes are GENERATED - src/uReaderTables.pas by
  tools/gen_tables.py from external/Epubunum/notes/reader-menu.json and
  reader-themes.json; never typed in, never edited by hand. A row this
  reader cannot do is left out (RowCanDo - "no faded rows"); one it
  can do is added there and to RowValue / RowStep / RowChoose.
- notes/ui-design.md (fpcReader's, the owner 01:18 "makes it easier to
  sync the two Readers") takes Epubunum's sections by their numbers -
  SAME / DIFFERS / NOT YET / NOT HERE / OWN. Every UI change brings it
  into step in the same delivery, and its "Synced with" line when
  Epubunum's tables or notes move.
- Everything is drawn in the drawing's own pixels (FOutW x FOutH); turned,
  into FCanvas, copied turned in EndFrame. Events go through MapPoint
  (the window's fraction, turned back). Draw between BeginFrame and
  EndFrame; SDL_RenderPresent only in EndFrame.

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

- 0.0.9: THE SOUND KEPT OPEN WHILE PAUSED (mpv audio-stream-silence;
  the owner's receiver: a UGREEN Bluetooth 5.3 AUX adapter - codecs not
  stated, probably SBC). Resume was slow and could lose a syllable when
  PipeWire suspended the Bluetooth link. Closed after keepaliveseconds
  (300) paused - Space then goes on from the word (FPlaceWord). ini:
  [play] keepalive=1, keepaliveseconds=300 (written back so they can be
  found). The PAUSE's lag is the receiver's buffer - nothing to do from
  the Pi. Seen in the workspace only (ao null: mpv warns "The
  --audio-stream-silence option is set" - ao_null's own warning); NOT YET
  ON BLUETOOTH.
- FFMPEG (the owner 00:29: "Wouldn't this be better with ffmpeg like the
  others do?"): told mpv IS FFmpeg underneath (libavcodec / libavformat)
  plus the output (PipeWire / Pulse / ALSA), the pitch-kept speed, gapless,
  exact seeks, the EPUB's audio read in place and the output's delay
  allowed for; TFFMpegAPI is Delphi only - direct FFmpeg = new FPC
  bindings + an output + time-stretch. Kept mpv; only if the other
  readers' behaviour is needed somewhere mpv cannot be tuned.

- 0.0.10 (2026-12-09 00:3x - 00:5x, before the Zero 2 W): THE HYPERPIXEL
  STEP, seen in the workspace only. --rotate / [screen] rotate (SDL's
  KMS/DRM driver does not turn: the panel is 480x800 upright; the page is
  drawn into a target texture and copied turned), touchrotate (same / a
  number: the touches' own when the overlay turns them). TOUCH: found by
  SDL_GetNumTouchDevices (or touch=1, --touch): the bar a finger tall
  (FTouchPx = an eighth of the short side, 60 px on 480) with the menu
  (left) and play / pause (right) drawn as shapes; the MENU (M, 5 x 3:
  Back Play Next / Slower speed Faster / Text- Text+ Theme / <Chapter
  Contents Chapter> / Follow, Screen off, Quit - speed, size, theme and
  clips keep it open); a flick goes on (speed over the last moves, up to
  two screens); the contents dragged a row at a time, rows a finger tall;
  touch help on the first run; text 24 px by default (Min / 20). THE
  SCREEN PUT OUT (uBacklight: /sys/class/backlight/*/brightness, 0 and
  the level it had): blankseconds 120 idle while not playing,
  blankplayingseconds 0 (never while playing; idle counted from the end),
  Screen off in the menu (no backlight: drawn black). The first press only
  wakes it (FSwallow); media keys work dark and leave it dark; restored in
  the destructor (SDL turns SIGTERM / SIGINT into a quit). Not writable:
  the log gives the udev rule (README). Seen: x86-64 and arm64 (qemu),
  800x480, 480x800 turned 90 / 270, clicks mapped, the fake backlight
  folder - NOT on a touch screen, NOT on KMS/DRM.

- 0.0.11 (00:57, the owner: "The text is only using the middle 50-60% of
  the screen" - build not asked; uPage capped every line at 34 ems since
  0.0.1, half a 1920 screen at 27 px): the lines the whole width less the
  margins by default; W steps 0 -> 60 -> 45 -> 34 ems -> 0 (TPageView.
  SetColumnEm, [view] columnem, written back). Seen at 1920x1080 in the
  workspace.
- 0.0.12 (01:01, the owner: "All W does is go to next word" - 0.0.10's
  W did nothing (the reading went on), 11's showed "Lines: ..." - so which
  build ran is asked; "The reader should naturally flow to width"): no
  width setting, no W - the text is the view's width less the margins
  (uPage Relayout), columnem deleted from the ini. Zip 12 carries every
  file changed since 10, so it goes on top of 10 or 11.
- 0.0.13 (01:03, the owner: "Oops, yeah, missed a build - add build # to
  caption"): the window's caption is "<title> - fpcReader 0.0.N" (and
  "fpcReader 0.0.N" while opening). Full screen / KMS-DRM shows no
  caption: the log's first line and H's help title still say it.
- 0.0.14 (01:05 - 01:3x, the owner: "We should have sentence highlighting
  and the menus should follow the style guidelines set out in
  notes/ui-design.md in https://github.com/WhisperBooks/Epubunum"; asked
  how far: "Menus, themes, highlight" - the keys stay; then "write a
  fpcReader version of ui-design.md", "default to dark theme", "60-80%
  width menus when required"): Epubunum's menu (revision 30) and its nine
  themes (revision 4) generated into uReaderTables; the menu a stack of
  boxes (TMenuLevel), headed with the book (cut at a subtitle) or the
  submenu's row; value rows "< v >"; Esc / Backspace / right click / a
  tap beside: back; M closes all; Contents, Controls (the help) and About
  go back to their menu. HIGHLIGHTING: Highlight Word / Phrase / Sentence
  (default Sentence - SentenceOf: lib/'s EpubEndsSentence and the
  layout's block, 600 words each way, cached), Trailing, Highlight word;
  the themes' marks (fill / box / fillBox; fill / underline / none) in
  uPage. Dark by default (0.0.13's numbers too). Boxes 60 - 80 % of the
  width (BoxWidth). notes/ui-design.md written. 0.0.10's grid menu gone
  (Screen off by the menu with it - PROPOSED as an Epubunum row). Seen:
  x86-64 and arm64 (qemu) in the workspace - not on the Pi.
- 0.0.14 SEEN on the Pi 5 (01:29 - 01:31, screenshots over VNC, a
  1280x800 window, The Stars My Destination): the caption "fpcReader
  0.0.14", Dark, the Reading submenu, the SENTENCE lit with its word.
  At text 56 the menu and the foot had grown with the text (their sizes
  came from FFontPx) and its hints were cut; the owner: "Looks narrower
  at high font sizes" - uPage's margins were 1.1 em a side (62 px at 56).
- 0.0.15: FUiPx - the foot, the menus, the boxes, the toasts and the
  touch sizes from the screen (Min(W, H) / 40, a touch screen / 20, 18 -
  64 px), never the text's size; uPage's margins a fiftieth of the view's
  width a side (12 px at least). Seen at text 56 and 20, 1280x800, in the
  workspace.
- 0.0.16 (01:33, the owner on Pimoroni's page: "the text font will have
  to be very large anyway" - 800x480, 4.0", about 235 ppi, 86.4 x 51.8
  mm): a touch screen's first text size 3/40 of its short side (36 px on
  480, 3.9 mm; was / 20 = 24 px, 2.6 mm), up to 96. The backlight stays
  on after the Pi shuts down (Pimoroni: unplug) - README.
- 0.0.17 (01:35, the owner with a 1080p screenshot of the Reading menu:
  "This menu will not be legible on a 4 inch screen" - the touch
  layout's FUiPx was Min / 20 = 24, a menu's words 19 px, 2 mm): on a
  touch screen FUiPx = 3/40 of the short side (36 on 480, as the text
  starts), the menu's words FUiPx * 0.75 (27 px), rows Px * 1.9 (a
  finger's at least), the title Px * 2 - the page's 7 rows fit 480;
  FTouchPx = Min / 8 or FUiPx * 1.5; [screen] uipx (0 = auto) by hand.
  DrawText's cut always ends in "..." (it could stop with the dots taken
  off - "Sub-Sub-Librari" in Contents). Seen at the HyperPixel's 800x480
  turned, in the workspace.
- 0.0.18 (01:48 - 02:0x, the owner: "Libraries?"; asked which first -
  "All three, in that order": Downloaded, Private, Public; the folder not
  answered - ~/Documents/EpubUnum/Books taken, the Delphi desktop
  reader's): THE LIBRARY + DOWNLOADED. The start without a book is the
  library (the book open is not reopened - Epubunum 3e); Backspace (a
  finger: the page menu's Library row) goes back. uLibrary's
  TLibraryScan (a thread): the Books folders (four deep) and [recent]'s
  files, each header by lib/'s CreateHeader (package only) and its cover
  as a thumbnail (450 high, laid on white, JPEG - IMG_SaveJPG_RW - else
  BMP) kept in ~/.cache/fpcreader/library.ini (CACHE_VERSION 2) and
  thumbs/ by BookKeyOf (name-size-age, as the places). The grid (3.1 -
  3.5): Epubunum's columns rule (touch: W / (FUiPx * 4)), the book read
  last 2 x 2 first, covers 1 x 1.5, the coverFrame round the chosen,
  thumbnails made textures two a frame and freed a screen away, "Getting
  books from Downloaded" after 300 ms. The library menu (MENU_LIBRARY now
  generated too; CondOk: mcLibrary / mcPage / mcBook by FInLibrary): Open
  book, Settings > Look and Feel (Library order, Columns, Current book
  larger, Theme), Controls, About, Exit. EnterBook / CloseBook (the place
  kept, the player stopped; SetBook reopens the file). A touch menu's
  rows Px * 1.75 so the page menu's 8 (Library added) fit 480. Seen in
  the workspace: 10 IDPF samples, 1280x800 and the HyperPixel's shape,
  keys, taps, the empty library; arm64 built.

- 0.0.19 (02:12 - 02:3x, the owner: "next"): PRIVATE. uLink: TLink (a
  thread) hears BookManagers' announcements (UDP 47820, SO_REUSEADDR),
  looks for one on 127.0.0.1:47821-47830 every 10 s (the owner's same-Pi
  note), proves each paired one (12a - /info?client&nonce, the address
  connected to signed), lists /books signed (12b) every 20 s; pairing is
  6a (no server of fpcReader's own): POST /pair?client=<id>&id=<id>, the
  code from bookmanagerd's admin program typed here (a keypad on touch),
  /pair/confirm -> the token in the ini's [linktokens] by server id;
  [link] id (NewLinkId), name "fpcReader on <machine>". A book:
  bookmanager://<id>/<path> through lib/'s EpubStreamOpener ->
  TLinkBookStream (512 KiB signed /book blocks, 32 kept); its stored
  audio: uMpv's Remote hook -> the local header read -> a signed /slice
  URL for mpv; deflated: lib extracts it through the stream to the cache.
  The library: Select library (Downloaded / Private), the pairing panel
  (rule 5, 6c), Private's books (RemoteKeyOf: name-size-crc of the link
  name) read on the scan thread, faint "Unavailable" when the server is
  gone, "Downloaded" when its file is on this machine (read from it).
  FOUND AND FIXED: the drawing's "draw again" (covers two a frame) was
  overwritten after Render - 0.0.18's library loaded its covers only as
  keys came (FRedraw now). SEEN in the workspace against a real
  bookmanagerd 0.0.48 (built from fpcBookManager, a test copy writing its
  code to a file): paired by the code, proved, 10 - 11 books listed with
  covers (511 ms), books opened STREAMED with the reader's view of the
  folder hidden (unshare -m + tmpfs), the narration played from /slice
  (24.5 -> 32.5 s in 8 s, the server took the slice's proof), deflated
  audio copied out, the server killed -> "gone" in 14 s, its books
  faint; arm64 built. NOT on the Pi.

- 0.0.20 (08:37 - 08:5x, the owner: "The pairing should be via
  link.epubunum.com"): THE LINK SITE (Link-protocol 6b / 12c) through
  fpcBookManager's common/uLinkSite.pas (TLinkSite; app 'fpcReader', the
  reader's [link] id as its install id - LinkSiteId leaves a UUID as it
  is). uLink: TSiteJoin (a thread: register once - the key to [site] key
  at once, never logged; status; code.php; status every interval until
  claimed / run out; 409 = the key lost), SiteSignOut (release.php),
  TLink.PairByTicket from Tend for an unpaired server while joined, at
  most once in 5 minutes (TicketAt): anonymous /info "ticket":true ->
  ticket.php (ticket + secret) -> POST /pair/ticket?client&ticket&nonce
  (X-Link-Client) -> the proof checked against LinkPairedProof(
  LinkTicketToken(secret, server id, reader id), nonce); a token in the
  answer refused; the new token through TakeNewTokens to [linktokens] and
  [sitetokens] (what Sign out forgets). The panel: "Join with
  link.epubunum.com" first while not joined (JoinRow - PairChoose's index
  shifted by it), the join view (FPairJoin: the code large, the site, the
  minutes left, DrawWrapped - a new word-wrapping helper), Esc back
  (the joining goes on); joined -> Private shown. Settings > Sign out of
  the link site (mrSignOut, RowCanDo = FSiteClaimed). [site] url = ANOTHER
  SITE FOR TESTING ONLY (uLink.LinkSiteUrl, read, never written).
  SEEN in the workspace against bookmanagerd 0.0.48 (its siteKey /
  siteUrl / claimed set by hand) and a stand-in site (Python, below):
  joined, paired by ticket and then proved + listed (so both sides make
  the same token), kept after a restart, Sign out, a 403 ticket on the
  row, the site unreachable, the 6-digit code still working, 1280x800
  and 800x480 touch; arm64 built. NOT against link.epubunum.com itself
  (no install made there - the owner's account) and NOT on the Pi.

- 0.0.20 SEEN on the Pi 5 (09:01 - 09:07, screenshots over VNC): JOINED
  link.epubunum.com and paired by its ticket with the Pi's bookmanagerd
  ("...ticket of the link site", "...proved our pairing") and the Mac's
  BookManager - Private 61 books; Children of the Fleet opened from its
  file on the Pi ("Downloaded"), played, closed. FOUND: (1) the book just
  closed neither first nor larger in Private ([recent] has the FILE's
  name - OpenFromLibrary opens LocalCopy); (2) "Oops - doubled books"
  (The Stars My Destination from the Pi and the Mac); (3) Private read
  again every 20 s ("61 books ... 258 ms" - every /books listing set
  FChanged). Its log (the owner 10:15, 08:59 - 10:05) has Private read
  every 20 s for the whole hour, and two mpv warnings, both expected: the
  .m4b's "mov,...: stream 0, timescale not set" (FFmpeg's demuxer, the
  narration played) and ao/pipewire's "The --audio-stream-silence option
  is set. This will break certain player behavior." (mpv's own warning
  whenever the option is on - 0.0.9's keep-alive; [play] keepalive=0
  turns it off). FOUR TIMES in the hour a second short read (35 ms)
  came straight after the 20 s one (09:26:17, 09:38:38, 09:59:39,
  10:03:59): another change signal inside the same quarter second - not
  found; with 21's re-reads gone, what is left in 21's log is real or
  this one.
- 0.0.21 (09:0x): the three. (1) PollScan: a Private book's LastOpen is
  the later of its name's and its LocalCopy's; IsLibCurrent matches
  either; started in Private, FLibCurrent is the one read last of it.
  (2) DropEditions after every scan (both libraries): uLibrary's
  EditionKeyOf (Epubunum's EditionKey / AuthorKeyOf / AuthorSortOf /
  TitleSortOf, ported - KEEP IN STEP; no title or author: 'id:' +
  dc:identifier + title), the best copy kept (Epubunum's EditionBetter:
  readable now, then here, then read last), the group's latest LastOpen
  on it, the title's count of covers; the log: "N copies of a book shown
  once". (3) uLink Tend: FChanged only when a server's list differs.
  notes/pi-zero2w.md (the owner 08:59) goes in this zip. SEEN in the
  workspace: three Moby-Dicks one cover, 9 books, the book read last
  first and 2 x 2; no re-read in 50 s.

## Known, to do

- PRIVATE - NOT YET: the QR code of the link site's url (6b "where
  possible"), the account's other installs (status.php's list), a server of the reader's
  own (Epubunum's usual way: the reader shows the code), Cached copies,
  Download book, offers, a Private book that is a Downloaded file here
  by identity shown once across the two libraries (rule 3), Show
  unavailable books, the pairings' End
  (Forget is in uLink, no row for it).
- PRIVATE (0.0.19) - THE OWNER 2026-12-09 01:55: "Important note -
  fpcManager's server may be running on the same Pi" (the Pi 5 runs
  bookmanagerd already): find it on 127.0.0.1 too, not only by its UDP
  announcements (a broadcast may not come back to the same host); no port
  of fpcReader's own (the web library's /slice on 127.0.0.1) may clash
  with bookmanagerd's; a book it lists whose FILE is on this machine is
  opened from the file (Epubunum ui-design-1 rules 2 and 4: "the copy on
  the device is read first"), not streamed over the loopback.

- SYNC + VERIFY (the owner 02:02, after pushing v0.0.17 and v0.0.18):
  GitHub's main (cc76b17) byte for byte the files delivered; the
  submodule at 36ffe3f = Epubunum's head (its notes and tables unmoved:
  uReaderTables regenerated - identical); a fresh clone builds clean
  (-vwnh, x86-64 and arm64) and runs library -> book -> menu -> back.
  FOUND: Japanese (CJK) titles and text drawn as boxes - DejaVu has no
  CJK glyphs and SDL2_ttf 2 has no fallback (the IDPF haruko sample);
  wants a second face (Noto CJK if installed) chosen per run by
  TTF_GlyphIsProvided32. Not built. Haruko declares no cover: its plain
  cover is right.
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

- The link site without link.epubunum.com: a stand-in of its API
  (register / code / status / ticket / check / release, plus GET
  /test/codes and /test/claim?code= to "type" a code) - a 60-line
  Python http.server, rebuilt as needed, never delivered. The reader's
  ini `[site] url=http://127.0.0.1:PORT`; bookmanagerd's json
  `siteKey`, `siteUrl`, `claimed: true` set by hand, its id:key given to
  the stand-in as an install already claimed.

- `--ao null --screenshot FILE.ppm --after S` with Xvfb: a picture of the
  screen without a display or sound. xdotool drives the keys.
- EpubConsole (Epubunum's demos) builds with FPC: `--clip-timings` and
  `--overlay ... --audio A --audio B` make a book whose narration is in
  several audio files (how the multi-file case was tested).
- The IDPF samples (github.com/IDPF/epub3-samples, 30/moby-dick-mo,
  30/childrens-literature) - packed with `zip -X0 mimetype` first.

## Session handover (2026-12-09 15:4x, after fpcReader 25) - READ THIS FIRST

Session 1 (2026-12-08 21:28 - 2026-12-09 00:3x): fpcReader 01 - 09,
Epubunum 761 and 762. Session 2 (00:36 - 00:5x): 10, the HyperPixel step.
Session 3 (00:57 - 2026-12-09 15:4x, several contexts): 11 - 25 and
Epubunum 763 - the line width, Epubunum's menus / themes / highlighting,
the screen-sized interface, the library (Downloaded, Private), pairing
by link.epubunum.com, one cover per book, and THE ZERO 2 W's first day
(touch, the grab, no sound said). Each zip's own entry is above ("Seen
on the Pi 5"); this section is where things stand.

WHERE IT STANDS
- Delivered: fpcReader 01 - 25. The latest:
  22 (on 21: src/fpcReader.lpr, CLAUDE.md - the Zero's touches,
  FingerAsMouse); 23 (on 22: src/fpcReader.lpr, src/uSdl.pas,
  notes/pi-zero2w.md, README.md, CLAUDE.md - the grab, kill -USR1);
  24 (on 23: src/fpcReader.lpr, src/uMpv.pas, notes/pi-zero2w.md,
  notes/ui-design.md, CLAUDE.md - no sound said, the touch help's
  colons); 25 (on 24: src/fpcReader.lpr, CLAUDE.md - this handover,
  VERSION only in the code). Epubunum 763 (web/link/index.php - the code
  first on the link site's page) delivered beside 21; next Epubunum zip
  764.
- GITHUB (looked at 15:38): main = v0.0.21 (38bc3f5); its uLink.pas and
  uLibrary.pas are this workspace's byte for byte. THE fpcBookManager
  SUBMODULE IS STILL NOT THERE (.gitmodules has Epubunum only): a fresh
  clone does not build. The owner's builds work - build.sh takes
  ../fpcBookManager beside the repository. Asked three times now (19,
  20, 25): `git submodule add
  https://github.com/WhisperBooks/fpcBookManager.git external/fpcBookManager`
  - or the README says the sibling folder is needed; HIS CHOICE, ask once
  more only if he asks why a clone fails.
- SEEN: the Pi 5 runs 0.0.20 - 21 (link site, 61 books, both
  BookManagers); the Zero 2 W runs 0.0.23 (24 not yet reported): KMS/DRM,
  touch (FingerAsMouse), the backlight off / on, the grab, Private
  joined by the link site, books streamed from the Mac and the Pi 5.
  The owner holds the Zero at --rotate 270 ("so the cable is easy to
  move"), copies with FileZilla (SFTP) from the Pi 5.
- The Boox photos of 15:32 were the owner's OTHER session (Epubunum's
  Android reader) - not fpcReader's; nothing of them belongs here.

OPEN (the owner's, or waiting for a run)
- 0.0.24 on the Zero: the no-sound stop and its message (tested here
  with --ao alsa only).
- SOUND ON THE ZERO: none yet - a USB adapter or Bluetooth
  (notes/pi-zero2w.md 7); PipeWire is not installed on Lite (the client
  library is, from libmpv's dependencies: "can't load config
  client.conf"). Bluetooth wants pipewire + wireplumber +
  libspa-0.2-bluetooth - NOT TRIED.
- The Pi 5 "is gone" twice on the Zero (15:10) - Wi-Fi power saving's
  fix in notes/pi-zero2w.md 7a is a guess, not tried.
- The FIRST Private listing on the Zero took 77 s (61 headers over
  2.4 GHz Wi-Fi); cached after (254 ms). If it matters: show books as
  their headers come, or ask BookManager for titles / covers in /books.
- The 35 ms second Private read straight after another (four times an
  hour on the Pi 5, 0.0.20) - not found; look in 0.0.21+'s logs.
- Bluetooth play / pause lag (the Pi 5, asked: which control, how long,
  HDMI too); 0.0.9's keep-alive on his receiver - no answer yet.
- The CJK font fallback (Noto CJK by TTF_GlyphIsProvided32) - found
  02:02, not built.
- A long document laid out whole (the Zero: 284 ms for 785 words
  streamed - fine so far; Children's Literature's 54,620-word document
  not tried there).

NEXT
1. Whatever the owner brings from the Zero (0.0.24's run, sound).
2. 0.0.26 PUBLIC - the third library (Epubunum's notes/Web-libraries.md:
   library.json, "downloadable" / "streamable", /slice by the Worker)
   - planned since 0.0.18 ("All three, in that order").
3. Then the Known list above (Private's NOT YETs, CJK, deflated audio
   off the window's thread).
- NOT: the Pi Zero W (no 32-bit build).

HOW IT WAS TESTED HERE (the cloud workspace; rebuild it as needed)
- fpc 3.2.2 from apt; SDL2 / SDL2_ttf / SDL2_image / libmpv2 / fonts /
  xvfb / xdotool / imagemagick / x11-apps from apt. Epubunum cloned
  beside, linked as external/Epubunum. Build: the fpc line in README.
- Screens: `xvfb-run -a -s "-screen 0 1280x800x24" build/fpcReader
  --ao null --screenshot F.ppm --after S book.epub`; key and tap scenarios
  with Xvfb :N + xdotool key / mousemove / click / mousedown / mouseup +
  `xwd -root | convert` (a script reading steps from stdin; HOME set to a
  fresh folder with an ini holding [view] keysshown=1). An upright
  480x800 Xvfb screen + --size 480x800 --rotate 90 is the HyperPixel's
  case; a physical point for logical (x, y) at 90 is (479 - y, x).
  xdotool's mousemove is a mouse moving: it wakes a dark screen before a
  click can (move first, wait, then click to try the touch case).
- Backlight: a folder with brightness and max_brightness (1 each),
  --backlight DIR, [screen] blankseconds=3 in the ini.
- ARM64: `debootstrap --arch=arm64 --variant=minbase --include=fpc,
  libsdl2-2.0-0,libsdl2-ttf-2.0-0,libsdl2-image-2.0-0,libmpv2,
  fonts-dejavu-core,fonts-dejavu-extra,xvfb,xauth trixie /srv/a64
  http://deb.debian.org/debian` (it ends "failure configuring" a -dev
  package - fpc and the libraries work); qemu-user-static; binfmt LOST
  BETWEEN COMMANDS: `mount -t binfmt_misc binfmt_misc
  /proc/sys/fs/binfmt_misc; cat /usr/lib/binfmt.d/qemu-aarch64.conf >
  /proc/sys/fs/binfmt_misc/register`; bind proc, sys, dev, dev/pts, and
  the host's /tmp/.X11-unix (the host's Xvfb and xdotool drive the
  chroot's program); chroot; mkdir build first (build.sh does). The link
  warns "crtbegin.o not found" (no gcc there) - harmless. ~10x slower:
  never for timings; wait 20 s for a window. mpv there is v0.40.0.
- Books: the IDPF samples (github.com/IDPF/epub3-samples: 30/moby-dick-mo,
  30/childrens-literature; pack: `zip -X0 x.epub mimetype` then the
  rest); EpubConsole --clip-timings and --overlay ... --audio A --audio B
  for a two-audio-file book (ffmpeg from `pip install imageio-ffmpeg` to
  cut the audio); a timings file of all 214,492 words for a word-level
  Moby-Dick (Python one-liner, 0.3 s a word); an <svg> cover copy.
- Finger events without a touch screen: SDL_MOUSE_TOUCH_EVENTS=1 in the
  environment makes SDL send a finger event for each click too (both
  arrive - a test of FingerAsMouse's reading only; the log's "touch: the
  first finger at ..." says where).
- No sound device: --ao alsa (this workspace has no ALSA card) - mpv's
  "Could not open/initialize audio device", as the Zero without a sound
  adapter.
- The grab: `pkill -USR1 -x fpcReader` - a PNG in build/logs/, upright.
- The link site: the stand-in (Test aids) on 127.0.0.1:48080; a real
  bookmanagerd from /tmp/bmdt with HOME=/tmp/bmdhome (`--server`; its
  json's siteKey / siteUrl / claimed set by hand; it writes its pairing
  code to /tmp/paircode - a TEST copy, never delivered). Books in
  /tmp/lib/Books (moby-dick-mo.epub: narrated, chapter 1 only).
- tests/run.sh NAME WxH args...: steps on stdin (xdotool commands,
  shot, sleep, sh, term); HOME=/tmp/fh-NAME, its ini from /tmp/ini-NAME
  copied in each run; shots /tmp/NAME-N.png, the log /tmp/NAME.log.
- Same-result checks for lib/: SaveIndex bytes against the old lib's,
  clock values old vs new; Delphi's view of a unit = its {$ifdef FPC}
  branches taken out, nesting followed (a small Python script), diffed.
