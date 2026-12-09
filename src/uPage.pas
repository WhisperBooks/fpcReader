{ uPage - one document of the book on the screen: Epub.Layout's blocks
  broken into lines with SDL2_ttf, scrolled, with the words being read lit.

  The same model TEpubView draws with Skia (fmx/Epub.FMX.View.pas):
  blocks with styled runs, and each word's place in its block's text. Under
  Free Pascal a block's text is UTF-8 and the word spans are byte offsets
  (checked: every span's bytes are its word).

  A line is a row of pieces; a piece is text without a space in one font.
  A word split by markup ('<i>Moby</i>-Dick') is two pieces with no space
  between. Each piece knows its word, so a click finds the word and a lit
  word finds its pieces. Pieces are drawn from textures made when their
  line comes near the screen and freed when it goes far away. }
unit uPage;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Classes, Math,
  uSdl, uReaderTables, Epub.Css, Epub.Layout;

type
  { Colours of a theme ($RRGGBB): Epubunum's themes (reader-themes.json,
    uReaderTables) by role, and two this reader works out - Dim (the foot's
    words) and Bar (the foot's strip). }
  TTheme = record
    Name: string;
    Bg, Fg, Dim, Mark, MarkUnit, Link, Bar: Cardinal;   // page, text, -, wordLit, sentenceLit, link, -
    Menu, MenuChosen, Accent: Cardinal;
    Dark: Boolean;
    WordMark: TWordMark;
    SentenceMark: TSentenceMark;
  end;

  { The fonts: a serif family for the text, sans for the screens, mono. }
  TFonts = class
  private
    FSerif: array[0..3] of string;   // regular, bold, italic, bold italic
    FSans: array[0..1] of string;
    FMono: array[0..1] of string;
    FOpen: TStringList;              // 'size:kind' -> font
    function FindFace(const AFolders, ANames: array of string): string;
  public
    constructor Create;
    destructor Destroy; override;
    { Font of APx pixels: AKind 0 - 3 serif (bit 0 bold, bit 1 italic), 4 - 5
      sans (bit 0 bold), 6 - 7 mono (bit 0 bold). Synthetic bold / italic
      where the face is missing. }
    function Get(APx, AKind: Integer): PTTF_Font;
    { What was found (for the log). }
    function Describe: string;
    function Ready: Boolean;
  end;

  TImageLoader = function(const APath: string): TBytes of object;

  TPiece = record
    Text: string;
    Font: PTTF_Font;
    X, W: Integer;
    Start: Integer;       // byte offset in the block's text (0-based)
    Rise: Integer;        // + down (subscript), - up (superscript)
    Word: Integer;        // local word, -1 none
    Link, Under, Strike: Boolean;
    Tex: PSDL_Texture;
    TexW, TexH: Integer;
  end;

  TLineKind = (lkText, lkImage, lkRule);

  TLine = record
    Kind: TLineKind;
    Block: Integer;
    Y, Height, Base: Integer;  // top (document px), height, baseline from top
    First, Count: Integer;     // pieces
    Image: Integer;            // lkImage: index into FImages
    X, W: Integer;             // lkImage / lkRule: where
    HasTex: Boolean;
  end;

  TPageImage = record
    Tex: PSDL_Texture;
    W, H: Integer;
    Alt: string;
  end;

  { One document laid out for a width. }
  TPageView = class
  private
    FRenderer: PSDL_Renderer;
    FFonts: TFonts;
    FLayout: TEpubDocLayout;
    FLoader: TImageLoader;
    FPieces: array of TPiece;
    FPieceCount: Integer;
    FLines: array of TLine;
    FLineCount: Integer;
    FBlockLine: array of Integer;   // first line of each block, -1 none
    FImages: array of TPageImage;
    FContentHeight: Integer;
    FWidth, FHeight: Integer;       // the view
    FColLeft, FColWidth: Integer;
    FFontPx: Integer;
    FLineFactor: Double;
    FTheme: TTheme;
    FScroll: Double;
    FTarget: Double;
    FUnitFirst, FUnitLast, FWordFirst, FWordLast: Integer;
    FCoverPath: string;
    FTop: Integer;                  // the view's top on the screen
    function AddPiece: Integer;
    function AddLine: Integer;
    procedure LayoutBlock(ABlock: Integer; var Y: Integer);
    procedure LayoutImage(ABlock: Integer; var Y: Integer);
    procedure LayoutCover;
    function LoadPicture(const APath: string; out AImg: TPageImage): Boolean;
    procedure FreeTextures;
    procedure FreeLineTex(ALine: Integer);
    procedure MakeLineTex(ALine: Integer);
    function FontFor(const ARun: TEpubRun; out ARise: Integer): PTTF_Font;
    function LineAt(AY: Integer): Integer;
    function SpanOf(ABlock, AWord: Integer; out AStart, ALen: Integer): Boolean;
    procedure WordRects(AWord: Integer; ACore: Boolean; AColor: Cardinal; AMark: TWordMark = wmFill);
    procedure FrameRgb(AColor: Cardinal; X, Y, W, H, AThick: Integer);
    procedure FillRgb(AColor: Cardinal; X, Y, W, H: Integer);
    function TextWidth(AFont: PTTF_Font; const S: string): Integer;
  public
    constructor Create(ARenderer: PSDL_Renderer; AFonts: TFonts; ALoader: TImageLoader);
    destructor Destroy; override;
    { Shows ALayout (not owned; nil = nothing) laid out for the view's size. }
    procedure SetDocument(ALayout: TEpubDocLayout);
    procedure SetSize(AWidth, AHeight: Integer);
    procedure SetTheme(const ATheme: TTheme);
    procedure SetFontPx(APx: Integer);
    procedure Relayout;
    { Lit: AUnitFirst..AUnitLast pale (the clip), AWordFirst..AWordLast
      strong (the word); local word indexes, -1 none. }
    procedure SetHighlight(AUnitFirst, AUnitLast, AWordFirst, AWordLast: Integer);
    procedure Draw(ATop: Integer);
    { Moves the scroll towards its target; True while it moves. }
    function Animate: Boolean;
    procedure ScrollTo(AY: Double; ASmooth: Boolean);
    procedure ScrollBy(ADy: Double; ASmooth: Boolean);
    { Top of word AWord's line (document px), -1 when not shown. }
    function WordY(AWord: Integer): Integer;
    function WordBottom(AWord: Integer): Integer;
    { Word under view point (AX, AY), -1 none. }
    function WordAt(AX, AY: Integer): Integer;
    { First word whose line is visible (-1 none). }
    function FirstVisibleWord: Integer;
    function MaxScroll: Double;
    property Scroll: Double read FScroll;
    property Target: Double read FTarget;
    property ContentHeight: Integer read FContentHeight;
    property Height: Integer read FHeight;
    property FontPx: Integer read FFontPx;
    property Layout: TEpubDocLayout read FLayout;
    { A picture shown when the document shows nothing else: the book's
      cover on a cover page the layout cannot draw (an <svg> cover - lib/
      skips svg). '' = none. Set before SetDocument. }
    property CoverPath: string read FCoverPath write FCoverPath;
  end;

{ The themes: Epubunum's (Light, Dark, Sepia, Black, High contrast, the
  four e-ink ones), in their table's order. }
function ThemeCount: Integer;
function GetTheme(AIndex: Integer): TTheme;
{ The theme named (or its id), -1 none. }
function ThemeByName(const AName: string): Integer;

procedure SetDrawRgb(ARenderer: PSDL_Renderer; AColor: Cardinal; AAlpha: Byte = 255);
function RgbColor(AColor: Cardinal): UInt32;

implementation

const
  PARA_SPACING = 0.55;   // em below a paragraph
  KEEP_SCREENS = 1;      // textures kept this many screens above and below

function ThemeCount: Integer;
begin
  Result := Length(THEMES);
end;

function MixRgb(A, B: Cardinal; T: Double): Cardinal;
var
  I: Integer;
begin
  // A towards B by T (0..1), channel by channel
  Result := 0;
  for I := 0 to 2 do
    Result := Result or (Cardinal(Round(((A shr (8 * I)) and $FF) * (1 - T) + ((B shr (8 * I)) and $FF) * T)) shl (8 * I));
end;

function GetTheme(AIndex: Integer): TTheme;
var
  D: TThemeDef;
begin
  D := THEMES[((AIndex mod ThemeCount) + ThemeCount) mod ThemeCount];
  Result.Name := D.Name;
  Result.Bg := D.Page;
  Result.Fg := D.Text;
  Result.Mark := D.WordLit;
  Result.MarkUnit := D.SentenceLit;
  Result.Link := D.Link;
  Result.Menu := D.Menu;
  Result.MenuChosen := D.MenuChosen;
  Result.Accent := D.Accent;
  Result.Dark := D.Dark;
  Result.WordMark := D.WordMark;
  Result.SentenceMark := D.SentenceMark;
  // not roles of their own: the foot's strip a shade off the page, its
  // words part way to the text
  Result.Bar := MixRgb(D.Page, D.Text, 0.07);
  Result.Dim := MixRgb(D.Page, D.Text, 0.6);
end;

function ThemeByName(const AName: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(THEMES) do
    if SameText(THEMES[I].Name, AName) or SameText(THEMES[I].Id, AName) then
      Exit(I);
end;

procedure SetDrawRgb(ARenderer: PSDL_Renderer; AColor: Cardinal; AAlpha: Byte);
begin
  SDL_SetRenderDrawColor(ARenderer, (AColor shr 16) and $FF, (AColor shr 8) and $FF, AColor and $FF, AAlpha);
end;

function RgbColor(AColor: Cardinal): UInt32;
begin
  Result := SdlColor((AColor shr 16) and $FF, (AColor shr 8) and $FF, AColor and $FF);
end;

{ ---- TFonts ---- }

constructor TFonts.Create;
const
  SERIF_DIRS: array[0..4] of string = ('/usr/share/fonts/truetype/dejavu/', '/usr/share/fonts/truetype/liberation2/',
    '/usr/share/fonts/truetype/liberation/', '/usr/share/fonts/truetype/noto/', '/usr/share/fonts/truetype/freefont/');
begin
  inherited;
  FOpen := TStringList.Create;
  FOpen.Sorted := True;
  FSerif[0] := FindFace(SERIF_DIRS, ['DejaVuSerif.ttf', 'LiberationSerif-Regular.ttf', 'NotoSerif-Regular.ttf', 'FreeSerif.ttf']);
  FSerif[1] := FindFace(SERIF_DIRS, ['DejaVuSerif-Bold.ttf', 'LiberationSerif-Bold.ttf', 'NotoSerif-Bold.ttf', 'FreeSerifBold.ttf']);
  FSerif[2] := FindFace(SERIF_DIRS, ['DejaVuSerif-Italic.ttf', 'LiberationSerif-Italic.ttf', 'NotoSerif-Italic.ttf', 'FreeSerifItalic.ttf']);
  FSerif[3] := FindFace(SERIF_DIRS, ['DejaVuSerif-BoldItalic.ttf', 'LiberationSerif-BoldItalic.ttf', 'NotoSerif-BoldItalic.ttf', 'FreeSerifBoldItalic.ttf']);
  FSans[0] := FindFace(SERIF_DIRS, ['DejaVuSans.ttf', 'LiberationSans-Regular.ttf', 'NotoSans-Regular.ttf', 'FreeSans.ttf']);
  FSans[1] := FindFace(SERIF_DIRS, ['DejaVuSans-Bold.ttf', 'LiberationSans-Bold.ttf', 'NotoSans-Bold.ttf', 'FreeSansBold.ttf']);
  FMono[0] := FindFace(SERIF_DIRS, ['DejaVuSansMono.ttf', 'LiberationMono-Regular.ttf', 'NotoSansMono-Regular.ttf', 'FreeMono.ttf']);
  FMono[1] := FindFace(SERIF_DIRS, ['DejaVuSansMono-Bold.ttf', 'LiberationMono-Bold.ttf', 'NotoSansMono-Bold.ttf', 'FreeMonoBold.ttf']);
  // a missing family falls back on another
  if FSerif[0] = '' then
    FSerif[0] := FSans[0];
  if FSans[0] = '' then
    FSans[0] := FSerif[0];
  if FMono[0] = '' then
    FMono[0] := FSans[0];
end;

destructor TFonts.Destroy;
var
  I: Integer;
begin
  for I := 0 to FOpen.Count - 1 do
    TTF_CloseFont(PTTF_Font(FOpen.Objects[I]));
  FOpen.Free;
  inherited;
end;

function TFonts.FindFace(const AFolders, ANames: array of string): string;
var
  I, J: Integer;
begin
  // the names in order of preference, each looked for in every folder
  for J := 0 to High(ANames) do
    for I := 0 to High(AFolders) do
      if FileExists(AFolders[I] + ANames[J]) then
        Exit(AFolders[I] + ANames[J]);
  Result := '';
end;

function TFonts.Ready: Boolean;
begin
  Result := FSerif[0] <> '';
end;

function TFonts.Describe: string;
begin
  Result := Format('text %s (bold %s, italic %s), screens %s, mono %s',
    [ExtractFileName(FSerif[0]), BoolToStr(FSerif[1] <> '', 'yes', 'synthetic'),
     BoolToStr(FSerif[2] <> '', 'yes', 'synthetic'), ExtractFileName(FSans[0]), ExtractFileName(FMono[0])]);
end;

function TFonts.Get(APx, AKind: Integer): PTTF_Font;
var
  Key, Path: string;
  I, Synth: Integer;
begin
  if APx < 6 then
    APx := 6;
  Key := Format('%.4d:%d', [APx, AKind]);
  if FOpen.Find(Key, I) then
    Exit(PTTF_Font(FOpen.Objects[I]));
  Synth := TTF_STYLE_NORMAL;
  case AKind of
    0..3:
      begin
        Path := FSerif[AKind];
        if Path = '' then
        begin
          // the nearest face, the rest made by SDL_ttf
          if (AKind = 3) and (FSerif[2] <> '') then
          begin
            Path := FSerif[2];
            Synth := TTF_STYLE_BOLD;
          end
          else if (AKind = 3) and (FSerif[1] <> '') then
          begin
            Path := FSerif[1];
            Synth := TTF_STYLE_ITALIC;
          end
          else
          begin
            Path := FSerif[0];
            if AKind and 1 <> 0 then
              Synth := Synth or TTF_STYLE_BOLD;
            if AKind and 2 <> 0 then
              Synth := Synth or TTF_STYLE_ITALIC;
          end;
        end;
      end;
    4..5:
      begin
        Path := FSans[AKind - 4];
        if Path = '' then
        begin
          Path := FSans[0];
          if AKind = 5 then
            Synth := TTF_STYLE_BOLD;
        end;
      end;
  else
    Path := FMono[(AKind - 6) and 1];
    if Path = '' then
    begin
      Path := FMono[0];
      if AKind = 7 then
        Synth := TTF_STYLE_BOLD;
    end;
  end;
  Result := TTF_OpenFont(PAnsiChar(Path), APx);
  if Result = nil then
    raise Exception.CreateFmt('Cannot open font %s: %s', [Path, SDL_GetError()]);
  if Synth <> TTF_STYLE_NORMAL then
    TTF_SetFontStyle(Result, Synth);
  FOpen.AddObject(Key, TObject(Result));
end;

{ ---- TPageView ---- }

constructor TPageView.Create(ARenderer: PSDL_Renderer; AFonts: TFonts; ALoader: TImageLoader);
begin
  inherited Create;
  FRenderer := ARenderer;
  FFonts := AFonts;
  FLoader := ALoader;
  FFontPx := 26;
  FLineFactor := 1.25;
  FTheme := GetTheme(0);
  FUnitFirst := -1;
  FUnitLast := -1;
  FWordFirst := -1;
  FWordLast := -1;
end;

destructor TPageView.Destroy;
begin
  FreeTextures;
  inherited;
end;

procedure TPageView.FreeLineTex(ALine: Integer);
var
  I: Integer;
begin
  if not FLines[ALine].HasTex then
    Exit;
  for I := FLines[ALine].First to FLines[ALine].First + FLines[ALine].Count - 1 do
    if FPieces[I].Tex <> nil then
    begin
      SDL_DestroyTexture(FPieces[I].Tex);
      FPieces[I].Tex := nil;
    end;
  FLines[ALine].HasTex := False;
end;

procedure TPageView.FreeTextures;
var
  I: Integer;
begin
  for I := 0 to FLineCount - 1 do
    FreeLineTex(I);
  for I := 0 to High(FImages) do
    if FImages[I].Tex <> nil then
      SDL_DestroyTexture(FImages[I].Tex);
  FImages := nil;
end;

procedure TPageView.MakeLineTex(ALine: Integer);
var
  I: Integer;
  S: PSDL_Surface;
  Col: UInt32;
begin
  if FLines[ALine].HasTex then
    Exit;
  for I := FLines[ALine].First to FLines[ALine].First + FLines[ALine].Count - 1 do
  begin
    if FPieces[I].Text = '' then
      Continue;
    if FPieces[I].Link then
      Col := RgbColor(FTheme.Link)
    else
      Col := RgbColor(FTheme.Fg);
    S := TTF_RenderUTF8_Blended(FPieces[I].Font, PAnsiChar(FPieces[I].Text), Col);
    if S = nil then
      Continue;
    FPieces[I].Tex := SDL_CreateTextureFromSurface(FRenderer, S);
    SDL_FreeSurface(S);
    if FPieces[I].Tex <> nil then
      SDL_QueryTexture(FPieces[I].Tex, nil, nil, @FPieces[I].TexW, @FPieces[I].TexH);
  end;
  FLines[ALine].HasTex := True;
end;

function TPageView.AddPiece: Integer;
begin
  if FPieceCount = Length(FPieces) then
    SetLength(FPieces, Max(256, FPieceCount * 2));
  Result := FPieceCount;
  FPieces[Result] := Default(TPiece);
  FPieces[Result].Word := -1;
  Inc(FPieceCount);
end;

function TPageView.AddLine: Integer;
begin
  if FLineCount = Length(FLines) then
    SetLength(FLines, Max(64, FLineCount * 2));
  Result := FLineCount;
  FLines[Result] := Default(TLine);
  FLines[Result].Image := -1;
  Inc(FLineCount);
end;

function TPageView.TextWidth(AFont: PTTF_Font; const S: string): Integer;
var
  W, H: Integer;
begin
  if S = '' then
    Exit(0);
  W := 0;
  H := 0;
  TTF_SizeUTF8(AFont, PAnsiChar(S), @W, @H);
  Result := W;
end;

function TPageView.FontFor(const ARun: TEpubRun; out ARise: Integer): PTTF_Font;
var
  Px, Kind: Integer;
  Size: Double;
begin
  Size := ARun.Size;
  if (Size <= 0) or (Size > 6) then
    Size := 1;
  ARise := 0;
  if (ersSuper in ARun.Styles) or (ersSub in ARun.Styles) then
  begin
    if ersSuper in ARun.Styles then
      ARise := -Round(FFontPx * Size * 0.35)
    else
      ARise := Round(FFontPx * Size * 0.2);
    Size := Size * 0.7;
  end;
  Px := Round(FFontPx * Size);
  if ersMono in ARun.Styles then
    Kind := 6 + Ord(ersBold in ARun.Styles)
  else
  begin
    Kind := 0;
    if ersBold in ARun.Styles then
      Kind := Kind or 1;
    if ersItalic in ARun.Styles then
      Kind := Kind or 2;
  end;
  Result := FFonts.Get(Px, Kind);
end;

function TPageView.LoadPicture(const APath: string; out AImg: TPageImage): Boolean;
var
  Data: TBytes;
  S: PSDL_Surface;
begin
  AImg := Default(TPageImage);
  Result := False;
  if not Assigned(IMG_Load_RW) or not Assigned(FLoader) or (APath = '') then
    Exit;
  try
    Data := FLoader(APath);
  except
    Data := nil;   // a picture that cannot be read is left out
  end;
  if Length(Data) = 0 then
    Exit;
  S := IMG_Load_RW(SDL_RWFromConstMem(@Data[0], Length(Data)), 1);
  if S = nil then
    Exit;
  AImg.Tex := SDL_CreateTextureFromSurface(FRenderer, S);
  SDL_FreeSurface(S);
  if AImg.Tex = nil then
    Exit;
  SDL_QueryTexture(AImg.Tex, nil, nil, @AImg.W, @AImg.H);
  Result := True;
end;

procedure TPageView.LayoutCover;
var
  Img: TPageImage;
  L, W, H, Margin: Integer;
  K: Double;
begin
  // the whole view: the picture as large as it fits, in the middle
  if not LoadPicture(FCoverPath, Img) then
    Exit;
  SetLength(FImages, 1);
  FImages[0] := Img;
  Margin := Max(8, FFontPx div 2);
  K := Min((FWidth - 2 * Margin) / Max(1, Img.W), (FHeight - 2 * Margin) / Max(1, Img.H));
  W := Max(1, Round(Img.W * K));
  H := Max(1, Round(Img.H * K));
  L := AddLine;
  FLines[L].Kind := lkImage;
  FLines[L].Block := -1;
  FLines[L].Image := 0;
  FLines[L].X := (FWidth - W) div 2;
  FLines[L].W := W;
  FLines[L].Y := (FHeight - H) div 2;
  FLines[L].Height := H;
  FContentHeight := FHeight;
end;

procedure TPageView.LayoutImage(ABlock: Integer; var Y: Integer);
var
  Blk: TEpubBlock;
  L, Idx, W, H, MaxH: Integer;
  Img: TPageImage;
  K: Double;
begin
  Blk := FLayout.Blocks[ABlock];
  LoadPicture(Blk.ImagePath, Img);
  Img.Alt := Blk.ImageAlt;
  if (Img.Tex = nil) and (Img.Alt = '') then
    Exit;
  Idx := Length(FImages);
  SetLength(FImages, Idx + 1);
  FImages[Idx] := Img;
  L := AddLine;
  FLines[L].Kind := lkImage;
  FLines[L].Block := ABlock;
  FLines[L].Image := Idx;
  if Img.Tex <> nil then
  begin
    W := Img.W;
    H := Img.H;
    MaxH := Max(FFontPx * 4, Round(FHeight * 0.8));
    K := Min(1.0, Min(FColWidth / Max(1, W), MaxH / Max(1, H)));
    // small pictures (decorations) a little larger on a big screen
    if (K = 1) and (W < FColWidth div 3) and (FFontPx > 30) then
      K := Min(FColWidth / Max(1, W), Min(1.5, MaxH / Max(1, H)));
    W := Max(1, Round(W * K));
    H := Max(1, Round(H * K));
  end
  else
  begin
    W := FColWidth;
    H := Round(FFontPx * 1.6);
  end;
  FLines[L].X := FColLeft + (FColWidth - W) div 2;
  FLines[L].W := W;
  FLines[L].Y := Y;
  FLines[L].Height := H;
  Inc(Y, H + Round(FFontPx * PARA_SPACING));
end;

procedure TPageView.LayoutBlock(ABlock: Integer; var Y: Integer);
type
  TBox = record
    First, Last: Integer;   // pieces
    W: Integer;
    SpaceBefore: Integer;   // width of the space before it (0 = glued or line start)
    BreakBefore: Boolean;   // a #10 before it
  end;
var
  Blk: TEpubBlock;
  Boxes: array of TBox;
  BoxCount: Integer;
  R, I, J, P, S0, Rise, Left, Avail, Indent, X, LineStart, LineW, Gaps, Extra, Em: Integer;
  Run: TEpubRun;
  Font: PTTF_Font;
  Seg: string;
  SpaceW, PendingSpace: Integer;
  PendingBreak, InWord: Boolean;
  WordIdx: Integer;
  Align: TEpubTextAlign;
  FirstLine, LastOfBlock, Forced: Boolean;

  procedure NewBox(APiece: Integer);
  begin
    if BoxCount = Length(Boxes) then
      SetLength(Boxes, Max(32, BoxCount * 2));
    Boxes[BoxCount].First := APiece;
    Boxes[BoxCount].Last := APiece;
    Boxes[BoxCount].W := 0;
    Boxes[BoxCount].SpaceBefore := PendingSpace;
    Boxes[BoxCount].BreakBefore := PendingBreak;
    PendingSpace := 0;
    PendingBreak := False;
    Inc(BoxCount);
  end;

  function WordOfByte(AByte: Integer): Integer;
  begin
    // the spans are in order: walk on from the last one found
    while (WordIdx < High(Blk.Words)) and (Blk.Words[WordIdx].Start + Blk.Words[WordIdx].Length <= AByte) do
      Inc(WordIdx);
    if (WordIdx <= High(Blk.Words)) and (AByte >= Blk.Words[WordIdx].Start)
      and (AByte < Blk.Words[WordIdx].Start + Blk.Words[WordIdx].Length) then
      Result := Blk.Words[WordIdx].Word
    else
      Result := -1;
  end;

  procedure FinishLine(AFirstBox, ALastBox: Integer; ALast: Boolean);
  var
    B, K, Ln, Asc, Desc, H, Fa, Fh, XX, GapExtra, GapRest, G: Integer;
  begin
    Ln := AddLine;
    FLines[Ln].Kind := lkText;
    FLines[Ln].Block := ABlock;
    FLines[Ln].First := Boxes[AFirstBox].First;
    FLines[Ln].Count := Boxes[ALastBox].Last - Boxes[AFirstBox].First + 1;
    // height: the tallest font on the line
    Asc := 0;
    Desc := 0;
    for K := FLines[Ln].First to FLines[Ln].First + FLines[Ln].Count - 1 do
    begin
      Fa := TTF_FontAscent(FPieces[K].Font) - Min(0, FPieces[K].Rise);
      Fh := TTF_FontHeight(FPieces[K].Font) - TTF_FontAscent(FPieces[K].Font) + Max(0, FPieces[K].Rise);
      Asc := Max(Asc, Fa);
      Desc := Max(Desc, Fh);
    end;
    H := Round((Asc + Desc) * FLineFactor);
    FLines[Ln].Y := Y;
    FLines[Ln].Height := H;
    FLines[Ln].Base := Asc + (H - Asc - Desc) div 2;
    // the line's width and where it starts
    LineW := 0;
    Gaps := 0;
    for B := AFirstBox to ALastBox do
    begin
      if B > AFirstBox then
      begin
        Inc(LineW, Boxes[B].SpaceBefore);
        if Boxes[B].SpaceBefore > 0 then
          Inc(Gaps);
      end;
      Inc(LineW, Boxes[B].W);
    end;
    if FirstLine then
      XX := Left + Indent
    else
      XX := Left;
    Extra := Avail - (XX - Left) - LineW;
    GapExtra := 0;
    GapRest := 0;
    case Align of
      etaCenter:
        XX := XX + Max(0, Extra) div 2;
      etaEnd:
        XX := XX + Max(0, Extra);
      etaJustify:
        if (not ALast) and (Gaps > 0) and (Extra > 0) and (Extra < Avail div 3) then
        begin
          GapExtra := Extra div Gaps;
          GapRest := Extra mod Gaps;
        end;
    end;
    // place the pieces
    G := 0;
    for B := AFirstBox to ALastBox do
    begin
      if B > AFirstBox then
      begin
        Inc(XX, Boxes[B].SpaceBefore);
        if Boxes[B].SpaceBefore > 0 then
        begin
          Inc(XX, GapExtra);
          if G < GapRest then
            Inc(XX);
          Inc(G);
        end;
      end;
      for K := Boxes[B].First to Boxes[B].Last do
      begin
        FPieces[K].X := XX;
        Inc(XX, FPieces[K].W);
      end;
    end;
    Inc(Y, H);
    FirstLine := False;
  end;

begin
  Blk := FLayout.Blocks[ABlock];
  Em := FFontPx;
  if Length(Blk.Runs) > 0 then
    Em := Round(FFontPx * EnsureRange(Blk.Runs[0].Size, 0.5, 4));
  Left := FColLeft + Round(Blk.MarginLeft * FFontPx);
  Avail := FColLeft + FColWidth - Left;
  if Avail < FFontPx * 6 then
  begin
    Left := FColLeft;
    Avail := FColWidth;
  end;
  Indent := Round(Blk.TextIndent * Em);
  if Left + Indent < FColLeft then
    Indent := FColLeft - Left;   // a hanging indent no further out than the column
  Align := Blk.Align;
  if Blk.Kind = ebkPreformatted then
    Align := etaStart;
  // list items: a bullet in the margin is left for later; a little room
  if (Blk.Kind = ebkListItem) and (Blk.MarginLeft = 0) then
  begin
    Inc(Left, FFontPx);
    Dec(Avail, FFontPx);
  end;
  if Blk.Kind = ebkHeading then
    Inc(Y, Round(FFontPx * PARA_SPACING));

  // the pieces: each run cut at spaces and line breaks; a box is the
  // pieces of one word-ish stretch without a space between them
  Boxes := nil;
  BoxCount := 0;
  PendingSpace := 0;
  PendingBreak := False;
  InWord := False;
  WordIdx := 0;
  for R := 0 to High(Blk.Runs) do
  begin
    Run := Blk.Runs[R];
    Font := FontFor(Run, Rise);
    SpaceW := TextWidth(Font, ' ');
    Seg := Copy(Blk.Text, Run.Start + 1, Run.Length);
    I := 1;
    while I <= Length(Seg) do
    begin
      if Seg[I] = #10 then
      begin
        PendingBreak := True;
        PendingSpace := 0;
        InWord := False;
        Inc(I);
      end
      else if Seg[I] in [' ', #9, #13] then
      begin
        if Blk.Kind = ebkPreformatted then
          Inc(PendingSpace, SpaceW)
        else if not PendingBreak then
          PendingSpace := SpaceW;
        InWord := False;
        Inc(I);
      end
      else
      begin
        S0 := I;
        while (I <= Length(Seg)) and not (Seg[I] in [' ', #9, #10, #13]) do
          Inc(I);
        P := AddPiece;
        FPieces[P].Text := Copy(Seg, S0, I - S0);
        FPieces[P].Font := Font;
        FPieces[P].Start := Run.Start + S0 - 1;
        FPieces[P].Rise := Rise;
        FPieces[P].W := TextWidth(Font, FPieces[P].Text);
        FPieces[P].Word := WordOfByte(FPieces[P].Start);
        FPieces[P].Link := ersLink in Run.Styles;
        FPieces[P].Under := ersUnderline in Run.Styles;
        FPieces[P].Strike := ersStrike in Run.Styles;
        if InWord and (BoxCount > 0) and (PendingSpace = 0) and not PendingBreak then
          Boxes[BoxCount - 1].Last := P   // glued to the piece before ('<i>Moby</i>-Dick')
        else
          NewBox(P);
        Inc(Boxes[BoxCount - 1].W, FPieces[P].W);
        InWord := True;
      end;
    end;
    // a run ends inside a word unless a space follows: InWord carries on
  end;

  if BoxCount = 0 then
  begin
    // an empty paragraph keeps its room (a blank line between scenes)
    if Blk.Kind = ebkParagraph then
      Inc(Y, Round(FFontPx * FLineFactor * 0.5));
    Exit;
  end;

  // greedy lines
  FirstLine := True;
  LineStart := 0;
  X := Indent;
  for J := 0 to BoxCount - 1 do
  begin
    Forced := (J > LineStart) and Boxes[J].BreakBefore;
    if (J > LineStart) and (Forced or (X + Boxes[J].SpaceBefore + Boxes[J].W > Avail)) then
    begin
      FinishLine(LineStart, J - 1, Forced);
      LineStart := J;
      X := 0;
    end;
    if J > LineStart then
      Inc(X, Boxes[J].SpaceBefore);
    Inc(X, Boxes[J].W);
  end;
  LastOfBlock := True;
  FinishLine(LineStart, BoxCount - 1, LastOfBlock);
  if (Blk.TextIndent > 0) and (Blk.Kind = ebkParagraph) then
    Inc(Y, Round(FFontPx * PARA_SPACING / 3))
  else
    Inc(Y, Round(FFontPx * PARA_SPACING));
end;

procedure TPageView.Relayout;
var
  I, Y, L, Margin: Integer;
  Anchor, AnchorOff: Integer;
begin
  // keep the first visible word where it is across a new layout
  Anchor := FirstVisibleWord;
  AnchorOff := 0;
  if Anchor >= 0 then
    AnchorOff := Round(FScroll) - WordY(Anchor);
  FreeTextures;
  FPieceCount := 0;
  FLineCount := 0;
  FContentHeight := 0;
  FBlockLine := nil;
  if (FLayout = nil) or (FWidth <= 0) then
    Exit;
  // the margins by the view's width, not the text's size (0.0.14: 1.1 em
  // a side - 62 px at 56 px text; the owner: "Looks narrower at high font
  // sizes"): a fiftieth of the width a side, 12 px at least
  Margin := Max(12, FWidth div 50);
  // the text flows to the view's width (0.0.10 and before: at most 34
  // ems - half a wide monitor)
  FColWidth := FWidth - 2 * Margin;
  FColLeft := (FWidth - FColWidth) div 2;
  SetLength(FBlockLine, FLayout.BlockCount);
  Y := Round(FFontPx * 1.2);
  for I := 0 to FLayout.BlockCount - 1 do
  begin
    FBlockLine[I] := FLineCount;
    case FLayout.Blocks[I].Kind of
      ebkImage:
        LayoutImage(I, Y);
      ebkRule:
        begin
          L := AddLine;
          FLines[L].Kind := lkRule;
          FLines[L].Block := I;
          FLines[L].Y := Y;
          FLines[L].Height := FFontPx * 2;
          FLines[L].W := FColWidth div 4;
          FLines[L].X := FColLeft + (FColWidth - FLines[L].W) div 2;
          Inc(Y, FLines[L].Height);
        end;
    else
      LayoutBlock(I, Y);
    end;
    if FBlockLine[I] = FLineCount then
      FBlockLine[I] := -1;   // nothing shown
  end;
  FContentHeight := Y + Round(FFontPx * 2);
  if (FLineCount = 0) and (FCoverPath <> '') then
    LayoutCover;
  if Anchor >= 0 then
    FScroll := WordY(Anchor) + AnchorOff;
  FScroll := EnsureRange(FScroll, 0, MaxScroll);
  FTarget := FScroll;
end;

procedure TPageView.SetDocument(ALayout: TEpubDocLayout);
begin
  FreeTextures;      // the old document's, while its lines are still known
  FLayout := ALayout;
  FScroll := 0;
  FTarget := 0;
  FUnitFirst := -1;
  FUnitLast := -1;
  FWordFirst := -1;
  FWordLast := -1;
  FLineCount := 0;   // no anchor from the old document
  Relayout;
end;

procedure TPageView.SetSize(AWidth, AHeight: Integer);
begin
  if (AWidth = FWidth) and (AHeight = FHeight) then
    Exit;
  FWidth := AWidth;
  FHeight := AHeight;
  Relayout;
end;

procedure TPageView.SetTheme(const ATheme: TTheme);
var
  I: Integer;
begin
  FTheme := ATheme;
  for I := 0 to FLineCount - 1 do
    FreeLineTex(I);   // the text's colour is in the textures
end;

procedure TPageView.SetFontPx(APx: Integer);
begin
  APx := EnsureRange(APx, 12, 96);
  if APx = FFontPx then
    Exit;
  FFontPx := APx;
  Relayout;
end;

procedure TPageView.SetHighlight(AUnitFirst, AUnitLast, AWordFirst, AWordLast: Integer);
begin
  FUnitFirst := AUnitFirst;
  FUnitLast := AUnitLast;
  FWordFirst := AWordFirst;
  FWordLast := AWordLast;
end;

function TPageView.MaxScroll: Double;
begin
  Result := Max(0, FContentHeight - FHeight);
end;

procedure TPageView.ScrollTo(AY: Double; ASmooth: Boolean);
begin
  FTarget := EnsureRange(AY, 0, MaxScroll);
  if not ASmooth then
    FScroll := FTarget;
end;

procedure TPageView.ScrollBy(ADy: Double; ASmooth: Boolean);
begin
  ScrollTo(FTarget + ADy, ASmooth);
end;

function TPageView.Animate: Boolean;
var
  D: Double;
begin
  D := FTarget - FScroll;
  if Abs(D) < 0.5 then
  begin
    FScroll := FTarget;
    Exit(False);
  end;
  FScroll := FScroll + D * 0.25;
  Result := True;
end;

function TPageView.LineAt(AY: Integer): Integer;
var
  Lo, Hi, M: Integer;
begin
  // the first line whose bottom is below AY
  Lo := 0;
  Hi := FLineCount - 1;
  Result := FLineCount;
  while Lo <= Hi do
  begin
    M := (Lo + Hi) div 2;
    if FLines[M].Y + FLines[M].Height > AY then
    begin
      Result := M;
      Hi := M - 1;
    end
    else
      Lo := M + 1;
  end;
end;

function TPageView.SpanOf(ABlock, AWord: Integer; out AStart, ALen: Integer): Boolean;
var
  Lo, Hi, M: Integer;
  Blk: TEpubBlock;
begin
  Result := False;
  Blk := FLayout.Blocks[ABlock];
  Lo := 0;
  Hi := High(Blk.Words);
  while Lo <= Hi do
  begin
    M := (Lo + Hi) div 2;
    if Blk.Words[M].Word = AWord then
    begin
      AStart := Blk.Words[M].Start;
      ALen := Blk.Words[M].Length;
      Exit(True);
    end;
    if Blk.Words[M].Word < AWord then
      Lo := M + 1
    else
      Hi := M - 1;
  end;
end;

function TPageView.WordY(AWord: Integer): Integer;
var
  B, L, K: Integer;
begin
  Result := -1;
  if (FLayout = nil) or (AWord < 0) or (AWord >= FLayout.WordCount) then
    Exit;
  B := FLayout.Words[AWord].Block;
  if (B < 0) or (B > High(FBlockLine)) or (FBlockLine[B] < 0) then
    Exit;
  L := FBlockLine[B];
  while (L < FLineCount) and (FLines[L].Block = B) do
  begin
    for K := FLines[L].First to FLines[L].First + FLines[L].Count - 1 do
      if FPieces[K].Word = AWord then
        Exit(FLines[L].Y);
    Inc(L);
  end;
  Result := FLines[FBlockLine[B]].Y;
end;

function TPageView.WordBottom(AWord: Integer): Integer;
var
  B, L, K: Integer;
begin
  Result := -1;
  if (FLayout = nil) or (AWord < 0) or (AWord >= FLayout.WordCount) then
    Exit;
  B := FLayout.Words[AWord].Block;
  if (B < 0) or (B > High(FBlockLine)) or (FBlockLine[B] < 0) then
    Exit;
  L := FBlockLine[B];
  while (L < FLineCount) and (FLines[L].Block = B) do
  begin
    for K := FLines[L].First to FLines[L].First + FLines[L].Count - 1 do
      if FPieces[K].Word = AWord then
        Result := FLines[L].Y + FLines[L].Height;
    Inc(L);
  end;
end;

function TPageView.WordAt(AX, AY: Integer): Integer;
var
  L, K, Best, BestD, D: Integer;
begin
  Result := -1;
  L := LineAt(AY + Round(FScroll));
  if (L >= FLineCount) or (FLines[L].Y > AY + Round(FScroll)) or (FLines[L].Kind <> lkText) then
    Exit;
  Best := -1;
  BestD := MaxInt;
  for K := FLines[L].First to FLines[L].First + FLines[L].Count - 1 do
  begin
    if FPieces[K].Word < 0 then
      Continue;
    if (AX >= FPieces[K].X) and (AX < FPieces[K].X + FPieces[K].W) then
      Exit(FPieces[K].Word);
    D := Min(Abs(AX - FPieces[K].X), Abs(AX - FPieces[K].X - FPieces[K].W));
    if D < BestD then
    begin
      BestD := D;
      Best := FPieces[K].Word;
    end;
  end;
  if BestD < FFontPx then
    Result := Best;   // a click in the space between two words
end;

function TPageView.FirstVisibleWord: Integer;
var
  L, K: Integer;
begin
  Result := -1;
  L := LineAt(Round(FScroll));
  // a line cut by the top of the view is not the first one read
  if (L < FLineCount - 1) and (FLines[L].Y < FScroll - 2) then
    Inc(L);
  while (L < FLineCount) and (FLines[L].Y < FScroll + FHeight) do
  begin
    for K := FLines[L].First to FLines[L].First + FLines[L].Count - 1 do
      if (FLines[L].Kind = lkText) and (FPieces[K].Word >= 0) then
        Exit(FPieces[K].Word);
    Inc(L);
  end;
end;

procedure TPageView.FillRgb(AColor: Cardinal; X, Y, W, H: Integer);
var
  R: TSDL_Rect;
begin
  SetDrawRgb(FRenderer, AColor);
  R := SdlRect(X, Y, W, H);
  SDL_RenderFillRect(FRenderer, @R);
end;

procedure TPageView.FrameRgb(AColor: Cardinal; X, Y, W, H, AThick: Integer);
begin
  FillRgb(AColor, X, Y, W, AThick);
  FillRgb(AColor, X, Y + H - AThick, W, AThick);
  FillRgb(AColor, X, Y, AThick, H);
  FillRgb(AColor, X + W - AThick, Y, AThick, H);
end;

procedure TPageView.WordRects(AWord: Integer; ACore: Boolean; AColor: Cardinal; AMark: TWordMark);
var
  B, L, K, St, Ln, First1, Last1, A, E, X1, X2, Top, Pad: Integer;
  Txt: string;
begin
  // AWord's pieces lit; ACore: without the punctuation around it
  B := FLayout.Words[AWord].Block;
  if (B < 0) or (B > High(FBlockLine)) or (FBlockLine[B] < 0) or not SpanOf(B, AWord, St, Ln) then
    Exit;
  First1 := St + 1;
  Last1 := St + Ln;
  if ACore then
  begin
    Txt := FLayout.Blocks[B].Text;
    EpubWordCore(Txt, First1, Last1);
  end;
  Pad := Max(1, FFontPx div 10);
  L := FBlockLine[B];
  while (L < FLineCount) and (FLines[L].Block = B) do
  begin
    Top := FLines[L].Y - Round(FScroll);
    if (Top + FLines[L].Height >= 0) and (Top < FHeight) then
      for K := FLines[L].First to FLines[L].First + FLines[L].Count - 1 do
      begin
        if FPieces[K].Word <> AWord then
          Continue;
        // the bytes of this piece that are in the range
        A := Max(First1, FPieces[K].Start + 1);
        E := Min(Last1, FPieces[K].Start + Length(FPieces[K].Text));
        if A > E then
          Continue;
        X1 := FPieces[K].X + TextWidth(FPieces[K].Font, Copy(FPieces[K].Text, 1, A - FPieces[K].Start - 1));
        X2 := FPieces[K].X + TextWidth(FPieces[K].Font, Copy(FPieces[K].Text, 1, E - FPieces[K].Start));
        // the theme's word mark: its colour behind it, a frame in the
        // text's colour round it, or both
        if AMark <> wmBox then
          FillRgb(AColor, X1 - Pad, FTop + Top + Pad div 2, X2 - X1 + 2 * Pad, FLines[L].Height - Pad);
        if AMark <> wmFill then
          FrameRgb(FTheme.Fg, X1 - Pad, FTop + Top + Pad div 2, X2 - X1 + 2 * Pad, FLines[L].Height - Pad,
            Max(1, FFontPx div 16));
      end;
    Inc(L);
  end;
end;

procedure TPageView.Draw(ATop: Integer);
var
  First, Last, L, K, Y, W: Integer;
  R: TSDL_Rect;
  Ln: TLine;
  Img: TPageImage;
  Sz: Integer;
  F: PTTF_Font;
  S: PSDL_Surface;
  T: PSDL_Texture;
begin
  if FLayout = nil then
    Exit;
  FTop := ATop;
  First := LineAt(Round(FScroll));
  Last := LineAt(Round(FScroll) + FHeight);
  // textures: made for what is on the screen, freed for what is far away
  for L := 0 to FLineCount - 1 do
    if FLines[L].HasTex and ((FLines[L].Y + FLines[L].Height < FScroll - KEEP_SCREENS * FHeight)
      or (FLines[L].Y > FScroll + (KEEP_SCREENS + 1) * FHeight)) then
      FreeLineTex(L);
  // the sentence (or phrase) being read: pale, its gaps filled so it
  // reads as one band - or a line under it (the e-ink themes), or nothing
  if (FUnitFirst >= 0) and (FUnitLast >= FUnitFirst) and (FTheme.SentenceMark <> smNone) then
    for L := First to Min(Last, FLineCount - 1) do
    begin
      Ln := FLines[L];
      if Ln.Kind <> lkText then
        Continue;
      for K := Ln.First to Ln.First + Ln.Count - 1 do
        if (FPieces[K].Word >= FUnitFirst) and (FPieces[K].Word <= FUnitLast) then
        begin
          W := FPieces[K].W;
          if (K < Ln.First + Ln.Count - 1) and (FPieces[K + 1].Word >= FUnitFirst) and (FPieces[K + 1].Word <= FUnitLast) then
            W := FPieces[K + 1].X - FPieces[K].X;
          if FTheme.SentenceMark = smUnderline then
            FillRgb(FTheme.Fg, FPieces[K].X, ATop + Ln.Y - Round(FScroll) + Ln.Base + Max(2, FFontPx div 8), W,
              Max(1, FFontPx div 14))
          else
            FillRgb(FTheme.MarkUnit, FPieces[K].X, ATop + Ln.Y - Round(FScroll), W, Ln.Height);
        end;
    end;
  // the word being read: strong
  if (FWordFirst >= 0) and (FWordLast >= FWordFirst) and (FWordLast - FWordFirst < 200) then
    for K := FWordFirst to FWordLast do
      WordRects(K, True, FTheme.Mark, FTheme.WordMark);
  for L := First to Min(Last, FLineCount - 1) do
  begin
    Ln := FLines[L];
    Y := ATop + Ln.Y - Round(FScroll);
    case Ln.Kind of
      lkText:
        begin
          MakeLineTex(L);
          for K := Ln.First to Ln.First + Ln.Count - 1 do
            if FPieces[K].Tex <> nil then
            begin
              R := SdlRect(FPieces[K].X, Y + Ln.Base - TTF_FontAscent(FPieces[K].Font) + FPieces[K].Rise,
                FPieces[K].TexW, FPieces[K].TexH);
              SDL_RenderCopy(FRenderer, FPieces[K].Tex, nil, @R);
              if FPieces[K].Link then
                FillRgb(FTheme.Link, FPieces[K].X, Y + Ln.Base + Max(1, FFontPx div 12), FPieces[K].W, Max(1, FFontPx div 20))
              else if FPieces[K].Under then
                FillRgb(FTheme.Fg, FPieces[K].X, Y + Ln.Base + Max(1, FFontPx div 12), FPieces[K].W, Max(1, FFontPx div 20));
              if FPieces[K].Strike then
                FillRgb(FTheme.Fg, FPieces[K].X, Y + Ln.Base - FFontPx div 3, FPieces[K].W, Max(1, FFontPx div 20));
            end;
        end;
      lkImage:
        begin
          Img := FImages[Ln.Image];
          if Img.Tex <> nil then
          begin
            R := SdlRect(Ln.X, Y, Ln.W, Ln.Height);
            SDL_RenderCopy(FRenderer, Img.Tex, nil, @R);
          end
          else
          begin
            // no picture: its alt text, dimmed, in a frame
            FillRgb(FTheme.Bar, Ln.X, Y, Ln.W, Ln.Height);
            Sz := Max(10, FFontPx * 3 div 4);
            F := FFonts.Get(Sz, 4);
            S := TTF_RenderUTF8_Blended(F, PAnsiChar('[' + Img.Alt + ']'), RgbColor(FTheme.Dim));
            if S <> nil then
            begin
              T := SDL_CreateTextureFromSurface(FRenderer, S);
              SDL_FreeSurface(S);
              if T <> nil then
              begin
                SDL_QueryTexture(T, nil, nil, @R.w, @R.h);
                R.x := Ln.X + Max(0, (Ln.W - R.w) div 2);
                R.y := Y + (Ln.Height - R.h) div 2;
                R.w := Min(R.w, Ln.W);
                SDL_RenderCopy(FRenderer, T, nil, @R);
                SDL_DestroyTexture(T);
              end;
            end;
          end;
        end;
      lkRule:
        FillRgb(FTheme.Dim, Ln.X, Y + Ln.Height div 2, Ln.W, Max(1, FFontPx div 16));
    end;
  end;
end;

end.
