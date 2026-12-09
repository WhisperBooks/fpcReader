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
  uLog, uSdl, uMpv, uPage, uBacklight, uReaderTables,
  Epub.Layout, Epub.Book;

const
  VERSION = '0.0.17';

type
  TOverlay = (ovNone, ovContents, ovHelp, ovMenu, ovAbout);

  { A menu open: the page's (mrNone) or a submenu (its row), the row
    chosen in it. Submenus are a stack (Epubunum's ui-design.md 6). }
  TMenuLevel = record
    Menu: TMenuRow;
    Sel: Integer;
  end;

  THighlight = (hlWord, hlPhrase, hlSentence);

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
    FToast: string;
    FToastUntil: UInt32;
    FOverlay: TOverlay;
    FTocSel, FTocTop: Integer;
    FMouseDown, FDragging: Boolean;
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
    procedure Toast(const AText: string);
    procedure SetSpeed(AValue: Double);
    procedure Resized;
    procedure KeyDown(const AKey: TSDL_KeyboardEvent);
    procedure ContentsKey(ASym: Integer);
    procedure PageDown(ADir: Integer);
    procedure DrawText(const S: string; X, Y, APx, AKind: Integer; AColor: Cardinal; AMaxW: Integer = 0;
      ARight: Boolean = False);
    function UiWidth(const S: string; APx, AKind: Integer): Integer;
    function BoxWidth(AContent: Integer): Integer;
    procedure DrawFooter;
    procedure DrawContents;
    procedure DrawHelp;
    procedure Render;
    procedure SaveShot(const AFile: string);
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

function SafeName(const S: string): string;
var
  I: Integer;
begin
  Result := S;
  for I := 1 to Length(Result) do
    if not (Result[I] in ['A'..'Z', 'a'..'z', '0'..'9', '-', '_', '.']) then
      Result[I] := '_';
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
  FreeAndNil(FFonts);
  FLastClipOfAudio.Free;
  FSettings.Free;
  FreeAndNil(FBacklight);   // on again, if it was put out
  if FCanvas <> nil then
    SDL_DestroyTexture(FCanvas);
  if FRenderer <> nil then
    SDL_DestroyRenderer(FRenderer);
  if FWindow <> nil then
    SDL_DestroyWindow(FWindow);
  inherited;
end;

function TReader.ImageBytes(const APath: string): TBytes;
begin
  Result := FBook.ReadResource(APath);
end;

procedure TReader.OpenBook(const AFileName: string);
var
  T0: QWord;
  IdxFile: string;
  I, C, F, L: Integer;
  Clips: TEpubClipArray;
  Ev: TSDL_Event;
  LastDraw: QWord;
  Job: TOpenJob;
begin
  T0 := GetTickCount64;
  FBookFile := ExpandFileName(AFileName);
  Log('opening %s (%d KB)', [FBookFile, BookFileSize(FBookFile) div 1024]);
  // one cache per book as it is (name, size, time): the index (words,
  // clips) and the laid-out chapters
  FBookKey := SafeName(ExtractFileName(FBookFile)) + '-' + IntToStr(BookFileSize(FBookFile)) + '-'
    + IntToStr(FileAge(FBookFile));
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
    FPlayer.SetBook(FBookFile, FBookKey);
  Log(Format('%s: "%s" - %d words, %d documents, %d clips over %d audio file(s); opened in %d ms (%s)',
    [ExtractFileName(FBookFile), FBook.Title, FBook.WordCount, Length(FBook.Documents), Length(Clips),
     FLastClipOfAudio.Count, GetTickCount64 - T0, BoolToStr(FBook.FromIndex, 'from the index', 'read, index saved')]));
  // the build in the caption: which one runs, seen at a glance
  SDL_SetWindowTitle(FWindow, PAnsiChar(FBook.Title + ' - fpcReader ' + VERSION));
  FSettings.WriteString('book', 'last', FBookFile);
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
  if FPlayer.TakeEnded then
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

procedure TReader.Toast(const AText: string);
begin
  Log('shown: ' + AText);
  FToast := AText;
  FToastUntil := SDL_GetTicks() + 1800;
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
  FDirty := True;
end;

procedure TReader.BeginFrame;
begin
  if FCanvas <> nil then
    SDL_SetRenderTarget(FRenderer, FCanvas);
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
  Line := FFontPx * 1.25;
  case Sym of
    SDLK_q:
      FQuit := True;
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
  KEYS: array[0..15] of string = (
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
    'Q  quit',
    '');
  TOUCH: array[0..8] of string = (
    'Tap a word  play from it',
    'Drag  scroll (a flick goes on)',
    'The button at the bottom right  play / pause',
    'The button at the bottom left  the menu:',
    '   Contents, Reading (speed, text size),',
    '   Highlighting, Settings, About, Exit',
    'Idle, the screen goes dark; a tap wakes it',
    '(the sound goes on)',
    '');
var
  Th: TTheme;
  R: TSDL_Rect;
  Px, RowH, I, W, H, N: Integer;

  function Line(AIdx: Integer): string;
  begin
    if FTouch then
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
  if FTouch then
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
  Result := not ((mcTouch in AWhen) or (mcTv in AWhen) or (mcBook in AWhen) or (mcFolders in AWhen)
    or (mcLibrary in AWhen) or (mcDebug in AWhen));
  if Result and (mcFinger in AWhen) then
    Result := FTouch;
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
  if AMenu = mrNone then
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
    if AMenu = mrNone then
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
    mrResume, mrAbout, mrExit, mrSize, mrTheme, mrHighlight, mrHighType, mrHighWord, mrControls:
      Result := True;
    mrContents:
      Result := Length(FBook.Toc) > 0;
    mrSpeed:
      Result := FHasSound;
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
begin
  case ARow of
    mrSpeed: Result := FloatDot(FSpeed, '0.0#') + 'x';
    mrSize: Result := IntToStr(FFontPx);
    mrTheme: Result := GetTheme(FThemeIdx).Name;
    mrHighlight: Result := HL[FHighlight];
    mrHighType: Result := BoolToStr(FHighTrailing, 'Trailing', 'All');
    mrHighWord: Result := BoolToStr(FHighWord, 'On', 'Off');
  else
    Result := '';
  end;
end;

procedure TReader.RowStep(ARow: TMenuRow; ADir: Integer);
const
  HL: array[THighlight] of string = ('word', 'phrase', 'sentence');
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
    RowH := Round(Px * 1.9);
    if RowH < FTouchPx * 4 div 5 then
      RowH := FTouchPx * 4 div 5;   // a finger's row
    TitleH := Round(Px * 2.0);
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
  while (Shown > 1) and (TitleH + Shown * RowH + FootH > FOutH - Px) do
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
  if FMenuStack[Lv].Menu = mrNone then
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
    if Y < FOutH - FFooterH then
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
  SetDrawRgb(FRenderer, Th.Bg);
  SDL_RenderClear(FRenderer);
  FPage.Draw(0);
  DrawFooter;
  if FOverlay = ovContents then
    DrawContents
  else if FOverlay = ovHelp then
    DrawHelp
  else if FOverlay = ovMenu then
    DrawMenu
  else if FOverlay = ovAbout then
    DrawAbout;
  if (FToast <> '') and (SDL_GetTicks() < FToastUntil) then
  begin
    Px := Max(14, Round(FUiPx * 0.7));
    W := UiWidth(FToast, Px, 4) + 2 * Px;
    SetDrawRgb(FRenderer, Th.Fg);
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
  if BookArg = '' then
    BookArg := FSettings.ReadString('book', 'last', '');
  if BookArg = '' then
  begin
    Log('Which book? fpcReader book.epub');
    ExitCode := 2;
    Exit;
  end;
  if not FileExists(BookArg) then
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
  try
    OpenBook(BookArg);
  except
    on E: Exception do
    begin
      Log(BookArg + ': ' + E.Message);
      ExitCode := 1;
      Exit;
    end;
  end;
  Resized;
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
  if PlayAtStart then
  begin
    if StartWord >= 0 then
      PlayFromWord(StartWord)
    else
      TogglePlay;
  end;

  FStartTicks := SDL_GetTicks();
  FLastInput := FStartTicks;
  FDirty := True;
  Ev := Default(TSDL_Event);
  while not FQuit do
  begin
    Animating := FPage.Animate and not FDark;
    UpdateReading;
    CheckIdle;
    if Animating then
      FDirty := True;
    if (FToast <> '') and (SDL_GetTicks() >= FToastUntil) then
      FDirty := True;
    if FShotFile <> '' then
      FDirty := True;   // the test aid's clock is looked at as it draws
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
      EndFrame(Shot);
      if Shot then
        FQuit := True;
      FDirty := Animating;
    end;
    Flush(Output);   // the log reaches a pipe or a file as it happens
    // wait: often while something moves or plays (and is seen), seldom
    // when nothing does
    if Animating or (Playing and not FDark) or (FShotFile <> '') then
      Timeout := 16
    else
      Timeout := 250;
    if SDL_WaitEventTimeout(Ev, Timeout) <> 0 then
      repeat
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
