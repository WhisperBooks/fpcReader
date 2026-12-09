# fpcReader's UI against Epubunum's ui-design.md

The owner, 2026-12-09 01:18: "write a fpcReader version of ui-design.md"
- "This will make it easier to sync the two Readers". Epubunum's
`notes/ui-design.md` (its parts 1 - 4) is the readers' design; this note
takes it SECTION BY SECTION, under the same numbers, and says for each
how fpcReader stands. A change to either side: find the section here and
bring it into step in the same delivery.

Synced with: Epubunum at the submodule's commit of 2026-12-09
(`notes/ui-design-1.md` - `-4.md`), `reader-menu.json` MENU REVISION 30,
`reader-themes.json` THEME REVISION 4. The revisions are in
`src/uReaderTables.pas` and the log's line "menus and themes: ...".

Each rule here carries one of:

- **SAME** - as Epubunum's rule; BUILT with the fpcReader version.
- **DIFFERS** - fpcReader does otherwise, and why (an owner's word, or
  the machine).
- **NOT YET** - Epubunum's rule, not in fpcReader yet.
- **NOT HERE** - cannot apply (no such thing on a Pi).
- **OWN** - fpcReader's alone (no Epubunum section); with Epubunum's
  marks: DECIDED, BUILT, PROPOSED, OPEN.

"Seen" means the owner ran it; otherwise it has run only in the cloud
workspace (Xvfb, x86-64 and arm64 under qemu).

## ONE DEFINITION: the tables come from Epubunum

**SAME** (0.0.14): `tools/gen_tables.py` reads Epubunum's
`notes/reader-menu.json` and `notes/reader-themes.json` (from the
submodule, `external/Epubunum`) and writes `src/uReaderTables.pas` - the
rows, their words, their conditions, each menu's order, every submenu,
every theme's colours and marks. Nothing of them is typed into
fpcReader. When Epubunum's tables change (a new revision):

    cd /home/simon/src/fpcReader
    git submodule update --remote external/Epubunum
    python3 tools/gen_tables.py
    ./build.sh

then this note's "Synced with" and the sections the change touches.

## 1. The libraries - DOWNLOADED (0.0.18), PRIVATE (0.0.19) BUILT; Public NEXT

The owner 2026-12-09 01:48: "Libraries?" - all three, in Epubunum's
order: Downloaded (0.0.18), Private (fpcBookManager - which may run on
the same Pi: the owner 01:55), Public. Cached with Private.

- **Downloaded** - SAME: the books that are files here - the .epub
  files in `~/Documents/EpubUnum/Books` (the Delphi desktop reader's
  Books folder, made when missing; its folders four deep) and `[library]
  folders`; DIFFERS: also every book opened before (`[recent]`), wherever
  its file is (the command line's books - a reader without a library
  until 0.0.18).
- **The title** - SAME: "Library : Downloaded - N Books".
- **THE FIRST START** - DIFFERS until Public is built: Downloaded, saying
  why when empty (4).
- **Rule 3, one entry for one book** - NOT YET: a book is its FILE here
  (two copies of one book are two covers); its place is kept by the
  file's name, size and time.
- **Private** - SAME (0.0.19): every paired BookManager's books on one
  shelf ("Library : Private - N Books"), read through the link
  (Link-protocol 7: blocks of 512 KiB by signed /book, the last 32 kept;
  the narration by a signed /slice - nothing copied; deflated audio copied
  out once into the cache). OWN: a BookManager ON THIS MACHINE (the
  owner 2026-12-09 01:55) is looked for on 127.0.0.1 too, and a book of
  it whose file is here is read from the file (rules 2, 4).
- **Select library** - SAME rows' words: Downloaded ("The books on this
  device"), Private ("From your own server (if installed)"); Public NOT
  YET; Cached NOT YET.
- **Rule 5** (a library with nothing to show leaves the view as it was:
  the pairing panel) and **6c** (chosen again while shown: the panel) -
  SAME. **6a** (unavailable: faint, "Unavailable") - SAME, always shown
  (Show unavailable books NOT YET). **7** (one shelf) - SAME.
- **Rule 3 across libraries** (a Private book that is a Downloaded file
  here by its identity, labelled so) - NOT YET but for the same machine's
  files. **One cover per book across servers and editions** (6a) - SAME
  (0.0.21, the owner 09:05 on 0.0.20: "Oops - doubled books" - The Stars
  My Destination from the Pi and from the Mac): the same key as the
  Delphi reader's EditionKey (the title cut at ':', ' (' or ' [', no
  leading The / A / An, and the first author surname first; without
  either: the dc:identifier and title), the best copy shown (one that can
  be read now, then one on this machine, then the one read last), the
  count of covers. The book read last (3.3) is also the one whose file
  here was opened.

## 2. What a reader checks before it shows a book - NOT YET

lib/ reads the book (an index kept for the next opening); none of the
section's checks (a book's rights, its parts present) are made here yet.

## 3. The library screen - SAME (0.0.18), but for what is noted

- **3.1 a grid that scrolls up and down** - SAME (the arrows, the wheel,
  a drag; a flick goes on).
- **3.2 the columns** - SAME on a desktop: round(8 x (W / H) / (16 / 9)),
  no more than W / 230, at least 3 (5 in a 1280x800 window); the touch
  layout one per four of its words' sizes (5 on the HyperPixel); Columns
  (Auto, 3 - 12) in Settings > Look and Feel.
- **3.3 the current book double** - SAME, the book read last, top left
  (in every order); Current book larger (On / Off).
- **3.4 a cover 1 x 1.5**, the gaps about 16 (FUiPx x 0.8) - SAME; the
  picture fitted at the bottom of its space; a book with no cover: its
  title and author on a plain one (OWN look).
- **3.5 always one cover chosen** - SAME: back from a book, that book;
  the start, the book read last; the library drawn again (a new order,
  columns), the cover stays on its book. The frame: the theme's
  coverFrame. The grid scrolls just enough to keep it whole in view (a
  cover taller than the view: its top).
- **3.6 labels on a cover** - SAME in part (0.0.19): "Downloaded" (a
  Private book read from its file here), "Unavailable"; a tab at the
  cover's foot. "Cached" NOT YET.
- **A cover's click opens it** - SAME (3c's mouse rule; a finger: a tap).
- **Getting books** (6d's box) - SAME look: "Getting books from
  Downloaded - Book n of N - <file>" with a bar, after 300 ms; headers
  (lib/'s CreateHeader - not the timings) and thumbnails are kept in the
  cache, so a second showing is milliseconds.
- **The library's menu** (6, states 1 and 2) - SAME: Open book (a cover
  chosen), Settings (Look and Feel: Library order, Columns, Current book
  larger, Theme; Controls), About, Exit; titled with the chosen book.
  LEFT OUT (NOT YET): This book (none of its rows can be done for a
  Downloaded file), Select library (one library), Show unavailable
  books, Storage.
- **Back to the library** - SAME: B / Backspace on a page; a finger: the
  page menu's Library row (Epubunum's finger row).

## 3b / 3b2. The look; themes

- **SAME** (0.0.14): the nine themes of `reader-themes.json` (Light,
  Dark, Sepia, Black, High contrast, E-ink light, E-ink dark, Colour
  e-ink, Colour e-ink dark), their roles' colours and their marks: the
  word - fill, box (a frame in the text's colour), fill + box; the
  sentence - fill, underline (in the text's colour), none. Settings >
  Look and Feel > Theme steps them (Left / Right; chosen: the next).
- **SAME**: the first start's theme is DARK (the owner 2026-12-09 01:20:
  "default to dark theme"). 0.0.13's and earlier's numbered themes start
  on Dark too. Kept by name: `[view] theme=Dark`.
- **NOT YET**: System, User-Defined, Modify Theme Colours.
- **NOT HERE**: Screen preview (a debug aid of the Delphi reader).
- **OWN** (BUILT 0.0.14): two colours no role names - the foot's strip
  (the page 7 % of the way to the text) and the foot's words (60 %).
  PROPOSED: roles for them in Epubunum's table, if the Delphi reader has
  the same need.
- **OWN** (a note, 2026-12-09 01:21 - the owner: dark "will also help
  with battery on Zero 2W"): the HyperPixel 4 is an LCD - its backlight
  draws the same whatever the colours, so Dark saves little there (it
  would on an OLED). What saves the battery is the backlight put out
  (OWN, "The HyperPixel" below).

## 3a. Opening a book - DIFFERS (in part)

A first open shows a box (a title, the book, the step, a bar that creeps
within a step - as the Delphi reader's uProgressFrame; 0.0.5); its box
the menu's colour, its bar the accent (0.0.14). The book opens at its
kept place, the word lit; Space plays from it (0.0.8). The section's
other rules (the narration's start for a first opening, ...) are NOT YET
checked against fpcReader.

## 3c0. The page's foot - DIFFERS

Epubunum: the title and authors at the left, the percentage in the
middle, the time at the right on a TV. fpcReader: the title and the
chapter at the left; at the right play state, speed and the percentage;
with a keyboard "Space: play   H: keys" (0.0.8 - the owner: "no control
by keyboard I can see other than space"). The touch layout's foot is a
finger tall with the menu button (left) and play / pause (right). OPEN:
whether fpcReader's foot follows 3c0.

## 3c. The page with a pad or a remote; the keyboard - DIFFERS

THE OWNER CHOSE (2026-12-09, asked at 01:0x): fpcReader keeps its own
keys for now; the menus, the themes and the highlighting follow
Epubunum. So, against Epubunum's keyboard table:

| | Epubunum | fpcReader |
|---|---|---|
| Space / Enter | Enter = A: play / pause | Space play / pause; Enter plays from the top of the page |
| Left / Right | the sentence before / after | the clip before / after (twice Left: one more back) |
| Up / Down | the paragraph before / after | scroll |
| Esc | the menu (in a menu: back) | leaves full screen; in a menu: back (SAME) |
| Backspace | the library (in a menu: back) | in a menu: back (SAME) |
| Page Up / Down | the chapter before / after | a page; at a chapter's end the next |
| Home / End | the book's start / Contents | the chapter's top / bottom |
| letters | none ("no other bindings") | M the menu, C contents, T theme, G back to the reading, H help, F full screen, Q quit, - = speed, Ctrl - = text size, [ ] chapters |
| a click on a word | nothing (stray clicks) | plays from it (a finger too: the Zero's way in) |
| the mouse in a menu | left chooses, right is back | SAME (0.0.14) |
| the wheel while playing | nothing | scrolls (the reading followed again by G or the foot) |

NOT YET: a pad (none on the Pi so far).

## 3d. The control method - DIFFERS (in part)

The menu's foot names the keys with a keyboard ("Enter: choose   Left /
Right: change   Esc: back") and nothing with a finger - but the method is
the LAYOUT (a touch screen found, or `--touch`), not the last input.
Controls (Settings > Controls) is fpcReader's help list - the keys, or
what a finger does - with no picture (Epubunum's Controls page: a
picture above the rows); a finger's rows say "Tap a word: play from it"
(0.0.24 - the two spaces of the keys' rows read as a word missing on the
Zero). OWN: with no sound output (mpv: "Could not open/initialize audio
device"), the reading stops at its word, kept as the place, and "No sound
output: a USB sound adapter or Bluetooth" is shown for 6 s (0.0.24 - the
Zero 2 W said Playing with no sound).

## 3e. What a reader remembers between runs - DIFFERS (in part)

Kept in `~/.config/fpcreader/fpcreader.ini`:

| Epubunum | fpcReader | Default |
|---|---|---|
| `dark` / the theme | `[view] theme` (its name) | Dark |
| `textSize` | `[view] fontpx` | the screen's own (a touch screen: twice) |
| `speed` | `[play] speed` | 1.0 |
| `highlight`, `highlightTrailing`, `highlightWord` | `[view] highlight`, `highlightTrailing`, `highlightWord` (SAME names) | sentence; whole; the word on - SAME |
| each book's place (`recent`) | `[places]` the word, per book file | the top of its first page |
| NOT remembered: the book open | SAME (0.0.18): the start is the library, the book read last its double cover | - |
| `recent` | `[recent]` the file = when it was last opened | none |
| `librarySort`, `libraryColumns`, `libraryPlain` | `[library] order`, `columns`, `currentlarger` | Recent; Auto; On |
| - | OWN: `[play] keepalive`, `keepaliveseconds`; `[screen]` rotate, touchrotate, touch, blankseconds, blankplayingseconds, backlight | README |

## 4. An empty library says why - SAME in spirit (0.0.18)

"No books here yet." and where Downloaded looks, and how to add a folder.
NOT YET: Epubunum's own words and Public's offer (with Public).

## 5. Pairing with BookManager - IN PART (0.0.19, the link site 0.0.20)

- **Link 2 only** - SAME (Link-protocol 12, 12d): /info proves the
  pairing (the address connected to signed) before anything is sent;
  calls carry X-Link-Id / Session / Nonce / Proof, never the token; the
  player's /slice its own proof; a server of link 1: "needs updating",
  nothing sent. The proofs are fpcBookManager's common/ (the submodule):
  one definition with bookmanagerd's.
- **The 6-digit code** - DIFFERS from most readers: fpcReader has no
  server of its own, so it pairs as Link-protocol 6a's reader without a
  server (the Vega reader): it asks the server for a code, the admin
  program shows it (bookmanagerd prints none), it is typed here - a
  keypad on a touch screen. The token kept under the server's id
  (`[linktokens]`). Epubunum's way - the reader shows the code, typed
  into BookManager - needs a server of the reader's own: NOT YET.
- **The link site** (6b, code-only, tickets - 12c) - SAME (0.0.20, the
  owner 08:37: "The pairing should be via link.epubunum.com"): the
  site's code FIRST, the 6-digit code second (6b, DECIDED). The panel's
  first row "Join with link.epubunum.com" (while no account has the
  reader): registered once (`register.php`, app `fpcReader`, no label -
  never the machine's name), a code `ABCD-EFGH` shown large with the
  site's address, typed there by the owner signed in; `status.php` asked
  every `interval` seconds until claimed (or the code runs out). Joined:
  every BookManager heard whose /info says `"ticket":true` is paired by
  itself - `ticket.php` (ticket and secret), `POST /pair/ticket` with a
  nonce, the PROOF checked against `LinkTicketToken(secret, server,
  reader)` (a token in the answer is refused: a server of before);
  404 "takes no tickets", 403, 429 shown on the server's row with "or
  choose: its code"; a server tried at most once in 5 minutes. **Sign
  out of the link site** (Settings, `omit_off` - only while joined):
  `release.php`, and the pairings made by ticket forgotten (those by a
  code stay). NOT YET: the QR code of the site's url (6b "where
  possible"), the site's list of the account's other installs.
- **The panel**: "Get books from BookManager" - the link site's row
  first while not joined, then the servers heard, each with how it
  stands (this machine, paired [by your account] - N books, needs
  updating, not paired, pairing by your account...). Shown by its nick,
  else its name (section 2) - SAME.

## 6. The menus - SAME (0.0.14), but for what is noted

- **One definition** - SAME: `reader-menu.json` (revision 30) through
  `src/uReaderTables.pas`; nothing typed in.
- **States 1 - 3** - SAME (0.0.18): the library's menu (MENU_LIBRARY,
  generated) with a cover chosen (state 2) or none (state 1, an empty
  library); a book's (state 3).
- **Conditions, as fpcReader meets them**: finger - the touch layout
  (the HyperPixel); touch (a phone / TV build), tv, book, folders,
  library, debug - never; not_ios - always; page - always.
- **No faded rows** - SAME: a row fpcReader cannot do is left out, and a
  submenu with no rows. BUILT: Back to the book (finger), Contents,
  Reading > (Speed - a book with sound -, Text size), Highlighting >
  (Highlight, Highlight type, Highlight word), Settings > (Look and Feel
  > Theme; Controls), About, Exit. LEFT OUT (NOT YET): Reading mode,
  Library, Download book, Font, Modify Theme Colours, Play (a TV's).
- **The page's menu headed with the book's title**, cut at its subtitle
  when too long (": ", " - ", " (", " [") - SAME. A submenu headed with
  its row's words - SAME; its row shows ">".
- **Submenus are a stack** - SAME: Back (Esc, Backspace, a right click,
  a tap beside the box) shows the menu it came from, on its row; the
  page's menu closes. M closes everything (the Menu key's rule). A menu
  opened anew starts at its first row.
- **A row's page comes back to its caller** - SAME: Contents, Controls
  and About opened from the menu go back to it; a chapter chosen in
  Contents closes everything.
- **Value rows** - SAME: Left / Right step; chosen (Enter, a click): the
  next. OWN (BUILT 0.0.14): a tap on the value's left side steps it down
  (a finger has no Left), the value drawn "< 1.0x >".
- **A key pressed in a menu never reaches the page** - SAME.
- **The box's width** - OWN (the owner 2026-12-09 01:23: "60-80% width
  menus when required"; BUILT 0.0.14): every box - the menu, Contents,
  Controls, About - at least 60 % of the screen's width, wider as its
  content needs, at most 80 %. Epubunum: a box 60 % at least (1, 3a)
  and 80 % (the Controls page); PROPOSED for Epubunum: the same rule
  for its menus, so the readers match.
- **Rows a finger tall** in the touch layout (four fifths of the foot's
  height) - OWN.
- **The boxes' and the foot's size is the screen's** - OWN (BUILT 0.0.15;
  0.0.14 on the Pi 5 at text 56: the menu grew with the book's text and
  its hints were cut): the menus, Contents, Controls, About, the foot and
  the toasts take their size from the screen (its short side / 40), never
  from Text size. A touch screen - a small one in the hand - 3/40 of its
  short side, as its text starts: 36 px on the HyperPixel, a menu's words
  27 px (about 2.9 mm), the page's menu's seven rows filling its 480
  (0.0.17; 0.0.15 - 16's / 20 made them 2 mm - the owner 01:35: "This
  menu will not be legible on a 4 inch screen"). `[screen] uipx` sets it
  by hand. OPEN: the same in the Delphi reader?
- **About** - DIFFERS: a box (the version, the build, the tables'
  revisions, the licences); not Epubunum's rows (Build, Licences) nor
  its developer mode (seven presses).
- **0.0.10's grid menu is gone** (Back / Play / Next, speed, text,
  theme, chapters, Contents, Follow, Screen off, Quit - fpcReader's own
  before it followed Epubunum). What it had that the table has not:
  Screen off and the clips / chapters by finger. PROPOSED: a "Screen
  off" row in Epubunum's table (a finger's, or fpcReader's condition) -
  a reader on a battery wants it; until then the screen goes out by
  itself (below).

## 6b. Reading modes - NOT YET

Normal, Learning, Bedtime, Recall: the Reading mode row is left out.

## Highlighting - SAME (0.0.14), as Epubunum's rows say

Epubunum names it in its menu (Highlighting > Highlight - Word, Phrase
or Sentence; Highlight type - All or Trailing; Highlight word - On) and
3e (sentence; whole; the word on). In fpcReader:

- **Sentence** (the default): from the word after one that ends a
  sentence to the word that ends one - lib/'s `EpubEndsSentence` (. ! ?
  before closing quotes, not Mr. / Dr. / an initial); a paragraph's end
  ends one too (the layout's block); at most 600 words each way. The
  same on a book timed by the word (EpubBuilder's) and by the sentence.
- **Phrase**: the clip being read (the book's own SMIL par).
- **Word**: the word alone.
- **Trailing**: the band only up to the word read. **Highlight word Off**:
  the band without the word in its own colour.
- The kept place (paused, a book opened) is lit the same way.
- Drawn as the theme's marks (3b2). Sentence finding is OWN - Epubunum's
  notes do not say how; OPEN: whether the Delphi reader finds sentences
  the same way (to compare).

## The HyperPixel (the Zero 2 W) - OWN

The text starts at 3/40 of the short side: 36 px on the HyperPixel (235
ppi - 3.9 mm; 0.0.10 - 0.0.15: 24 px, 2.6 mm - the owner 01:33: "the
text font will have to be very large anyway"; BUILT 0.0.16).
BUILT 0.0.10 (not seen; the Zero arrives 2026-12-09): the screen turned
by the reader (`rotate`), the touch layout (a finger-tall foot with the
menu and play / pause, a tap on a word plays, drag and flick), the
backlight put out after `blankseconds` (120) idle while not playing and
never while playing (`blankplayingseconds=0`), the first tap only wakes
it, a headset's keys work in the dark. README "The Pi Zero 2 W".

## 7. Where each reader stands

fpcReader 0.0.21 (2026-12-09): the menus and the themes of revisions 30
and 4; Highlighting - SEEN on the Pi 5 (0.0.14, 01:29: the Reading
submenu, the sentence lit); the library with Downloaded (0.0.18) and
Private (0.0.19: pairing by a code typed here, link 2, streaming; 0.0.20:
by the link site's account first, Sign out - SEEN on the Pi 5 at 09:01
with link.epubunum.com and both BookManagers, 61 books; 0.0.21: one
cover per book).
OWED, in Epubunum's order: the library (1, 3, 4), the checks (2),
pairing (5), Reading modes (6b), System / User-Defined themes and Modify
Theme Colours (3b2), the foot (3c0, OPEN), the keyboard table (3c,
DIFFERS by the owner's choice), Font, About's rows.

## 8. Not decided (fpcReader's)

- Whether the keys and a click on a word follow Epubunum's 3c later.
- Whether the foot follows 3c0.
- Screen off as a menu row (Epubunum's table).
- The box widths' rule for Epubunum's readers too.

## 9. BookManager's own window - NOT HERE
