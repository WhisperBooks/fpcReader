{ fpcReader - an EpubUnum reader for the Raspberry Pi (step 1: a local
  book, read and played with the words lit).

  Free Pascal only (no Lazarus): SDL2 + SDL2_ttf (+ SDL2_image) draw,
  libmpv plays, Epubunum's lib/ reads the book. Every library is loaded at
  run time.

    fpcReader [options] [book.epub]       (no book: the last one read)

    -f, --fullscreen        full screen (F or F11 switches)
    --size WxH              the window's size (default 1280x800)
    --font-px N             text size in pixels (Ctrl +/- changes it)
    --ao NAME               mpv's audio output (null = no sound)
    --play                  start playing at once
    --threads N             threads for a book's first open (0 = one a
                            core, the default; 1 = one thread)
    --word N                start at word N of the book
    --rotate 0|90|180|270   the screen turned (KMS/DRM draws a panel as
                            it is: the HyperPixel 4 is 480x800 upright)
    --touch                 the touch layout (found by itself on a touch
                            screen)
    --backlight DIR         the backlight put out when idle (default: the
                            first in /sys/class/backlight)
    --screenshot FILE.ppm   a picture of the screen after --after seconds,
    --after SECONDS         then quit (a test aid)

  Keys: Space play / pause, Left / Right the clip before / after, Up /
  Down / PgUp / PgDn / wheel / drag scroll, [ ] chapter before / after,
  Home / End, Enter play from the top of the page, click a word to play
  from it, G back to the narration, - = speed, Ctrl - = text size,
  T theme, C contents, M the menu, H help, F full screen, Q quit.
  Touch: tap a word, drag / flick, the bar's buttons (the menu, play). }
program fpcReader;

{$mode delphi}{$H+}

uses
  cthreads,     // mpv calls back on its own threads: first, always
  SysUtils, Classes, Math, IniFiles,
  uLog, uSdl, uMpv, uPage, uBacklight, uReaderTables, uLibrary, uLink, uLinkCommon, DateUtils, BaseUnix,
  Epub.Zip,
  Epub.Layout, Epub.Book;

const
  VERSION = '0.0.25';

type
  TOverlay = (ovNone, ovContents, ovHelp, ovMenu, ovAbout, ovSelect, ovPair);
  TLibKind = (lkDownloaded, lkPrivate);

  { A menu open: the page's (mrNone) or a submenu (its row), the row
    chosen in it. Submenus are a stack (Epubunum's ui-design.md 6). }
  TMenuLevel = record
    Menu: TMenuRow;
    Sel: Integer;
  end;

  THighlight = (hlWord, hlPhrase, hlSentence);
  TLibOrder = (loRecent, loTitle, loAuthor, loYear, loGenre);

  { A book's opening, on a thread of its own: the window goes on drawing
    (the progress) while lib/ reads - a first open of a big book is many
    seconds (The Way of Kings, 2.5 GB, 383,450 clips: 14 s on the Pi 5).
    The window's thread touches nothing of the job's until it has finished;
    Stage, StageTicks, Clips and Title are read while it runs (Title under
    Lock). }
  TOpenJob = class(TThread)
  public
    FileName, IdxFile: string;
    Book: TEpubBook;
    Error: string;
    Stage: LongInt;           // 1 the book, 2 its text, 3 the index, 4 the clips, 5 done
    StageTicks: QWord;
    Clips: LongInt;           // known after stage 1 (how long stage 2 may be)
    Indexed: Boolean;         // an index was there (stage 1 is the whole open)
    Lock: TRTLCriticalSection;
    Title: string;
    TRead, TText, TIndex, TMap: QWord;
    WordClip, ClipFirst, ClipLast: array of Integer;
    LastClipOfAudio: TStringList;
    MapCached: Boolean;       // the clip map read from the cache
    constructor Create(const AFileName, AIdxFile: string);
    function ReadClipMap(const AFile: string; AClips, AWords: Integer): Boolean;
    procedure WriteClipMap(const AFile: string; AWords: Integer);
    destructor Destroy; override;
    procedure Execute; override;
    procedure SetStage(AStage: Integer);
    function GetTitle: string;
  end;

  TMenuRowArray = array of TMenuRow;

  TReader = class
  private
    FWindow: PSDL_Window;
    FRenderer: PSDL_Renderer;
    FFonts: TFonts;
    FPage: TPageView;
    FPlayer: TMpvPlayer;
    FBook: TEpubBook;
    FBookFile, FBookKey: string;
    FLayout: TEpubDocLayout;
    FDoc: Integer;
    FWordClip: array of Integer;          // book word -> clip, -1
    FClipFirst, FClipLast: array of Integer;
    FLastClipOfAudio: TStringList;        // audio path -> its last clip
    FTocWords: array of Integer;          // contents entry -> its first book word, -1
    FThemeIdx: Integer;
    FFontPx: Integer;
    FUiPx: Integer;                       // the screens' size (the foot, the menus, the boxes): the
                                          // screen's, never the book's text size
    FUiPxSetting: Integer;                // [screen] uipx: that size by hand (0 = the screen's)
    FSpeed: Double;
    FOutW, FOutH, FFooterH: Integer;     // what is drawn (turned: the screen's sides swapped)
    FPhysW, FPhysH: Integer;              // the screen as SDL gives it
    FWinW, FWinH: Integer;                // the window in SDL's units (events)
    FRotate, FTouchRotate: Integer;       // degrees clockwise: the drawing, the touches
    FCanvas: PSDL_Texture;                // drawn into when turned, then copied turned
    FTouch: Boolean;                      // the touch layout: big buttons, the menu
    FTouchSetting: string;                // ini [screen] touch: auto, 1, 0
    FTouchPx: Integer;                    // a finger's target
    FMenuStack: array of TMenuLevel;      // the menus open, the page's first
    FMenuRows: array of TMenuRow;         // the top one's rows, as last drawn
    FMenuRects: array of TSDL_Rect;       // ... and where
    FMenuBox, FTocPanel, FAboutBox: TSDL_Rect;
    FReturnToMenu: Boolean;               // a row's page (Contents, Controls, About): Back is the menu
    FHighlight: THighlight;               // Highlighting: Word, Phrase, Sentence
    FHighTrailing, FHighWord: Boolean;    // ... Trailing (up to the word), the word in its own colour
    FSentDoc, FSentFirst, FSentLast: Integer;   // the sentence last found (book words)
    // the library (Epubunum's ui-design 1 and 3): Downloaded so far
    FInLibrary: Boolean;                  // the library shown (no book open)
    FLib: TLibBookArray;                  // its books, in their order
    FLibSel: Integer;                     // the cover chosen (always one when there are books)
    FLibWant: string;                     // the file to choose when the books come in
    FLibScroll, FLibTarget: Double;       // the grid's scroll, and where it is going
    FLibRects: array of TSDL_Rect;        // each cover's place in the grid (the grid's own y)
    FLibContentH, FLibBarH, FLibGap: Integer;
    FLibOrder: TLibOrder;
    FLibColumns: Integer;                 // 0 = Auto (the screen's rule), else 3 - 12
    FLibBig: Boolean;                     // Current book larger
    FLibFolders: TStringList;             // the Books folders
    FLibScan: TLibraryScan;               // reading the books
    FLibScanTicks: QWord;
    FLibCurrent: string;                  // the book read last (its file): the double cover
    FLibKind: TLibKind;                   // the library shown (Select library)
    FLibRescan: Boolean;                  // the link changed while a scan ran: again after it
    // the link (Private): this reader's id and name, the pairing panel
    FReaderId, FReaderName: string;
    FSelSel: Integer;                     // Select library's row chosen
    FSelRects, FPairRects, FKeyRects: array of TSDL_Rect;
    FSelBox, FPairBox: TSDL_Rect;
    FPairList: TLinkServerInfoArray;      // the BookManagers shown in the panel
    FPairSel: Integer;
    FPairId, FPairShown: string;          // asked for a code ('' = the list)
    FPairCode, FPairMsg: string;
    FLinkHead: TLinkBookStream;           // a streamed book's audio headers are read through it
    // the link site (link.epubunum.com - Link-protocol 6b): the key (a
    // secret), whether an account has this reader, joining now
    FSiteKey: string;
    FSiteClaimed: Boolean;
    FJoin: TSiteJoin;
    FPairJoin: Boolean;                   // the panel shows the site's code
    FTocRowY0, FTocRowH, FTocRows, FTocDragAcc: Integer;
    FTocWidest, FTocWidestPx: Integer;    // the contents' widest entry, at that text size
    FBacklight: TBacklight;
    FBacklightDir: string;
    FBlankSecs, FBlankPlayingSecs: Integer;
    FDark: Boolean;                       // the screen put out (black, the backlight off)
    FLastInput: UInt32;
    FSwallow: Boolean;                    // the press that woke the screen is not a tap
    FVel: Double;                         // a drag's speed (px / ms): a flick goes on
    FLastMoveTicks: UInt32;
    FFollowing: Boolean;
    FReadingWord: Integer;                // book word being read, -1
    FPlaceWord: Integer;                  // the place kept (opened at; Space resumes there), -1
    FKeepAlive: Boolean;                  // silence to the output while paused (Bluetooth)
    FKeepAliveSecs: Integer;              // ... for so long; then the sound is closed
    FLastHighlightKey: Int64;
    FDirty, FQuit: Boolean;
    FRedraw: Boolean;                     // set while drawing: draw again soon
    FToast: string;
    FToastUntil: UInt32;
    FOverlay: TOverlay;
    FTocSel, FTocTop: Integer;
    FMouseDown, FDragging: Boolean;
    // the finger followed (FingerAsMouse): one at a time, the first down
    FFingerOn, FFingerSeen: Boolean;
    FFingerId: Int64;
    FDownX, FDownY, FLastY: Integer;
    FSettings: TIniFile;
    FCacheDir: string;
    FAudioOut: string;
    FShotFile: string;
    FShotAfter: Double;
    FStartTicks: UInt32;
    FHasSound: Boolean;
    FOpening: TOpenJob;       // while a book opens
    FOpenShown: Double;       // the bar's count so far (never backwards)
    procedure DrawOpening;
    procedure BeginFrame;
    procedure EndFrame(AShot: Boolean);
    function FingerAsMouse(var Ev: TSDL_Event): Boolean;
    procedure MapPoint(AX, AY: Integer; ATouch: Boolean; out LX, LY: Integer);
    procedure Tap(X, Y: Integer);
    procedure FooterTap(X: Integer);
    procedure StepClip(ANext: Boolean; AMedia: Boolean = False);
    procedure ChangeFont(ADelta: Integer);
    procedure NextTheme;
    procedure ChapterBy(ADir: Integer);
    procedure OpenContents;
    procedure BackToReading;
    function CondOk(AWhen: TMenuConds): Boolean;
    function RowCanDo(ARow: TMenuRow): Boolean;
    function MenuRowsOf(AMenu: TMenuRow): TMenuRowArray;
    function RowValue(ARow: TMenuRow): string;
    procedure RowStep(ARow: TMenuRow; ADir: Integer);
    procedure RowChoose(ARow: TMenuRow);
    procedure OpenMenu;
    procedure MenuBack;
    procedure CloseMenus;
    procedure CloseOverlay;
    procedure MenuKey(ASym: Integer);
    procedure DrawMenu;
    procedure DrawAbout;
    procedure SetThemeIdx(AIdx: Integer);
    procedure SentenceOf(AWord: Integer; out AFirst, ALast: Integer);
    procedure HighlightAt(AWord, AClip: Integer);
    procedure Relight;
    function EnterBook(const AFile: string; AStartWord: Integer; APlay: Boolean): Boolean;
    procedure CloseBook;
    procedure ShowLibrary;
    procedure StartScan;
    procedure PollScan;
    procedure SortLibrary;
    procedure LayoutLibrary;
    function LibAnimate: Boolean;
    procedure LibScrollToSel(ASmooth: Boolean);
    procedure LibCoverTex(I: Integer);
    procedure FreeLibTextures(AAll: Boolean);
    procedure DrawLibrary;
    procedure LibBadge(const R: TSDL_Rect; const AText: string);
    procedure LibraryKey(ASym: Integer);
    procedure LibraryTap(X, Y: Integer);
    procedure OpenFromLibrary;
    function LibName: string;
    procedure SetLibKind(AKind: TLibKind);
    procedure DrawSelect;
    procedure SelectKey(ASym: Integer);
    procedure SelectChoose(AIdx: Integer);
    procedure OpenPairPanel;
    procedure DrawPair;
    procedure PairKey(ASym: Integer);
    procedure PairTap(X, Y: Integer);
    procedure PairChoose(AIdx: Integer);
    procedure PairDigit(ADigit: Integer);
    procedure PairConfirm;
    procedure StartJoin;
    procedure PollJoin;
    procedure SignOutSite;
    function JoinRow: Boolean;
    function RemoteAudio(AEntryOffset, AEntrySize: Int64; const AAudioPath: string; out AUrl: string): Boolean;
    procedure DrawIcon(AKind: Integer; X, Y, ASize: Integer; AColor: Cardinal);
    function Playing: Boolean;
    procedure GoDark(const AWhy: string);
    procedure Wake;
    procedure CheckIdle;
    function ImageBytes(const APath: string): TBytes;
    procedure OpenBook(const AFileName: string);
    procedure ShowDocument(ADoc, AWord: Integer; AAtBottom: Boolean = False);
    procedure ShowWord(AWord: Integer);
    function ClipFromWord(AWord: Integer): Integer;
    procedure PlayClip(AClip: Integer; APlay: Boolean; AWord: Integer = -1);
    procedure PlayFromWord(AWord: Integer);
    procedure QueueNext;
    procedure TogglePlay;
    function CurrentClip: Integer;
    procedure UpdateReading;
    procedure Follow(ASmooth: Boolean);
    procedure Toast(const AText: string; AMs: Integer = 1800);
    procedure SetSpeed(AValue: Double);
    procedure Resized;
    procedure KeyDown(const AKey: TSDL_KeyboardEvent);
    procedure ContentsKey(ASym: Integer);
    procedure PageDown(ADir: Integer);
    procedure DrawText(const S: string; X, Y, APx, AKind: Integer; AColor: Cardinal; AMaxW: Integer = 0;
      ARight: Boolean = False);
    function IsLibCurrent(const B: TLibBook): Boolean;
    procedure DropEditions;
    function DrawWrapped(const S: string; X, Y, APx, AKind: Integer; AColor: Cardinal; AWidth, AMaxLines,
      ALineH: Integer): Integer;
    function UiWidth(const S: string; APx, AKind: Integer): Integer;
    function BoxWidth(AContent: Integer): Integer;
    procedure DrawFooter;
    procedure DrawContents;
    procedure DrawHelp;
    procedure Render;
    procedure SaveShot(const AFile: string);
    procedure EndFrameNoPresent;
    procedure GrabScreen;
    procedure SavePlace;
    function TocTitle: string;
    function CurrentWord: Integer;
    function PlaceVisible: Boolean;
    procedure ShowPlace;
    function FirstTextDocument: Integer;
    function TocIndexAt(AWord: Integer): Integer;
    procedure JumpToWord(AWord: Integer);
  public
    constructor Create;
    destructor Destroy; override;
    procedure Run;
  end;

{ ---- helpers ---- }

function HomeDir: string;
begin
  Result := GetEnvironmentVariable('HOME');
  if Result = '' then
    Result := '/tmp';
end;

function XdgDir(const AVar, ADefault: string): string;
begin
  Result := GetEnvironmentVariable(AVar);
  if Result = '' then
    Result := IncludeTrailingPathDelimiter(HomeDir) + ADefault;
  Result := IncludeTrailingPathDelimiter(Result) + 'fpcreader';
end;

function CommandLineText: string;
var
  I: Integer;
begin
  Result := '';
  for I := 1 to ParamCount do
    Result := Result + ' ' + ParamStr(I);
end;

function BookFileSize(const AFile: string): Int64;
var
  SR: TSearchRec;
begin
  Result := 0;
  if FindFirst(AFile, faAnyFile, SR) = 0 then
  begin
    Result := SR.Size;
    FindClose(SR);
  end;
end;

function NormRotate(ADeg: Integer): Integer;
begin
  // 0, 90, 180 or 270 (anything else: 0)
  Result := ((ADeg mod 360) + 360) mod 360;
  if Result mod 90 <> 0 then
    Result := 0;
end;

function DotFloat(const S: string; ADefault: Double): Double;
var
  FS: TFormatSettings;
begin
  FS := DefaultFormatSettings;
  FS.DecimalSeparator := '.';
  Result := StrToFloatDef(S, ADefault, FS);
end;

function FloatDot(AValue: Double; const AFmt: string): string;
var
  FS: TFormatSettings;
begin
  FS := DefaultFormatSettings;
  FS.DecimalSeparator := '.';
  Result := FormatFloat(AFmt, AValue, FS);
end;

{ ---- TOpenJob ---- }

constructor TOpenJob.Create(const AFileName, AIdxFile: string);
begin
  FileName := AFileName;
  IdxFile := AIdxFile;
  InitCriticalSection(Lock);
  LastClipOfAudio := TStringList.Create;
  Stage := 0;
  inherited Create(False);   // runs at once
end;

destructor TOpenJob.Destroy;
begin
  LastClipOfAudio.Free;   // the book is handed over, not freed here
  DoneCriticalSection(Lock);
  inherited;
end;

procedure TOpenJob.SetStage(AStage: Integer);
begin
  StageTicks := GetTickCount64;
  InterlockedExchange(Stage, AStage);
end;

function TOpenJob.GetTitle: string;
begin
  EnterCriticalSection(Lock);
  try
    Result := Title;
    UniqueString(Result);
  finally
    LeaveCriticalSection(Lock);
  end;
end;

const
  CLIPMAP_MAGIC: array[0..3] of AnsiChar = 'FRCM';
  CLIPMAP_VERSION = 1;

function TOpenJob.ReadClipMap(const AFile: string; AClips, AWords: Integer): Boolean;
var
  F: TFileStream;
  Magic: array[0..3] of AnsiChar;
  V, NC, NW: Int32;
begin
  // this machine's own cache: the counts must fit the book read, else made again
  Result := False;
  if not FileExists(AFile) then
    Exit;
  try
    F := TFileStream.Create(AFile, fmOpenRead or fmShareDenyNone);
    try
      Magic := '';
      V := 0;
      NC := 0;
      NW := 0;
      F.ReadBuffer(Magic, SizeOf(Magic));
      F.ReadBuffer(V, SizeOf(V));
      F.ReadBuffer(NC, SizeOf(NC));
      F.ReadBuffer(NW, SizeOf(NW));
      if (Magic <> CLIPMAP_MAGIC) or (V <> CLIPMAP_VERSION) or (NC <> AClips) or (NW <> AWords)
        or (F.Size <> 16 + 8 * Int64(AClips)) then
        Exit;
      if AClips > 0 then
      begin
        F.ReadBuffer(ClipFirst[0], 4 * AClips);
        F.ReadBuffer(ClipLast[0], 4 * AClips);
      end;
      Result := True;
    finally
      F.Free;
    end;
  except
    Result := False;
  end;
end;

procedure TOpenJob.WriteClipMap(const AFile: string; AWords: Integer);
var
  F: TFileStream;
  V, NC, NW: Int32;
begin
  try
    F := TFileStream.Create(AFile + '.part', fmCreate);
    try
      V := CLIPMAP_VERSION;
      NC := Length(ClipFirst);
      NW := AWords;
      F.WriteBuffer(CLIPMAP_MAGIC, SizeOf(CLIPMAP_MAGIC));
      F.WriteBuffer(V, SizeOf(V));
      F.WriteBuffer(NC, SizeOf(NC));
      F.WriteBuffer(NW, SizeOf(NW));
      if NC > 0 then
      begin
        F.WriteBuffer(ClipFirst[0], 4 * NC);
        F.WriteBuffer(ClipLast[0], 4 * NC);
      end;
    finally
      F.Free;
    end;
    DeleteFile(AFile);
    RenameFile(AFile + '.part', AFile);
  except
    // a cache: not kept this time
  end;
end;

procedure TOpenJob.Execute;
var
  T: QWord;
  S: TStream;
  I, C, F, L: Integer;
  ClipArr: TEpubClipArray;
  MapFile: string;
begin
  try
    // 1. the book: package, contents, the timings (every SMIL)
    SetStage(1);
    T := GetTickCount64;
    Indexed := FileExists(IdxFile);
    if Indexed then
    begin
      S := TMemoryStream.Create;
      try
        TMemoryStream(S).LoadFromFile(IdxFile);
        Book := TEpubBook.CreateIndexed(FileName, S);
      finally
        S.Free;
      end;
    end
    else
      Book := TEpubBook.Create(FileName);
    TRead := GetTickCount64 - T;
    EnterCriticalSection(Lock);
    Title := Book.Title;
    UniqueString(Title);
    LeaveCriticalSection(Lock);
    InterlockedExchange(Clips, Length(Book.Clips));
    if not Book.FromIndex then
    begin
      // 2. every document's text, then 3. the index, for next time
      SetStage(2);
      T := GetTickCount64;
      Book.LoadText;
      TText := GetTickCount64 - T;
      SetStage(3);
      T := GetTickCount64;
      S := TFileStream.Create(IdxFile + '.part', fmCreate);
      try
        Book.SaveIndex(S);
      finally
        S.Free;
      end;
      DeleteFile(IdxFile);
      RenameFile(IdxFile + '.part', IdxFile);   // whole, or not there
      TIndex := GetTickCount64 - T;
    end;
    // 4. which clip reads each word: kept beside the index (ClipWords
    // for every clip was half a second of every open of The Way of Kings)
    SetStage(4);
    T := GetTickCount64;
    ClipArr := Book.Clips;
    SetLength(ClipFirst, Length(ClipArr));
    SetLength(ClipLast, Length(ClipArr));
    MapFile := ChangeFileExt(IdxFile, '.clipmap');
    MapCached := Book.FromIndex and ReadClipMap(MapFile, Length(ClipArr), Book.WordCount);
    if not MapCached then
    begin
      for C := 0 to High(ClipArr) do
        if not Book.ClipWords(C, ClipFirst[C], ClipLast[C]) then
        begin
          ClipFirst[C] := -1;
          ClipLast[C] := -1;
        end;
      WriteClipMap(MapFile, Book.WordCount);
    end;
    SetLength(WordClip, Book.WordCount);
    for I := 0 to High(WordClip) do
      WordClip[I] := -1;
    for C := 0 to High(ClipArr) do
    begin
      F := ClipFirst[C];
      L := ClipLast[C];
      if (F >= 0) and (L < Length(WordClip)) then
        for I := F to L do
          if WordClip[I] < 0 then
            WordClip[I] := C;
      // the last clip of each audio file: where the file changes
      if (C = High(ClipArr)) or (ClipArr[C + 1].AudioPath <> ClipArr[C].AudioPath) then
        LastClipOfAudio.Values[ClipArr[C].AudioPath] := IntToStr(C);
    end;
    TMap := GetTickCount64 - T;
  except
    on E: Exception do
      Error := E.Message;
  end;
  SetStage(5);
end;

{ ---- TReader ---- }

constructor TReader.Create;
var
  S: string;
begin
  inherited;
  FDoc := -1;
  FReadingWord := -1;
  FPlaceWord := -1;
  FFollowing := True;
  FLastClipOfAudio := TStringList.Create;
  FCacheDir := XdgDir('XDG_CACHE_HOME', '.cache');
  ForceDirectories(XdgDir('XDG_CONFIG_HOME', '.config'));
  FSettings := TIniFile.Create(IncludeTrailingPathDelimiter(XdgDir('XDG_CONFIG_HOME', '.config')) + 'fpcreader.ini');
  // the theme by its name (Epubunum's themes). Dark by default (the
  // owner 2026-12-09 01:20: "default to dark theme"; ui-design.md 3b2:
  // the first start's theme) - also for 0.0.13's and before's numbers
  S := FSettings.ReadString('view', 'theme', '');
  FThemeIdx := ThemeByName(S);
  if FThemeIdx < 0 then
    FThemeIdx := Max(0, ThemeByName('Dark'));
  FSettings.WriteString('view', 'theme', GetTheme(FThemeIdx).Name);
  // Highlighting (ui-design.md 3e: highlight, highlightTrailing,
  // highlightWord - sentence, whole, the word on)
  S := LowerCase(FSettings.ReadString('view', 'highlight', 'sentence'));
  if S = 'word' then
    FHighlight := hlWord
  else if S = 'phrase' then
    FHighlight := hlPhrase
  else
    FHighlight := hlSentence;
  FHighTrailing := FSettings.ReadBool('view', 'highlightTrailing', False);
  FHighWord := FSettings.ReadBool('view', 'highlightWord', True);
  FSentDoc := -1;
  // the library: its Books folders (the Delphi desktop reader's, and any
  // named in the ini, ';' between them), its order and its look
  FLibFolders := TStringList.Create;
  FLibFolders.StrictDelimiter := True;
  FLibFolders.Delimiter := ';';
  FLibFolders.DelimitedText := FSettings.ReadString('library', 'folders', DefaultBooksFolder);
  if FLibFolders.Count = 0 then
    FLibFolders.Add(DefaultBooksFolder);
  FSettings.WriteString('library', 'folders', FLibFolders.DelimitedText);
  S := LowerCase(FSettings.ReadString('library', 'order', 'recent'));
  FLibOrder := loRecent;
  if S = 'title' then
    FLibOrder := loTitle
  else if S = 'author' then
    FLibOrder := loAuthor
  else if S = 'year' then
    FLibOrder := loYear
  else if S = 'genre' then
    FLibOrder := loGenre;
  FLibColumns := FSettings.ReadInteger('library', 'columns', 0);
  if (FLibColumns <> 0) and ((FLibColumns < 3) or (FLibColumns > 12)) then
    FLibColumns := 0;
  FLibBig := FSettings.ReadBool('library', 'currentlarger', True);
  FLibSel := 0;
  if LowerCase(FSettings.ReadString('library', 'shown', 'downloaded')) = 'private' then
    FLibKind := lkPrivate
  else
    FLibKind := lkDownloaded;
  // this reader on the link: its id (made once, kept - Link-protocol 2)
  // and its name (the machine's)
  FReaderId := CleanId(FSettings.ReadString('link', 'id', ''));
  if not LinkIsId(FReaderId) then
    FReaderId := NewLinkId;
  FSettings.WriteString('link', 'id', FReaderId);
  FSiteKey := FSettings.ReadString('site', 'key', '');
  // another link site: for testing only (not written back)
  LinkSiteUrl := Trim(FSettings.ReadString('site', 'url', ''));
  if LinkSiteUrl <> '' then
    Log('link site: %s - FOR TESTING ([site] url in the ini)', [LinkSiteUrl]);
  FSiteClaimed := FSettings.ReadBool('site', 'claimed', False) and (FSiteKey <> '');
  FReaderName := MachineName;
  if FReaderName = '' then
    FReaderName := 'fpcReader'
  else
    FReaderName := 'fpcReader on ' + FReaderName;
  FFontPx := FSettings.ReadInteger('view', 'fontpx', 0);
  // the text flows to the width (no setting): 0.0.11's line width gone
  FSettings.DeleteKey('view', 'columnem');
  FSpeed := EnsureRange(DotFloat(FSettings.ReadString('play', 'speed', '1'), 1), 0.5, 3);
  // written back so they can be found and changed in the ini
  FKeepAlive := FSettings.ReadBool('play', 'keepalive', True);
  FKeepAliveSecs := Max(0, FSettings.ReadInteger('play', 'keepaliveseconds', 300));
  FSettings.WriteBool('play', 'keepalive', FKeepAlive);
  FSettings.WriteInteger('play', 'keepaliveseconds', FKeepAliveSecs);
  // the screen (the HyperPixel): turned, touch, put out when idle
  FRotate := NormRotate(FSettings.ReadInteger('screen', 'rotate', 0));
  FTouchSetting := FSettings.ReadString('screen', 'touch', 'auto');
  FBlankSecs := Max(0, FSettings.ReadInteger('screen', 'blankseconds', 120));
  FBlankPlayingSecs := Max(0, FSettings.ReadInteger('screen', 'blankplayingseconds', 0));
  FBacklightDir := FSettings.ReadString('screen', 'backlight', 'auto');
  FUiPxSetting := Max(0, FSettings.ReadInteger('screen', 'uipx', 0));
  FSettings.WriteInteger('screen', 'rotate', FRotate);
  FSettings.WriteString('screen', 'touchrotate', FSettings.ReadString('screen', 'touchrotate', 'same'));
  FSettings.WriteString('screen', 'touch', FTouchSetting);
  FSettings.WriteInteger('screen', 'blankseconds', FBlankSecs);
  FSettings.WriteInteger('screen', 'blankplayingseconds', FBlankPlayingSecs);
  FSettings.WriteString('screen', 'backlight', FBacklightDir);
  FSettings.WriteInteger('screen', 'uipx', FUiPxSetting);
end;

destructor TReader.Destroy;
begin
  SavePlace;
  FreeAndNil(FPlayer);   // its streams read the book's file: first
  FreeAndNil(FPage);
  FreeAndNil(FLayout);
  FreeAndNil(FBook);
  FreeAndNil(FLinkHead);
  if FJoin <> nil then
  begin
    FJoin.Terminate;
    FJoin.WaitFor;
    FreeAndNil(FJoin);
  end;
  FreeAndNil(GLink);   // after the book: its stream calls the link's servers
  FreeAndNil(FFonts);
  FLastClipOfAudio.Free;
  FSettings.Free;
  FreeAndNil(FBacklight);   // on again, if it was put out
  if FLibScan <> nil then
  begin
    FLibScan.WaitFor;
    FreeAndNil(FLibScan);
  end;
  FreeLibTextures(True);
  FLibFolders.Free;
  if FCanvas <> nil then
    SDL_DestroyTexture(FCanvas);
  if FRenderer <> nil then
    SDL_DestroyRenderer(FRenderer);
  if FWindow <> nil then
    SDL_DestroyWindow(FWindow);
  inherited;
end;

var
  { kill -USR1: a grab of the screen asked for (GrabScreen, in the loop). }
  GGrab: LongInt = 0;

procedure GrabSignal(Sig: cint); cdecl;
begin
  // a signal handler: only the flag (the loop does the work)
  if Sig = SIGUSR1 then
    GGrab := 1;
end;

function TReader.ImageBytes(const APath: string): TBytes;
begin
  Result := FBook.ReadResource(APath);
end;

procedure TReader.OpenBook(const AFileName: string);
var
  Arg, Path: string;
  T0: QWord;
  IdxFile: string;
  I, C, F, L: Integer;
  Clips: TEpubClipArray;
  Ev: TSDL_Event;
  LastDraw: QWord;
  Job: TOpenJob;
begin
  T0 := GetTickCount64;
  if Copy(AFileName, 1, Length(LINK_BOOK_SCHEME)) = LINK_BOOK_SCHEME then
    FBookFile := AFileName   // a Private book: streamed (Link-protocol 7)
  else
    FBookFile := ExpandFileName(AFileName);
  if Copy(FBookFile, 1, Length(LINK_BOOK_SCHEME)) = LINK_BOOK_SCHEME then
    Log('opening %s (%d KB, streamed)', [FBookFile, LinkBookSize(FBookFile) div 1024])
  else
    Log('opening %s (%d KB)', [FBookFile, BookFileSize(FBookFile) div 1024]);
  // one cache per book as it is (name, size, time): the index (words,
  // clips) and the laid-out chapters
  if Copy(FBookFile, 1, Length(LINK_BOOK_SCHEME)) = LINK_BOOK_SCHEME then
  begin
    SplitLinkBookName(FBookFile, Arg, Path);
    FBookKey := RemoteKeyOf(FBookFile, Path, LinkBookSize(FBookFile));
  end
  else
    FBookKey := BookKeyOf(FBookFile);
  ForceDirectories(FCacheDir);
  IdxFile := IncludeTrailingPathDelimiter(FCacheDir) + FBookKey + '.idx';
  // read on a thread; the window shows how far it is (after a moment -
  // an indexed open is over before the progress would be seen)
  Job := TOpenJob.Create(FBookFile, IdxFile);
  FOpening := Job;
  FOpenShown := 0;
  LastDraw := 0;
  Ev := Default(TSDL_Event);
  while Job.Stage < 5 do
  begin
    if SDL_WaitEventTimeout(Ev, 30) <> 0 then
      repeat
        case Ev.type_ of
          SDL_QUITEV:
            FQuit := True;
          SDL_KEYDOWN:
            if Ev.key.keysym.sym = SDLK_q then
              FQuit := True;
          SDL_WINDOWEVENT:
            if Ev.window.event in [SDL_WINDOWEVENT_SIZE_CHANGED, SDL_WINDOWEVENT_RESIZED] then
              Resized;
        end;
      until SDL_PollEvent(Ev) = 0;
    if FQuit then
    begin
      // lib/ cannot be stopped inside a step: the program ends around it
      Log('quit while opening (stage %d) - the index is made next time', [Job.Stage]);
      LogClose;
      Halt(0);
    end;
    if (GetTickCount64 - T0 > 300) and (GetTickCount64 - LastDraw >= 30) then
    begin
      BeginFrame;
      DrawOpening;
      EndFrame(False);
      LastDraw := GetTickCount64;
    end;
  end;
  Job.WaitFor;
  FOpening := nil;
  if Job.Error <> '' then
  begin
    IdxFile := Job.Error;
    FreeAndNil(Job.Book);
    Job.Free;
    raise Exception.Create(IdxFile);
  end;
  FBook := Job.Book;
  FWordClip := Job.WordClip;
  FClipFirst := Job.ClipFirst;
  FClipLast := Job.ClipLast;
  FLastClipOfAudio.Assign(Job.LastClipOfAudio);
  if Job.Indexed and FBook.FromIndex then
    Log('times: book %d ms (from the index), clip map %d ms%s', [Job.TRead, Job.TMap,
      BoolToStr(Job.MapCached, ' (from the cache)', '')])
  else
    Log('times: book %d ms, text %d ms, index %d ms, clip map %d ms', [Job.TRead, Job.TText, Job.TIndex, Job.TMap]);
  Job.Free;
  FBook.LayoutCache := IncludeTrailingPathDelimiter(FCacheDir) + FBookKey;
  Clips := FBook.Clips;
  // where each contents entry starts: its anchor's first word (an empty
  // anchor: the next id that holds words), else its document's first
  SetLength(FTocWords, Length(FBook.Toc));
  for I := 0 to High(FBook.Toc) do
  begin
    FTocWords[I] := -1;
    C := FBook.Toc[I].Document;
    if (C < 0) or (C > High(FBook.Documents)) then
      Continue;
    FTocWords[I] := FBook.Documents[C].FirstWord;
    if FBook.Toc[I].Fragment <> '' then
      for F := 0 to High(FBook.Documents[C].Ids) do
        if FBook.Documents[C].Ids[F].Id = FBook.Toc[I].Fragment then
        begin
          for L := F to High(FBook.Documents[C].Ids) do
            if FBook.Documents[C].Ids[L].FirstWord >= 0 then
            begin
              FTocWords[I] := FBook.Documents[C].Ids[L].FirstWord;
              Break;
            end;
          Break;
        end;
  end;
  FHasSound := (Length(Clips) > 0) and (FPlayer <> nil);
  if FPlayer <> nil then
  begin
    FPlayer.SetBook(FBookFile, FBookKey);
    // a streamed book's audio: the server's /slice (Link-protocol 7)
    FreeAndNil(FLinkHead);
    if Copy(FBookFile, 1, Length(LINK_BOOK_SCHEME)) = LINK_BOOK_SCHEME then
      FPlayer.Remote := RemoteAudio
    else
      FPlayer.Remote := nil;
  end;
  Log(Format('%s: "%s" - %d words, %d documents, %d clips over %d audio file(s); opened in %d ms (%s)',
    [ExtractFileName(StringReplace(UrlDecode(FBookFile), '\', '/', [rfReplaceAll])), FBook.Title, FBook.WordCount, Length(FBook.Documents), Length(Clips),
     FLastClipOfAudio.Count, GetTickCount64 - T0, BoolToStr(FBook.FromIndex, 'from the index', 'read, index saved')]));
  // the build in the caption: which one runs, seen at a glance
  SDL_SetWindowTitle(FWindow, PAnsiChar(FBook.Title + ' - fpcReader ' + VERSION));
  FSettings.DeleteKey('book', 'last');   // 0.0.17 and before: the book opened at the start
end;

function TReader.PlaceVisible: Boolean;
var
  Y: Integer;
begin
  // the kept place on the screen now (not scrolled away, not another chapter)
  Result := False;
  if (FPlaceWord < 0) or (FPlaceWord >= FBook.WordCount) or (FBook.Words[FPlaceWord].Document <> FDoc) then
    Exit;
  Y := FPage.WordY(FPlaceWord - FBook.Documents[FDoc].FirstWord);
  Result := (Y >= FPage.Scroll) and (Y < FPage.Scroll + FPage.Height);
end;

procedure TReader.SentenceOf(AWord: Integer; out AFirst, ALast: Integer);
const
  REACH = 600;   // words looked through each way, at most
var
  Base, L, N, Blk: Integer;
begin
  // the sentence AWord is in: back to the word after one that ends a
  // sentence (lib/'s EpubEndsSentence: . ! ? not of Mr. or J.), on to the
  // word that ends one; a paragraph's end ends one too
  AFirst := AWord;
  ALast := AWord;
  if (FLayout = nil) or (FDoc < 0) or (FBook.Words[AWord].Document <> FDoc) then
    Exit;
  if (FSentDoc = FDoc) and (AWord >= FSentFirst) and (AWord <= FSentLast) then
  begin
    AFirst := FSentFirst;
    ALast := FSentLast;
    Exit;
  end;
  Base := FBook.Documents[FDoc].FirstWord;
  N := FLayout.WordCount;
  L := AWord - Base;
  if (L < 0) or (L >= N) then
    Exit;
  Blk := FLayout.Words[L].Block;
  while (L > 0) and (AWord - (Base + L) < REACH) and (FLayout.Words[L - 1].Block = Blk)
    and not EpubEndsSentence(FBook.Words[Base + L - 1].Text) do
    Dec(L);
  AFirst := Base + L;
  L := AWord - Base;
  while (L < N - 1) and (Base + L - AWord < REACH) and not EpubEndsSentence(FBook.Words[Base + L].Text)
    and (FLayout.Words[L + 1].Block = Blk) do
    Inc(L);
  ALast := Base + L;
  FSentDoc := FDoc;
  FSentFirst := AFirst;
  FSentLast := ALast;
end;

procedure TReader.HighlightAt(AWord, AClip: Integer);
var
  Base, BF, BL, WF: Integer;
begin
  // what is lit as AWord is read (Highlighting: Highlight - the word, the
  // clip it is in (a phrase), or its sentence; Highlight type - all of it,
  // or Trailing: only up to the word; Highlight word - the word in its own
  // colour on that band)
  if (AWord < 0) or (FDoc < 0) or (AWord >= FBook.WordCount) or (FBook.Words[AWord].Document <> FDoc) then
  begin
    FPage.SetHighlight(-1, -1, -1, -1);
    Exit;
  end;
  Base := FBook.Documents[FDoc].FirstWord;
  BF := AWord;
  BL := AWord;
  case FHighlight of
    hlPhrase:
      if (AClip >= 0) and (AClip <= High(FClipFirst)) and (FClipFirst[AClip] >= 0)
        and (FBook.Words[FClipFirst[AClip]].Document = FDoc) and (FBook.Words[FClipLast[AClip]].Document = FDoc) then
      begin
        BF := FClipFirst[AClip];
        BL := FClipLast[AClip];
      end;
    hlSentence:
      SentenceOf(AWord, BF, BL);
  end;
  if FHighTrailing and (BL > AWord) then
    BL := AWord;
  if FHighWord then
    WF := AWord - Base
  else
    WF := -1;
  if (FHighlight = hlWord) and FHighWord then
    FPage.SetHighlight(-1, -1, WF, WF)   // the word alone
  else
    FPage.SetHighlight(BF - Base, BL - Base, WF, WF);
  FDirty := True;
end;

procedure TReader.Relight;
var
  C: Integer;
begin
  // the highlight again, after its settings changed
  if (FPlayer <> nil) and (FPlayer.Loaded <> '') and (FReadingWord >= 0) then
  begin
    C := -1;
    if FReadingWord < Length(FWordClip) then
      C := FWordClip[FReadingWord];
    HighlightAt(FReadingWord, C);
  end
  else
    ShowPlace;
end;

procedure TReader.ShowPlace;
var
  C: Integer;
begin
  // the kept place lit, as the word to go on from (until something plays)
  if (FPlaceWord < 0) or (FPlaceWord >= FBook.WordCount) or (FBook.Words[FPlaceWord].Document <> FDoc)
    or ((FPlayer <> nil) and (FPlayer.Loaded <> '')) then
    Exit;
  C := -1;
  if FPlaceWord < Length(FWordClip) then
    C := FWordClip[FPlaceWord];
  HighlightAt(FPlaceWord, C);
end;

function TReader.FirstTextDocument: Integer;
var
  I: Integer;
begin
  for I := 0 to High(FBook.Documents) do
    if FBook.Documents[I].WordCount > 0 then
      Exit(I);
  Result := High(FBook.Documents);
end;

function TReader.CurrentWord: Integer;
begin
  // the word being read while it is followed, else the top of the page
  if (FReadingWord >= 0) and FFollowing and (FPlayer <> nil) and (FPlayer.Loaded <> '') then
    Exit(FReadingWord);
  Result := FPage.FirstVisibleWord;
  if Result >= 0 then
    Inc(Result, FBook.Documents[FDoc].FirstWord)
  else if FDoc >= 0 then
    Result := FBook.Documents[FDoc].FirstWord;
end;

function TReader.TocIndexAt(AWord: Integer): Integer;
var
  I: Integer;
begin
  // the last entry starting at or before AWord (the contents in reading order)
  Result := -1;
  for I := 0 to High(FTocWords) do
    if (FTocWords[I] >= 0) and (FTocWords[I] <= AWord) then
      Result := I;
end;

function TReader.TocTitle: string;
var
  I: Integer;
begin
  I := TocIndexAt(CurrentWord);
  if I >= 0 then
    Result := FBook.Toc[I].Title
  else
    Result := '';
end;

procedure TReader.JumpToWord(AWord: Integer);
var
  D, Y: Integer;
begin
  if (AWord < 0) or (AWord >= FBook.WordCount) then
    Exit;
  D := FBook.Words[AWord].Document;
  ShowDocument(D, -1);
  Y := FPage.WordY(AWord - FBook.Documents[D].FirstWord);
  if Y >= 0 then
    FPage.ScrollTo(Y - FFontPx div 2, False);   // the heading at the top
  FFollowing := False;
end;

procedure TReader.ShowDocument(ADoc, AWord: Integer; AAtBottom: Boolean);
var
  T0: QWord;
  Y: Integer;
begin
  if (ADoc < 0) or (ADoc > High(FBook.Documents)) then
    Exit;
  if ADoc <> FDoc then
  begin
    T0 := GetTickCount64;
    FPage.SetDocument(nil);
    FreeAndNil(FLayout);
    FLayout := FBook.DocumentLayout(ADoc);
    FDoc := ADoc;
    // a document without words before the text (a cover page): the book's
    // cover, should the page itself show nothing (an <svg> cover)
    if (FBook.Documents[ADoc].WordCount = 0) and (ADoc <= FirstTextDocument) then
      FPage.CoverPath := FBook.CoverPath
    else
      FPage.CoverPath := '';
    FPage.SetDocument(FLayout);
    Log(Format('document %d: %d blocks, %d words, laid out in %d ms (%s)',
      [ADoc, FLayout.BlockCount, FLayout.WordCount, GetTickCount64 - T0,
       BoolToStr(FBook.LastLayoutTimes.Cached, 'from the cache', 'parsed')]));
    ShowPlace;
  end;
  if AWord >= 0 then
  begin
    Y := FPage.WordY(AWord - FBook.Documents[ADoc].FirstWord);
    if Y >= 0 then
      FPage.ScrollTo(Y - FPage.Height div 4, False);
  end
  else if AAtBottom then
    FPage.ScrollTo(FPage.MaxScroll, False)
  else
    FPage.ScrollTo(0, False);
  FDirty := True;
end;

procedure TReader.ShowWord(AWord: Integer);
begin
  if (AWord >= 0) and (AWord < FBook.WordCount) then
    ShowDocument(FBook.Words[AWord].Document, AWord);
end;

function TReader.ClipFromWord(AWord: Integer): Integer;
var
  W: Integer;
begin
  // the clip reading AWord, or the next one that reads anything
  Result := -1;
  W := Max(0, AWord);
  while W < Length(FWordClip) do
  begin
    if FWordClip[W] >= 0 then
      Exit(FWordClip[W]);
    Inc(W);
  end;
end;

procedure TReader.PlayClip(AClip: Integer; APlay: Boolean; AWord: Integer);
var
  C: TEpubClip;
  Start: Double;
  I, Total, Before: Integer;
begin
  if (FPlayer = nil) or (AClip < 0) or (AClip > High(FBook.Clips)) then
    Exit;
  C := FBook.Clips[AClip];
  Start := C.ClipBegin;
  // a word inside a clip of many (a sentence): its time estimated by
  // length, as the highlight shares the clip out
  if (AWord > FClipFirst[AClip]) and (AWord <= FClipLast[AClip]) then
  begin
    Total := 0;
    Before := 0;
    for I := FClipFirst[AClip] to FClipLast[AClip] do
    begin
      if I = AWord then
        Before := Total;
      Inc(Total, Length(FBook.Words[I].Text) + 1);
    end;
    Start := C.ClipBegin + (C.ClipEnd - C.ClipBegin) * Before / Max(1, Total);
  end
  else
    AWord := -1;
  try
    if FPlayer.Loaded <> C.AudioPath then
    begin
      FPlayer.Load(FBook.Zip, C.AudioPath, Start, not APlay);
      Log(Format('audio: %s from %.2f s (%s)', [C.AudioPath, Start, FPlayer.How]));
      QueueNext;
    end
    else
    begin
      FPlayer.Seek(Start);
      FPlayer.SetPaused(not APlay);
    end;
  except
    on E: Exception do
    begin
      Toast(E.Message);
      Exit;
    end;
  end;
  FPlayer.SetSpeed(FSpeed);
  FFollowing := True;
  // lit at once, before mpv reports the new time
  FReadingWord := FClipFirst[AClip];
  if AWord >= 0 then
    FReadingWord := AWord;
  if FReadingWord >= 0 then
  begin
    if FBook.Words[FReadingWord].Document <> FDoc then
      ShowWord(FReadingWord);
    HighlightAt(FReadingWord, AClip);
    FLastHighlightKey := Int64(AClip) shl 32 or FReadingWord;
    Follow(True);
  end;
  FDirty := True;
end;

procedure TReader.QueueNext;
var
  C: Integer;
  Next: TEpubClip;
begin
  // the audio file after the loaded one (a LibriVox book's next chapter),
  // from its first clip, queued in mpv so it follows without a gap
  if (FPlayer = nil) or (FPlayer.Loaded = '') or (FPlayer.Queued <> '') then
    Exit;
  C := StrToIntDef(FLastClipOfAudio.Values[FPlayer.Loaded], -1);
  if (C < 0) or (C >= High(FBook.Clips)) then
    Exit;
  Next := FBook.Clips[C + 1];
  if Next.AudioPath = FPlayer.Loaded then
    Exit;
  try
    FPlayer.Queue(FBook.Zip, Next.AudioPath, Next.ClipBegin);
  except
    on E: Exception do
      Log('audio: %s not queued: %s', [Next.AudioPath, E.Message]);
  end;
end;

procedure TReader.PlayFromWord(AWord: Integer);
var
  C: Integer;
begin
  if not FHasSound then
  begin
    if FPlayer = nil then
      Toast('No sound: libmpv is not installed')
    else
      Toast('This book has no narration');
    Exit;
  end;
  C := ClipFromWord(AWord);
  Log('play from word %d: clip %d', [AWord, C]);
  if C < 0 then
  begin
    Toast('No narration from here on');
    Exit;
  end;
  PlayClip(C, True, AWord);
end;

procedure TReader.TogglePlay;
var
  W: Integer;
begin
  if (FPlayer <> nil) and (FPlayer.Loaded <> '') then
    Log('%s at %.2f s of %s', [BoolToStr(FPlayer.Paused, 'play', 'pause'), FPlayer.Position, FPlayer.Loaded]);
  if not FHasSound then
  begin
    PlayFromWord(0);   // says why not
    Exit;
  end;
  if FPlayer.Loaded = '' then
  begin
    // nothing loaded: the kept place when it is on the screen (the word
    // read last time), else what is at the top of the page
    if PlaceVisible then
      W := FPlaceWord
    else
    begin
      W := FPage.FirstVisibleWord;
      if W >= 0 then
        W := W + FBook.Documents[FDoc].FirstWord;
    end;
    PlayFromWord(W);
  end
  else
  begin
    FPlayer.SetPaused(not FPlayer.Paused);
    if not FPlayer.Paused then
    begin
      FFollowing := True;
      Follow(True);
    end;
  end;
  FDirty := True;
end;

function TReader.CurrentClip: Integer;
var
  T: Double;
begin
  Result := -1;
  if (FPlayer = nil) or (FPlayer.Loaded = '') then
    Exit;
  T := FPlayer.Position;
  if T >= 0 then
    Result := FBook.ClipAt(FPlayer.Loaded, T);
end;

procedure TReader.UpdateReading;
var
  T, Frac: Double;
  C, W, I, Total, Acc: Integer;
  Key: Int64;
  Clip: TEpubClip;
  Ended: Boolean;
begin
  if FPlayer = nil then
    Exit;
  if FPlayer.Loaded = '' then
  begin
    FPlayer.TakeEnded;   // mpv's messages read (and logged) all the same
    Exit;
  end;
  if FKeepAlive and FPlayer.Paused and (FPlayer.PausedFor > QWord(FKeepAliveSecs) * 1000) then
  begin
    // paused a long time: the sound closed (a Bluetooth link, and the
    // battery, may rest); Space goes on from the word, as after opening
    Log('paused %d s: the sound closed - Space goes on from word %d', [FKeepAliveSecs, FReadingWord]);
    if FReadingWord >= 0 then
      FPlaceWord := FReadingWord;
    FPlayer.Stop;
    ShowPlace;
    FDirty := True;
    Exit;
  end;
  Ended := FPlayer.TakeEnded;
  if FPlayer.TakeNoSound then
  begin
    // no sound output on this machine (the Zero 2 W, 0.0.22 - 23: the foot
    // said Playing, a tap's seek failed): stopped, the word kept, said
    if FReadingWord >= 0 then
      FPlaceWord := FReadingWord;
    Log('no sound output here: stopped at word %d (a USB sound adapter or Bluetooth headphones give it one)',
      [FPlaceWord]);
    FPlayer.Stop;
    ShowPlace;
    Toast('No sound output: a USB sound adapter or Bluetooth', 6000);
    FDirty := True;
    Exit;
  end;
  if Ended then
  begin
    // nothing was queued after it (or the queued file failed)
    Log('end of %s', [FPlayer.Loaded]);
    // this audio file is done: the clip after its last one
    C := StrToIntDef(FLastClipOfAudio.Values[FPlayer.Loaded], -1);
    if (C >= 0) and (C < High(FBook.Clips)) then
      PlayClip(C + 1, True)
    else
    begin
      FPlayer.Stop;
      Log('the end of the narration');
      Toast('The end');
    end;
    Exit;
  end;
  if FPlayer.TakeChanged then
  begin
    Log('audio: now %s (gapless)', [FPlayer.Loaded]);
    QueueNext;
  end;
  T := FPlayer.Position;
  if T < 0 then
    Exit;
  C := FBook.ClipAt(FPlayer.Loaded, T);
  if (C < 0) or (FClipFirst[C] < 0) then
    Exit;
  Clip := FBook.Clips[C];
  // the word inside the clip: shared out by length (a clip may be a
  // sentence; books made by EpubBuilder have a clip a word)
  W := FClipFirst[C];
  if FClipLast[C] > FClipFirst[C] then
  begin
    Total := 0;
    for I := FClipFirst[C] to FClipLast[C] do
      Inc(Total, Length(FBook.Words[I].Text) + 1);
    Frac := (T - Clip.ClipBegin) / Max(0.001, Clip.ClipEnd - Clip.ClipBegin);
    Acc := 0;
    for I := FClipFirst[C] to FClipLast[C] do
    begin
      Inc(Acc, Length(FBook.Words[I].Text) + 1);
      W := I;
      if Acc / Total > Frac then
        Break;
    end;
  end;
  Key := Int64(C) shl 32 or W;
  if Key = FLastHighlightKey then
    Exit;
  FLastHighlightKey := Key;
  FReadingWord := W;
  if (FBook.Words[W].Document <> FDoc) and FFollowing then
    ShowDocument(FBook.Words[W].Document, W);
  HighlightAt(W, C);
  if FFollowing then
    Follow(True);
  FDirty := True;
end;

procedure TReader.Follow(ASmooth: Boolean);
var
  Local, Y, B: Integer;
begin
  if (FReadingWord < 0) or (FBook.Words[FReadingWord].Document <> FDoc) then
    Exit;
  Local := FReadingWord - FBook.Documents[FDoc].FirstWord;
  Y := FPage.WordY(Local);
  B := FPage.WordBottom(Local);
  if Y < 0 then
    Exit;
  // keep the word between a tenth and three quarters of the way down
  if (Y < FPage.Target + FPage.Height * 0.1) or (B > FPage.Target + FPage.Height * 0.75) then
    FPage.ScrollTo(Y - FPage.Height * 0.25, ASmooth);
end;

procedure TReader.Toast(const AText: string; AMs: Integer);
begin
  // AMs: how long it stays (1.8 s; longer for what must be read)
  Log('shown: ' + AText);
  FToast := AText;
  FToastUntil := SDL_GetTicks() + UInt32(AMs);
  FDirty := True;
end;

procedure TReader.SetSpeed(AValue: Double);
begin
  FSpeed := EnsureRange(Round(AValue * 20) / 20, 0.5, 3);
  if FPlayer <> nil then
    FPlayer.SetSpeed(FSpeed);
  FSettings.WriteString('play', 'speed', FloatDot(FSpeed, '0.00'));
  Toast('Speed ' + FloatDot(FSpeed, '0.00') + 'x');
end;

procedure TReader.Resized;
begin
  // the screen's own size (not a target texture's), then what is drawn:
  // turned a quarter, the sides swap
  if FCanvas <> nil then
    SDL_SetRenderTarget(FRenderer, nil);
  SDL_GetRendererOutputSize(FRenderer, @FPhysW, @FPhysH);
  SDL_GetWindowSize(FWindow, @FWinW, @FWinH);
  if (FRotate = 90) or (FRotate = 270) then
  begin
    FOutW := FPhysH;
    FOutH := FPhysW;
  end
  else
  begin
    FOutW := FPhysW;
    FOutH := FPhysH;
  end;
  if FCanvas <> nil then
  begin
    SDL_DestroyTexture(FCanvas);
    FCanvas := nil;
  end;
  if FRotate <> 0 then
  begin
    // SDL's KMS/DRM driver draws the panel as it is (the HyperPixel 4:
    // 480x800, upright): the page is drawn into a texture and turned
    if SDL_RenderTargetSupported(FRenderer) <> 0 then
      FCanvas := SDL_CreateTexture(FRenderer, SDL_PIXELFORMAT_ARGB8888, SDL_TEXTUREACCESS_TARGET, FOutW, FOutH);
    if FCanvas = nil then
    begin
      Log('rotate %d: no target texture (%s) - not turned', [FRotate, SDL_GetError()]);
      FRotate := 0;
      FTouchRotate := 0;
      FOutW := FPhysW;
      FOutH := FPhysH;
    end;
  end;
  if FFontPx <= 0 then
  begin
    // first run: about 45 lines on a 1080p screen, never tiny; a touch
    // screen is a small one (the HyperPixel 4: 235 ppi, 9.3 px a mm - the
    // owner: "the text font will have to be very large anyway"), so 3/40
    // of its short side: 36 px on its 480, about 3.9 mm - a printed book's
    if FTouch then
      FFontPx := EnsureRange(Round(Min(FOutW, FOutH) * 3 / 40), 18, 96)
    else
      FFontPx := EnsureRange(Round(Min(FOutW, FOutH) / 40), 18, 64);
  end;
  // a finger's target: an eighth of the short side (60 px on the
  // HyperPixel's 480 - about 6 mm), never smaller than two lines of text
  // the menus, the foot and the boxes: sized by the screen (as the text
  // starts), so they keep their size whatever the text's (the owner,
  // 0.0.14 at 56 px: a menu that grew past its hints)
  // a touch screen is a small one held in the hand (the HyperPixel 4: 4",
  // 235 ppi): its screens as large as its text starts (3/40 of the short
  // side, 36 px on 480 - the owner 01:35 of 0.0.16's 24: "This menu will
  // not be legible on a 4 inch screen"); [screen] uipx sets it by hand
  if FUiPxSetting > 0 then
    FUiPx := EnsureRange(FUiPxSetting, 12, 128)
  else if FTouch then
    FUiPx := EnsureRange(Round(Min(FOutW, FOutH) * 3 / 40), 18, 96)
  else
    FUiPx := EnsureRange(Round(Min(FOutW, FOutH) / 40), 18, 64);
  FTouchPx := Round(Min(FOutW, FOutH) * 0.125);
  if FTouchPx < Round(FUiPx * 1.5) then
    FTouchPx := Round(FUiPx * 1.5);
  Log('size: %dx%d pixels (window %dx%d%s), text %d px', [FOutW, FOutH, FWinW, FWinH,
    BoolToStr(FRotate <> 0, Format(', turned %d', [FRotate]), ''), FFontPx]);
  FPage.SetFontPx(FFontPx);
  FFooterH := Round(FUiPx * 1.5);
  if FTouch then
    FFooterH := Max(FFooterH, FTouchPx);
  FPage.SetSize(FOutW, FOutH - FFooterH);
  Follow(False);
  if FInLibrary then
  begin
    LayoutLibrary;
    LibScrollToSel(False);
  end;
  FDirty := True;
end;

procedure TReader.BeginFrame;
begin
  if FCanvas <> nil then
    SDL_SetRenderTarget(FRenderer, FCanvas);
end;

procedure TReader.EndFrameNoPresent;
var
  R: TSDL_Rect;
begin
  if FCanvas <> nil then
  begin
    SDL_SetRenderTarget(FRenderer, nil);
    SDL_SetRenderDrawColor(FRenderer, 0, 0, 0, 255);
    SDL_RenderClear(FRenderer);
    R := SdlRect((FPhysW - FOutW) div 2, (FPhysH - FOutH) div 2, FOutW, FOutH);
    SDL_RenderCopyEx(FRenderer, FCanvas, nil, @R, FRotate, nil, SDL_FLIP_NONE);
  end;
end;

procedure TReader.EndFrame(AShot: Boolean);
var
  R: TSDL_Rect;
begin
  if FCanvas <> nil then
  begin
    // the drawing turned about the screen's centre
    SDL_SetRenderTarget(FRenderer, nil);
    SDL_SetRenderDrawColor(FRenderer, 0, 0, 0, 255);
    SDL_RenderClear(FRenderer);
    R := SdlRect((FPhysW - FOutW) div 2, (FPhysH - FOutH) div 2, FOutW, FOutH);
    SDL_RenderCopyEx(FRenderer, FCanvas, nil, @R, FRotate, nil, SDL_FLIP_NONE);
  end;
  if AShot then
    SaveShot(FShotFile);   // the screen as it is seen, turned
  SDL_RenderPresent(FRenderer);
end;

function TReader.FingerAsMouse(var Ev: TSDL_Event): Boolean;
var
  T: UInt32;
  F: Int64;
  FX, FY: Single;
  X, Y: Integer;
begin
  // A screen without a desktop (KMS/DRM - the HyperPixel on the Zero 2 W)
  // sends its touches only as SDL's finger events: SDL's evdev gives them
  // no window, and SDL makes mouse events of a touch only with a window
  // (the Zero 2 W, 0.0.21: "tap's doing nothing"). So the first finger
  // down is made the mouse SDL would have made - the left button, which =
  // SDL_TOUCH_MOUSEID, at the window's pixel - and every tap, drag, flick
  // and wake goes the way it always went. Under a desktop the same:
  // SDL_TOUCH_MOUSE_EVENTS is 0, so SDL never makes them too. False: a
  // finger not followed (a second one) - left out.
  Result := False;
  T := Ev.type_;
  F := Ev.tfinger.fingerId;
  FX := Ev.tfinger.x;
  FY := Ev.tfinger.y;
  X := Trunc(FX * FWinW);
  if X < 0 then
    X := 0;
  if X > FWinW - 1 then
    X := FWinW - 1;
  Y := Trunc(FY * FWinH);
  if Y < 0 then
    Y := 0;
  if Y > FWinH - 1 then
    Y := FWinH - 1;
  if T = SDL_FINGERDOWN then
  begin
    if FFingerOn then
      Exit;
    FFingerOn := True;
    FFingerId := F;
    if not FFingerSeen then
    begin
      FFingerSeen := True;
      Log('touch: the first finger at %.3f, %.3f of the panel - window pixel %d, %d', [FX, FY, X, Y]);
    end;
  end
  else if not FFingerOn or (F <> FFingerId) then
    Exit
  else if T = SDL_FINGERUP then
    FFingerOn := False;
  FillChar(Ev, SizeOf(Ev), 0);
  if T = SDL_FINGERMOTION then
  begin
    Ev.motion.type_ := SDL_MOUSEMOTION;
    Ev.motion.which := SDL_TOUCH_MOUSEID;
    Ev.motion.state := 1;
    Ev.motion.x := X;
    Ev.motion.y := Y;
  end
  else
  begin
    if T = SDL_FINGERDOWN then
    begin
      Ev.button.type_ := SDL_MOUSEBUTTONDOWN;
      Ev.button.state := 1;
    end
    else
      Ev.button.type_ := SDL_MOUSEBUTTONUP;
    Ev.button.which := SDL_TOUCH_MOUSEID;
    Ev.button.button := SDL_BUTTON_LEFT;
    Ev.button.clicks := 1;
    Ev.button.x := X;
    Ev.button.y := Y;
  end;
  Result := True;
end;

procedure TReader.MapPoint(AX, AY: Integer; ATouch: Boolean; out LX, LY: Integer);
var
  U, V, LU, LV: Double;
  R: Integer;
begin
  // an event's point (the window's units) to the drawing's pixels: the
  // window's fraction across and down, turned back. A touch screen turned
  // by its own driver (touchrotate=0 in the ini) is already the drawing's
  // way up.
  U := AX / Max(1, FWinW);
  V := AY / Max(1, FWinH);
  if ATouch then
    R := FTouchRotate
  else
    R := FRotate;
  case R of
    90:
      begin
        LU := V;
        LV := 1 - U;
      end;
    180:
      begin
        LU := 1 - U;
        LV := 1 - V;
      end;
    270:
      begin
        LU := 1 - V;
        LV := U;
      end;
  else
    LU := U;
    LV := V;
  end;
  LX := EnsureRange(Trunc(LU * FOutW), 0, FOutW - 1);
  LY := EnsureRange(Trunc(LV * FOutH), 0, FOutH - 1);
end;

function TReader.Playing: Boolean;
begin
  Result := (FPlayer <> nil) and (FPlayer.Loaded <> '') and not FPlayer.Paused;
end;

procedure TReader.GoDark(const AWhy: string);
begin
  // the backlight off (an HDMI monitor: the screen drawn black); the
  // sound goes on; a touch, a click or a key wakes it
  if FDark then
    Exit;
  FDark := True;
  CloseMenus;
  if FBacklight <> nil then
  begin
    if FBacklight.SetOff(True) then
      Log('screen off (%s): the backlight', [AWhy])
    else
      Log('screen off (%s): the backlight could not be written - drawn black', [AWhy]);
  end
  else
    Log('screen off (%s): drawn black (no backlight)', [AWhy]);
  FDirty := True;
end;

procedure TReader.Wake;
begin
  FLastInput := SDL_GetTicks();
  if not FDark then
    Exit;
  FDark := False;
  if FBacklight <> nil then
    FBacklight.SetOff(False);
  Log('screen on');
  FDirty := True;
end;

procedure TReader.CheckIdle;
var
  Limit: Integer;
begin
  if FDark or (FBacklight = nil) then
    Exit;   // put out by itself only where there is a backlight
  if Playing then
  begin
    Limit := FBlankPlayingSecs;
    if Limit = 0 then
    begin
      // read along: never out while it plays; idle counts from its end
      FLastInput := SDL_GetTicks();
      Exit;
    end;
  end
  else
    Limit := FBlankSecs;
  if (Limit > 0) and (SDL_GetTicks() - FLastInput > UInt32(Limit) * 1000) then
    GoDark(Format('idle %d s', [Limit]));
end;

procedure TReader.PageDown(ADir: Integer);
begin
  if ADir > 0 then
  begin
    if FPage.Target >= FPage.MaxScroll - 1 then
    begin
      if FDoc < High(FBook.Documents) then
      begin
        ShowDocument(FDoc + 1, -1);
        FFollowing := False;
      end;
    end
    else
      FPage.ScrollBy(FPage.Height * 0.9, True);
  end
  else
  begin
    if FPage.Target <= 0 then
    begin
      if FDoc > 0 then
      begin
        ShowDocument(FDoc - 1, -1, True);
        FFollowing := False;
      end;
    end
    else
      FPage.ScrollBy(-FPage.Height * 0.9, True);
  end;
  FFollowing := False;
  FDirty := True;
end;

procedure TReader.StepClip(ANext: Boolean; AMedia: Boolean);
var
  C: Integer;
begin
  // the clip before / after (nothing playing: a page)
  if FHasSound and (FPlayer.Loaded <> '') then
  begin
    C := CurrentClip;
    if C < 0 then
      C := ClipFromWord(FReadingWord);
    if ANext then
      Inc(C)
    else if (FPlayer.Position - FBook.Clips[Max(0, C)].ClipBegin < 0.6) or AMedia then
      Dec(C);   // a second press goes back one more, as a CD player
    PlayClip(EnsureRange(C, 0, High(FBook.Clips)), not FPlayer.Paused);
  end
  else if ANext then
    PageDown(1)
  else
    PageDown(-1);
end;

procedure TReader.ChangeFont(ADelta: Integer);
begin
  // ADelta 0: as it was (the size for this screen)
  if ADelta = 0 then
  begin
    FFontPx := 0;
    FSettings.DeleteKey('view', 'fontpx');
  end
  else
  begin
    FFontPx := EnsureRange(FFontPx + ADelta, 12, 96);
    FSettings.WriteInteger('view', 'fontpx', FFontPx);
  end;
  Resized;
end;

procedure TReader.SetThemeIdx(AIdx: Integer);
begin
  FThemeIdx := ((AIdx mod ThemeCount) + ThemeCount) mod ThemeCount;
  FPage.SetTheme(GetTheme(FThemeIdx));
  FSettings.WriteString('view', 'theme', GetTheme(FThemeIdx).Name);
  FDirty := True;
end;

procedure TReader.NextTheme;
begin
  SetThemeIdx(FThemeIdx + 1);
  Toast(GetTheme(FThemeIdx).Name);
end;

procedure TReader.ChapterBy(ADir: Integer);
begin
  if (FDoc + ADir >= 0) and (FDoc + ADir <= High(FBook.Documents)) then
  begin
    ShowDocument(FDoc + ADir, -1);
    FFollowing := False;
  end;
end;

procedure TReader.OpenContents;
begin
  if Length(FBook.Toc) > 0 then
  begin
    FOverlay := ovContents;
    FTocSel := Max(0, TocIndexAt(CurrentWord));
    FTocTop := -1;
  end
  else
    Toast('This book has no contents');
end;

procedure TReader.BackToReading;
begin
  FFollowing := True;
  if (FReadingWord >= 0) and (FBook.Words[FReadingWord].Document <> FDoc) then
    ShowWord(FReadingWord);
  Follow(True);
end;

procedure TReader.ContentsKey(ASym: Integer);
var
  N: Integer;
begin
  N := Length(FBook.Toc);
  case ASym of
    SDLK_UP: FTocSel := Max(0, FTocSel - 1);
    SDLK_DOWN: FTocSel := Min(N - 1, FTocSel + 1);
    SDLK_PAGEUP: FTocSel := Max(0, FTocSel - 10);
    SDLK_PAGEDOWN: FTocSel := Min(N - 1, FTocSel + 10);
    SDLK_HOME: FTocSel := 0;
    SDLK_END: FTocSel := N - 1;
    SDLK_RETURN, SDLK_KP_ENTER:
      begin
        if (FTocSel >= 0) and (FTocSel < N) and (FTocWords[FTocSel] >= 0) then
        begin
          if FTocWords[FTocSel] < FBook.WordCount then
            JumpToWord(FTocWords[FTocSel])
          else
            ShowDocument(FBook.Toc[FTocSel].Document, -1);   // a document without words
          FFollowing := False;
        end;
        CloseMenus;   // a chapter chosen: the page, the menu closed too
      end;
    SDLK_ESCAPE, SDLK_BACKSPACE, SDLK_c, SDLK_q: CloseOverlay;
  end;
  FDirty := True;
end;

procedure TReader.KeyDown(const AKey: TSDL_KeyboardEvent);
var
  Sym: Integer;
  Ctrl: Boolean;
  Line: Double;
  I: Integer;
begin
  Sym := AKey.keysym.sym;
  Ctrl := AKey.keysym.mod_ and KMOD_CTRL <> 0;
  if FOverlay = ovMenu then
  begin
    MenuKey(Sym);
    Exit;
  end;
  if FOverlay = ovSelect then
  begin
    SelectKey(Sym);
    Exit;
  end;
  if FOverlay = ovPair then
  begin
    PairKey(Sym);
    Exit;
  end;
  if FOverlay = ovContents then
  begin
    ContentsKey(Sym);
    Exit;
  end;
  if FOverlay in [ovHelp, ovAbout] then
  begin
    // a key closes it: back to the menu it was chosen in (the key goes no
    // further), else to the page (a key of the page's acts as well)
    Ctrl := FReturnToMenu;
    CloseOverlay;
    if Ctrl or (Sym = SDLK_ESCAPE) or (Sym = SDLK_h) or (Sym = SDLK_q) then
      Exit;
  end;
  if FInLibrary then
  begin
    // the library's keys: the arrows choose a cover, Enter opens it
    case Sym of
      SDLK_q: FQuit := True;
      SDLK_m: OpenMenu;
      SDLK_t: NextTheme;
      SDLK_h, SDLK_F1: FOverlay := ovHelp;
      SDLK_ESCAPE:
        if SDL_GetWindowFlags(FWindow) and SDL_WINDOW_FULLSCREEN <> 0 then
        begin
          SDL_SetWindowFullscreen(FWindow, 0);
          Resized;
        end;
      SDLK_f, SDLK_F11:
        begin
          if SDL_GetWindowFlags(FWindow) and SDL_WINDOW_FULLSCREEN <> 0 then
            SDL_SetWindowFullscreen(FWindow, 0)
          else
            SDL_SetWindowFullscreen(FWindow, SDL_WINDOW_FULLSCREEN_DESKTOP);
          Resized;
        end;
    else
      LibraryKey(Sym);
    end;
    FDirty := True;
    Exit;
  end;
  Line := FFontPx * 1.25;
  case Sym of
    SDLK_q:
      FQuit := True;
    SDLK_BACKSPACE:
      ShowLibrary;   // B / Backspace: the library (Epubunum 3c)
    SDLK_ESCAPE:
      if SDL_GetWindowFlags(FWindow) and SDL_WINDOW_FULLSCREEN <> 0 then
      begin
        SDL_SetWindowFullscreen(FWindow, 0);
        Resized;
      end;
    SDLK_f, SDLK_F11:
      begin
        if SDL_GetWindowFlags(FWindow) and SDL_WINDOW_FULLSCREEN <> 0 then
          SDL_SetWindowFullscreen(FWindow, 0)
        else
          SDL_SetWindowFullscreen(FWindow, SDL_WINDOW_FULLSCREEN_DESKTOP);
        Resized;
      end;
    SDLK_SPACE, SDLK_AUDIOPLAY:
      TogglePlay;
    SDLK_AUDIOSTOP:
      if FPlayer <> nil then
        FPlayer.SetPaused(True);
    SDLK_RETURN, SDLK_KP_ENTER:
      begin
        I := FPage.FirstVisibleWord;
        if I >= 0 then
          PlayFromWord(I + FBook.Documents[FDoc].FirstWord);
      end;
    SDLK_RIGHT, SDLK_AUDIONEXT:
      StepClip(True);
    SDLK_LEFT, SDLK_AUDIOPREV:
      StepClip(False, Sym = SDLK_AUDIOPREV);
    SDLK_DOWN:
      begin
        FPage.ScrollBy(Line * 3, True);
        FFollowing := False;
      end;
    SDLK_UP:
      begin
        FPage.ScrollBy(-Line * 3, True);
        FFollowing := False;
      end;
    SDLK_PAGEDOWN:
      PageDown(1);
    SDLK_PAGEUP:
      PageDown(-1);
    SDLK_HOME:
      begin
        FPage.ScrollTo(0, True);
        FFollowing := False;
      end;
    SDLK_END:
      begin
        FPage.ScrollTo(FPage.MaxScroll, True);
        FFollowing := False;
      end;
    SDLK_RIGHTBRACKET:
      ChapterBy(1);
    SDLK_LEFTBRACKET:
      ChapterBy(-1);
    SDLK_MINUS, SDLK_KP_MINUS:
      if Ctrl then
        ChangeFont(-2)
      else
        SetSpeed(FSpeed - 0.1);
    SDLK_EQUALS, SDLK_PLUS, SDLK_KP_PLUS:
      if Ctrl then
        ChangeFont(2)
      else
        SetSpeed(FSpeed + 0.1);
    SDLK_0:
      if Ctrl then
        ChangeFont(0)
      else
        SetSpeed(1);
    SDLK_t:
      NextTheme;
    SDLK_c:
      OpenContents;
    SDLK_m:
      OpenMenu;
    SDLK_h, SDLK_F1:
      FOverlay := ovHelp;
    103: // g: back to the narration
      BackToReading;
  end;
  FDirty := True;
end;

procedure TReader.DropEditions;
var
  Keys: TStringList;
  Keep: array of Boolean;
  I, J, K, Dropped: Integer;
  Key: string;

  function CanRead(const B: TLibBook): Boolean;
  begin
    Result := (B.Failed = '') and ((not B.Remote) or B.Available or (B.LocalCopy <> ''));
  end;

  function Here(const B: TLibBook): Boolean;
  begin
    Result := (not B.Remote) or (B.LocalCopy <> '');
  end;

  function Better(const A, B: TLibBook): Boolean;
  begin
    // Epubunum's EditionBetter: one that can be read now, then one on
    // this machine, then the one read last (its place is the one wanted)
    if CanRead(A) <> CanRead(B) then
      Exit(CanRead(A));
    if Here(A) <> Here(B) then
      Exit(Here(A));
    Result := A.LastOpen > B.LastOpen;
  end;

begin
  // one cover per book (Epubunum ui-design-1 6a): the same book on two
  // BookManagers, or two editions of it, shown once - the best copy; the
  // title's count is of covers (the owner 09:05 on 0.0.20: "Oops -
  // doubled books")
  Keep := nil;
  SetLength(Keep, Length(FLib));
  Keys := TStringList.Create;
  try
    Keys.Sorted := True;
    Keys.CaseSensitive := True;
    Dropped := 0;
    for I := 0 to High(FLib) do
    begin
      Keep[I] := True;
      Key := EditionKeyOf(FLib[I]);
      if Key = '' then
        Continue;
      if not Keys.Find(Key, K) then
      begin
        Keys.AddObject(Key, TObject(PtrInt(I)));
        Continue;
      end;
      J := Integer(PtrInt(Keys.Objects[K]));
      // the book read last is that book, whichever copy is shown
      if FLib[I].LastOpen > FLib[J].LastOpen then
        FLib[J].LastOpen := FLib[I].LastOpen
      else
        FLib[I].LastOpen := FLib[J].LastOpen;
      if Better(FLib[I], FLib[J]) then
      begin
        Keep[J] := False;
        Keys.Objects[K] := TObject(PtrInt(I));
        if IsLibCurrent(FLib[J]) then
          FLibCurrent := FLib[I].FileName;
      end
      else
      begin
        Keep[I] := False;
        if IsLibCurrent(FLib[I]) then
          FLibCurrent := FLib[J].FileName;
      end;
      Inc(Dropped);
    end;
  finally
    Keys.Free;
  end;
  if Dropped = 0 then
    Exit;
  J := 0;
  for I := 0 to High(FLib) do
    if Keep[I] then
    begin
      if J <> I then
        FLib[J] := FLib[I];
      Inc(J);
    end
    else if FLib[I].Tex <> nil then
      SDL_DestroyTexture(FLib[I].Tex);
  SetLength(FLib, J);
  Log('library: %d cop%s of a book shown once (one cover per book)', [Dropped, BoolToStr(Dropped = 1, 'y', 'ies')]);
end;

function TReader.IsLibCurrent(const B: TLibBook): Boolean;
begin
  // the book read last: by its name, or by its file here (a Private book
  // read from this machine is opened, and kept, by the file's name)
  Result := (FLibCurrent <> '') and ((B.FileName = FLibCurrent) or ((B.LocalCopy <> '') and (B.LocalCopy = FLibCurrent)));
end;

function TReader.DrawWrapped(const S: string; X, Y, APx, AKind: Integer; AColor: Cardinal; AWidth, AMaxLines,
  ALineH: Integer): Integer;
var
  Words: TStringArray;
  Line, Try_: string;
  I, N: Integer;
begin
  // S broken at spaces into lines of AWidth at most (the last cut with
  // "..." past AMaxLines); the lines drawn
  Result := 0;
  Words := S.Split([' ']);
  Line := '';
  N := 0;
  I := 0;
  while I <= High(Words) do
  begin
    if Line = '' then
      Try_ := Words[I]
    else
      Try_ := Line + ' ' + Words[I];
    if (Line <> '') and (UiWidth(Try_, APx, AKind) > AWidth) and (N < AMaxLines - 1) then
    begin
      DrawText(Line, X, Y + N * ALineH, APx, AKind, AColor, AWidth);
      Inc(N);
      Line := '';
    end
    else
    begin
      Line := Try_;
      Inc(I);
    end;
  end;
  if Line <> '' then
  begin
    DrawText(Line, X, Y + N * ALineH, APx, AKind, AColor, AWidth);
    Inc(N);
  end;
  Result := N;
end;

function TReader.UiWidth(const S: string; APx, AKind: Integer): Integer;
var
  W, H: Integer;
begin
  W := 0;
  H := 0;
  if S <> '' then
    TTF_SizeUTF8(FFonts.Get(APx, AKind), PAnsiChar(S), @W, @H);
  Result := W;
end;

function TReader.BoxWidth(AContent: Integer): Integer;
var
  Lo, Hi: Integer;
begin
  // a box (a menu, the contents, Controls, About): at least 60 % of the
  // screen's width, wider as its content needs, at most 80 % (the owner
  // 2026-12-09 01:23: "60-80% width menus when required")
  Lo := FOutW * 60 div 100;
  Hi := FOutW * 80 div 100;
  Result := AContent;
  if Result < Lo then
    Result := Lo;
  if Result > Hi then
    Result := Hi;
end;

procedure TReader.DrawText(const S: string; X, Y, APx, AKind: Integer; AColor: Cardinal; AMaxW: Integer;
  ARight: Boolean);
var
  Txt: string;
  Surf: PSDL_Surface;
  Tex: PSDL_Texture;
  R: TSDL_Rect;
begin
  if S = '' then
    Exit;
  Txt := S;
  if (AMaxW > 0) and (UiWidth(Txt, APx, AKind) > AMaxW) then
  begin
    // too long: cut at a character (never inside one's UTF-8 bytes) until
    // it fits with "..." after it, and say so (0.0.16 and before could
    // stop with the dots taken off: "Sub-Sub-Librari")
    repeat
      repeat
        SetLength(Txt, Length(Txt) - 1);
      until (Txt = '') or (Ord(Txt[Length(Txt)]) and $C0 <> $80);
      if (Txt <> '') and (Ord(Txt[Length(Txt)]) >= $C0) then
        SetLength(Txt, Length(Txt) - 1);   // a lead byte left alone
    until (Txt = '') or (UiWidth(TrimRight(Txt) + '...', APx, AKind) <= AMaxW);
    Txt := TrimRight(Txt) + '...';
  end;
  Surf := TTF_RenderUTF8_Blended(FFonts.Get(APx, AKind), PAnsiChar(Txt), RgbColor(AColor));
  if Surf = nil then
    Exit;
  Tex := SDL_CreateTextureFromSurface(FRenderer, Surf);
  SDL_FreeSurface(Surf);
  if Tex = nil then
    Exit;
  SDL_QueryTexture(Tex, nil, nil, @R.w, @R.h);
  if ARight then
    R.x := X - R.w
  else
    R.x := X;
  R.y := Y;
  SDL_RenderCopy(FRenderer, Tex, nil, @R);
  SDL_DestroyTexture(Tex);
end;

procedure TReader.DrawOpening;
const
  STEPS: array[1..5] of string = ('Reading the book and its timings', 'Reading the text',
    'Saving an index for next time', 'Matching the words to the narration', 'Ready');
var
  Th: TTheme;
  R: TSDL_Rect;
  Px, W, H, X, Y, St: Integer;
  Lo, Hi, Tau, Elapsed, P: Double;
  Title: string;
begin
  // as the Delphi reader's progress frame: a title, the book, the step, a
  // bar and its count; within a long step the count creeps on, ever more
  // slowly, towards the step's end (lib/ says nothing until a step ends)
  Th := GetTheme(FThemeIdx);
  SetDrawRgb(FRenderer, Th.Bg);
  SDL_RenderClear(FRenderer);
  St := EnsureRange(FOpening.Stage, 1, 5);
  if FOpening.Indexed then
  begin
    Lo := 0; Hi := 90; Tau := 0.6;
    if St >= 4 then
    begin
      Lo := 90; Hi := 99; Tau := 0.4;
    end;
  end
  else
    case St of
      1: begin Lo := 0; Hi := 45; Tau := 3; end;
      2: begin Lo := 45; Hi := 88; Tau := Max(1.5, FOpening.Clips / 55000); end;
      3: begin Lo := 88; Hi := 94; Tau := Max(0.5, FOpening.Clips / 400000); end;
    else
      Lo := 94; Hi := 99; Tau := Max(0.3, FOpening.Clips / 700000);
    end;
  Elapsed := (GetTickCount64 - FOpening.StageTicks) / 1000;
  P := Lo + (Hi - Lo) * (1 - Exp(-Elapsed / Tau));
  if P > FOpenShown then
    FOpenShown := P;
  Px := Max(14, Round(FUiPx * 0.75));
  W := Min(FOutW - 2 * Px, Px * 30);
  H := Px * 8;
  X := (FOutW - W) div 2;
  Y := (FOutH - H) div 2;
  SetDrawRgb(FRenderer, Th.Menu);   // a box: the menu's colour, its bar the accent
  R := SdlRect(X, Y, W, H);
  SDL_RenderFillRect(FRenderer, @R);
  Title := FOpening.GetTitle;
  if Title = '' then
    Title := ExtractFileName(FBookFile);
  DrawText('Opening book', X + Px, Y + Px, Round(Px * 1.15), 5, Th.Fg);
  DrawText(Title, X + Px, Y + Round(Px * 2.7), Px, 4, Th.Fg, W - 2 * Px);
  DrawText(STEPS[St], X + Px, Y + Round(Px * 4.2), Round(Px * 0.85), 4, Th.Dim, W - 2 * Px);
  // the bar
  SetDrawRgb(FRenderer, Th.MenuChosen);
  R := SdlRect(X + Px, Y + Round(Px * 6), W - 2 * Px - Px * 4, Px div 2 + 2);
  SDL_RenderFillRect(FRenderer, @R);
  SetDrawRgb(FRenderer, Th.Accent);
  R.w := Round(R.w * FOpenShown / 100);
  SDL_RenderFillRect(FRenderer, @R);
  DrawText(IntToStr(Trunc(FOpenShown)) + '%', X + W - Px, Y + Round(Px * 5.6), Round(Px * 0.85), 4, Th.Fg, 0, True);
end;

procedure TReader.DrawIcon(AKind: Integer; X, Y, ASize: Integer; AColor: Cardinal);
var
  R: TSDL_Rect;
  I, H, Bar: Integer;
begin
  // drawn, not a font's glyph: 0 the menu (three bars), 1 play (a
  // triangle), 2 pause (two bars); ASize square at X, Y
  SetDrawRgb(FRenderer, AColor);
  Bar := Max(2, ASize div 7);
  case AKind of
    0:
      for I := 0 to 2 do
      begin
        R := SdlRect(X, Y + ASize div 6 + I * (ASize * 2 div 6), ASize, Bar);
        SDL_RenderFillRect(FRenderer, @R);
      end;
    1:
      begin
        // rows of a triangle pointing right
        H := ASize;
        for I := 0 to H - 1 do
        begin
          R := SdlRect(X + ASize div 8, Y + I, Max(1, Round((ASize * 7 div 8) * (1 - Abs(2 * I - H + 1) / H))), 1);
          SDL_RenderFillRect(FRenderer, @R);
        end;
      end;
    2:
      begin
        R := SdlRect(X + ASize div 6, Y, ASize div 4, ASize);
        SDL_RenderFillRect(FRenderer, @R);
        R := SdlRect(X + ASize - ASize div 6 - ASize div 4, Y, ASize div 4, ASize);
        SDL_RenderFillRect(FRenderer, @R);
      end;
  end;
end;

procedure TReader.DrawFooter;
var
  Th: TTheme;
  R: TSDL_Rect;
  Px, Y, W, Pct, Btn, Ico, L0, R0: Integer;
  Left, Right, State: string;
begin
  Th := GetTheme(FThemeIdx);
  SetDrawRgb(FRenderer, Th.Bar);
  R := SdlRect(0, FOutH - FFooterH, FOutW, FFooterH);
  SDL_RenderFillRect(FRenderer, @R);
  Px := Max(12, Round(FUiPx * 0.6));
  Y := FOutH - FFooterH + (FFooterH - TTF_FontHeight(FFonts.Get(Px, 4))) div 2;
  W := FPage.FirstVisibleWord;
  if W < 0 then
    W := 0;
  Pct := 0;
  if FBook.WordCount > 0 then
    Pct := Round(100 * (FBook.Documents[FDoc].FirstWord + W) / FBook.WordCount);
  L0 := Px;
  R0 := FOutW - Px;
  if FTouch then
  begin
    // the menu at the left, play / pause at the right: a finger's size
    Btn := FFooterH;
    Ico := Btn * 2 div 5;
    DrawIcon(0, (Btn - Ico) div 2, FOutH - Btn + (Btn - Ico) div 2, Ico, Th.Fg);
    if FHasSound then
    begin
      if Playing then
        DrawIcon(2, FOutW - Btn + (Btn - Ico) div 2, FOutH - Btn + (Btn - Ico) div 2, Ico, Th.Fg)
      else
        DrawIcon(1, FOutW - Btn + (Btn - Ico) div 2, FOutH - Btn + (Btn - Ico) div 2, Ico, Th.Fg);
    end;
    L0 := Btn;
    R0 := FOutW - Btn;
    if not FHasSound then
      State := ''
    else if (FPlayer.Loaded <> '') and not FFollowing then
      State := 'Tap: back to the reading'
    else if FPlayer.Loaded = '' then
      State := ''
    else if FPlayer.Paused then
      State := 'Paused'
    else
      State := 'Playing';
    if FHasSound then
      State := Trim(State + '   ' + FloatDot(FSpeed, '0.0#') + 'x');
  end
  else
  begin
    if not FHasSound then
      State := 'H: keys'
    else if FPlayer.Loaded = '' then
      State := 'Space: play   H: keys'
    else if FPlayer.Paused then
      State := 'Paused   H: keys'
    else
      State := 'Playing';
    if FHasSound then
    begin
      State := State + '   ' + FloatDot(FSpeed, '0.0#') + 'x';
      if (FPlayer.Loaded <> '') and not FFollowing then
        State := 'G: back to the narration   ' + State;
    end;
  end;
  Right := Trim(State + '   ' + IntToStr(Pct) + '%');
  Left := FBook.Title;
  if TocTitle <> '' then
    Left := Left + '  -  ' + TocTitle;
  DrawText(Right, R0, Y, Px, 4, Th.Dim, 0, True);
  DrawText(Left, L0, Y, Px, 4, Th.Dim, R0 - L0 - 2 * Px - UiWidth(Right, Px, 4));
end;

procedure TReader.DrawContents;
var
  Th: TTheme;
  R: TSDL_Rect;
  Px, RowH, Rows, I, Y, X, PanelW, PanelX, PanelY, PanelH: Integer;
begin
  Th := GetTheme(FThemeIdx);
  SDL_SetRenderDrawBlendMode(FRenderer, SDL_BLENDMODE_BLEND);
  SetDrawRgb(FRenderer, 0, 120);
  R := SdlRect(0, 0, FOutW, FOutH);
  SDL_RenderFillRect(FRenderer, @R);
  SDL_SetRenderDrawBlendMode(FRenderer, SDL_BLENDMODE_NONE);
  Px := Max(14, Round(FUiPx * 0.75));
  RowH := Round(Px * 1.7);
  if FTouch then
    RowH := Max(RowH, FTouchPx * 3 div 4);   // a row a finger can pick
  if FTocWidestPx <> Px then
  begin
    // its widest entry, measured once at this size
    FTocWidest := UiWidth('Contents', Round(Px * 1.1), 5);
    for I := 0 to High(FBook.Toc) do
    begin
      X := (Max(1, FBook.Toc[I].Level) - 1) * Px + UiWidth(FBook.Toc[I].Title, Px, 5);
      if X > FTocWidest then
        FTocWidest := X;
    end;
    FTocWidestPx := Px;
  end;
  PanelW := BoxWidth(FTocWidest + 3 * Px);
  PanelX := (FOutW - PanelW) div 2;
  PanelY := Px;
  PanelH := FOutH - 2 * Px;
  SetDrawRgb(FRenderer, Th.Menu);
  R := SdlRect(PanelX, PanelY, PanelW, PanelH);
  SDL_RenderFillRect(FRenderer, @R);
  DrawText('Contents', PanelX + Px, PanelY + Px div 2, Round(Px * 1.1), 5, Th.Fg);
  Rows := Max(1, (PanelH - 3 * RowH) div RowH);
  FTocPanel := SdlRect(PanelX, PanelY, PanelW, PanelH);
  FTocRowH := RowH;
  FTocRows := Rows;
  FTocRowY0 := PanelY + 2 * RowH - (Round(Px * 1.7) - Px) div 3;   // the first row's top, as lit
  if (FTocTop < 0) or (FTocSel < FTocTop) or (FTocSel >= FTocTop + Rows) then
    FTocTop := FTocSel - Rows div 3;
  FTocTop := EnsureRange(FTocTop, 0, Max(0, Length(FBook.Toc) - Rows));
  for I := FTocTop to Min(High(FBook.Toc), FTocTop + Rows - 1) do
  begin
    Y := PanelY + 2 * RowH + (I - FTocTop) * RowH + (RowH - Round(Px * 1.7)) div 2;
    X := PanelX + Px + (Max(1, FBook.Toc[I].Level) - 1) * Px;
    if I = FTocSel then
    begin
      SetDrawRgb(FRenderer, Th.MenuChosen);
      R := SdlRect(PanelX + Px div 2, PanelY + 2 * RowH + (I - FTocTop) * RowH - (Round(Px * 1.7) - Px) div 3,
        PanelW - Px, RowH);
      SDL_RenderFillRect(FRenderer, @R);
    end;
    if I = TocIndexAt(CurrentWord) then
      DrawText(FBook.Toc[I].Title, X, Y, Px, 5, Th.Fg, PanelX + PanelW - X - Px)
    else
      DrawText(FBook.Toc[I].Title, X, Y, Px, 4, Th.Fg, PanelX + PanelW - X - Px);
  end;
end;

procedure TReader.DrawHelp;
const
  KEYS: array[0..16] of string = (
    'Space  play / pause',
    'Click a word  play from it',
    'Enter  play from the top of the page',
    'Left / Right  the clip before / after',
    'Up / Down / PgUp / PgDn / wheel / drag  scroll',
    '[  ]  chapter before / after',
    'Home / End  top / bottom of the chapter',
    'G  back to the narration',
    '-  =  slower / faster   (0: normal)',
    'Ctrl -  Ctrl =  smaller / larger text   (Ctrl 0: as it was)',
    'T  theme      C  contents',
    'M  the menu (Esc, Backspace or a right click: back)',
    'F / F11  full screen',
    'H / F1  this help',
    'Backspace  the library',
    'Q  quit',
    '');
  TOUCH: array[0..8] of string = (
    'Tap a word: play from it',
    'Drag: scroll (a flick goes on)',
    'The button at the bottom right: play / pause',
    'The button at the bottom left: the menu -',
    '   Contents, Reading (speed, text size),',
    '   Highlighting, Library, Settings, About, Exit',
    'Idle, the screen goes dark; a tap wakes it',
    '(the sound goes on)',
    '');
  LIBKEYS: array[0..8] of string = (
    'The library: the books in the Books folders',
    'Arrows  the cover chosen',
    'Enter  open it (a click on a cover too)',
    'PgUp / PgDn, Home / End, the wheel  move',
    'M  the menu (Settings: the order, the columns)',
    'T  theme      F / F11  full screen',
    'H / F1  this help      Q  quit',
    'In a book, Backspace comes back here',
    '');
  LIBTOUCH: array[0..5] of string = (
    'The library: the books in the Books folders',
    'Tap a cover: open the book',
    'Drag: scroll (a flick goes on)',
    'The three lines at the top left: the menu',
    'In a book, the menu''s Library comes back here',
    '');
var
  Th: TTheme;
  R: TSDL_Rect;
  Px, RowH, I, W, H, N: Integer;

  function Line(AIdx: Integer): string;
  begin
    if FInLibrary and FTouch then
      Result := LIBTOUCH[AIdx]
    else if FInLibrary then
      Result := LIBKEYS[AIdx]
    else if FTouch then
      Result := TOUCH[AIdx]
    else
      Result := KEYS[AIdx];
  end;

begin
  Th := GetTheme(FThemeIdx);
  SDL_SetRenderDrawBlendMode(FRenderer, SDL_BLENDMODE_BLEND);
  SetDrawRgb(FRenderer, 0, 120);
  R := SdlRect(0, 0, FOutW, FOutH);
  SDL_RenderFillRect(FRenderer, @R);
  SDL_SetRenderDrawBlendMode(FRenderer, SDL_BLENDMODE_NONE);
  if FInLibrary and FTouch then
    N := Length(LIBTOUCH)
  else if FInLibrary then
    N := Length(LIBKEYS)
  else if FTouch then
    N := Length(TOUCH)
  else
    N := Length(KEYS);
  Px := Max(14, Round(FUiPx * 0.7));
  RowH := Round(Px * 1.6);
  // as many rows as there are, on a small screen too
  while (Px > 12) and (RowH * (N + 2) > FOutH) do
  begin
    Dec(Px);
    RowH := Round(Px * 1.6);
  end;
  W := UiWidth('fpcReader ' + VERSION, Round(Px * 1.1), 5);
  for I := 0 to N - 1 do
    if UiWidth(Line(I), Px, 4) > W then
      W := UiWidth(Line(I), Px, 4);
  W := BoxWidth(W + 2 * Px);
  H := RowH * (N + 2);
  SetDrawRgb(FRenderer, Th.Menu);
  R := SdlRect((FOutW - W) div 2, Max(0, (FOutH - H) div 2), W, H);
  SDL_RenderFillRect(FRenderer, @R);
  DrawText('fpcReader ' + VERSION, R.x + Px, R.y + Px div 2, Round(Px * 1.1), 5, Th.Fg);
  for I := 0 to N - 1 do
    DrawText(Line(I), R.x + Px, R.y + RowH * (I + 1) + Px div 2, Px, 4, Th.Fg, W - 2 * Px);
end;

{ ---- the menus: Epubunum's reader-menu.json (uReaderTables), its rows
  shown by their conditions, as every reader shows them ---- }

function TReader.CondOk(AWhen: TMenuConds): Boolean;
begin
  // this reader: a desktop's, in a book (state 3); "finger" is the touch
  // layout (the Zero 2 W's HyperPixel). Not a phone / TV build (touch, tv),
  // no library yet (library, book, folders), no debug.
  // the states (6): 1 the library, 2 the library with a cover chosen (a
  // library with books always has one, 3.5), 3 a book
  Result := not ((mcTouch in AWhen) or (mcTv in AWhen) or (mcFolders in AWhen) or (mcDebug in AWhen));
  if Result and (mcFinger in AWhen) then
    Result := FTouch;
  if Result and (mcLibrary in AWhen) then
    Result := FInLibrary;
  if Result and (mcPage in AWhen) then
    Result := not FInLibrary;
  if Result and (mcBook in AWhen) then
    Result := FInLibrary and (Length(FLib) > 0);
end;

function SubIndex(ARow: TMenuRow): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(MENU_SUBS) do
    if MENU_SUBS[I].Row = ARow then
      Exit(I);
end;

function TReader.MenuRowsOf(AMenu: TMenuRow): TMenuRowArray;
var
  I, K, N: Integer;
  Item: TMenuItem;
begin
  Result := nil;
  if (AMenu = mrNone) and FInLibrary then
    N := Length(MENU_LIBRARY)
  else if AMenu = mrNone then
    N := Length(MENU_PAGE)
  else
  begin
    K := SubIndex(AMenu);
    if K < 0 then
      Exit;
    N := MENU_SUBS[K].Count;
  end;
  for I := 0 to N - 1 do
  begin
    if (AMenu = mrNone) and FInLibrary then
      Item := MENU_LIBRARY[I]
    else if AMenu = mrNone then
      Item := MENU_PAGE[I]
    else
      Item := MENU_SUB_ITEMS[MENU_SUBS[SubIndex(AMenu)].First + I];
    // no faded rows: a row that can do nothing here is left out
    if CondOk(Item.When) and RowCanDo(Item.Row) then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := Item.Row;
    end;
  end;
end;

function TReader.RowCanDo(ARow: TMenuRow): Boolean;
begin
  case ARow of
    mrResume, mrAbout, mrExit, mrSize, mrTheme, mrHighlight, mrHighType, mrHighWord, mrControls,
    mrSort, mrColumns, mrBigBook, mrLibrary:
      Result := True;
    mrContents:
      Result := (FBook <> nil) and (Length(FBook.Toc) > 0);
    mrSpeed:
      Result := FHasSound;
    mrOpenBook:
      Result := FInLibrary and (FLibSel >= 0) and (FLibSel <= High(FLib)) and (FLib[FLibSel].Failed = '');
    mrLink:
      Result := GLink <> nil;   // Select library: Downloaded, Private
    mrSignOut:
      Result := FSiteClaimed;   // omit_off: only when an account has this reader
  else
    // a submenu: when it has a row; any other row: not in this reader yet
    if SubIndex(ARow) >= 0 then
      Result := Length(MenuRowsOf(ARow)) > 0
    else
      Result := False;
  end;
end;

function TReader.RowValue(ARow: TMenuRow): string;
const
  HL: array[THighlight] of string = ('Word', 'Phrase', 'Sentence');
  LIBORDER: array[TLibOrder] of string = ('Recent', 'Title', 'Author', 'Year', 'Genre');
begin
  case ARow of
    mrSpeed: Result := FloatDot(FSpeed, '0.0#') + 'x';
    mrSize: Result := IntToStr(FFontPx);
    mrTheme: Result := GetTheme(FThemeIdx).Name;
    mrHighlight: Result := HL[FHighlight];
    mrHighType: Result := BoolToStr(FHighTrailing, 'Trailing', 'All');
    mrHighWord: Result := BoolToStr(FHighWord, 'On', 'Off');
    mrSort: Result := LIBORDER[FLibOrder];
    mrColumns:
      if FLibColumns = 0 then
        Result := 'Auto'
      else
        Result := IntToStr(FLibColumns);
    mrBigBook: Result := BoolToStr(FLibBig, 'On', 'Off');
  else
    Result := '';
  end;
end;

procedure TReader.RowStep(ARow: TMenuRow; ADir: Integer);
const
  HL: array[THighlight] of string = ('word', 'phrase', 'sentence');
  LIBORDER: array[TLibOrder] of string = ('Recent', 'Title', 'Author', 'Year', 'Genre');
var
  W: string;
  I: Integer;
begin
  // a value row: Left / Right (a tap: the side of the value)
  case ARow of
    mrSpeed: SetSpeed(FSpeed + 0.1 * ADir);
    mrSize: ChangeFont(2 * ADir);
    mrTheme: SetThemeIdx(FThemeIdx + ADir);
    mrHighlight:
      begin
        FHighlight := THighlight((Ord(FHighlight) + ADir + 3) mod 3);
        FSettings.WriteString('view', 'highlight', HL[FHighlight]);
        Relight;
      end;
    mrHighType:
      begin
        FHighTrailing := not FHighTrailing;
        FSettings.WriteBool('view', 'highlightTrailing', FHighTrailing);
        Relight;
      end;
    mrHighWord:
      begin
        FHighWord := not FHighWord;
        FSettings.WriteBool('view', 'highlightWord', FHighWord);
        Relight;
      end;
    mrSort, mrColumns, mrBigBook:
      begin
        // the library drawn again, the chosen cover kept on its book
        if mrSort = ARow then
          FLibOrder := TLibOrder((Ord(FLibOrder) + ADir + 5) mod 5)
        else if mrBigBook = ARow then
          FLibBig := not FLibBig
        else if FLibColumns = 0 then
        begin
          if ADir > 0 then
            FLibColumns := 3
          else
            FLibColumns := 12;
        end
        else
        begin
          FLibColumns := FLibColumns + ADir;
          if (FLibColumns < 3) or (FLibColumns > 12) then
            FLibColumns := 0;
        end;
        FSettings.WriteString('library', 'order', LowerCase(LIBORDER[FLibOrder]));
        FSettings.WriteInteger('library', 'columns', FLibColumns);
        FSettings.WriteBool('library', 'currentlarger', FLibBig);
        if (FLibSel >= 0) and (FLibSel <= High(FLib)) then
          W := FLib[FLibSel].FileName
        else
          W := '';
        FreeLibTextures(True);
        SortLibrary;
        for I := 0 to High(FLib) do
          if FLib[I].FileName = W then
            FLibSel := I;
        LayoutLibrary;
        LibScrollToSel(False);
      end;
  end;
  FDirty := True;
end;

procedure TReader.RowChoose(ARow: TMenuRow);
begin
  Log('menu: %s', [MENU_ROW_TEXT[ARow]]);
  if SubIndex(ARow) >= 0 then
  begin
    // a submenu: on the stack, its first row chosen
    SetLength(FMenuStack, Length(FMenuStack) + 1);
    FMenuStack[High(FMenuStack)].Menu := ARow;
    FMenuStack[High(FMenuStack)].Sel := 0;
  end
  else if RowValue(ARow) <> '' then
    RowStep(ARow, 1)   // chosen: the next value
  else
    case ARow of
      mrResume: CloseMenus;
      mrContents:
        begin
          OpenContents;
          FReturnToMenu := FOverlay = ovContents;
        end;
      mrControls:
        begin
          FOverlay := ovHelp;
          FReturnToMenu := True;
        end;
      mrAbout:
        begin
          FOverlay := ovAbout;
          FReturnToMenu := True;
        end;
      mrExit: FQuit := True;
      mrOpenBook:
        begin
          CloseMenus;
          OpenFromLibrary;
        end;
      mrLibrary: ShowLibrary;
      mrSignOut:
        begin
          CloseMenus;
          SignOutSite;
        end;
      mrLink:
        begin
          FSelSel := Ord(FLibKind);
          FOverlay := ovSelect;
          FReturnToMenu := True;
        end;
    end;
  FDirty := True;
end;

procedure TReader.OpenMenu;
begin
  SetLength(FMenuStack, 1);
  FMenuStack[0].Menu := mrNone;   // the page's, opened anew at its first row
  FMenuStack[0].Sel := 0;
  FReturnToMenu := False;
  FOverlay := ovMenu;
  FDirty := True;
end;

procedure TReader.CloseMenus;
begin
  FMenuStack := nil;
  FReturnToMenu := False;
  FOverlay := ovNone;
  FDirty := True;
end;

procedure TReader.MenuBack;
begin
  // a submenu shows the menu it was opened from, on its row; the page's
  // menu closes
  if Length(FMenuStack) > 1 then
    SetLength(FMenuStack, Length(FMenuStack) - 1)
  else
    CloseMenus;
  FDirty := True;
end;

procedure TReader.CloseOverlay;
begin
  // Contents, Controls, About: back to the menu they were chosen in, else
  // to the page
  if FReturnToMenu and (Length(FMenuStack) > 0) then
    FOverlay := ovMenu
  else
    CloseMenus;
  FReturnToMenu := False;
  FDirty := True;
end;

procedure TReader.MenuKey(ASym: Integer);
var
  Rows: TMenuRowArray;
  Lv: Integer;
begin
  // in a menu every key is the menu's: never the page's behind it
  Rows := MenuRowsOf(FMenuStack[High(FMenuStack)].Menu);
  Lv := High(FMenuStack);
  if Length(Rows) = 0 then
  begin
    MenuBack;
    Exit;
  end;
  FMenuStack[Lv].Sel := EnsureRange(FMenuStack[Lv].Sel, 0, High(Rows));
  case ASym of
    SDLK_UP: FMenuStack[Lv].Sel := (FMenuStack[Lv].Sel + High(Rows)) mod Length(Rows);
    SDLK_DOWN: FMenuStack[Lv].Sel := (FMenuStack[Lv].Sel + 1) mod Length(Rows);
    SDLK_HOME: FMenuStack[Lv].Sel := 0;
    SDLK_END: FMenuStack[Lv].Sel := High(Rows);
    SDLK_LEFT:
      if RowValue(Rows[FMenuStack[Lv].Sel]) <> '' then
        RowStep(Rows[FMenuStack[Lv].Sel], -1);
    SDLK_RIGHT:
      if RowValue(Rows[FMenuStack[Lv].Sel]) <> '' then
        RowStep(Rows[FMenuStack[Lv].Sel], 1);
    SDLK_RETURN, SDLK_KP_ENTER, SDLK_SPACE:
      RowChoose(Rows[FMenuStack[Lv].Sel]);
    SDLK_ESCAPE, SDLK_BACKSPACE:
      MenuBack;
    SDLK_m:
      CloseMenus;   // the Menu key closes everything
  end;
  FDirty := True;
end;

function TitleForBox(const ATitle: string; AFits: Boolean): string;
const
  CUTS: array[0..3] of string = (': ', ' - ', ' (', ' [');
var
  I, P, Best: Integer;
begin
  // a title too long for its box is cut at its subtitle first
  // (ui-design.md 6: "Magician: The Sunday Times..." is "Magician")
  Result := ATitle;
  if AFits then
    Exit;
  Best := 0;
  for I := 0 to High(CUTS) do
  begin
    P := Pos(CUTS[I], ATitle);
    if (P > 1) and ((Best = 0) or (P < Best)) then
      Best := P;
  end;
  if Best > 0 then
    Result := Copy(ATitle, 1, Best - 1);
end;

procedure TReader.DrawMenu;
var
  Th: TTheme;
  R: TSDL_Rect;
  Rows: TMenuRowArray;
  Px, RowH, TitleH, FootH, BoxW, BoxH, Shown, Top, I, Y, Lv, Sel, VW, TxtY: Integer;
  Title, V, Hint: string;
begin
  Th := GetTheme(FThemeIdx);
  SDL_SetRenderDrawBlendMode(FRenderer, SDL_BLENDMODE_BLEND);
  SetDrawRgb(FRenderer, 0, 120);
  R := SdlRect(0, 0, FOutW, FOutH);
  SDL_RenderFillRect(FRenderer, @R);
  SDL_SetRenderDrawBlendMode(FRenderer, SDL_BLENDMODE_NONE);
  Lv := High(FMenuStack);
  Rows := MenuRowsOf(FMenuStack[Lv].Menu);
  FMenuRows := Rows;
  SetLength(FMenuRects, Length(Rows));
  if Length(Rows) = 0 then
    Exit;
  Sel := EnsureRange(FMenuStack[Lv].Sel, 0, High(Rows));
  FMenuStack[Lv].Sel := Sel;
  // sizes step by step (FPC 3.2.2 -O2: no nested Min / Max - CLAUDE.md)
  Px := Round(FUiPx * 0.8);
  RowH := Round(Px * 2.1);
  TitleH := Round(Px * 2.4);
  if FTouch then
  begin
    // the HyperPixel: large words, rows tighter, so a page's menu (7 rows)
    // fits its 480 without scrolling
    Px := Round(FUiPx * 0.75);
    RowH := Round(Px * 1.75);
    if RowH < FTouchPx * 4 div 5 then
      RowH := FTouchPx * 4 div 5;   // a finger's row
    TitleH := Round(Px * 1.9);
  end;
  if Px < 14 then
    Px := 14;
  if FTouch then
    FootH := Px div 2
  else
    FootH := Round(Px * 1.9);
  // as wide as its widest row needs (its words and its value), 60 - 80 %
  // of the screen
  BoxW := 0;
  for I := 0 to High(Rows) do
  begin
    VW := UiWidth(MENU_ROW_TEXT[Rows[I]], Px, 4) + UiWidth('<  ' + RowValue(Rows[I]) + '  >', Px, 4) + 4 * Px;
    if VW > BoxW then
      BoxW := VW;
  end;
  BoxW := BoxWidth(BoxW);
  // rows shown: all (the aim is 8, none scrolling); a short screen scrolls
  Shown := Length(Rows);
  // (the aim's 8 rows fit the HyperPixel's 480: a finger cannot scroll a menu)
  while (Shown > 1) and (TitleH + Shown * RowH + FootH > FOutH - 8) do
    Dec(Shown);
  Top := 0;
  if Sel >= Shown then
    Top := Sel - Shown + 1;
  BoxH := TitleH + Shown * RowH + FootH;
  FMenuBox := SdlRect((FOutW - BoxW) div 2, (FOutH - BoxH) div 2, BoxW, BoxH);
  SetDrawRgb(FRenderer, Th.Menu);
  SDL_RenderFillRect(FRenderer, @FMenuBox);
  // the title: the book (cut at its subtitle when long), or the
  // submenu's row's words; under it the box's bar
  if (FMenuStack[Lv].Menu = mrNone) and FInLibrary then
  begin
    // the library's menu: titled with the cover chosen (state 2), else
    // the library
    if (FLibSel >= 0) and (FLibSel <= High(FLib)) then
      Title := FLib[FLibSel].Title
    else
      Title := 'Library : ' + LibName;
    Title := TitleForBox(Title, UiWidth(Title, Round(Px * 1.1), 5) <= BoxW - 2 * Px);
  end
  else if FMenuStack[Lv].Menu = mrNone then
  begin
    Title := FBook.Title;
    Title := TitleForBox(Title, UiWidth(Title, Round(Px * 1.1), 5) <= BoxW - 2 * Px);
  end
  else
    Title := MENU_ROW_TEXT[FMenuStack[Lv].Menu];
  DrawText(Title, FMenuBox.x + Px, FMenuBox.y + (TitleH - TTF_FontHeight(FFonts.Get(Round(Px * 1.1), 5))) div 2,
    Round(Px * 1.1), 5, Th.Fg, BoxW - 2 * Px);
  SetDrawRgb(FRenderer, Th.Accent);
  R := SdlRect(FMenuBox.x, FMenuBox.y + TitleH - 2, BoxW, 2);
  SDL_RenderFillRect(FRenderer, @R);
  for I := 0 to High(Rows) do
    FMenuRects[I] := SdlRect(0, 0, 0, 0);
  for I := Top to Top + Shown - 1 do
  begin
    Y := FMenuBox.y + TitleH + (I - Top) * RowH;
    R := SdlRect(FMenuBox.x, Y, BoxW, RowH);
    FMenuRects[I] := R;
    if I = Sel then
    begin
      SetDrawRgb(FRenderer, Th.MenuChosen);
      SDL_RenderFillRect(FRenderer, @R);
    end;
    TxtY := Y + (RowH - TTF_FontHeight(FFonts.Get(Px, 4))) div 2;
    V := RowValue(Rows[I]);
    if SubIndex(Rows[I]) >= 0 then
      V := '>'   // a submenu
    else if V <> '' then
      V := '<  ' + V + '  >';   // a value: Left / Right, a tap on its side
    VW := 0;
    if V <> '' then
    begin
      VW := UiWidth(V, Px, 4);
      DrawText(V, FMenuBox.x + BoxW - Px, TxtY, Px, 4, Th.Fg, 0, True);
    end;
    DrawText(MENU_ROW_TEXT[Rows[I]], FMenuBox.x + Px, TxtY, Px, 4, Th.Fg, BoxW - 3 * Px - VW);
  end;
  // the foot: the keys, for a keyboard (a finger needs none named)
  if not FTouch then
  begin
    Hint := 'Enter: choose   Left / Right: change   Esc: back';
    DrawText(Hint, FMenuBox.x + Px, FMenuBox.y + BoxH - FootH + (FootH - TTF_FontHeight(FFonts.Get(Round(Px * 0.8), 4))) div 2,
      Round(Px * 0.8), 4, Th.Dim, BoxW - 2 * Px);
  end;
end;

procedure TReader.DrawAbout;
var
  Th: TTheme;
  R: TSDL_Rect;
  Px, RowH, W, H, I: Integer;
  Lines: array[0..6] of string;
begin
  Th := GetTheme(FThemeIdx);
  SDL_SetRenderDrawBlendMode(FRenderer, SDL_BLENDMODE_BLEND);
  SetDrawRgb(FRenderer, 0, 120);
  R := SdlRect(0, 0, FOutW, FOutH);
  SDL_RenderFillRect(FRenderer, @R);
  SDL_SetRenderDrawBlendMode(FRenderer, SDL_BLENDMODE_NONE);
  Lines[0] := 'An Epubunum reader in Free Pascal for the Raspberry Pi';
  Lines[1] := 'Built ' + {$I %DATE%} + ' ' + {$I %TIME%} + ' with Free Pascal ' + {$I %FPCVERSION%} + ' for '
    + {$I %FPCTARGETCPU%};
  Lines[2] := Format('Menus: Epubunum''s revision %d; themes: revision %d', [MENU_REVISION, THEME_REVISION]);
  Lines[3] := 'Licences:';
  Lines[4] := '   SDL2, SDL2_ttf, SDL2_image - zlib licence';
  Lines[5] := '   libmpv - LGPL 2.1 or later; FFmpeg - LGPL';
  Lines[6] := '   DejaVu fonts - free (Bitstream Vera licence)';
  Px := Round(FUiPx * 0.7);
  if Px < 13 then
    Px := 13;
  RowH := Round(Px * 1.6);
  W := 0;
  for I := 0 to High(Lines) do
    if UiWidth(Lines[I], Px, 4) > W then
      W := UiWidth(Lines[I], Px, 4);
  W := BoxWidth(W + 2 * Px);
  H := RowH * (Length(Lines) + 2);
  FAboutBox := SdlRect((FOutW - W) div 2, (FOutH - H) div 2, W, H);
  SetDrawRgb(FRenderer, Th.Menu);
  SDL_RenderFillRect(FRenderer, @FAboutBox);
  DrawText('fpcReader ' + VERSION, FAboutBox.x + Px, FAboutBox.y + Px div 2, Round(Px * 1.1), 5, Th.Fg);
  for I := 0 to High(Lines) do
    DrawText(Lines[I], FAboutBox.x + Px, FAboutBox.y + RowH * (I + 1) + Px div 2, Px, 4, Th.Fg, W - 2 * Px);
end;

function InRect(const R: TSDL_Rect; X, Y: Integer): Boolean;
begin
  Result := (X >= R.x) and (X < R.x + R.w) and (Y >= R.y) and (Y < R.y + R.h);
end;

procedure TReader.FooterTap(X: Integer);
begin
  if not FTouch then
    TogglePlay   // the bar: play / pause
  else if X >= FOutW - FFooterH then
    TogglePlay
  else if (X >= FFooterH) and FHasSound and (FPlayer.Loaded <> '') and not FFollowing then
    BackToReading   // the bar says so
  else
    OpenMenu;
end;

procedure TReader.Tap(X, Y: Integer);
var
  I: Integer;
  R: TSDL_Rect;
begin
  case FOverlay of
    ovHelp, ovAbout:
      CloseOverlay;
    ovSelect:
      begin
        for I := 0 to High(FSelRects) do
          if InRect(FSelRects[I], X, Y) then
          begin
            FSelSel := I;
            SelectChoose(I);
            FDirty := True;
            Exit;
          end;
        if not InRect(FSelBox, X, Y) then
          CloseOverlay;
      end;
    ovPair:
      PairTap(X, Y);
    ovMenu:
      begin
        for I := 0 to High(FMenuRects) do
          if (I <= High(FMenuRows)) and InRect(FMenuRects[I], X, Y) then
          begin
            FMenuStack[High(FMenuStack)].Sel := I;
            R := FMenuRects[I];
            // a value row: a tap on its value's left side steps it down,
            // on its right side up; on its words, the next value
            if (RowValue(FMenuRows[I]) <> '') and (SubIndex(FMenuRows[I]) < 0)
              and (X >= R.x + R.w * 11 div 20) and (X < R.x + R.w * 31 div 40) then
              RowStep(FMenuRows[I], -1)
            else
              RowChoose(FMenuRows[I]);
            FDirty := True;
            Exit;
          end;
        if not InRect(FMenuBox, X, Y) then
          MenuBack;   // a tap beside the box: back
      end;
    ovContents:
      if not InRect(FTocPanel, X, Y) then
        CloseOverlay
      else if (FTocRowH > 0) and (Y >= FTocRowY0) then
      begin
        // a row: as Enter on it
        I := (Y - FTocRowY0) div FTocRowH;
        if (I < FTocRows) and (FTocTop + I <= High(FBook.Toc)) then
        begin
          FTocSel := FTocTop + I;
          ContentsKey(SDLK_RETURN);
        end;
      end;
  else
    if FInLibrary then
      LibraryTap(X, Y)
    else if Y < FOutH - FFooterH then
    begin
      I := FPage.WordAt(X, Y);
      if I >= 0 then
        PlayFromWord(I + FBook.Documents[FDoc].FirstWord);
    end
    else
      FooterTap(X);
  end;
  FDirty := True;
end;

procedure TReader.Render;
var
  Th: TTheme;
  R: TSDL_Rect;
  Px, W: Integer;
begin
  Th := GetTheme(FThemeIdx);
  if FInLibrary then
    DrawLibrary
  else
  begin
    SetDrawRgb(FRenderer, Th.Bg);
    SDL_RenderClear(FRenderer);
    FPage.Draw(0);
    DrawFooter;
  end;
  if FOverlay = ovContents then
    DrawContents
  else if FOverlay = ovHelp then
    DrawHelp
  else if FOverlay = ovMenu then
    DrawMenu
  else if FOverlay = ovAbout then
    DrawAbout
  else if FOverlay = ovSelect then
    DrawSelect
  else if FOverlay = ovPair then
    DrawPair;
  if (FToast <> '') and (SDL_GetTicks() < FToastUntil) then
  begin
    Px := Max(14, Round(FUiPx * 0.7));
    W := UiWidth(FToast, Px, 4) + 2 * Px;
    SetDrawRgb(FRenderer, Th.Fg);
    if FInLibrary then
      R := SdlRect((FOutW - W) div 2, FOutH - 3 * Px, W, Round(Px * 1.9))
    else
      R := SdlRect((FOutW - W) div 2, FOutH - FFooterH - 3 * Px, W, Round(Px * 1.9));
    SDL_RenderFillRect(FRenderer, @R);
    DrawText(FToast, R.x + Px, R.y + Round(Px * 0.35), Px, 4, Th.Bg);
  end
  else
    FToast := '';
end;

procedure TReader.SaveShot(const AFile: string);
var
  Buf: TBytes;
  F: TFileStream;
  Hdr: string;
begin
  Buf := nil;
  SetLength(Buf, FPhysW * FPhysH * 3);
  if SDL_RenderReadPixels(FRenderer, nil, SDL_PIXELFORMAT_RGB24, @Buf[0], FPhysW * 3) <> 0 then
  begin
    Log('screenshot: %s', [SDL_GetError()]);
    Exit;
  end;
  F := TFileStream.Create(AFile, fmCreate);
  try
    Hdr := Format('P6'#10'%d %d'#10'255'#10, [FPhysW, FPhysH]);
    F.WriteBuffer(Hdr[1], Length(Hdr));
    F.WriteBuffer(Buf[0], Length(Buf));
  finally
    F.Free;
  end;
  Log('screenshot: ' + AFile);
end;

procedure TReader.GrabScreen;
var
  Buf, Up: TBytes;
  W, H, X, Y, SX, SY, R: Integer;
  Name: string;
  Surf: PSDL_Surface;
  Head: PSDL_SurfaceHead;
  F: TFileStream;
  Hdr: string;
  Rw: PSDL_RWops;
  Done: Boolean;
begin
  // kill -USR1 (GGrab): the screen as drawn, UPRIGHT (the drawing's own
  // FOutW x FOutH, turned back from the panel), a PNG in the log's folder
  // (else a PPM) - seen from another machine without touching the device
  // (the owner 15:16 on the Zero: "I feel a bit scared moving the thing
  // around ... How can I grab?")
  Buf := nil;
  SetLength(Buf, FPhysW * FPhysH * 3);
  if SDL_RenderReadPixels(FRenderer, nil, SDL_PIXELFORMAT_RGB24, @Buf[0], FPhysW * 3) <> 0 then
  begin
    Log('grab: %s', [SDL_GetError()]);
    Exit;
  end;
  R := Round(FRotate) mod 360;
  if R < 0 then
    Inc(R, 360);
  if (R = 90) or (R = 270) then
  begin
    W := FPhysH;
    H := FPhysW;
  end
  else
  begin
    W := FPhysW;
    H := FPhysH;
  end;
  Up := nil;
  SetLength(Up, W * H * 3);
  for Y := 0 to H - 1 do
    for X := 0 to W - 1 do
    begin
      // the drawing's (X, Y) on the panel: turned R degrees clockwise
      case R of
        90:
          begin
            SX := FPhysW - 1 - Y;
            SY := X;
          end;
        180:
          begin
            SX := FPhysW - 1 - X;
            SY := FPhysH - 1 - Y;
          end;
        270:
          begin
            SX := Y;
            SY := FPhysH - 1 - X;
          end;
      else
        SX := X;
        SY := Y;
      end;
      Move(Buf[(SY * FPhysW + SX) * 3], Up[(Y * W + X) * 3], 3);
    end;
  Name := ExtractFilePath(LogPath) + FormatDateTime('"screen-"yyyymmdd-hhnnss', Now);
  Done := False;
  if Assigned(IMG_SavePNG_RW) then
  begin
    Surf := SDL_CreateRGBSurfaceWithFormat(0, W, H, 24, SDL_PIXELFORMAT_RGB24);
    if Surf <> nil then
    begin
      Head := PSDL_SurfaceHead(Surf);
      for Y := 0 to H - 1 do
        Move(Up[Y * W * 3], PByte(Head^.pixels)[Y * Head^.pitch], W * 3);
      Rw := SDL_RWFromFile(PAnsiChar(AnsiString(Name + '.png')), 'wb');
      if Rw <> nil then
        Done := IMG_SavePNG_RW(Surf, Rw, 1) = 0;
      SDL_FreeSurface(Surf);
      if Done then
        Name := Name + '.png';
    end;
  end;
  if not Done then
  begin
    Name := Name + '.ppm';
    F := TFileStream.Create(Name, fmCreate);
    try
      Hdr := Format('P6'#10'%d %d'#10'255'#10, [W, H]);
      F.WriteBuffer(Hdr[1], Length(Hdr));
      F.WriteBuffer(Up[0], Length(Up));
    finally
      F.Free;
    end;
  end;
  Log('grab: %s (%dx%d)', [Name, W, H]);
end;

{ ---- a book entered and left; the library (Epubunum's ui-design 1, 3) ---- }

function TReader.EnterBook(const AFile: string; AStartWord: Integer; APlay: Boolean): Boolean;
var
  StartWord: Integer;
begin
  // opens AFile and shows it at its place (or AStartWord); False (said in
  // the log and a toast) when it cannot be opened
  Result := False;
  if FBook <> nil then
    CloseBook;
  try
    OpenBook(AFile);
  except
    on E: Exception do
    begin
      Log(AFile + ': ' + E.Message);
      Toast(ExtractFileName(AFile) + ': ' + E.Message);
      FreeAndNil(FBook);
      Exit;
    end;
  end;
  FInLibrary := False;
  FreeLibTextures(True);
  CloseMenus;
  Resized;
  // a book read: the library's Recent order, its double cover (3.3)
  FSettings.WriteInteger('recent', FBookFile, DateTimeToUnix(Now));
  FLibCurrent := FBookFile;
  StartWord := AStartWord;
  if StartWord < 0 then
    StartWord := FSettings.ReadInteger('places', FBookKey, -1);
  if (StartWord >= 0) and (StartWord < FBook.WordCount) then
  begin
    FPlaceWord := StartWord;
    Log('place: word %d', [StartWord]);
    ShowWord(StartWord);
    ShowPlace;
  end
  else if Length(FBook.Documents) > 0 then
    ShowDocument(0, -1);
  // the keys, once: nothing on the screen says they are there
  if not FSettings.ReadBool('view', 'keysshown', False) then
  begin
    FOverlay := ovHelp;
    FSettings.WriteBool('view', 'keysshown', True);
  end;
  if FPlayer <> nil then
    FPlayer.SetSpeed(FSpeed);
  if APlay then
  begin
    if AStartWord >= 0 then
      PlayFromWord(AStartWord)
    else
      TogglePlay;
  end;
  FDirty := True;
  Result := True;
end;

procedure TReader.CloseBook;
begin
  // the place kept, the sound stopped, the book let go
  if FBook = nil then
    Exit;
  SavePlace;
  if FPlayer <> nil then
    FPlayer.Stop;
  CloseMenus;
  FPage.SetHighlight(-1, -1, -1, -1);
  FPage.SetDocument(nil);
  FPage.CoverPath := '';
  FreeAndNil(FLayout);
  Log('closed %s', [ExtractFileName(FBookFile)]);
  FreeAndNil(FBook);
  FDoc := -1;
  FReadingWord := -1;
  FPlaceWord := -1;
  FWordClip := nil;
  FClipFirst := nil;
  FClipLast := nil;
  FTocWords := nil;
  FLastClipOfAudio.Clear;
  FSentDoc := -1;
  FHasSound := False;
  FFollowing := True;
  FLastHighlightKey := -1;
  SDL_SetWindowTitle(FWindow, PAnsiChar('fpcReader ' + VERSION));
end;

procedure TReader.ShowLibrary;
begin
  // back from a book: the book just read is the cover chosen (3.5)
  if FBook <> nil then
  begin
    FLibWant := FBookFile;
    CloseBook;
  end
  else if FLibWant = '' then
    FLibWant := FLibCurrent;
  FInLibrary := True;
  CloseMenus;
  Resized;
  StartScan;
  FDirty := True;
end;

procedure TReader.StartScan;
var
  Extra, NoFolders: TStringList;
  I, J: Integer;
  Remote: TLibBookArray;
  Servers: TLinkServerInfoArray;
  B: TLibBook;
  SR: TSearchRec;
begin
  // the books read before, wherever they are, as well as the Books folders
  if FLibScan <> nil then
  begin
    FLibRescan := True;   // again when this one ends
    Exit;
  end;
  FLibRescan := False;
  if FLibKind = lkPrivate then
  begin
    // Private (ui-design-1 1, 7): every paired BookManager's books on one
    // shelf; one not reachable now shows its books faint
    Remote := nil;
    if GLink <> nil then
      Servers := GLink.Snapshot
    else
      Servers := nil;
    for I := 0 to High(Servers) do
      if Servers[I].Paired then
        for J := 0 to High(Servers[I].Books) do
        begin
          B := Default(TLibBook);
          B.Remote := True;
          B.FileName := LinkBookName(Servers[I].Id, Servers[I].Books[J].Path);
          B.Key := RemoteKeyOf(B.FileName, Servers[I].Books[J].Path, Servers[I].Books[J].Size);
          B.Title := ChangeFileExt(Servers[I].Books[J].Name, '');
          B.ServerShown := Servers[I].Shown;
          B.Size := Servers[I].Books[J].Size;
          B.Available := Servers[I].Reachable;
          // bookmanagerd on this machine: its file is read, not streamed
          // (the owner 01:55; ui-design-1 rules 2 and 4)
          if Servers[I].Local and (FindFirst(Servers[I].Books[J].Path, faAnyFile, SR) = 0) then
          begin
            if SR.Size = B.Size then
              B.LocalCopy := Servers[I].Books[J].Path;
            FindClose(SR);
          end;
          SetLength(Remote, Length(Remote) + 1);
          Remote[High(Remote)] := B;
        end;
    NoFolders := TStringList.Create;
    try
      FLibScanTicks := GetTickCount64;
      FLibScan := TLibraryScan.Create(NoFolders, NoFolders, FCacheDir, Remote);
    finally
      NoFolders.Free;
    end;
    Exit;
  end;
  // the Books folder made when it is not there, as the Delphi reader does:
  // somewhere to put books
  for I := 0 to FLibFolders.Count - 1 do
    if (FLibFolders[I] = DefaultBooksFolder) and not DirectoryExists(FLibFolders[I]) then
      ForceDirectories(FLibFolders[I]);
  Extra := TStringList.Create;
  try
    FSettings.ReadSection('recent', Extra);
    for I := 0 to Extra.Count - 1 do
      if (FLibCurrent = '') or (FSettings.ReadInteger('recent', Extra[I], 0)
        > FSettings.ReadInteger('recent', FLibCurrent, 0)) then
        FLibCurrent := Extra[I];
    FLibScanTicks := GetTickCount64;
    FLibScan := TLibraryScan.Create(FLibFolders, Extra, FCacheDir, nil);
  finally
    Extra.Free;
  end;
end;

procedure TReader.PollScan;
var
  I, J: Integer;
  Want: string;
begin
  // the scan finished: its books, in their order, the right one chosen
  if (FLibScan = nil) or (FLibScan.Finished = 0) then
    Exit;
  FLibScan.WaitFor;
  if (FLibSel >= 0) and (FLibSel <= High(FLib)) and (FLibWant = '') then
    Want := FLib[FLibSel].FileName   // the library drawn again: the cover stays on its book
  else
    Want := FLibWant;
  FreeLibTextures(True);
  FLib := FLibScan.Books;
  if FLibKind = lkPrivate then
    Log('library: Private - %d book%s (%d read now, the rest from the cache) in %d ms',
      [Length(FLib), BoolToStr(Length(FLib) = 1, '', 's'), FLibScan.Fresh, GetTickCount64 - FLibScanTicks])
  else
    Log('library: Downloaded - %d book%s (%d read now, the rest from the cache) in %d ms; folders %s',
      [Length(FLib), BoolToStr(Length(FLib) = 1, '', 's'), FLibScan.Fresh, GetTickCount64 - FLibScanTicks,
       FLibFolders.DelimitedText]);
  FreeAndNil(FLibScan);
  for I := 0 to High(FLib) do
  begin
    FLib[I].LastOpen := FSettings.ReadInteger('recent', FLib[I].FileName, 0);
    // a Private book read from its file here is kept in [recent] by the
    // file's name (OpenFromLibrary): the later of the two (0.0.20 on the
    // Pi 5: the book just closed was neither first nor larger)
    if (FLib[I].LocalCopy <> '') and (FSettings.ReadInteger('recent', FLib[I].LocalCopy, 0) > FLib[I].LastOpen) then
      FLib[I].LastOpen := FSettings.ReadInteger('recent', FLib[I].LocalCopy, 0);
  end;
  DropEditions;
  // started in Private: the current book is the one read last of it
  if FLibCurrent = '' then
  begin
    J := -1;
    for I := 0 to High(FLib) do
      if (FLib[I].LastOpen > 0) and ((J < 0) or (FLib[I].LastOpen > FLib[J].LastOpen)) then
        J := I;
    if J >= 0 then
      FLibCurrent := FLib[J].FileName;
  end;
  SortLibrary;
  FLibSel := 0;
  for I := 0 to High(FLib) do
    if (FLib[I].FileName = Want) or ((FLib[I].LocalCopy <> '') and (FLib[I].LocalCopy = Want)) then
      FLibSel := I;
  FLibWant := '';
  LayoutLibrary;
  LibScrollToSel(False);
  FDirty := True;
  if FLibRescan then
    StartScan;   // the link changed while it ran
end;

function SortKey(const S: string): string;
begin
  // a title as it is sorted: without a leading The / A / An
  Result := LowerCase(Trim(S));
  if Copy(Result, 1, 4) = 'the ' then
    Delete(Result, 1, 4)
  else if Copy(Result, 1, 2) = 'a ' then
    Delete(Result, 1, 2)
  else if Copy(Result, 1, 3) = 'an ' then
    Delete(Result, 1, 3);
end;

procedure TReader.SortLibrary;
var
  I, J: Integer;
  T: TLibBook;

  function Before(const A, B: TLibBook): Boolean;
  var
    KA, KB: string;
  begin
    case FLibOrder of
      loRecent:
        if A.LastOpen <> B.LastOpen then
          Exit(A.LastOpen > B.LastOpen);
      loAuthor:
        begin
          KA := LowerCase(A.AuthorSort);
          if KA = '' then
            KA := LowerCase(A.Author);
          KB := LowerCase(B.AuthorSort);
          if KB = '' then
            KB := LowerCase(B.Author);
          if KA <> KB then
            Exit(KA < KB);
        end;
      loYear:
        if Copy(A.Date, 1, 4) <> Copy(B.Date, 1, 4) then
          Exit(Copy(A.Date, 1, 4) < Copy(B.Date, 1, 4));
      loGenre:
        if LowerCase(A.Subject) <> LowerCase(B.Subject) then
          Exit(LowerCase(A.Subject) < LowerCase(B.Subject));
    end;
    Result := SortKey(A.Title) < SortKey(B.Title);
  end;

begin
  // an insertion sort: a library is hundreds of books, not millions
  for I := 1 to High(FLib) do
  begin
    T := FLib[I];
    J := I - 1;
    while (J >= 0) and Before(T, FLib[J]) do
    begin
      FLib[J + 1] := FLib[J];
      Dec(J);
    end;
    FLib[J + 1] := T;
  end;
  // the book read last, larger, first (3.3) - in every order
  if FLibBig then
    for I := 1 to High(FLib) do
      if IsLibCurrent(FLib[I]) then
      begin
        T := FLib[I];
        for J := I downto 1 do
          FLib[J] := FLib[J - 1];
        FLib[0] := T;
        Break;
      end;
end;

procedure TReader.LayoutLibrary;
var
  Cols, C1, C2, CellW, CellH, I, R, C, Y0: Integer;
  Big: Boolean;
  Used: array of Boolean;   // the first two rows' cells taken
begin
  // the grid (3.1 - 3.4): the columns by the screen's shape - round(8 x
  // (W / H) / (16 / 9)), no more than leave each 230 wide, at least 3; a
  // touch screen one per four of its words' sizes; a cover 1 wide by 1.5
  // high, the gaps about 16; the book read last 2 x 2 at the top left
  FLibBarH := Round(FUiPx * 2.2);
  if FTouch and (FLibBarH < FTouchPx) then
    FLibBarH := FTouchPx;
  FLibGap := Round(FUiPx * 0.8);
  if FLibColumns > 0 then
    Cols := FLibColumns
  else if FTouch then
    Cols := FOutW div (FUiPx * 4)
  else
  begin
    C1 := Round(8 * (FOutW / Max(1, FOutH - FLibBarH)) / (16 / 9));
    C2 := FOutW div 230;
    Cols := C1;
    if C2 < Cols then
      Cols := C2;
  end;
  if Cols < 3 then
    Cols := 3;
  CellW := (FOutW - FLibGap * (Cols + 1)) div Cols;
  if CellW < 8 then
    CellW := 8;
  CellH := CellW * 3 div 2;
  Big := FLibBig and (Length(FLib) > 1) and IsLibCurrent(FLib[0]);
  SetLength(FLibRects, Length(FLib));
  Used := nil;
  SetLength(Used, 2 * Cols);
  for I := 0 to High(Used) do
    Used[I] := False;
  I := 0;
  if Big then
  begin
    FLibRects[0] := SdlRect(FLibGap, FLibGap, 2 * CellW + FLibGap, 2 * CellH + FLibGap);
    Used[0] := True;
    Used[1] := True;
    Used[Cols] := True;
    Used[Cols + 1] := True;
    I := 1;
  end;
  R := 0;
  C := 0;
  while I <= High(FLib) do
  begin
    if (R < 2) and Used[R * Cols + C] then
    begin
      Inc(C);
      if C >= Cols then
      begin
        C := 0;
        Inc(R);
      end;
      Continue;
    end;
    Y0 := FLibGap + R * (CellH + FLibGap);
    FLibRects[I] := SdlRect(FLibGap + C * (CellW + FLibGap), Y0, CellW, CellH);
    Inc(I);
    Inc(C);
    if C >= Cols then
    begin
      C := 0;
      Inc(R);
    end;
  end;
  FLibContentH := FLibGap;
  for I := 0 to High(FLibRects) do
    if FLibRects[I].y + FLibRects[I].h + FLibGap > FLibContentH then
      FLibContentH := FLibRects[I].y + FLibRects[I].h + FLibGap;
end;

function TReader.LibAnimate: Boolean;
var
  D: Double;
begin
  D := FLibTarget - FLibScroll;
  if Abs(D) < 0.5 then
  begin
    FLibScroll := FLibTarget;
    Exit(False);
  end;
  FLibScroll := FLibScroll + D * 0.25;
  Result := True;
end;

procedure TReader.LibScrollToSel(ASmooth: Boolean);
var
  ViewH: Integer;
  R: TSDL_Rect;
  T: Double;
begin
  // just enough to keep the whole chosen cover and its frame in view (3.5)
  ViewH := FOutH - FLibBarH;
  T := FLibTarget;
  if (FLibSel >= 0) and (FLibSel <= High(FLibRects)) then
  begin
    R := FLibRects[FLibSel];
    if (R.y - FLibGap < T) or (R.h + 2 * FLibGap > ViewH) then
      T := R.y - FLibGap   // above, or taller than the view: its top
    else if R.y + R.h + FLibGap > T + ViewH then
      T := R.y + R.h + FLibGap - ViewH;
  end;
  T := EnsureRange(T, 0, Max(0, FLibContentH - ViewH));
  FLibTarget := T;
  if not ASmooth then
    FLibScroll := T;
end;

procedure TReader.LibCoverTex(I: Integer);
var
  S: PSDL_Surface;
begin
  // a cover's thumbnail onto the screen when it is first seen
  if FLib[I].TexTried then
    Exit;
  FLib[I].TexTried := True;
  if FLib[I].Thumb = '' then
    Exit;
  if SameText(ExtractFileExt(FLib[I].Thumb), '.bmp') then
    S := SDL_LoadBMP_RW(SDL_RWFromFile(PAnsiChar(FLib[I].Thumb), 'rb'), 1)
  else if Assigned(IMG_Load_RW) then
    S := IMG_Load_RW(SDL_RWFromFile(PAnsiChar(FLib[I].Thumb), 'rb'), 1)
  else
    S := nil;
  if S = nil then
    Exit;
  FLib[I].Tex := SDL_CreateTextureFromSurface(FRenderer, S);
  SDL_FreeSurface(S);
  if FLib[I].Tex <> nil then
    SDL_QueryTexture(FLib[I].Tex, nil, nil, @FLib[I].TexW, @FLib[I].TexH);
end;

procedure TReader.FreeLibTextures(AAll: Boolean);
var
  I, ViewH: Integer;
begin
  // all; or those more than a screen away (the Zero's memory is small)
  ViewH := FOutH - FLibBarH;
  for I := 0 to High(FLib) do
    if (FLib[I].Tex <> nil) and (AAll or (I > High(FLibRects))
      or (FLibRects[I].y + FLibRects[I].h < FLibScroll - ViewH)
      or (FLibRects[I].y > FLibScroll + 2 * ViewH)) then
    begin
      SDL_DestroyTexture(FLib[I].Tex);
      FLib[I].Tex := nil;
      FLib[I].TexTried := False;
    end;
end;

procedure TReader.LibBadge(const R: TSDL_Rect; const AText: string);
var
  Th: TTheme;
  B: TSDL_Rect;
  Px, W: Integer;
begin
  // a cover's label (ui-design-1 3.6): a tab at its foot, on the menu's colour
  Th := GetTheme(FThemeIdx);
  Px := EnsureRange(R.w div 11, 11, Round(FUiPx * 0.7));
  W := UiWidth(AText, Px, 4) + Px;
  if W > R.w then
    W := R.w;
  B := SdlRect(R.x + R.w - W, R.y + R.h - Round(Px * 1.6), W, Round(Px * 1.6));
  SetDrawRgb(FRenderer, Th.Menu);
  SDL_RenderFillRect(FRenderer, @B);
  DrawText(AText, B.x + Px div 2, B.y + (B.h - TTF_FontHeight(FFonts.Get(Px, 4))) div 2, Px, 4, Th.Fg, W - Px);
end;

procedure TReader.DrawLibrary;
var
  Th: TTheme;
  R, D: TSDL_Rect;
  I, Top, Px, Made, Ico, Fr, Lines, L, P: Integer;
  Title, Rest, Line1: string;
  K: Double;
begin
  Th := GetTheme(FThemeIdx);
  SetDrawRgb(FRenderer, Th.Bg);
  SDL_RenderClear(FRenderer);
  Px := Round(FUiPx * 0.7);
  if Px < 12 then
    Px := 12;
  Made := 0;
  Top := FLibBarH - Round(FLibScroll);
  for I := 0 to High(FLib) do
  begin
    if I > High(FLibRects) then
      Break;
    R := FLibRects[I];
    R.y := R.y + Top;
    if (R.y + R.h < FLibBarH) or (R.y > FOutH) then
      Continue;
    // two thumbnails a frame at most: the window never waits for covers
    if not FLib[I].TexTried and (Made < 2) then
    begin
      LibCoverTex(I);
      Inc(Made);
    end;
    if not FLib[I].TexTried then
      FRedraw := True;   // more covers next frame
    if FLib[I].Tex <> nil then
    begin
      // fitted inside its space, at the bottom of it
      K := Min(R.w / Max(1, FLib[I].TexW), R.h / Max(1, FLib[I].TexH));
      D.w := Round(FLib[I].TexW * K);
      D.h := Round(FLib[I].TexH * K);
      D.x := R.x + (R.w - D.w) div 2;
      D.y := R.y + R.h - D.h;
      SDL_RenderCopy(FRenderer, FLib[I].Tex, nil, @D);
    end
    else
    begin
      // no picture: the title and the author on a plain cover, in words
      // sized by the cover (an eighth of its width)
      SetDrawRgb(FRenderer, Th.Menu);
      SDL_RenderFillRect(FRenderer, @R);
      Px := EnsureRange(R.w div 8, 12, Round(FUiPx * 0.9));
      Rest := FLib[I].Title;
      Lines := Max(1, (R.h div 2) div Round(Px * 1.3));
      for L := 0 to Lines - 1 do
      begin
        if Rest = '' then
          Break;
        // as many words as fit the line
        Line1 := Rest;
        while (UiWidth(Line1, Px, 5) > R.w - Px) and (Pos(' ', Line1) > 0) do
        begin
          P := Length(Line1);
          while (P > 1) and (Line1[P] <> ' ') do
            Dec(P);
          Line1 := Copy(Line1, 1, P - 1);
        end;
        Rest := Trim(Copy(Rest, Length(Line1) + 1, MaxInt));
        if (L = Lines - 1) and (Rest <> '') then
          Line1 := Line1 + ' ' + Rest;
        DrawText(Line1, R.x + Px div 2, R.y + Px div 2 + L * Round(Px * 1.3), Px, 5, Th.Fg, R.w - Px);
      end;
      DrawText(FLib[I].Author, R.x + Px div 2, R.y + R.h - Round(Px * 1.6), Round(Px * 0.85), 4, Th.Dim, R.w - Px);
    end;
    if FLib[I].Failed <> '' then
      DrawText('Cannot be read', R.x + 6, R.y + R.h div 2, 12, 4, Th.Dim, R.w - 12);
    if FLib[I].Remote and not FLib[I].Available and (FLib[I].LocalCopy = '') then
    begin
      // a book that cannot be read now: faint, "Unavailable" (ui-design-1 6a)
      SDL_SetRenderDrawBlendMode(FRenderer, SDL_BLENDMODE_BLEND);
      SetDrawRgb(FRenderer, Th.Bg, 170);
      SDL_RenderFillRect(FRenderer, @R);
      SDL_SetRenderDrawBlendMode(FRenderer, SDL_BLENDMODE_NONE);
      LibBadge(R, 'Unavailable');
    end
    else if FLib[I].Remote and (FLib[I].LocalCopy <> '') then
      LibBadge(R, 'Downloaded');   // a file on this machine: read from it (rules 2, 4)
    if I = FLibSel then
    begin
      // the chosen cover's frame (the theme's coverFrame)
      Fr := Max(3, FUiPx div 6);
      SetDrawRgb(FRenderer, THEMES[FThemeIdx].CoverFrame);
      D := SdlRect(R.x - Fr - 2, R.y - Fr - 2, R.w + 2 * Fr + 4, Fr);
      SDL_RenderFillRect(FRenderer, @D);
      D := SdlRect(R.x - Fr - 2, R.y + R.h + 2, R.w + 2 * Fr + 4, Fr);
      SDL_RenderFillRect(FRenderer, @D);
      D := SdlRect(R.x - Fr - 2, R.y - 2, Fr, R.h + 4);
      SDL_RenderFillRect(FRenderer, @D);
      D := SdlRect(R.x + R.w + 2, R.y - 2, Fr, R.h + 4);
      SDL_RenderFillRect(FRenderer, @D);
    end;
  end;
  FreeLibTextures(False);
  // the library's title (1, THE TITLE): "Library : Downloaded - N Books"
  SetDrawRgb(FRenderer, Th.Bar);
  R := SdlRect(0, 0, FOutW, FLibBarH);
  SDL_RenderFillRect(FRenderer, @R);
  Px := Round(FUiPx * 0.8);
  L := Px;
  if FTouch then
  begin
    Ico := FLibBarH * 2 div 5;
    DrawIcon(0, (FLibBarH - Ico) div 2, (FLibBarH - Ico) div 2, Ico, Th.Fg);
    L := FLibBarH;
  end;
  Title := Format('Library : %s - %d Book%s', [LibName, Length(FLib), BoolToStr(Length(FLib) = 1, '', 's')]);
  if (FLibScan <> nil) and (Length(FLib) = 0) then
    Title := 'Library : ' + LibName;
  if FTouch then
    DrawText(Title, L, (FLibBarH - TTF_FontHeight(FFonts.Get(Px, 5))) div 2, Px, 5, Th.Fg, FOutW - L - Px)
  else
    DrawText(Title, L, (FLibBarH - TTF_FontHeight(FFonts.Get(Px, 5))) div 2, Px, 5, Th.Fg, FOutW - L - 12 * Px);
  if not FTouch then
    DrawText('M: menu   Enter: open', FOutW - Px, (FLibBarH - TTF_FontHeight(FFonts.Get(Round(Px * 0.8), 4))) div 2,
      Round(Px * 0.8), 4, Th.Dim, 0, True);
  // an empty library says why (4)
  if (Length(FLib) = 0) and (FLibScan = nil) and (FLibKind = lkPrivate) then
  begin
    Px := Round(FUiPx * 0.8);
    DrawText('No books from Private yet.', FOutW div 10, FLibBarH + Px * 2, Round(Px * 1.2), 5, Th.Fg, FOutW * 8 div 10);
    DrawText('Private is the books of your own server (fpcBookManager), if installed.', FOutW div 10,
      FLibBarH + Px * 4, Px, 4, Th.Fg, FOutW * 8 div 10);
    DrawText('The menu''s Select library, then Private again: pair with it.', FOutW div 10,
      FLibBarH + Round(Px * 5.5), Px, 4, Th.Fg, FOutW * 8 div 10);
  end
  else if (Length(FLib) = 0) and (FLibScan = nil) then
  begin
    Px := Round(FUiPx * 0.8);
    DrawText('No books here yet.', FOutW div 10, FLibBarH + Px * 2, Round(Px * 1.2), 5, Th.Fg, FOutW * 8 div 10);
    DrawText('Downloaded is the .epub files in ' + FLibFolders.DelimitedText, FOutW div 10, FLibBarH + Px * 4,
      Px, 4, Th.Fg, FOutW * 8 div 10);
    DrawText('(and the books opened before). Put books there, or name a folder', FOutW div 10,
      FLibBarH + Round(Px * 5.5), Px, 4, Th.Fg, FOutW * 8 div 10);
    DrawText('in fpcreader.ini: [library] folders=', FOutW div 10, FLibBarH + Px * 7, Px, 4, Th.Fg, FOutW * 8 div 10);
  end;
  // the books being read: how far (6d), after a moment
  if (FLibScan <> nil) and (GetTickCount64 - FLibScanTicks > 300) then
  begin
    Px := Round(FUiPx * 0.75);
    R.w := BoxWidth(Px * 20);
    R.h := Px * 7;
    R.x := (FOutW - R.w) div 2;
    R.y := (FOutH - R.h) div 2;
    SetDrawRgb(FRenderer, Th.Menu);
    SDL_RenderFillRect(FRenderer, @R);
    DrawText('Getting books from ' + LibName, R.x + Px, R.y + Px, Round(Px * 1.1), 5, Th.Fg, R.w - 2 * Px);
    I := FLibScan.Found;
    DrawText(Format('Book %d of %d - %s', [Min(I, FLibScan.Done + 1), I, FLibScan.GetCurrent]),
      R.x + Px, R.y + Round(Px * 3), Px, 4, Th.Dim, R.w - 2 * Px);
    SetDrawRgb(FRenderer, Th.MenuChosen);
    D := SdlRect(R.x + Px, R.y + Round(Px * 5), R.w - 2 * Px, Px div 2 + 2);
    SDL_RenderFillRect(FRenderer, @D);
    SetDrawRgb(FRenderer, Th.Accent);
    if I > 0 then
      D.w := Round(D.w * FLibScan.Done / I)
    else
      D.w := 0;
    SDL_RenderFillRect(FRenderer, @D);
    FRedraw := True;
  end;
end;

procedure TReader.OpenFromLibrary;
begin
  if (FLibSel < 0) or (FLibSel > High(FLib)) then
    Exit;
  if FLib[FLibSel].Failed <> '' then
  begin
    Toast(FLib[FLibSel].Title + ': ' + FLib[FLibSel].Failed);
    Exit;
  end;
  if FLib[FLibSel].Remote and (FLib[FLibSel].LocalCopy <> '') then
  begin
    // the copy on the device is read first (ui-design-1 rule 4)
    Log('library: open %s - its file on this machine, %s', [FLib[FLibSel].FileName, FLib[FLibSel].LocalCopy]);
    if not EnterBook(FLib[FLibSel].LocalCopy, -1, False) then
      ShowLibrary;
    Exit;
  end;
  if FLib[FLibSel].Remote and not FLib[FLibSel].Available then
  begin
    Toast(FLib[FLibSel].ServerShown + ' is not reachable now');
    Exit;
  end;
  Log('library: open %s', [FLib[FLibSel].FileName]);
  if not EnterBook(FLib[FLibSel].FileName, -1, False) then
    ShowLibrary;   // it could not be opened: the library as it was
end;

procedure TReader.LibraryKey(ASym: Integer);
var
  I, Best, BestDy, BestDx, Dy, Dx, N: Integer;
  Cur: TSDL_Rect;

  procedure Vertical(ADown: Boolean);
  var
    J: Integer;
  begin
    // the cover in the next row up or down, nearest across
    Cur := FLibRects[FLibSel];
    Best := -1;
    BestDy := MaxInt;
    BestDx := MaxInt;
    for J := 0 to High(FLibRects) do
    begin
      if ADown then
        Dy := FLibRects[J].y - Cur.y
      else
        Dy := Cur.y - FLibRects[J].y;
      if Dy <= 0 then
        Continue;
      Dx := Abs((FLibRects[J].x + FLibRects[J].w div 2) - (Cur.x + Cur.w div 2));
      if (Dy < BestDy) or ((Dy = BestDy) and (Dx < BestDx)) then
      begin
        Best := J;
        BestDy := Dy;
        BestDx := Dx;
      end;
    end;
    if Best >= 0 then
      FLibSel := Best;
  end;

begin
  N := Length(FLib);
  if N = 0 then
    Exit;
  FLibSel := EnsureRange(FLibSel, 0, N - 1);
  case ASym of
    SDLK_LEFT: FLibSel := Max(0, FLibSel - 1);
    SDLK_RIGHT: FLibSel := Min(N - 1, FLibSel + 1);
    SDLK_UP: Vertical(False);
    SDLK_DOWN: Vertical(True);
    SDLK_PAGEDOWN:
      for I := 1 to Max(1, (FOutH - FLibBarH) div Max(1, FLibRects[Min(N - 1, 1 + Ord(N > 1))].h)) do
        Vertical(True);
    SDLK_PAGEUP:
      for I := 1 to Max(1, (FOutH - FLibBarH) div Max(1, FLibRects[Min(N - 1, 1 + Ord(N > 1))].h)) do
        Vertical(False);
    SDLK_HOME: FLibSel := 0;
    SDLK_END: FLibSel := N - 1;
    SDLK_RETURN, SDLK_KP_ENTER, SDLK_SPACE:
      begin
        OpenFromLibrary;
        Exit;
      end;
  end;
  LibScrollToSel(True);
  FDirty := True;
end;

procedure TReader.LibraryTap(X, Y: Integer);
var
  I: Integer;
  R: TSDL_Rect;
begin
  // the bar: the menu; a cover: that book opened (the mouse's rule, 3c)
  if Y < FLibBarH then
  begin
    OpenMenu;
    Exit;
  end;
  for I := 0 to High(FLibRects) do
  begin
    R := FLibRects[I];
    R.y := R.y + FLibBarH - Round(FLibScroll);
    if InRect(R, X, Y) then
    begin
      FLibSel := I;
      OpenFromLibrary;
      Exit;
    end;
  end;
end;

{ ---- the libraries: Select library; Private's pairing (Link-protocol 6a) ---- }

function TReader.LibName: string;
begin
  // the names (ui-design-1 1, THE NAMES)
  if FLibKind = lkPrivate then
    Result := 'Private'
  else
    Result := 'Downloaded';
end;

procedure TReader.SetLibKind(AKind: TLibKind);
begin
  // another library shown: its first cover chosen (3.5)
  CloseMenus;
  if AKind = FLibKind then
    Exit;
  FLibKind := AKind;
  if AKind = lkPrivate then
    FSettings.WriteString('library', 'shown', 'private')
  else
    FSettings.WriteString('library', 'shown', 'downloaded');
  FreeLibTextures(True);
  FLib := nil;
  FLibRects := nil;
  FLibSel := 0;
  FLibWant := '';
  FLibScroll := 0;
  FLibTarget := 0;
  Log('library: %s shown', [LibName]);
  StartScan;
  FDirty := True;
end;

procedure TReader.SelectChoose(AIdx: Integer);
var
  Servers: TLinkServerInfoArray;
  I: Integer;
  Known: Boolean;
begin
  if AIdx = 0 then
    SetLibKind(lkDownloaded)
  else
  begin
    // Private: shown when the reader knows any of its books or a pairing
    // (6c); with nothing of it known - or chosen again while shown - the
    // pairing panel, and the library shown stays (rule 5)
    Known := False;
    if GLink <> nil then
    begin
      Servers := GLink.Snapshot;
      for I := 0 to High(Servers) do
        if Servers[I].Paired then
          Known := True;
    end;
    if Known and (FLibKind <> lkPrivate) then
      SetLibKind(lkPrivate)
    else
      OpenPairPanel;
  end;
end;

procedure TReader.SelectKey(ASym: Integer);
begin
  case ASym of
    SDLK_UP, SDLK_DOWN: FSelSel := 1 - FSelSel;
    SDLK_RETURN, SDLK_KP_ENTER, SDLK_SPACE: SelectChoose(FSelSel);
    SDLK_ESCAPE, SDLK_BACKSPACE: CloseOverlay;
    SDLK_m: CloseMenus;
  end;
  FDirty := True;
end;

procedure TReader.DrawSelect;
const
  NAMES: array[0..1] of string = ('Downloaded', 'Private');
  LINES: array[0..1] of string = ('The books on this device', 'From your own server (if installed)');
var
  Th: TTheme;
  R: TSDL_Rect;
  Px, RowH, TitleH, I, W, H: Integer;
begin
  // Select library (ui-design-1 1): Downloaded, Private (Public: next)
  Th := GetTheme(FThemeIdx);
  SDL_SetRenderDrawBlendMode(FRenderer, SDL_BLENDMODE_BLEND);
  SetDrawRgb(FRenderer, 0, 120);
  R := SdlRect(0, 0, FOutW, FOutH);
  SDL_RenderFillRect(FRenderer, @R);
  SDL_SetRenderDrawBlendMode(FRenderer, SDL_BLENDMODE_NONE);
  Px := Round(FUiPx * 0.8);
  RowH := Round(Px * 3.2);
  if FTouch and (RowH < FTouchPx) then
    RowH := FTouchPx;
  TitleH := Round(Px * 2.4);
  W := BoxWidth(UiWidth(LINES[1], Round(Px * 0.8), 4) + 4 * Px);
  H := TitleH + 2 * RowH + Px;
  FSelBox := SdlRect((FOutW - W) div 2, (FOutH - H) div 2, W, H);
  SetDrawRgb(FRenderer, Th.Menu);
  SDL_RenderFillRect(FRenderer, @FSelBox);
  DrawText('Select library', FSelBox.x + Px, FSelBox.y + (TitleH - TTF_FontHeight(FFonts.Get(Round(Px * 1.1), 5))) div 2,
    Round(Px * 1.1), 5, Th.Fg, W - 2 * Px);
  SetDrawRgb(FRenderer, Th.Accent);
  R := SdlRect(FSelBox.x, FSelBox.y + TitleH - 2, W, 2);
  SDL_RenderFillRect(FRenderer, @R);
  SetLength(FSelRects, 2);
  for I := 0 to 1 do
  begin
    R := SdlRect(FSelBox.x, FSelBox.y + TitleH + I * RowH, W, RowH);
    FSelRects[I] := R;
    if I = FSelSel then
    begin
      SetDrawRgb(FRenderer, Th.MenuChosen);
      SDL_RenderFillRect(FRenderer, @R);
    end;
    if (I = Ord(FLibKind)) then
      DrawText(NAMES[I] + '  (shown)', R.x + Px, R.y + Px div 2, Px, 5, Th.Fg, W - 2 * Px)
    else
      DrawText(NAMES[I], R.x + Px, R.y + Px div 2, Px, 5, Th.Fg, W - 2 * Px);
    DrawText(LINES[I], R.x + Px, R.y + Round(Px * 1.75), Round(Px * 0.8), 4, Th.Dim, W - 2 * Px);
  end;
end;

procedure TReader.OpenPairPanel;
begin
  // "Get books from BookManager": the servers heard; one chosen is asked
  // for a code, which its admin program shows (6a)
  FOverlay := ovPair;
  FPairId := '';
  FPairCode := '';
  FPairMsg := '';
  FPairSel := 0;
  FPairJoin := FJoin <> nil;   // joining still: its code
  FDirty := True;
end;

function TReader.JoinRow: Boolean;
begin
  // the first way in (Link-protocol 6b, DECIDED): the link site's code,
  // offered first while no account has this reader
  Result := not FSiteClaimed;
end;

procedure TReader.StartJoin;
begin
  FPairJoin := True;
  FPairMsg := '';
  if FJoin <> nil then
    Exit;   // asked already: its code is shown
  Log('link site: joining - a code asked for');
  FJoin := TSiteJoin.Create(FReaderId, '', FSiteKey);
end;

procedure TReader.PollJoin;
var
  K, E: string;
  Claimed, Done: Boolean;
begin
  // the joining thread: its key kept as soon as it has one (a secret: not
  // logged), the account's answer taken
  EnterCriticalSection(FJoin.Lock);
  K := FJoin.Key;
  E := FJoin.Error;
  Claimed := FJoin.Claimed;
  Done := FJoin.Finished;
  LeaveCriticalSection(FJoin.Lock);
  if (K <> '') and (K <> FSiteKey) then
  begin
    FSiteKey := K;
    FSettings.WriteString('site', 'key', K);
    Log('link site: this reader is known to it now (its key kept)');
  end;
  if FOverlay = ovPair then
    FRedraw := True;
  if not Done then
    Exit;
  FJoin.WaitFor;
  FreeAndNil(FJoin);
  if Claimed then
  begin
    FSiteClaimed := True;
    FSettings.WriteBool('site', 'claimed', True);
    if GLink <> nil then
      GLink.SetSite(FSiteKey, True);
    Log('link site: joined to the account - its BookManagers are paired by ticket as they are heard');
    Toast('Joined your link.epubunum.com account');
    FPairJoin := False;
    FPairMsg := 'Joined: your BookManagers pair by themselves as they are heard';
  end
  else if E <> '' then
  begin
    Log('link site: joining - %s', [E]);
    FPairMsg := E;
  end;
  FDirty := True;
end;

procedure TReader.SignOutSite;
var
  Why: string;
  Ids: TStringList;
  I: Integer;
begin
  // Sign out (6b): release.php, then the pairings made by ticket forgotten
  // here (those made by a code stay)
  Why := SiteSignOut(FReaderId, FSiteKey);
  if Why <> '' then
  begin
    Log('link site: sign out - %s', [Why]);
    Toast('Not signed out: ' + Why);
    Exit;
  end;
  Ids := TStringList.Create;
  try
    FSettings.ReadSection('sitetokens', Ids);
    for I := 0 to Ids.Count - 1 do
    begin
      FSettings.DeleteKey('linktokens', Ids[I]);
      if GLink <> nil then
        GLink.Forget(Ids[I]);
    end;
    FSettings.EraseSection('sitetokens');
    FSiteClaimed := False;
    FSettings.WriteBool('site', 'claimed', False);
    if GLink <> nil then
      GLink.SetSite(FSiteKey, False);
    Log('link site: signed out; %d pairing(s) made by ticket forgotten', [Ids.Count]);
    Toast('Signed out of the link site');
  finally
    Ids.Free;
  end;
  if FInLibrary and (FLibKind = lkPrivate) then
    StartScan;
end;

procedure TReader.PairChoose(AIdx: Integer);
var
  Why: string;
begin
  // AIdx: the panel's row - the link site's first while not joined
  FPairSel := AIdx;
  if JoinRow then
  begin
    if AIdx = 0 then
    begin
      StartJoin;
      Exit;
    end;
    Dec(AIdx);
  end;
  if (AIdx < 0) or (AIdx > High(FPairList)) or (GLink = nil) then
    Exit;
  FPairSel := AIdx;
  if FPairList[AIdx].Paired then
  begin
    // paired already: its books
    SetLibKind(lkPrivate);
    CloseMenus;
    Exit;
  end;
  // the second way (6b): its 6-digit code - no account, no internet
  if FPairList[AIdx].Link < 2 then
  begin
    FPairMsg := FPairList[AIdx].Shown + ' needs updating';
    Exit;
  end;
  Why := GLink.AskPair(FPairList[AIdx].Id);
  if Why <> '' then
  begin
    FPairMsg := Why;
    Log('link: pairing with %s: %s', [FPairList[AIdx].Shown, Why]);
    Exit;
  end;
  FPairId := FPairList[AIdx].Id;
  FPairShown := FPairList[AIdx].Shown;
  FPairSel := AIdx + Ord(JoinRow);
  FPairCode := '';
  FPairMsg := '';
end;

procedure TReader.PairConfirm;
var
  Why, Token: string;
begin
  if (Length(FPairCode) <> 6) or (GLink = nil) then
    Exit;
  Why := GLink.ConfirmPair(FPairId, FPairCode, Token);
  if Why <> '' then
  begin
    FPairMsg := Why;
    FPairCode := '';
    Log('link: pairing with %s: %s', [FPairShown, Why]);
    Exit;
  end;
  // kept under the server's id (Link-protocol 6, zip 697)
  FSettings.WriteString('linktokens', FPairId, Token);
  Toast('Paired with ' + FPairShown);
  FPairId := '';
  SetLibKind(lkPrivate);
  CloseMenus;
  StartScan;
end;

procedure TReader.PairDigit(ADigit: Integer);
begin
  // a digit typed; -1 one taken back
  if ADigit < 0 then
    Delete(FPairCode, Length(FPairCode), 1)
  else if Length(FPairCode) < 6 then
    FPairCode := FPairCode + Chr(Ord('0') + ADigit);
  FPairMsg := '';
  FDirty := True;
end;

procedure TReader.PairKey(ASym: Integer);
begin
  if FPairJoin then
  begin
    // the site's code: only back (the joining goes on)
    case ASym of
      SDLK_ESCAPE, SDLK_BACKSPACE, SDLK_RETURN, SDLK_KP_ENTER:
        FPairJoin := False;
      SDLK_m: CloseMenus;
    end;
    FDirty := True;
    Exit;
  end;
  if FPairId <> '' then
  begin
    // the code: the digits (the number pad's too), Backspace, Enter; Esc
    // back to the list
    if (ASym >= Ord('0')) and (ASym <= Ord('9')) then
      PairDigit(ASym - Ord('0'))
    else if (ASym >= SDLK_KP_1) and (ASym <= SDLK_KP_9) then
      PairDigit(ASym - SDLK_KP_1 + 1)
    else if ASym = SDLK_KP_0 then
      PairDigit(0)
    else
      case ASym of
        SDLK_BACKSPACE: PairDigit(-1);
        SDLK_RETURN, SDLK_KP_ENTER: PairConfirm;
        SDLK_ESCAPE:
          begin
            FPairId := '';
            FPairMsg := '';
          end;
      end;
  end
  else
    case ASym of
      SDLK_UP: FPairSel := Max(0, FPairSel - 1);
      SDLK_DOWN: FPairSel := Min(High(FPairList) + Ord(JoinRow), FPairSel + 1);
      SDLK_RETURN, SDLK_KP_ENTER, SDLK_SPACE: PairChoose(FPairSel);
      SDLK_ESCAPE, SDLK_BACKSPACE: CloseOverlay;
      SDLK_m: CloseMenus;
    end;
  FDirty := True;
end;

procedure TReader.PairTap(X, Y: Integer);
var
  I: Integer;
begin
  if not InRect(FPairBox, X, Y) then
  begin
    // beside the box: back (a code to the list, the list to the menu)
    if FPairJoin then
      FPairJoin := False
    else if FPairId <> '' then
      FPairId := ''
    else
      CloseOverlay;
    Exit;
  end;
  if FPairJoin then
    Exit;
  if FPairId <> '' then
  begin
    // the keypad: 1 - 9, then Delete, 0, OK
    for I := 0 to High(FKeyRects) do
      if InRect(FKeyRects[I], X, Y) then
        case I of
          0..8: PairDigit(I + 1);
          9: PairDigit(-1);
          10: PairDigit(0);
          11: PairConfirm;
        end;
    Exit;
  end;
  for I := 0 to High(FPairRects) do
    if InRect(FPairRects[I], X, Y) then
    begin
      PairChoose(I);
      Exit;
    end;
end;

procedure TReader.DrawPair;
const
  KEYS: array[0..11] of string = ('1', '2', '3', '4', '5', '6', '7', '8', '9', 'Delete', '0', 'OK');
var
  Th: TTheme;
  R: TSDL_Rect;
  Px, RowH, TitleH, I, W, H, Y, KeyW, KeyH, G, N, Off: Integer;
  S, State, JCode, JSite, JStage: string;
  JLeft: QWord;
begin
  Th := GetTheme(FThemeIdx);
  SDL_SetRenderDrawBlendMode(FRenderer, SDL_BLENDMODE_BLEND);
  SetDrawRgb(FRenderer, 0, 120);
  R := SdlRect(0, 0, FOutW, FOutH);
  SDL_RenderFillRect(FRenderer, @R);
  SDL_SetRenderDrawBlendMode(FRenderer, SDL_BLENDMODE_NONE);
  if GLink <> nil then
    FPairList := GLink.Snapshot
  else
    FPairList := nil;
  Px := Round(FUiPx * 0.8);
  TitleH := Round(Px * 2.4);
  RowH := Round(Px * 2.2);
  if FTouch and (RowH < FTouchPx * 4 div 5) then
    RowH := FTouchPx * 4 div 5;
  W := BoxWidth(Px * 26);
  if FPairId = '' then
    RowH := Round(Px * 3.2);   // the list: a server's name, under it how it stands
  if FPairJoin then
  begin
    // the link site's code (6b): shown with the site's address, typed
    // there by the owner, signed in; this reader asks every few seconds
    if FJoin <> nil then
    begin
      EnterCriticalSection(FJoin.Lock);
      JCode := FJoin.Code;
      JSite := FJoin.SiteAddr;
      JStage := FJoin.Stage;
      JLeft := 0;
      if FJoin.Until_ > GetTickCount64 then
        JLeft := (FJoin.Until_ - GetTickCount64) div 60000 + 1;
      LeaveCriticalSection(FJoin.Lock);
    end
    else
    begin
      JCode := '';
      JSite := '';
      JStage := '';
      JLeft := 0;
    end;
    if JSite = '' then
      JSite := 'link.epubunum.com';
    H := TitleH + Round(Px * 11);
    if H > FOutH - 8 then
      H := FOutH - 8;
    FPairBox := SdlRect((FOutW - W) div 2, (FOutH - H) div 2, W, H);
    SetDrawRgb(FRenderer, Th.Menu);
    SDL_RenderFillRect(FRenderer, @FPairBox);
    DrawText('Join link.epubunum.com', FPairBox.x + Px,
      FPairBox.y + (TitleH - TTF_FontHeight(FFonts.Get(Round(Px * 1.1), 5))) div 2, Round(Px * 1.1), 5, Th.Fg, W - 2 * Px);
    SetDrawRgb(FRenderer, Th.Accent);
    R := SdlRect(FPairBox.x, FPairBox.y + TitleH - 2, W, 2);
    SDL_RenderFillRect(FRenderer, @R);
    Y := FPairBox.y + TitleH + Px div 2;
    DrawText('On ' + JSite + ', signed in, type:', FPairBox.x + Px, Y, Round(Px * 0.85), 4, Th.Fg, W - 2 * Px);
    if JCode <> '' then
      DrawText(JCode, FPairBox.x + (W - UiWidth(JCode, Round(Px * 2.2), 5)) div 2, Y + Round(Px * 1.6),
        Round(Px * 2.2), 5, Th.Fg)
    else
      DrawText('...', FPairBox.x + (W - UiWidth('...', Round(Px * 2.2), 5)) div 2, Y + Round(Px * 1.6),
        Round(Px * 2.2), 5, Th.Dim);
    if FPairMsg <> '' then
      S := FPairMsg
    else if (JCode <> '') and (JLeft > 0) then
      S := Format('%s (%d min left)', [JStage, JLeft])
    else
      S := JStage;
    Y := Y + Round(Px * 4.6);
    G := Round(Px * 1.05);
    Y := Y + G * DrawWrapped(S, FPairBox.x + Px, Y, Round(Px * 0.8), 4, Th.Dim, W - 2 * Px, 2, G) + G div 3;
    if (FJoin = nil) and (FPairMsg <> '') and not FSiteClaimed then
      S := 'Back, then Join again to try again.'
    else
      S := 'Then every BookManager of your account pairs by itself.';
    DrawWrapped(S, FPairBox.x + Px, Y, Round(Px * 0.8), 4, Th.Dim, W - 2 * Px, 2, G);
    if not FTouch then
      DrawText('Esc: back (it keeps waiting)', FPairBox.x + Px, FPairBox.y + H - Round(Px * 1.6), Round(Px * 0.8), 4,
        Th.Dim, W - 2 * Px);
    FRedraw := True;
    Exit;
  end;
  if FPairId <> '' then
  begin
    // the code, typed: on a touch screen a keypad (4 rows of 3)
    G := Px div 2;
    KeyH := RowH;
    if FTouch then
      H := TitleH + Round(Px * 5) + 4 * KeyH + 5 * G
    else
      H := TitleH + Round(Px * 7);
    if H > FOutH - 8 then
    begin
      KeyH := (FOutH - 8 - TitleH - Round(Px * 5) - 5 * G) div 4;
      H := FOutH - 8;
    end;
    FPairBox := SdlRect((FOutW - W) div 2, (FOutH - H) div 2, W, H);
    SetDrawRgb(FRenderer, Th.Menu);
    SDL_RenderFillRect(FRenderer, @FPairBox);
    DrawText('Pair with ' + FPairShown, FPairBox.x + Px, FPairBox.y + (TitleH - TTF_FontHeight(FFonts.Get(Round(Px * 1.1), 5))) div 2,
      Round(Px * 1.1), 5, Th.Fg, W - 2 * Px);
    SetDrawRgb(FRenderer, Th.Accent);
    R := SdlRect(FPairBox.x, FPairBox.y + TitleH - 2, W, 2);
    SDL_RenderFillRect(FRenderer, @R);
    Y := FPairBox.y + TitleH + Px div 2;
    if FPairMsg <> '' then
      DrawText(FPairMsg, FPairBox.x + Px, Y, Round(Px * 0.8), 4, Th.Fg, W - 2 * Px)
    else
      DrawText('The code its admin program shows:', FPairBox.x + Px, Y, Round(Px * 0.8), 4, Th.Dim, W - 2 * Px);
    // the six places
    S := '';
    for I := 1 to 6 do
    begin
      if I <= Length(FPairCode) then
        S := S + FPairCode[I]
      else
        S := S + '_';
      if I < 6 then
        S := S + ' ';
    end;
    DrawText(S, FPairBox.x + (W - UiWidth(S, Round(Px * 1.6), 5)) div 2, Y + Round(Px * 1.4), Round(Px * 1.6), 5,
      Th.Fg);
    SetLength(FKeyRects, 0);
    if FTouch then
    begin
      SetLength(FKeyRects, 12);
      KeyW := (W - 4 * G) div 3;
      for I := 0 to 11 do
      begin
        R := SdlRect(FPairBox.x + G + (I mod 3) * (KeyW + G),
          FPairBox.y + TitleH + Round(Px * 4.5) + (I div 3) * (KeyH + G), KeyW, KeyH);
        FKeyRects[I] := R;
        SetDrawRgb(FRenderer, Th.MenuChosen);
        SDL_RenderFillRect(FRenderer, @R);
        DrawText(KEYS[I], R.x + (R.w - UiWidth(KEYS[I], Px, 5)) div 2, R.y + (R.h - TTF_FontHeight(FFonts.Get(Px, 5))) div 2,
          Px, 5, Th.Fg);
      end;
    end
    else
      DrawText('Enter: pair   Backspace: a digit back   Esc: back', FPairBox.x + Px,
        FPairBox.y + H - Round(Px * 1.6), Round(Px * 0.8), 4, Th.Dim, W - 2 * Px);
    Exit;
  end;
  // the list: the link site first while not joined (6b's first way in),
  // then every BookManager heard and how it stands (a code: the second way)
  Off := Ord(JoinRow);
  N := Length(FPairList) + Off;
  H := TitleH + Max(1, N) * RowH + Round(Px * 2.6);
  if H > FOutH - 8 then
    H := FOutH - 8;
  FPairBox := SdlRect((FOutW - W) div 2, (FOutH - H) div 2, W, H);
  SetDrawRgb(FRenderer, Th.Menu);
  SDL_RenderFillRect(FRenderer, @FPairBox);
  DrawText('Get books from BookManager', FPairBox.x + Px,
    FPairBox.y + (TitleH - TTF_FontHeight(FFonts.Get(Round(Px * 1.1), 5))) div 2, Round(Px * 1.1), 5, Th.Fg, W - 2 * Px);
  SetDrawRgb(FRenderer, Th.Accent);
  R := SdlRect(FPairBox.x, FPairBox.y + TitleH - 2, W, 2);
  SDL_RenderFillRect(FRenderer, @R);
  SetLength(FPairRects, N);
  FPairSel := EnsureRange(FPairSel, 0, Max(0, N - 1));
  if Off = 1 then
  begin
    R := SdlRect(FPairBox.x, FPairBox.y + TitleH, W, RowH);
    FPairRects[0] := R;
    if FPairSel = 0 then
    begin
      SetDrawRgb(FRenderer, Th.MenuChosen);
      SDL_RenderFillRect(FRenderer, @R);
    end;
    DrawText('Join with link.epubunum.com', R.x + Px, R.y + Px div 2, Px, 5, Th.Fg, W - 2 * Px);
    DrawText('Pairs all your BookManagers at once', R.x + Px, R.y + Round(Px * 1.75),
      Round(Px * 0.8), 4, Th.Dim, W - 2 * Px);
  end
  else if Length(FPairList) = 0 then
    DrawText('Looking for BookManagers on this network...', FPairBox.x + Px, FPairBox.y + TitleH + Px div 2, Px, 4,
      Th.Dim, W - 2 * Px);
  for I := 0 to High(FPairList) do
  begin
    R := SdlRect(FPairBox.x, FPairBox.y + TitleH + (I + Off) * RowH, W, RowH);
    FPairRects[I + Off] := R;
    if I + Off = FPairSel then
    begin
      SetDrawRgb(FRenderer, Th.MenuChosen);
      SDL_RenderFillRect(FRenderer, @R);
    end;
    if FPairList[I].Link < 2 then
      State := 'needs updating'
    else if FPairList[I].Paired and FPairList[I].Reachable then
      State := Format('paired%s - %d books', [BoolToStr(FPairList[I].ByTicket, ' by your account', ''),
        Length(FPairList[I].Books)])
    else if FSiteClaimed and not FPairList[I].Paired and (FPairList[I].Note <> '') and (FPairList[I].Note <> 'not paired') then
      State := FPairList[I].Note + ' - or choose: its code'
    else if FSiteClaimed and not FPairList[I].Paired then
      State := 'pairing by your account... (or choose: its code)'
    else if FPairList[I].Paired then
      State := 'paired - ' + FPairList[I].Note
    else
      State := 'not paired: choose to pair';
    if FPairList[I].Local then
      State := 'this machine - ' + State;
    DrawText(FPairList[I].Shown, R.x + Px, R.y + Px div 2, Px, 5, Th.Fg, W - 2 * Px);
    DrawText(State, R.x + Px, R.y + Round(Px * 1.75), Round(Px * 0.8), 4, Th.Dim, W - 2 * Px);
  end;
  if FPairMsg <> '' then
    S := FPairMsg
  else if FSiteClaimed then
    S := 'Joined to link.epubunum.com: your BookManagers pair by themselves'
  else if FTouch then
    S := 'Tap one'
  else
    S := 'Enter: choose (a BookManager: its admin program shows a code)   Esc: back';
  DrawText(S, FPairBox.x + Px, FPairBox.y + H - Round(Px * 1.8), Round(Px * 0.8), 4, Th.Dim, W - 2 * Px);
  FRedraw := True;   // the list changes as servers are heard
end;

function TReader.RemoteAudio(AEntryOffset, AEntrySize: Int64; const AAudioPath: string; out AUrl: string): Boolean;
var
  Id, Path, Ext, Kind: string;
  S: TLinkServer;
  Hdr: TBytes;
  NameLen, ExtraLen: Integer;
begin
  // a stored audio entry of a streamed book: its data's offset from its
  // local header (30 bytes + name + extra), then the server's /slice
  Result := False;
  AUrl := '';
  if (GLink = nil) or not SplitLinkBookName(FBookFile, Id, Path) then
    Exit;
  S := GLink.ServerOf(Id);
  if (S = nil) or not S.Proved then
    Exit;
  try
    if FLinkHead = nil then
      FLinkHead := TLinkBookStream.Create(S, Path, LinkBookSize(FBookFile));
    Hdr := nil;
    SetLength(Hdr, 30);
    FLinkHead.Position := AEntryOffset;
    FLinkHead.ReadBuffer(Hdr[0], 30);
    if PLongWord(@Hdr[0])^ <> $04034B50 then
      Exit;
    NameLen := Hdr[26] or (Hdr[27] shl 8);
    ExtraLen := Hdr[28] or (Hdr[29] shl 8);
    Ext := LowerCase(ExtractFileExt(AAudioPath));
    if Ext = '.mp3' then
      Kind := 'audio/mpeg'
    else if Ext = '.ogg' then
      Kind := 'audio/ogg'
    else
      Kind := 'audio/mp4';
    AUrl := LinkSliceUrl(S, Path, AEntryOffset + 30 + NameLen + ExtraLen, AEntrySize, Kind);
    Result := True;
  except
    on E: Exception do
      Log('audio: %s - its header not read: %s', [AAudioPath, E.Message]);
  end;
end;

procedure TReader.SavePlace;
var
  W: Integer;
begin
  if (FBook = nil) or (FDoc < 0) or (FPage = nil) then
    Exit;
  // the word being read; else the kept place if it is still on the
  // screen (opening and quitting must not move it - 0.0.7 moved it back
  // to the top of the page each time); else the top of the page
  if (FReadingWord >= 0) and FFollowing then
    W := FReadingWord
  else if PlaceVisible then
    W := FPlaceWord
  else
  begin
    W := FPage.FirstVisibleWord;
    if W >= 0 then
      W := W + FBook.Documents[FDoc].FirstWord;
  end;
  if W >= 0 then
  begin
    FSettings.WriteInteger('places', FBookKey, W);
    Log('place kept: word %d', [W]);
  end;
end;

procedure TReader.Run;
var
  Err, BookArg, Arg, Why: string;
  Tokens: TStringList;
  I, WinW, WinH, StartWord, Timeout, X, Y, NTouch: Integer;
  Flags, Now: UInt32;
  Full, PlayAtStart, Animating, ForceTouch, Shot: Boolean;
  Ev: TSDL_Event;
  P: Integer;
begin
  WinW := 1280;
  WinH := 800;
  Full := False;
  PlayAtStart := False;
  StartWord := -1;
  ForceTouch := False;
  BookArg := '';
  FShotAfter := 3;
  I := 1;
  while I <= ParamCount do
  begin
    Arg := ParamStr(I);
    if (Arg = '-f') or (Arg = '--fullscreen') then
      Full := True
    else if (Arg = '--size') and (I < ParamCount) then
    begin
      Inc(I);
      P := Pos('x', ParamStr(I));
      WinW := StrToIntDef(Copy(ParamStr(I), 1, P - 1), WinW);
      WinH := StrToIntDef(Copy(ParamStr(I), P + 1, MaxInt), WinH);
    end
    else if (Arg = '--font-px') and (I < ParamCount) then
    begin
      Inc(I);
      FFontPx := StrToIntDef(ParamStr(I), FFontPx);
    end
    else if (Arg = '--ao') and (I < ParamCount) then
    begin
      Inc(I);
      FAudioOut := ParamStr(I);
    end
    else if Arg = '--play' then
      PlayAtStart := True
    else if (Arg = '--rotate') and (I < ParamCount) then
    begin
      // this run only (the ini's [screen] rotate is kept for every run)
      Inc(I);
      FRotate := NormRotate(StrToIntDef(ParamStr(I), 0));
    end
    else if Arg = '--touch' then
      ForceTouch := True
    else if (Arg = '--backlight') and (I < ParamCount) then
    begin
      Inc(I);
      FBacklightDir := ParamStr(I);
    end
    else if (Arg = '--threads') and (I < ParamCount) then
    begin
      // Epubunum's threads for a first open: 0 = one a core, 1 = none
      Inc(I);
      EpubThreads := StrToIntDef(ParamStr(I), 0);
    end
    else if (Arg = '--word') and (I < ParamCount) then
    begin
      Inc(I);
      StartWord := StrToIntDef(ParamStr(I), -1);
    end
    else if (Arg = '--screenshot') and (I < ParamCount) then
    begin
      Inc(I);
      FShotFile := ParamStr(I);
    end
    else if (Arg = '--after') and (I < ParamCount) then
    begin
      Inc(I);
      FShotAfter := DotFloat(ParamStr(I), 3);
    end
    else if (Arg = '-h') or (Arg = '--help') then
    begin
      WriteLn('fpcReader ', VERSION, ' - usage: fpcReader [-f] [--size WxH] [--font-px N] [--ao NAME] [--play]'
        + ' [--word N] [--rotate 0|90|180|270] [--touch] [--backlight DIR] [book.epub]');
      Exit;
    end
    else if (Arg <> '') and (Arg[1] = '-') then
    begin
      WriteLn(StdErr, 'Unknown option ', Arg, ' (--help)');   // before the log
      ExitCode := 2;
      Exit;
    end
    else
      BookArg := Arg;
    Inc(I);
  end;
  // the log's first line: which build ran
  LogOpen;
  Log('fpcReader ' + VERSION + ' - built ' + {$I %DATE%} + ' ' + {$I %TIME%} + ' with Free Pascal ' + {$I %FPCVERSION%}
    + ' for ' + {$I %FPCTARGETCPU%} + '-' + {$I %FPCTARGETOS%});
  Log('log: ' + LogPath + '; settings: ' + FSettings.FileName + '; cache: ' + FCacheDir);
  Log('command line:' + CommandLineText);
  if EpubThreads = 0 then
    Log('cores: %d - a first open on %d threads (Epubunum)', [EpubCoreCount, Min(16, EpubCoreCount)])
  else
    Log('cores: %d - a first open on at most %d thread(s) (--threads)', [EpubCoreCount, EpubThreads]);
  Log('menus and themes: Epubunum''s reader-menu.json revision %d, reader-themes.json revision %d (%d themes); theme %s, highlight %s%s%s',
    [MENU_REVISION, THEME_REVISION, ThemeCount, GetTheme(FThemeIdx).Name,
     LowerCase(Copy('WordPhraseSentence', 1 + 4 * Ord(FHighlight > hlWord) + 6 * Ord(FHighlight > hlPhrase),
       4 + 2 * Ord(FHighlight > hlWord) + 2 * Ord(FHighlight > hlPhrase))),
     BoolToStr(FHighTrailing, ', trailing', ''), BoolToStr(FHighWord, '', ', the word not lit')]);
  // no book named: the library (Epubunum 3e - the book open when the
  // reader closed is not reopened; the book read last is the large cover)
  if (BookArg <> '') and not FileExists(BookArg) then
  begin
    Log('No such book: ' + BookArg);
    ExitCode := 2;
    Exit;
  end;

  if not LoadSdl(Err) then
  begin
    Log(Err);
    ExitCode := 1;
    Exit;
  end;
  if LoadMpv(Err) then
    try
      FPlayer := TMpvPlayer.Create(FAudioOut, FCacheDir, FKeepAlive);
      if FKeepAlive then
        Log('sound: libmpv, %s; kept open while paused, closed after %d s', [FPlayer.Version, FKeepAliveSecs])
      else
        Log('sound: libmpv, %s; closed when paused (keepalive=0)', [FPlayer.Version]);
    except
      on E: Exception do
      begin
        Log('No sound: ' + E.Message);
        FreeAndNil(FPlayer);
      end;
    end
  else
    Log(Err + ' - the book is shown without its sound');

  SDL_SetHint('SDL_VIDEO_X11_NET_WM_BYPASS_COMPOSITOR', '0');
  // touches are taken as SDL's finger events everywhere (FingerAsMouse):
  // SDL makes no mouse events of them, so none are taken twice
  SDL_SetHint('SDL_TOUCH_MOUSE_EVENTS', '0');
  // kill -USR1 <pid> (pkill -USR1 -x fpcReader): the screen grabbed
  fpSignal(SIGUSR1, SignalHandler(@GrabSignal));
  if SDL_Init(SDL_INIT_VIDEO or SDL_INIT_EVENTS) <> 0 then
  begin
    Log('SDL_Init: %s', [SDL_GetError()]);
    ExitCode := 1;
    Exit;
  end;
  if TTF_Init() <> 0 then
  begin
    Log('TTF_Init: %s', [SDL_GetError()]);
    ExitCode := 1;
    Exit;
  end;
  if Assigned(IMG_Init) then
    IMG_Init(IMG_INIT_JPG or IMG_INIT_PNG or IMG_INIT_WEBP)
  else
    Log('SDL2_image is not installed: pictures are shown as their descriptions (sudo apt install libsdl2-image-2.0-0)');
  FFonts := TFonts.Create;
  if not FFonts.Ready then
  begin
    Log('No font found: sudo apt install fonts-dejavu-core fonts-dejavu-extra');
    ExitCode := 1;
    Exit;
  end;
  Log('fonts: ' + FFonts.Describe);

  Flags := SDL_WINDOW_RESIZABLE or SDL_WINDOW_ALLOW_HIGHDPI;
  if Full then
    Flags := Flags or SDL_WINDOW_FULLSCREEN_DESKTOP;
  FWindow := SDL_CreateWindow(PAnsiChar('fpcReader ' + VERSION), SDL_WINDOWPOS_CENTERED, SDL_WINDOWPOS_CENTERED, WinW, WinH, Flags);
  if FWindow = nil then
  begin
    Log('SDL_CreateWindow: %s', [SDL_GetError()]);
    ExitCode := 1;
    Exit;
  end;
  FRenderer := SDL_CreateRenderer(FWindow, -1, SDL_RENDERER_ACCELERATED or SDL_RENDERER_PRESENTVSYNC);
  if FRenderer = nil then
  begin
    Log('No accelerated renderer (%s): drawing in software', [SDL_GetError()]);
    FRenderer := SDL_CreateRenderer(FWindow, -1, SDL_RENDERER_SOFTWARE);
  end;
  if FRenderer = nil then
  begin
    Log('SDL_CreateRenderer: %s', [SDL_GetError()]);
    ExitCode := 1;
    Exit;
  end;
  SDL_GetRendererOutputSize(FRenderer, @FOutW, @FOutH);
  Log('window: %dx%d pixels%s; video driver %s', [FOutW, FOutH,
    BoolToStr(Full, ', full screen', ''), SDL_GetCurrentVideoDriver()]);
  FPage := TPageView.Create(FRenderer, FFonts, ImageBytes);
  FPage.SetTheme(GetTheme(FThemeIdx));
  // touch: a touch screen found (SDL's KMS/DRM driver reads it with evdev),
  // or the ini / --touch say so (a mouse on the Pi 5 can try it)
  NTouch := SDL_GetNumTouchDevices();
  if ForceTouch then
    FTouch := True
  else if SameText(FTouchSetting, 'auto') then
    FTouch := NTouch > 0
  else
    FTouch := StrToBoolDef(FTouchSetting, False);
  Log('touch: %d touch device(s); %s (touch=%s%s)', [NTouch, BoolToStr(FTouch, 'the touch layout', 'the keyboard layout'),
    FTouchSetting, BoolToStr(ForceTouch, ', --touch', '')]);
  if FTouch and (NTouch > 0) and not ForceTouch then
    SDL_ShowCursor(0);   // a finger needs no pointer
  Arg := FSettings.ReadString('screen', 'touchrotate', 'same');
  if SameText(Arg, 'same') then
    FTouchRotate := FRotate
  else
    FTouchRotate := NormRotate(StrToIntDef(Arg, FRotate));
  if FRotate <> 0 then
    Log('screen turned %d degrees (touches turned %d)', [FRotate, FTouchRotate]);
  FBacklight := TBacklight.Find(FBacklightDir, Why);
  if FBacklight <> nil then
    Log('backlight: %s; off after %s idle%s', [FBacklight.Describe,
      BoolToStr(FBlankSecs > 0, IntToStr(FBlankSecs) + ' s', 'never (blankseconds=0)'),
      BoolToStr(FBlankPlayingSecs > 0, Format(', %d s while playing', [FBlankPlayingSecs]), ', not while playing')])
  else
    Log(Why);

  Resized;   // the sizes, for the progress while the book opens
  BeginFrame;
  SetDrawRgb(FRenderer, GetTheme(FThemeIdx).Bg);   // not a black window until then
  SDL_RenderClear(FRenderer);
  EndFrame(False);
  // the link (the Private library): this reader's pairings are its own
  Tokens := TStringList.Create;
  try
    FSettings.ReadSectionValues('linktokens', Tokens);
    GLink := TLink.Create(FReaderId, FReaderName, Tokens);
    Log('link: this reader is "%s" (%s); %d pairing(s); link 2, a reader without a server (pairs by a code typed here)',
      [FReaderName, FReaderId, Tokens.Count]);
  finally
    Tokens.Free;
  end;
  GLink.SetSite(FSiteKey, FSiteClaimed);
  Log('link site: %s', [BoolToStr(FSiteClaimed, 'joined to an account at link.epubunum.com - BookManagers of it are paired by ticket as they are heard',
    BoolToStr(FSiteKey <> '', 'known to link.epubunum.com, in no account', 'not joined (the pairing panel''s first row joins)'))]);
  EpubStreamOpener := OpenLinkBook;

  if BookArg <> '' then
  begin
    if not EnterBook(BookArg, StartWord, PlayAtStart) then
    begin
      ExitCode := 1;
      Exit;
    end;
  end
  else
    ShowLibrary;

  FStartTicks := SDL_GetTicks();
  FLastInput := FStartTicks;
  FDirty := True;
  Ev := Default(TSDL_Event);
  while not FQuit do
  begin
    if GLink <> nil then
    begin
      Arg := GLink.TakeLog;
      if Arg <> '' then
      begin
        Tokens := TStringList.Create;
        try
          Tokens.Text := Arg;
          for I := 0 to Tokens.Count - 1 do
            Log(Tokens[I]);
        finally
          Tokens.Free;
        end;
      end;
      Arg := GLink.TakeNewTokens;
      if Arg <> '' then
      begin
        // pairings by ticket: kept as a code's are, and listed as the
        // site's (what Sign out forgets - 6b)
        Tokens := TStringList.Create;
        try
          Tokens.Text := Arg;
          for I := 0 to Tokens.Count - 1 do
            if Tokens.Names[I] <> '' then
            begin
              FSettings.WriteString('linktokens', Tokens.Names[I], Tokens.ValueFromIndex[I]);
              FSettings.WriteBool('sitetokens', Tokens.Names[I], True);
              Toast('Paired by your link.epubunum.com account');
            end;
        finally
          Tokens.Free;
        end;
        if FInLibrary and (FLibKind <> lkPrivate) and (FOverlay = ovPair) then
          SetLibKind(lkPrivate);
      end;
      if GLink.TakeChanged and FInLibrary and (FLibKind = lkPrivate) then
        StartScan;   // a BookManager came, went or listed: Private again
    end;
    if FJoin <> nil then
      PollJoin;
    if FInLibrary then
    begin
      PollScan;
      Animating := LibAnimate and not FDark;
      if FLibScan <> nil then
        FDirty := True;   // how far the books are
    end
    else
      Animating := FPage.Animate and not FDark;
    UpdateReading;
    CheckIdle;
    if Animating then
      FDirty := True;
    if (FToast <> '') and (SDL_GetTicks() >= FToastUntil) then
      FDirty := True;
    if FShotFile <> '' then
      FDirty := True;   // the test aid's clock is looked at as it draws
    if GGrab <> 0 then
      FDirty := True;   // kill -USR1: drawn, then grabbed
    if FDirty then
    begin
      BeginFrame;
      if FDark then
      begin
        SDL_SetRenderDrawColor(FRenderer, 0, 0, 0, 255);
        SDL_RenderClear(FRenderer);
      end
      else
        Render;
      Shot := (FShotFile <> '') and ((SDL_GetTicks() - FStartTicks) / 1000 >= FShotAfter);
      if InterlockedExchange(GGrab, 0) <> 0 then
      begin
        // the drawing turned onto the panel as EndFrame does, read before
        // it is shown
        EndFrameNoPresent;
        GrabScreen;
        SDL_RenderPresent(FRenderer);
      end
      else
        EndFrame(Shot);
      if Shot then
        FQuit := True;
      // what the drawing asked for: another frame (covers still to load,
      // a list that changes) - the 0.0.18 library lost it here
      FDirty := Animating or FRedraw;
      FRedraw := False;
    end;
    Flush(Output);   // the log reaches a pipe or a file as it happens
    // wait: often while something moves or plays (and is seen), seldom
    // when nothing does
    if Animating or (Playing and not FDark) or (FShotFile <> '') or FDirty then
      Timeout := 16
    else
      Timeout := 250;
    if SDL_WaitEventTimeout(Ev, Timeout) <> 0 then
      repeat
        // a finger: made the mouse SDL makes of it under a desktop
        if ((Ev.type_ = SDL_FINGERDOWN) or (Ev.type_ = SDL_FINGERMOTION) or (Ev.type_ = SDL_FINGERUP))
          and not FingerAsMouse(Ev) then
          Continue;
        // the screen put out: the first press only wakes it (a headset's
        // media keys work in the dark and leave it dark)
        if FDark then
          case Ev.type_ of
            SDL_KEYDOWN:
              if (Ev.key.keysym.sym <> SDLK_AUDIOPLAY) and (Ev.key.keysym.sym <> SDLK_AUDIOSTOP)
                and (Ev.key.keysym.sym <> SDLK_AUDIONEXT) and (Ev.key.keysym.sym <> SDLK_AUDIOPREV) then
              begin
                Wake;
                Continue;
              end;
            SDL_MOUSEBUTTONDOWN, SDL_MOUSEWHEEL:
              begin
                Wake;
                FSwallow := Ev.type_ = SDL_MOUSEBUTTONDOWN;
                Continue;
              end;
            SDL_MOUSEMOTION:
              begin
                if Ev.motion.which <> SDL_TOUCH_MOUSEID then
                  Wake;   // a mouse moved
                Continue;
              end;
          end;
        case Ev.type_ of
          SDL_KEYDOWN, SDL_MOUSEBUTTONDOWN, SDL_MOUSEWHEEL, SDL_MOUSEMOTION:
            FLastInput := SDL_GetTicks();
        end;
        case Ev.type_ of
          SDL_QUITEV:
            FQuit := True;
          SDL_WINDOWEVENT:
            if Ev.window.event in [SDL_WINDOWEVENT_SIZE_CHANGED, SDL_WINDOWEVENT_RESIZED] then
              Resized
            else
              FDirty := True;
          SDL_KEYDOWN:
            KeyDown(Ev.key);
          SDL_MOUSEWHEEL:
            if FOverlay = ovContents then
            begin
              if Ev.wheel.y > 0 then
                ContentsKey(SDLK_UP)
              else if Ev.wheel.y < 0 then
                ContentsKey(SDLK_DOWN);
            end
            else if FOverlay = ovMenu then
            begin
              if Ev.wheel.y > 0 then
                MenuKey(SDLK_UP)
              else if Ev.wheel.y < 0 then
                MenuKey(SDLK_DOWN);
            end
            else if (FOverlay = ovNone) and FInLibrary then
            begin
              FLibTarget := EnsureRange(FLibTarget - Ev.wheel.y * FUiPx * 4.0, 0,
                Max(0, FLibContentH - (FOutH - FLibBarH)));
              FDirty := True;
            end
            else if FOverlay = ovNone then
            begin
              FPage.ScrollBy(-Ev.wheel.y * FFontPx * 1.25 * 3, True);
              FFollowing := False;
              FDirty := True;
            end;
          SDL_MOUSEBUTTONDOWN:
            if (Ev.button.button = SDL_BUTTON_LEFT) and not FSwallow then
            begin
              FMouseDown := True;
              FDragging := False;
              MapPoint(Ev.button.x, Ev.button.y, Ev.button.which = SDL_TOUCH_MOUSEID, FDownX, FDownY);
              FLastY := FDownY;
              FVel := 0;
              FTocDragAcc := 0;
              FLastMoveTicks := SDL_GetTicks();
            end;
          SDL_MOUSEMOTION:
            if FMouseDown and not FSwallow and (FOverlay in [ovNone, ovContents]) then
            begin
              MapPoint(Ev.motion.x, Ev.motion.y, Ev.motion.which = SDL_TOUCH_MOUSEID, X, Y);
              if not FDragging and (Abs(Y - FDownY) > Max(FUiPx div 2, FTouchPx div 6)) then
                FDragging := True;
              if FDragging then
              begin
                Now := SDL_GetTicks();
                if FOverlay = ovContents then
                begin
                  // the list moves a row at a time; the chosen row stays on it
                  Inc(FTocDragAcc, FLastY - Y);
                  while (FTocRowH > 0) and (Abs(FTocDragAcc) >= FTocRowH) do
                  begin
                    FTocTop := FTocTop + Sign(FTocDragAcc);
                    Dec(FTocDragAcc, Sign(FTocDragAcc) * FTocRowH);
                  end;
                  FTocTop := EnsureRange(FTocTop, 0, Max(0, Length(FBook.Toc) - FTocRows));
                  FTocSel := EnsureRange(FTocSel, FTocTop, Min(High(FBook.Toc), FTocTop + FTocRows - 1));
                end
                else if FInLibrary then
                begin
                  FLibTarget := EnsureRange(FLibTarget + FLastY - Y, 0, Max(0, FLibContentH - (FOutH - FLibBarH)));
                  FLibScroll := FLibTarget;
                  if Now > FLastMoveTicks then
                    FVel := 0.5 * FVel + 0.5 * (FLastY - Y) / (Now - FLastMoveTicks);
                end
                else
                begin
                  FPage.ScrollBy(FLastY - Y, False);
                  FFollowing := False;
                  if Now > FLastMoveTicks then
                    FVel := 0.5 * FVel + 0.5 * (FLastY - Y) / (Now - FLastMoveTicks);
                end;
                FLastMoveTicks := Now;
                FLastY := Y;
                FDirty := True;
              end;
            end;
          SDL_MOUSEBUTTONUP:
            if (Ev.button.button = SDL_BUTTON_RIGHT) and not FSwallow then
            begin
              // the mouse's right button is Back in a menu and a row's page
              if FOverlay = ovMenu then
                MenuBack
              else if FOverlay <> ovNone then
                CloseOverlay;
              FDirty := True;
            end
            else if Ev.button.button = SDL_BUTTON_LEFT then
            begin
              if FSwallow then
                FSwallow := False   // the press that woke the screen
              else if FMouseDown then
              begin
                FMouseDown := False;
                if not FDragging then
                  Tap(FDownX, FDownY)
                else if (FOverlay = ovNone) and FInLibrary and (SDL_GetTicks() - FLastMoveTicks < 80)
                  and (Abs(FVel) > 0.3) then
                begin
                  FLibTarget := EnsureRange(FLibTarget + FVel * 350, 0, Max(0, FLibContentH - (FOutH - FLibBarH)));
                  FDirty := True;
                end
                else if (FOverlay = ovNone) and (SDL_GetTicks() - FLastMoveTicks < 80) and (Abs(FVel) > 0.3) then
                begin
                  // a flick: on as far as its speed takes it (at most two screens)
                  FPage.ScrollBy(EnsureRange(FVel * 350, -2.0 * FPage.Height, 2.0 * FPage.Height), True);
                  FDirty := True;
                end;
                FDragging := False;
              end;
            end;
        end;
      until SDL_PollEvent(Ev) = 0;
  end;
end;

var
  Reader: TReader;
begin
  // C libraries (Mesa, SDL, mpv) do floating point that Free Pascal's
  // default traps would turn into EInvalidOp: masked, as C expects
  SetExceptionMask([exInvalidOp, exDenormalized, exZeroDivide, exOverflow, exUnderflow, exPrecision]);
  Reader := TReader.Create;
  try
    try
      Reader.Run;
    except
      on E: Exception do
      begin
        Log('fpcReader: ' + E.ClassName + ': ' + E.Message);
        ExitCode := 1;
      end;
    end;
  finally
    Reader.Free;
    Log('closed');
    LogClose;
    if Assigned(TTF_Quit) then
      TTF_Quit();
    if Assigned(SDL_Quit) then
      SDL_Quit();
  end;
end.
