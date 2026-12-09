{ uLibrary - the Downloaded library (Epubunum's notes/ui-design-1.md 1):
  the .epub files in the Books folders (~/Documents/EpubUnum/Books, the
  Delphi desktop reader's, and [library] folders), and the books read
  before wherever they are. Each book's header - title, authors, identity,
  date, subject - comes from lib/'s TEpubBook.CreateHeader (the package
  only, not the timings) and is kept in the cache (library.ini) by the
  file's name, size and time; its cover is made into a thumbnail there
  (a JPEG, or a BMP without SDL2_image's saver). The reading is a thread's
  (TLibraryScan): the window shows how far it is. }
unit uLibrary;

{$mode delphi}{$H+}

interface

uses
  Classes, SysUtils, IniFiles, Math,
  uSdl, Epub.Book, Epub.Zip;

type
  TLibBook = record
    FileName: string;     // the full path
    Key: string;          // the file's name, size and time: the cache's and the places' key
    Title, Author, AuthorSort, Identifier, Date, Subject: string;
    Thumb: string;        // the cover's thumbnail in the cache, '' none
    Failed: string;       // why it cannot be opened, '' when it can
    LastOpen: Int64;      // when it was last opened (Unix time), 0 never
    // a Private book (a BookManager's): bookmanager://<id>/<path> as FileName
    Remote: Boolean;
    ServerShown: string;  // its BookManager, by its nick or name
    Size: Int64;          // as /books lists it
    Available: Boolean;   // its BookManager reachable now (else shown faint)
    LocalCopy: string;    // the same file on this machine (bookmanagerd on this Pi): read from it
    Tex: PSDL_Texture;    // the thumbnail on the screen (made when seen)
    TexW, TexH: Integer;
    TexTried: Boolean;
  end;
  TLibBookArray = array of TLibBook;

  { Finds and reads the books on a thread. The window reads Found, Done and
    Current (under Lock) while it runs, Books when it has finished. }
  TLibraryScan = class(TThread)
  public
    Folders, Extra: TStringList;    // the folders looked through; files read before
    Remote: TLibBookArray;          // Private's books: their headers read (through the link) or cached
    CacheDir: string;
    Books: TLibBookArray;
    Found, Done: LongInt;
    Finished: LongInt;
    Lock: TRTLCriticalSection;
    Current: string;
    Fresh: Integer;                 // books read (not from the cache)
    constructor Create(AFolders, AExtra: TStrings; const ACacheDir: string; const ARemote: TLibBookArray);
    destructor Destroy; override;
    procedure Execute; override;
    function GetCurrent: string;
  end;

{ The name of a file with only letters, digits, '-', '_' and '.'. }
function SafeName(const S: string): string;
{ A book file's key: its name, size and time (the cache's, the places'). }
{ One cover per book (Epubunum ui-design-1 6a, "across editions too"):
  the key two copies of one book share - the title cut at ':', ' (' or
  ' [', without case or a leading The / A / An, then '|' and the first
  author surname first; a book without a title or an author: its
  dc:identifier and title (the same file on two BookManagers), else ''
  (never taken for another). Epubunum's EditionKey / AuthorKeyOf /
  AuthorSortOf / TitleSortOf (demos/EpubReader uMain, uReaderUtil) -
  KEEP IN STEP. }
function EditionKeyOf(const B: TLibBook): string;

function BookKeyOf(const AFile: string): string;
{ The Books folder: ~/Documents/EpubUnum/Books. }
function DefaultBooksFolder: string;
{ A Private book's key: its file's name, size and a check of its server
  and path (a name of the link, not a file here). }
function RemoteKeyOf(const AName, APath: string; ASize: Int64): string;

implementation

const
  CACHE_VERSION = '2';   // 2: covers laid on white (0.0.18)
  THUMB_H = 450;   // a thumbnail's height: a double cover on a 1080p screen

function SafeName(const S: string): string;
var
  I: Integer;
begin
  Result := S;
  for I := 1 to Length(Result) do
    if not (Result[I] in ['A'..'Z', 'a'..'z', '0'..'9', '-', '_', '.']) then
      Result[I] := '_';
end;

function FileSizeOf(const AFile: string): Int64;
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

{ One cover per book (Epubunum ui-design-1 6a, "across editions too"):
  the key two copies of one book share - the title cut at ':', ' (' or
  ' [', without case or a leading The / A / An, then '|' and the first
  author surname first; a book without a title or an author: its
  dc:identifier and title (the same file on two BookManagers), else ''
  (never taken for another). Epubunum's EditionKey / AuthorKeyOf /
  AuthorSortOf / TitleSortOf (demos/EpubReader uMain, uReaderUtil) -
  KEEP IN STEP. }
function IsNameParticle(const AWord: string): Boolean;
const
  PARTICLES: array[0..15] of string = ('le', 'la', 'de', 'du', 'da', 'di', 'del', 'della', 'des', 'van',
    'von', 'der', 'den', 'ten', 'ter', 'st.');
var
  K: Integer;
begin
  for K := Low(PARTICLES) to High(PARTICLES) do
    if SameText(AWord, PARTICLES[K]) then
      Exit(True);
  Result := False;
end;

function AuthorSortOf(const AName: string): string;
var
  Words: TStringArray;
  Last, Rest, Tail: string;
  N, I: Integer;
begin
  // 'Ursula K. Le Guin' -> 'Le Guin, Ursula K.' (Epubunum's AuthorSortOf)
  Result := TrimRight(Trim(AName));
  while (Result <> '') and (Result[Length(Result)] in [';', ' ']) do
    SetLength(Result, Length(Result) - 1);
  if (Result = '') or (Pos(',', Result) > 0) then
    Exit;
  Words := Result.Split([' '], TStringSplitOptions.ExcludeEmpty);
  N := Length(Words);
  if N < 2 then
    Exit;
  Last := Words[N - 1];
  Tail := UpperCase(Last);
  while (Tail <> '') and (Tail[Length(Tail)] in ['.', ',']) do
    SetLength(Tail, Length(Tail) - 1);
  if (N > 2) and ((Tail = 'JR') or (Tail = 'SR') or (Tail = 'II') or (Tail = 'III') or (Tail = 'IV')) then
  begin
    Dec(N);
    Last := Words[N - 1] + ' ' + Last;
  end;
  if (N > 2) and IsNameParticle(Words[N - 2]) then
  begin
    Dec(N);
    Last := Words[N - 1] + ' ' + Last;
  end;
  Rest := '';
  for I := 0 to N - 2 do
    if Rest = '' then
      Rest := Words[I]
    else
      Rest := Rest + ' ' + Words[I];
  Result := Last + ', ' + Rest;
end;

function TitleSortOf(const ATitle: string): string;
begin
  Result := LowerCase(Trim(ATitle));
  if Copy(Result, 1, 4) = 'the ' then
    Result := Copy(Result, 5, MaxInt)
  else if Copy(Result, 1, 3) = 'an ' then
    Result := Copy(Result, 4, MaxInt)
  else if Copy(Result, 1, 2) = 'a ' then
    Result := Copy(Result, 3, MaxInt);
end;

function EditionKeyOf(const B: TLibBook): string;
const
  MARKS: array[0..2] of string = (':', ' (', ' [');
var
  Title, Author: string;
  K, P: Integer;
begin
  Title := Trim(B.Title);
  for K := Low(MARKS) to High(MARKS) do
  begin
    P := Pos(MARKS[K], Title);
    if P > 1 then
      Title := Trim(Copy(Title, 1, P - 1));
  end;
  // the first author, surname first (B.Author is the first creator only);
  // none: the file-as kept
  if Trim(B.Author) <> '' then
    Author := AuthorSortOf(B.Author)
  else
    Author := AuthorSortOf(B.AuthorSort);
  if (Title <> '') and (Author <> '') then
    Exit(TitleSortOf(Title) + '|' + LowerCase(Author));
  if (Trim(B.Identifier) <> '') and (Trim(B.Title) <> '') then
    Exit('id:' + Trim(B.Identifier) + '|' + LowerCase(Trim(B.Title)));
  Result := '';
end;

function BookKeyOf(const AFile: string): string;
begin
  Result := SafeName(ExtractFileName(AFile)) + '-' + IntToStr(FileSizeOf(AFile)) + '-' + IntToStr(FileAge(AFile));
end;

function RemoteKeyOf(const AName, APath: string; ASize: Int64): string;
begin
  Result := SafeName(ExtractFileName(StringReplace(APath, '\', '/', [rfReplaceAll]))) + '-' + IntToStr(ASize) + '-'
    + IntToHex(EpubCrc32(0, PByte(AName), Length(AName)), 8);
end;

function DefaultBooksFolder: string;
var
  Home: string;
begin
  Home := GetEnvironmentVariable('HOME');
  if Home = '' then
    Home := '/tmp';
  Result := IncludeTrailingPathDelimiter(Home) + 'Documents/EpubUnum/Books';
end;

{ ---- the cover's thumbnail ---- }

function ScaleSurface(ASrc: PSDL_Surface; AW, AH: Integer): PSDL_Surface;
var
  Cur, Next: PSDL_Surface;
  W, H: Integer;
begin
  // ARGB8888 throughout; halved (bilinear, SDL 2.0.16 on) while more than
  // twice the size, then to the size - a smooth thumbnail of a big cover
  Result := nil;
  Cur := SDL_ConvertSurfaceFormat(ASrc, SDL_PIXELFORMAT_ARGB8888, 0);
  if Cur = nil then
    Exit;
  W := PSDL_SurfaceHead(Cur)^.w;
  H := PSDL_SurfaceHead(Cur)^.h;
  while Assigned(SDL_SoftStretchLinear) and (W > 2 * AW) and (H > 2 * AH) do
  begin
    W := W div 2;
    H := H div 2;
    Next := SDL_CreateRGBSurfaceWithFormat(0, W, H, 32, SDL_PIXELFORMAT_ARGB8888);
    if Next = nil then
      Break;
    SDL_SoftStretchLinear(Cur, nil, Next, nil);
    SDL_FreeSurface(Cur);
    Cur := Next;
  end;
  Next := SDL_CreateRGBSurfaceWithFormat(0, AW, AH, 32, SDL_PIXELFORMAT_ARGB8888);
  if Next <> nil then
  begin
    if Assigned(SDL_SoftStretchLinear) then
      SDL_SoftStretchLinear(Cur, nil, Next, nil)
    else
      SDL_UpperBlitScaled(Cur, nil, Next, nil);
  end;
  SDL_FreeSurface(Cur);
  Result := Next;
end;

function MakeThumb(ABook: TEpubBook; const ADest: string): string;
var
  Data: TBytes;
  S, T, Flat: PSDL_Surface;
  W, H: Integer;
begin
  // the cover, made THUMB_H high; '' when there is none or it cannot be read
  Result := '';
  if (ABook.CoverPath = '') or not Assigned(IMG_Load_RW) then
    Exit;
  try
    Data := ABook.ReadResource(ABook.CoverPath);
  except
    Data := nil;
  end;
  if Length(Data) = 0 then
    Exit;
  S := IMG_Load_RW(SDL_RWFromConstMem(@Data[0], Length(Data)), 1);
  if S = nil then
    Exit;
  try
    W := PSDL_SurfaceHead(S)^.w;
    H := PSDL_SurfaceHead(S)^.h;
    if (W <= 0) or (H <= 0) then
      Exit;
    if H > THUMB_H then
    begin
      W := Max(1, Round(W * THUMB_H / H));
      H := THUMB_H;
    end;
    T := ScaleSurface(S, W, H);
    if T = nil then
      Exit;
    // laid on white: a JPEG keeps no transparency, and a cover drawn
    // black on transparent (the IDPF Georgia sample) came out all black
    Flat := SDL_CreateRGBSurfaceWithFormat(0, W, H, 32, SDL_PIXELFORMAT_ARGB8888);
    if Flat <> nil then
    begin
      SDL_FillRect(Flat, nil, $FFFFFFFF);
      SDL_UpperBlit(T, nil, Flat, nil);   // blended: a surface with alpha blends by default
      SDL_FreeSurface(T);
      T := Flat;
    end;
    try
      if Assigned(IMG_SaveJPG_RW) then
      begin
        Result := ADest + '.jpg';
        if IMG_SaveJPG_RW(T, SDL_RWFromFile(PAnsiChar(Result), 'wb'), 1, 85) <> 0 then
          Result := '';
      end;
      if Result = '' then
      begin
        Result := ADest + '.bmp';
        if SDL_SaveBMP_RW(T, SDL_RWFromFile(PAnsiChar(Result), 'wb'), 1) <> 0 then
          Result := '';
      end;
    finally
      SDL_FreeSurface(T);
    end;
  finally
    SDL_FreeSurface(S);
  end;
end;

{ ---- TLibraryScan ---- }

constructor TLibraryScan.Create(AFolders, AExtra: TStrings; const ACacheDir: string; const ARemote: TLibBookArray);
begin
  Remote := Copy(ARemote);
  Folders := TStringList.Create;
  Folders.Assign(AFolders);
  Extra := TStringList.Create;
  Extra.Assign(AExtra);
  CacheDir := ACacheDir;
  InitCriticalSection(Lock);
  inherited Create(False);
end;

destructor TLibraryScan.Destroy;
begin
  Folders.Free;
  Extra.Free;
  DoneCriticalSection(Lock);
  inherited;
end;

function TLibraryScan.GetCurrent: string;
begin
  EnterCriticalSection(Lock);
  try
    Result := Current;
    UniqueString(Result);
  finally
    LeaveCriticalSection(Lock);
  end;
end;

procedure FindBooks(const ADir: string; ADepth: Integer; AList: TStrings);
var
  SR: TSearchRec;
  Dir: string;
begin
  // the .epub files in ADir and its folders (four deep at most)
  Dir := IncludeTrailingPathDelimiter(ADir);
  if FindFirst(Dir + '*', faAnyFile, SR) <> 0 then
    Exit;
  try
    repeat
      if (SR.Name = '.') or (SR.Name = '..') or (SR.Name[1] = '.') then
        Continue;
      if SR.Attr and faDirectory <> 0 then
      begin
        if ADepth < 4 then
          FindBooks(Dir + SR.Name, ADepth + 1, AList);
      end
      else if SameText(ExtractFileExt(SR.Name), '.epub') then
        AList.Add(Dir + SR.Name);
    until FindNext(SR) <> 0;
  finally
    FindClose(SR);
  end;
end;

procedure TLibraryScan.Execute;
var
  Files: TStringList;
  Ini: TMemIniFile;
  I, N: Integer;
  B: TLibBook;
  Book: TEpubBook;
  F, Sec: string;
  Changed: Boolean;
begin
  Files := TStringList.Create;
  Ini := nil;
  try
    try
      Files.Sorted := True;
      Files.Duplicates := dupIgnore;
      for I := 0 to Folders.Count - 1 do
        if DirectoryExists(Folders[I]) then
          FindBooks(ExpandFileName(Folders[I]), 0, Files);
      for I := 0 to Extra.Count - 1 do
        if FileExists(Extra[I]) then
          Files.Add(ExpandFileName(Extra[I]));
      InterlockedExchange(Found, Files.Count);
      ForceDirectories(IncludeTrailingPathDelimiter(CacheDir) + 'thumbs');
      Ini := TMemIniFile.Create(IncludeTrailingPathDelimiter(CacheDir) + 'library.ini');
      Changed := False;
      SetLength(Books, Files.Count);
      N := 0;
      for I := 0 to Files.Count - 1 do
      begin
        F := Files[I];
        EnterCriticalSection(Lock);
        Current := ExtractFileName(F);
        LeaveCriticalSection(Lock);
        B := Default(TLibBook);
        B.FileName := F;
        B.Key := BookKeyOf(F);
        Sec := B.Key;
        if Ini.ReadString(Sec, 'v', '') = CACHE_VERSION then
        begin
          // read before: from the cache
          B.Title := Ini.ReadString(Sec, 'title', '');
          B.Author := Ini.ReadString(Sec, 'author', '');
          B.AuthorSort := Ini.ReadString(Sec, 'authorsort', '');
          B.Identifier := Ini.ReadString(Sec, 'id', '');
          B.Date := Ini.ReadString(Sec, 'date', '');
          B.Subject := Ini.ReadString(Sec, 'subject', '');
          B.Thumb := Ini.ReadString(Sec, 'thumb', '');
          B.Failed := Ini.ReadString(Sec, 'failed', '');
          if (B.Thumb <> '') and not FileExists(B.Thumb) then
            B.Thumb := '';
        end
        else
        begin
          // its package only (lib/'s CreateHeader: not the timings)
          Inc(Fresh);
          try
            Book := TEpubBook.CreateHeader(F);
            try
              B.Title := Trim(Book.Title);
              if Book.Creators.Count > 0 then
                B.Author := Trim(Book.Creators[0]);
              B.AuthorSort := Trim(Book.CreatorFileAs);
              B.Identifier := Book.Identifier;
              B.Date := Book.Date;
              if Book.Subjects.Count > 0 then
                B.Subject := Trim(Book.Subjects[0]);
              B.Thumb := MakeThumb(Book, IncludeTrailingPathDelimiter(CacheDir) + 'thumbs/' + B.Key);
            finally
              Book.Free;
            end;
          except
            on E: Exception do
              B.Failed := E.Message;
          end;
          Ini.WriteString(Sec, 'v', CACHE_VERSION);
          Ini.WriteString(Sec, 'file', F);
          Ini.WriteString(Sec, 'title', B.Title);
          Ini.WriteString(Sec, 'author', B.Author);
          Ini.WriteString(Sec, 'authorsort', B.AuthorSort);
          Ini.WriteString(Sec, 'id', B.Identifier);
          Ini.WriteString(Sec, 'date', B.Date);
          Ini.WriteString(Sec, 'subject', B.Subject);
          Ini.WriteString(Sec, 'thumb', B.Thumb);
          Ini.WriteString(Sec, 'failed', B.Failed);
          Changed := True;
        end;
        if B.Title = '' then
          B.Title := ChangeFileExt(ExtractFileName(F), '');
        Books[N] := B;
        Inc(N);
        InterlockedExchange(Done, N);
      end;
      // Private's books: by their key; read through the link when not in the
      // cache and their BookManager is reachable
      InterlockedExchange(Found, Files.Count + Length(Remote));
      SetLength(Books, N + Length(Remote));
      for I := 0 to High(Remote) do
      begin
        B := Remote[I];
        EnterCriticalSection(Lock);
        Current := B.Title;
        LeaveCriticalSection(Lock);
        Sec := B.Key;
        if Ini.ReadString(Sec, 'v', '') = CACHE_VERSION then
        begin
          B.Title := Ini.ReadString(Sec, 'title', B.Title);
          B.Author := Ini.ReadString(Sec, 'author', '');
          B.AuthorSort := Ini.ReadString(Sec, 'authorsort', '');
          B.Identifier := Ini.ReadString(Sec, 'id', '');
          B.Date := Ini.ReadString(Sec, 'date', '');
          B.Subject := Ini.ReadString(Sec, 'subject', '');
          B.Thumb := Ini.ReadString(Sec, 'thumb', '');
          if (B.Thumb <> '') and not FileExists(B.Thumb) then
            B.Thumb := '';
        end
        else if B.Available then
        begin
          Inc(Fresh);
          try
            // a local copy is read from the file; else through the link
            if B.LocalCopy <> '' then
              Book := TEpubBook.CreateHeader(B.LocalCopy)
            else
              Book := TEpubBook.CreateHeader(B.FileName);
            try
              if Trim(Book.Title) <> '' then
                B.Title := Trim(Book.Title);
              if Book.Creators.Count > 0 then
                B.Author := Trim(Book.Creators[0]);
              B.AuthorSort := Trim(Book.CreatorFileAs);
              B.Identifier := Book.Identifier;
              B.Date := Book.Date;
              if Book.Subjects.Count > 0 then
                B.Subject := Trim(Book.Subjects[0]);
              B.Thumb := MakeThumb(Book, IncludeTrailingPathDelimiter(CacheDir) + 'thumbs/' + B.Key);
            finally
              Book.Free;
            end;
            Ini.WriteString(Sec, 'v', CACHE_VERSION);
            Ini.WriteString(Sec, 'file', B.FileName);
            Ini.WriteString(Sec, 'title', B.Title);
            Ini.WriteString(Sec, 'author', B.Author);
            Ini.WriteString(Sec, 'authorsort', B.AuthorSort);
            Ini.WriteString(Sec, 'id', B.Identifier);
            Ini.WriteString(Sec, 'date', B.Date);
            Ini.WriteString(Sec, 'subject', B.Subject);
            Ini.WriteString(Sec, 'thumb', B.Thumb);
            Changed := True;
          except
            on E: Exception do
              B.Failed := E.Message;   // not kept: tried again next time
          end;
        end;
        Books[N] := B;
        Inc(N);
        InterlockedExchange(Done, N);
      end;
      SetLength(Books, N);
      if Changed then
        Ini.UpdateFile;
    except
      on E: Exception do
      begin
        EnterCriticalSection(Lock);
        Current := 'error: ' + E.Message;
        LeaveCriticalSection(Lock);
      end;
    end;
  finally
    Ini.Free;
    Files.Free;
    InterlockedExchange(Finished, 1);
  end;
end;

end.
