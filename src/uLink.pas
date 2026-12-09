{ uLink - fpcReader's side of the link with BookManager (epubunum's
  notes/Link-protocol.md): the Private library (ui-design-1 1).

  fpcReader is a reader WITHOUT a server of its own: it hears the
  BookManagers' announcements (UDP 47820, the port shared - SO_REUSEADDR),
  looks for one on this machine too (127.0.0.1, ports 47821 - 47830 - the
  owner 2026-12-09: bookmanagerd may run on the same Pi, whose broadcasts
  need not come back to it), pairs by asking the server for a code (6a:
  the code is shown by bookmanagerd's admin program, typed here) and
  speaks LINK 2 only (12): a server proves the pairing on /info before
  anything is sent to it, every call is signed with its session, the
  token is never sent; a server of link 1 is told to update (12d).

  The proofs, ids, nonces and URL coding are fpcBookManager's own
  (common/uLinkCommon.pas, uSha256.pas - the submodule
  external/fpcBookManager): one definition with the server's.

  The TLink thread does every call but pairing's; the window reads what
  it found through Snapshot. A book is read by TLinkBookStream - blocks
  of 512 KiB by signed /book calls, the last 32 kept (section 7) - and
  its audio is played from the server's /slice (LinkSliceUrl). }
unit uLink;

{$mode delphi}{$H+}

interface

uses
  Classes, SysUtils, DateUtils, Math, fpjson, fphttpclient, Sockets, BaseUnix,
  uLinkCommon, uSha256, uLinkSite;

const
  LINK_BOOK_SCHEME = 'bookmanager://';
  STREAM_BLOCK = 512 * 1024;
  STREAM_BLOCKS_KEPT = 32;
  LINK_LIST_MS = 20000;         // /books asked for this often (section 7)
  LINK_LOCAL_LOOK_MS = 10000;   // 127.0.0.1's ports looked at this often
  TICKET_AGAIN_MS = 300000;     // a pairing by ticket that did not work: again after 5 minutes (6b)
  { What fpcReader is called at the link site (register.php's app). }
  SITE_APP = 'fpcReader';

type
  TLinkBook = record
    Path, Name: string;
    Size: Int64;
    Modified: string;
    Downloadable: string;
  end;
  TLinkBookArray = array of TLinkBook;

  { A BookManager heard (or found on this machine). Its fields are the
    link thread's; the window reads a copy (TLink.Snapshot). }
  TLinkServer = class
  public
    Id, Name, Nick, Host: string;
    Port, Link: Integer;
    HeardAt: QWord;            // last announcement or /info, GetTickCount64
    Local: Boolean;            // on this machine (127.0.0.1)
    Token: string;             // the pairing's ('' none)
    Session: string;           // 12b, '' until proved
    Proved: Boolean;           // 12a, at Host:Port
    Reachable: Boolean;        // its books are readable: proved and a list answered (section 7)
    Listed: Boolean;
    ListedAt: QWord;
    ProveAt: QWord;            // the next try to prove, 0 = at once
    Books: TLinkBookArray;
    Note: string;              // why not reachable, for the log and the screen
    TicketAt: QWord;           // the last pairing by ticket tried (0 never)
    ByTicket: Boolean;         // paired by a ticket of the link site
    Lock: TRTLCriticalSection;
    constructor Create;
    destructor Destroy; override;
    function Shown: string;
    function Address: string;
  end;

  { What the window is shown of a server. }
  TLinkServerInfo = record
    Id, Shown, Host, Note: string;
    Port, Link: Integer;
    Paired, Reachable, Local, ByTicket: Boolean;
    Books: TLinkBookArray;
  end;
  TLinkServerInfoArray = array of TLinkServerInfo;

  TLink = class(TThread)
  private
    FLock: TRTLCriticalSection;
    FServers: TList;           // of TLinkServer, never freed while the program runs
    FSock: LongInt;
    FLocalAt: QWord;
    FChanged: LongInt;
    FLogLines: TStringList;
    procedure Heard(const AJson, AFrom: string);
    procedure LookLocal;
    procedure Tend(S: TLinkServer);
    procedure PairByTicket(S: TLinkServer);
    procedure Say(const AText: string);
    function FindLocked(const AId: string): TLinkServer;
  protected
    procedure Execute; override;
  public
    ReaderId, ReaderName: string;
    { Tokens kept: server id -> token (the settings' [link]). Read by the
      thread, set by the window (Pair). }
    Tokens: TStringList;
    { The link site (Link-protocol 6b): this reader's key there ('' none)
      and whether an account has it - set by the window (Lock). }
    SiteKey: string;
    SiteClaimed: Boolean;
    { Pairings made here by ticket (id=token): the window keeps them. }
    NewTokens: TStringList;
    constructor Create(const AReaderId, AReaderName: string; ATokens: TStrings);
    destructor Destroy; override;
    { What has been found, for the window. }
    function Snapshot: TLinkServerInfoArray;
    { True once after something changed (a server came, went, listed). }
    function TakeChanged: Boolean;
    { The log's lines the thread has to say (the window logs them). }
    function TakeLog: string;
    { The server of that id, nil = none (the thread keeps it). }
    function ServerOf(const AId: string): TLinkServer;
    { 6a: asks server AId for a code (shown by its admin program). '' =
      asked; else why not. }
    function AskPair(const AId: string): string;
    { 6a: the code typed: the token kept (ATokenOut), '' = paired. }
    function ConfirmPair(const AId, ACode: string; out ATokenOut: string): string;
    { Forget a pairing (this side only). }
    procedure Forget(const AId: string);
    { The pairings made by ticket since asked (id=token lines), '' none. }
    function TakeNewTokens: string;
    { The link site's state, as the window sets it. }
    procedure SetSite(const AKey: string; AClaimed: Boolean);
  end;

  { Joining the owner's account at link.epubunum.com (Link-protocol 6b):
    registered once (the key kept by the window), a code asked for and
    shown, the site asked every few seconds until the code is typed
    there. Read by the window under Lock. }
  TSiteJoin = class(TThread)
  protected
    procedure Execute; override;
  public
    Lock: TRTLCriticalSection;
    ReaderId, Title: string;
    Key: string;               // in: the key kept ('' = register); out: the key to keep
    Code, SiteAddr, Url: string;
    Until_: QWord;             // the code lasts until then (GetTickCount64)
    Claimed: Boolean;
    Error: string;
    Stage: string;             // what it is doing, for the screen
    constructor Create(const AReaderId, ATitle, AKey: string);
    destructor Destroy; override;
  end;


  { A book of a server, read by blocks of signed /book calls. }
  TLinkBookStream = class(TStream)
  private
    FServer: TLinkServer;
    FPath: string;
    FSize, FPos: Int64;
    FBlocks: array[0..STREAM_BLOCKS_KEPT - 1] of record
      Index: Int64;
      Data: TBytes;
      Used: QWord;
    end;
    FUse: QWord;
    FLock: TRTLCriticalSection;
    function Block(AIndex: Int64): TBytes;
  protected
    function GetSize: Int64; override;
  public
    constructor Create(AServer: TLinkServer; const APath: string; ASize: Int64);
    destructor Destroy; override;
    function Read(var Buffer; Count: LongInt): LongInt; override;
    function Write(const Buffer; Count: LongInt): LongInt; override;
    function Seek(const Offset: Int64; Origin: TSeekOrigin): Int64; override;
  end;

var
  { The link, while the program runs (nil before it starts). }
  GLink: TLink = nil;

var
  { The link site's address: '' = link.epubunum.com (LINK_SITE_URL).
    Another only for testing ([site] url in the ini) - set before the
    threads start. }
  LinkSiteUrl: string = '';

{ Leaves the account at the link site (release.php): '' = done, else why
  not. The pairings made by ticket are forgotten by the window. }
function SiteSignOut(const AReaderId, AKey: string): string;
{ A book's name in the library: bookmanager://<server id>/<path, URL-encoded>. }
function LinkBookName(const AServerId, APath: string): string;
{ Its parts back; False when it is not such a name. }
function SplitLinkBookName(const AName: string; out AServerId, APath: string): Boolean;
{ The size listed for that book, -1 not known. }
function LinkBookSize(const AName: string): Int64;
{ Opens a bookmanager:// book for lib/ (Epub.Zip's EpubStreamOpener): nil
  for any other name. }
function OpenLinkBook(const AFileName: string): TStream;
{ The player's address for bytes AOffset .. AOffset + ALength - 1 of a
  book of server S (12b: id, session and the slice's proof). }
function LinkSliceUrl(S: TLinkServer; const APath: string; AOffset, ALength: Int64; const AType: string): string;
{ A signed call to S (12b); retried once after "session gone". Status 0:
  not reached. ABody: what came, at most AMost bytes. }
function LinkCall(S: TLinkServer; const AMethod, ATarget: string; out AStatus: Integer; out ABody: TBytes;
  AMost: Int64 = ANSWER_MOST): Boolean;

implementation

const
  CONNECT_MS = 3000;
  IO_MS = 15000;

function LinkBookName(const AServerId, APath: string): string;
begin
  Result := LINK_BOOK_SCHEME + AServerId + '/' + UrlEncode(APath);
end;

function SplitLinkBookName(const AName: string; out AServerId, APath: string): Boolean;
var
  Rest: string;
  P: Integer;
begin
  Result := False;
  AServerId := '';
  APath := '';
  if Copy(AName, 1, Length(LINK_BOOK_SCHEME)) <> LINK_BOOK_SCHEME then
    Exit;
  Rest := Copy(AName, Length(LINK_BOOK_SCHEME) + 1, MaxInt);
  P := Pos('/', Rest);
  if P < 2 then
    Exit;
  AServerId := Copy(Rest, 1, P - 1);
  APath := UrlDecode(Copy(Rest, P + 1, MaxInt));
  Result := APath <> '';
end;

{ ---- HTTP ---- }

function HttpDo(const AMethod, AUrl: string; AHeaders: TStrings; out AStatus: Integer; out ABody: TBytes;
  AMost: Int64): Boolean;
var
  C: TFPHTTPClient;
  M: TCappedStream;
  I: Integer;
begin
  // one call, the connection closed after it (section 5); never more than
  // AMost bytes kept (5b)
  Result := False;
  AStatus := 0;
  ABody := nil;
  C := TFPHTTPClient.Create(nil);
  M := TCappedStream.Create(AMost);
  try
    try
      C.KeepConnection := False;
      C.ConnectTimeout := CONNECT_MS;
      C.IOTimeout := IO_MS;
      C.AllowRedirect := False;
      if AHeaders <> nil then
        for I := 0 to AHeaders.Count - 1 do
          C.AddHeader(AHeaders.Names[I], AHeaders.ValueFromIndex[I]);
      C.HTTPMethod(AMethod, AUrl, M, []);
      AStatus := C.ResponseStatusCode;
      SetLength(ABody, M.Size);
      if M.Size > 0 then
        Move(M.Memory^, ABody[0], M.Size);
      Result := True;
    except
      on E: Exception do
      begin
        AStatus := 0;
        SetLength(ABody, Length(E.Message));
        if Length(E.Message) > 0 then
          Move(E.Message[1], ABody[0], Length(E.Message));
      end;
    end;
  finally
    M.Free;
    C.Free;
  end;
end;

function BodyText(const ABody: TBytes): string;
begin
  SetString(Result, PAnsiChar(@ABody[0]), Length(ABody));
end;

function ErrorOf(const ABody: TBytes): string;
var
  O: TJSONObject;
begin
  // {"ok":false,"error":"..."} - shown as it is (section 5), one line
  Result := '';
  if Length(ABody) = 0 then
    Exit;
  O := ParseJsonObject(BodyText(ABody));
  if O <> nil then
    try
      Result := Tidy(JStr(O, 'error'));
    finally
      O.Free;
    end;
  if Result = '' then
    Result := Tidy(Copy(BodyText(ABody), 1, 120));
end;

{ ---- TLinkServer ---- }

constructor TLinkServer.Create;
begin
  inherited;
  InitCriticalSection(Lock);
end;

destructor TLinkServer.Destroy;
begin
  DoneCriticalSection(Lock);
  inherited;
end;

function TLinkServer.Shown: string;
begin
  // a program is shown by its nick, else its name (section 2)
  if Nick <> '' then
    Result := Nick
  else if Name <> '' then
    Result := Name
  else
    Result := 'BookManager';
end;

function TLinkServer.Address: string;
begin
  Result := Host + ':' + IntToStr(Port);
end;

function ProveServer(S: TLinkServer; const AReaderId: string; out ANote: string): Boolean;
var
  Nonce, Url, Token, Proof, Want: string;
  Status: Integer;
  Body: TBytes;
  O: TJSONObject;
begin
  // 12a: /info with our id and a nonce, no token; the proof signs the
  // address we connected to
  Result := False;
  ANote := '';
  EnterCriticalSection(S.Lock);
  Token := S.Token;
  Url := 'http://' + S.Address;
  LeaveCriticalSection(S.Lock);
  Nonce := NewToken;
  if not HttpDo('GET', Url + '/info?client=' + UrlEncode(AReaderId) + '&nonce=' + Nonce, nil, Status, Body,
    ANSWER_MOST_STRANGER) or (Status <> 200) then
  begin
    ANote := 'not reached';
    Exit;
  end;
  O := ParseJsonObject(BodyText(Body));
  if O = nil then
  begin
    ANote := 'answered no /info';
    Exit;
  end;
  try
    if JInt(O, 'link', 1) < 2 then
    begin
      ANote := 'needs updating';   // link 1 (12d): nothing is sent to it
      Exit;
    end;
    if (Token = '') or not JBool(O, 'paired') then
    begin
      ANote := 'not paired';
      Exit;
    end;
    Proof := JStr(O, 'proof');
    Want := LinkServerProof(Token, S.Id, AReaderId, Nonce, S.Address);
    if (Proof = '') or not SameSecret(Proof, Want) then
    begin
      ANote := 'did not prove our pairing';
      Exit;
    end;
    EnterCriticalSection(S.Lock);
    S.Session := JStr(O, 'session');
    S.Proved := S.Session <> '';
    LeaveCriticalSection(S.Lock);
    Result := S.Session <> '';
    if not Result then
      ANote := 'gave no session';
  finally
    O.Free;
  end;
end;

function LinkCall(S: TLinkServer; const AMethod, ATarget: string; out AStatus: Integer; out ABody: TBytes;
  AMost: Int64): Boolean;
var
  H: TStringList;
  Nonce, Session, Token, Url, Note: string;
  Try_: Integer;
begin
  // 12b: X-Link-Id, -Session, -Nonce, -Proof - never the token
  Result := False;
  AStatus := 0;
  ABody := nil;
  if GLink = nil then
    Exit;
  H := TStringList.Create;
  try
    for Try_ := 1 to 2 do
    begin
      EnterCriticalSection(S.Lock);
      Session := S.Session;
      Token := S.Token;
      Url := 'http://' + S.Address;
      LeaveCriticalSection(S.Lock);
      if (Session = '') or (Token = '') then
        Exit;
      Nonce := NewToken;
      H.Clear;
      H.Values['X-Link-Id'] := GLink.ReaderId;
      H.Values['X-Link-Session'] := Session;
      H.Values['X-Link-Nonce'] := Nonce;
      H.Values['X-Link-Proof'] := LinkCallProof(Token, Session, Nonce, AMethod, ATarget);
      H.Values['X-Link-Client'] := UrlEncode(GLink.ReaderName);
      Result := HttpDo(AMethod, Url + ATarget, H, AStatus, ABody, AMost);
      // "session gone": /info again, the call once more
      if (AStatus = 401) and (Try_ = 1) and (Pos('session', LowerCase(ErrorOf(ABody))) > 0) then
      begin
        if not ProveServer(S, GLink.ReaderId, Note) then
          Exit;
        Continue;
      end;
      Break;
    end;
  finally
    H.Free;
  end;
end;

function LinkSliceUrl(S: TLinkServer; const APath: string; AOffset, ALength: Int64; const AType: string): string;
var
  Session, Token, Off, Len: string;
begin
  // a player sets no headers: the proof is in the address (12b)
  EnterCriticalSection(S.Lock);
  Session := S.Session;
  Token := S.Token;
  Result := 'http://' + S.Address;
  LeaveCriticalSection(S.Lock);
  Off := IntToStr(AOffset);
  Len := IntToStr(ALength);
  Result := Result + '/slice?path=' + UrlEncode(APath) + '&offset=' + Off + '&length=' + Len + '&type='
    + UrlEncode(AType) + '&id=' + UrlEncode(GLink.ReaderId) + '&session=' + Session + '&proof='
    + LinkSliceProof(Token, Session, APath, Off, Len);
end;

{ ---- TLink ---- }

constructor TLink.Create(const AReaderId, AReaderName: string; ATokens: TStrings);
begin
  InitCriticalSection(FLock);
  FServers := TList.Create;
  FLogLines := TStringList.Create;
  Tokens := TStringList.Create;
  Tokens.Assign(ATokens);
  NewTokens := TStringList.Create;
  ReaderId := AReaderId;
  ReaderName := AReaderName;
  FSock := -1;
  inherited Create(False);
end;

destructor TLink.Destroy;
var
  I: Integer;
begin
  Terminate;
  WaitFor;
  if FSock >= 0 then
    CloseSocket(FSock);
  for I := 0 to FServers.Count - 1 do
    TLinkServer(FServers[I]).Free;
  FServers.Free;
  FLogLines.Free;
  Tokens.Free;
  NewTokens.Free;
  DoneCriticalSection(FLock);
  inherited;
end;

procedure TLink.Say(const AText: string);
begin
  EnterCriticalSection(FLock);
  FLogLines.Add('link: ' + AText);
  LeaveCriticalSection(FLock);
end;

function TLink.TakeLog: string;
begin
  EnterCriticalSection(FLock);
  try
    Result := FLogLines.Text;
    FLogLines.Clear;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TLink.TakeChanged: Boolean;
begin
  Result := InterlockedExchange(FChanged, 0) <> 0;
end;

function TLink.FindLocked(const AId: string): TLinkServer;
var
  I: Integer;
begin
  Result := nil;
  for I := 0 to FServers.Count - 1 do
    if TLinkServer(FServers[I]).Id = AId then
      Exit(TLinkServer(FServers[I]));
end;

function TLink.ServerOf(const AId: string): TLinkServer;
begin
  EnterCriticalSection(FLock);
  try
    Result := FindLocked(AId);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TLink.Heard(const AJson, AFrom: string);
var
  O: TJSONObject;
  Id, App: string;
  S: TLinkServer;
  Port: Integer;
  Moved: Boolean;
begin
  // an announcement (section 3): BookManagers only; one that proves
  // nothing until its /info does (12a)
  O := ParseJsonObject(AJson);
  if O = nil then
    Exit;
  try
    App := JStr(O, 'app');
    Id := CleanId(Tidy(JStr(O, 'id')));
    Port := JInt(O, 'port', 0);
    if (App <> APP_SERVER) or not LinkIsId(Id) then
      Exit;
    EnterCriticalSection(FLock);
    try
      S := FindLocked(Id);
      if JBool(O, 'bye') or (Port <= 0) or (Port > 65535) then
      begin
        // a goodbye counts from the address the id is heard at
        if (S <> nil) and (S.Host = AFrom) and not S.Local then
        begin
          S.HeardAt := 0;
          InterlockedExchange(FChanged, 1);
        end;
        Exit;
      end;
      if S = nil then
      begin
        S := TLinkServer.Create;
        S.Id := Id;
        S.Token := Tokens.Values[Id];
        FServers.Add(S);
        Say(Format('heard %s (%s) at %s:%d', [Tidy(JStr(O, 'name')), Id, AFrom, Port]));
      end
      // heard at ANOTHER address while the first is still heard: not taken
      // (section 3); a server found on this machine keeps 127.0.0.1
      else if S.Local or ((S.Host <> AFrom) and (S.HeardAt > 0)
        and (GetTickCount64 - S.HeardAt < LINK_GONE_SECONDS * 1000)) then
      begin
        if S.Host = AFrom then
          S.HeardAt := GetTickCount64;
        Exit;
      end;
      Moved := (S.Host <> AFrom) or (S.Port <> Port);
      S.Name := Tidy(JStr(O, 'name'));
      S.Nick := Tidy(JStr(O, 'nick'));
      S.Link := JInt(O, 'link', 1);
      if Moved then
      begin
        EnterCriticalSection(S.Lock);
        S.Host := AFrom;
        S.Port := Port;
        S.Proved := False;   // proved again at the new address (12a)
        S.Session := '';
        S.Reachable := False;
        S.ProveAt := 0;
        LeaveCriticalSection(S.Lock);
        InterlockedExchange(FChanged, 1);
      end;
      if S.HeardAt = 0 then
        InterlockedExchange(FChanged, 1);
      S.HeardAt := GetTickCount64;
    finally
      LeaveCriticalSection(FLock);
    end;
  finally
    O.Free;
  end;
end;

procedure TLink.LookLocal;
var
  P, Status: Integer;
  Body: TBytes;
  O: TJSONObject;
  S: TLinkServer;
  Id: string;
begin
  // bookmanagerd on this machine (the owner 2026-12-09 01:55): /info at
  // 127.0.0.1's link ports - its broadcasts need not come back here
  for P := LINK_HTTP_PORT to LINK_HTTP_PORT + LINK_HTTP_PORTS - 1 do
  begin
    if Terminated then
      Exit;
    if not HttpDo('GET', 'http://127.0.0.1:' + IntToStr(P) + '/info', nil, Status, Body, ANSWER_MOST_STRANGER)
      or (Status <> 200) then
      Continue;
    O := ParseJsonObject(BodyText(Body));
    if O = nil then
      Continue;
    try
      Id := CleanId(Tidy(JStr(O, 'id')));
      if (JStr(O, 'app') <> APP_SERVER) or not LinkIsId(Id) then
        Continue;
      EnterCriticalSection(FLock);
      try
        S := FindLocked(Id);
        if S = nil then
        begin
          S := TLinkServer.Create;
          S.Id := Id;
          S.Token := Tokens.Values[Id];
          FServers.Add(S);
          Say(Format('found %s (%s) on this machine at 127.0.0.1:%d', [Tidy(JStr(O, 'name')), Id, P]));
        end;
        if (not S.Local) or (S.Port <> P) then
        begin
          EnterCriticalSection(S.Lock);
          S.Host := '127.0.0.1';
          S.Port := P;
          S.Proved := False;
          S.Session := '';
          S.Reachable := False;
          S.ProveAt := 0;
          LeaveCriticalSection(S.Lock);
          InterlockedExchange(FChanged, 1);
        end;
        S.Local := True;
        S.Name := Tidy(JStr(O, 'name'));
        S.Nick := Tidy(JStr(O, 'nick'));
        S.Link := JInt(O, 'link', 1);
        if S.HeardAt = 0 then
          InterlockedExchange(FChanged, 1);
        S.HeardAt := GetTickCount64;
      finally
        LeaveCriticalSection(FLock);
      end;
    finally
      O.Free;
    end;
  end;
end;

procedure TLink.Tend(S: TLinkServer);
var
  Ticketing, Same: Boolean;
  Note: string;
  Status, I: Integer;
  Body: TBytes;
  O: TJSONObject;
  A: TJSONArray;
  Item: TJSONObject;
  Books: TLinkBookArray;
  B: TLinkBook;
  Gone, WasReachable: Boolean;
begin
  // one server: gone when not heard 10 s; proved when it comes up; its
  // books asked for when proved and every 20 s after (section 7)
  Gone := (S.HeardAt = 0) or (GetTickCount64 - S.HeardAt > LINK_GONE_SECONDS * 1000 + 2000 * Ord(S.Local) * 5);
  if Gone then
  begin
    if S.Reachable or S.Proved then
    begin
      EnterCriticalSection(S.Lock);
      S.Reachable := False;
      S.Proved := False;
      S.Session := '';
      S.ProveAt := 0;
      LeaveCriticalSection(S.Lock);
      Say(Format('%s (%s) is gone', [S.Shown, S.Id]));
      InterlockedExchange(FChanged, 1);
    end;
    Exit;
  end;
  if S.Token = '' then
  begin
    // the link site's account (6b): paired by a ticket when it is heard
    EnterCriticalSection(FLock);
    Ticketing := SiteClaimed and (SiteKey <> '');
    LeaveCriticalSection(FLock);
    if Ticketing and ((S.TicketAt = 0) or (GetTickCount64 - S.TicketAt > TICKET_AGAIN_MS)) then
    begin
      S.TicketAt := GetTickCount64;
      PairByTicket(S);
    end;
    if S.Token = '' then
    begin
      if (S.Note = '') or (S.Note = 'paired') then
      begin
        S.Note := 'not paired';
        InterlockedExchange(FChanged, 1);
      end;
      Exit;
    end;
  end;
  if not S.Proved then
  begin
    if (S.ProveAt > 0) and (GetTickCount64 < S.ProveAt) then
      Exit;
    if not ProveServer(S, ReaderId, Note) then
    begin
      // asked again after 10 s, after 60 s when it speaks link 1 (12a)
      if Note = 'needs updating' then
        S.ProveAt := GetTickCount64 + 60000
      else
        S.ProveAt := GetTickCount64 + 10000;
      if S.Note <> Note then
      begin
        if Note = 'needs updating' then
          Say(Format('%s at %s speaks link 1 - needs updating', [S.Id, S.Address]))
        else
          Say(Format('%s at %s: %s', [S.Id, S.Address, Note]));
        S.Note := Note;
        InterlockedExchange(FChanged, 1);
      end;
      Exit;
    end;
    Say(Format('%s (%s) at %s proved our pairing', [S.Shown, S.Id, S.Address]));
    S.Listed := False;
  end;
  if S.Listed and (GetTickCount64 - S.ListedAt < LINK_LIST_MS) then
    Exit;
  S.ListedAt := GetTickCount64;
  S.Listed := True;
  if not LinkCall(S, 'GET', '/books', Status, Body) or (Status <> 200) then
  begin
    Note := Format('its books not listed (%d %s)', [Status, ErrorOf(Body)]);
    if Status = 401 then
    begin
      // no longer paired there (ended on the server): proved again later
      EnterCriticalSection(S.Lock);
      S.Proved := False;
      S.Session := '';
      LeaveCriticalSection(S.Lock);
    end;
    if S.Note <> Note then
    begin
      Say(Format('%s: %s', [S.Shown, Note]));
      S.Note := Note;
    end;
    Exit;   // a failed list does not undo a reachable server (section 7)
  end;
  Books := nil;
  O := ParseJsonObject(BodyText(Body));
  if O <> nil then
    try
      A := O.Find('books') as TJSONArray;
      if (A <> nil) and (A.JSONType = jtArray) then
        for I := 0 to A.Count - 1 do
          if A.Items[I].JSONType = jtObject then
          begin
            Item := TJSONObject(A.Items[I]);
            // streamable false: not shown at all (section 7)
            if not JBool(Item, 'streamable', True) then
              Continue;
            B := Default(TLinkBook);
            B.Path := JStr(Item, 'path');
            B.Name := Tidy(JStr(Item, 'name'));
            B.Size := JInt(Item, 'size', -1);
            B.Modified := Tidy(JStr(Item, 'modified'));
            B.Downloadable := JStr(Item, 'downloadable', 'always');
            if (B.Path = '') or (B.Size <= 0) then
              Continue;
            SetLength(Books, Length(Books) + 1);
            Books[High(Books)] := B;
          end;
    finally
      O.Free;
    end;
  WasReachable := S.Reachable;
  EnterCriticalSection(S.Lock);
  // the library is read again only when something changed: the same list
  // every 20 s read Private again each time (0.0.20 on the Pi 5)
  Same := WasReachable and (S.Note = '') and (Length(S.Books) = Length(Books));
  if Same then
    for I := 0 to High(Books) do
      if (S.Books[I].Path <> Books[I].Path) or (S.Books[I].Name <> Books[I].Name)
        or (S.Books[I].Size <> Books[I].Size) or (S.Books[I].Modified <> Books[I].Modified)
        or (S.Books[I].Downloadable <> Books[I].Downloadable) then
      begin
        Same := False;
        Break;
      end;
  S.Books := Books;
  S.Reachable := True;
  S.Note := '';
  LeaveCriticalSection(S.Lock);
  if not WasReachable then
    Say(Format('%s: %d books', [S.Shown, Length(Books)]));
  if not Same then
    InterlockedExchange(FChanged, 1);
end;

procedure TLink.Execute;
var
  Addr: TInetSockAddr;
  From: TInetSockAddr;
  FromLen: TSockLen;
  Buf: array[0..2047] of AnsiChar;
  N, I, One: LongInt;
  Tv: TTimeVal;
  Line: string;
  List: array of TLinkServer;
begin
  // the announcements' port is SHARED (section 3): SO_REUSEADDR
  FSock := fpSocket(AF_INET, SOCK_DGRAM, 0);
  if FSock >= 0 then
  begin
    One := 1;
    fpSetSockOpt(FSock, SOL_SOCKET, SO_REUSEADDR, @One, SizeOf(One));
    Tv.tv_sec := 0;
    Tv.tv_usec := 500000;
    fpSetSockOpt(FSock, SOL_SOCKET, SO_RCVTIMEO, @Tv, SizeOf(Tv));
    Addr := Default(TInetSockAddr);
    Addr.sin_family := AF_INET;
    Addr.sin_port := htons(LINK_DISCOVERY_PORT);
    Addr.sin_addr.s_addr := 0;
    if fpBind(FSock, @Addr, SizeOf(Addr)) <> 0 then
    begin
      Say(Format('UDP %d cannot be listened on (%d): only this machine''s server is looked for',
        [LINK_DISCOVERY_PORT, SocketError]));
      CloseSocket(FSock);
      FSock := -1;
    end;
  end;
  FLocalAt := 0;
  while not Terminated do
  begin
    if FSock >= 0 then
    begin
      FromLen := SizeOf(From);
      N := fpRecvFrom(FSock, @Buf[0], SizeOf(Buf) - 1, 0, @From, @FromLen);
      if N > 0 then
      begin
        SetString(Line, Buf, N);
        Heard(Line, NetAddrToStr(From.sin_addr));
      end;
    end
    else
      Sleep(500);
    if Terminated then
      Break;
    if (FLocalAt = 0) or (GetTickCount64 - FLocalAt > LINK_LOCAL_LOOK_MS) then
    begin
      FLocalAt := GetTickCount64;
      LookLocal;
    end;
    // each server tended outside the list's lock (calls take time)
    EnterCriticalSection(FLock);
    List := nil;
    SetLength(List, FServers.Count);
    for I := 0 to FServers.Count - 1 do
      List[I] := TLinkServer(FServers[I]);
    for I := 0 to High(List) do
      List[I].Token := Tokens.Values[List[I].Id];
    LeaveCriticalSection(FLock);
    for I := 0 to High(List) do
    begin
      if Terminated then
        Break;
      try
        Tend(List[I]);
      except
        on E: Exception do
          Say(Format('%s: %s', [List[I].Id, E.Message]));
      end;
    end;
  end;
end;

procedure TLink.PairByTicket(S: TLinkServer);
var
  Status: Integer;
  Body: TBytes;
  O: TJSONObject;
  Key, Ticket, Secret, Nonce, Token, Proof, Url: string;
  Site: TLinkSite;
  H: TStringList;
begin
  // Link-protocol 6b and 12c: /info says "ticket" (an account has it);
  // ticket.php gives a ticket and its secret; POST /pair/ticket with a
  // nonce answers a PROOF - the token is made here from the secret, never
  // sent. Nothing is sent to a server of link 1 (12d).
  EnterCriticalSection(FLock);
  Key := SiteKey;
  LeaveCriticalSection(FLock);
  EnterCriticalSection(S.Lock);
  Url := 'http://' + S.Address;
  LeaveCriticalSection(S.Lock);
  if not HttpDo('GET', Url + '/info', nil, Status, Body, ANSWER_MOST_STRANGER) or (Status <> 200) then
    Exit;
  O := ParseJsonObject(BodyText(Body));
  if O = nil then
    Exit;
  try
    if JInt(O, 'link', 1) < 2 then
    begin
      S.Note := 'needs updating';
      Exit;
    end;
    if not JBool(O, 'ticket') then
    begin
      S.Note := 'in no account at the link site: pair by its code';
      Exit;
    end;
  finally
    O.Free;
  end;
  Site := TLinkSite.Create(SITE_APP, ReaderId, Key, LinkSiteUrl);
  try
    try
      Ticket := Site.Ticket(S.Id, Secret);
    except
      on E: ELinkSite do
      begin
        if E.Status = 403 then
          S.Note := 'not of this link site account'
        else
          S.Note := 'the link site: ' + E.Message;
        Say(Format('%s (%s): no ticket - %s', [S.Shown, S.Id, E.Message]));
        InterlockedExchange(FChanged, 1);
        Exit;
      end;
    end;
  finally
    Site.Free;
  end;
  if Secret = '' then
  begin
    S.Note := 'the link site gave no secret with the ticket - it needs updating';
    Say(S.Shown + ': ' + S.Note);
    Exit;
  end;
  Nonce := NewToken;
  H := TStringList.Create;
  try
    H.Values['X-Link-Client'] := UrlEncode(ReaderName);
    if not HttpDo('POST', Url + '/pair/ticket?client=' + UrlEncode(ReaderId) + '&ticket=' + UrlEncode(Ticket)
      + '&nonce=' + Nonce, H, Status, Body, ANSWER_MOST_STRANGER) or (Status = 0) then
      Exit;
  finally
    H.Free;
  end;
  if Status <> 200 then
  begin
    case Status of
      404: S.Note := 'takes no tickets: pair by its code';
      403: S.Note := 'refused the ticket: ' + ErrorOf(Body);
      429: S.Note := 'too many tickets refused: later';
    else
      S.Note := Format('/pair/ticket %d %s', [Status, ErrorOf(Body)]);
    end;
    Say(Format('%s (%s): %s', [S.Shown, S.Id, S.Note]));
    InterlockedExchange(FChanged, 1);
    Exit;
  end;
  O := ParseJsonObject(BodyText(Body));
  if O = nil then
    Exit;
  try
    // a token in the answer instead of a proof: a server of before (12c)
    if (JStr(O, 'token') <> '') or (JStr(O, 'proof') = '') then
    begin
      S.Note := 'answered a token, not a proof - it needs updating';
      Say(S.Shown + ': ' + S.Note);
      Exit;
    end;
    Proof := JStr(O, 'proof');
  finally
    O.Free;
  end;
  Token := LinkTicketToken(Secret, S.Id, ReaderId);
  if not SameSecret(Proof, LinkPairedProof(Token, Nonce)) then
  begin
    S.Note := 'its proof of the ticket''s pairing was wrong';
    Say(S.Shown + ': ' + S.Note);
    Exit;
  end;
  EnterCriticalSection(FLock);
  Tokens.Values[S.Id] := Token;
  NewTokens.Values[S.Id] := Token;
  LeaveCriticalSection(FLock);
  EnterCriticalSection(S.Lock);
  S.Token := Token;
  S.ByTicket := True;
  S.Proved := False;
  S.Session := '';
  S.ProveAt := 0;
  S.Note := '';
  LeaveCriticalSection(S.Lock);
  Say(Format('paired with %s (%s) by a ticket of the link site', [S.Shown, S.Id]));
  InterlockedExchange(FChanged, 1);
end;

function TLink.TakeNewTokens: string;
begin
  EnterCriticalSection(FLock);
  try
    Result := NewTokens.Text;
    NewTokens.Clear;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TLink.SetSite(const AKey: string; AClaimed: Boolean);
var
  I: Integer;
begin
  EnterCriticalSection(FLock);
  try
    SiteKey := AKey;
    SiteClaimed := AClaimed;
    // joined now: every unpaired server tried at once
    if AClaimed then
      for I := 0 to FServers.Count - 1 do
        TLinkServer(FServers[I]).TicketAt := 0;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

{ ---- the link site: joining, signing out ---- }

constructor TSiteJoin.Create(const AReaderId, ATitle, AKey: string);
begin
  InitCriticalSection(Lock);
  ReaderId := AReaderId;
  Title := ATitle;
  Key := AKey;
  Stage := 'Asking for a code...';
  FreeOnTerminate := False;
  inherited Create(False);
end;

destructor TSiteJoin.Destroy;
begin
  DoneCriticalSection(Lock);
  inherited;
end;

procedure TSiteJoin.Execute;
var
  Site: TLinkSite;
  C: TLinkSiteCode;
  Others: TLinkSiteInstalls;
  K: string;
  Wait, I: Integer;

  procedure SetStage(const AStage: string);
  begin
    EnterCriticalSection(Lock);
    Stage := AStage;
    LeaveCriticalSection(Lock);
  end;

begin
  EnterCriticalSection(Lock);
  K := Key;
  LeaveCriticalSection(Lock);
  Site := TLinkSite.Create(SITE_APP, ReaderId, K, LinkSiteUrl);
  try
    try
      // once: made known, the key kept (a secret - never in the log)
      if K = '' then
      begin
        K := Site.Register(Title);
        EnterCriticalSection(Lock);
        Key := K;
        LeaveCriticalSection(Lock);
      end;
      if Site.Status(Others) then
      begin
        EnterCriticalSection(Lock);
        Claimed := True;
        LeaveCriticalSection(Lock);
        Exit;
      end;
      C := Site.AskCode;
      EnterCriticalSection(Lock);
      Code := C.Code;
      SiteAddr := C.Site;
      Url := C.Url;
      Until_ := GetTickCount64 + QWord(Max(60, C.ExpiresIn)) * 1000;
      Stage := 'Waiting for it...';
      LeaveCriticalSection(Lock);
      Wait := C.Interval;
      if (Wait < 2) or (Wait > 30) then
        Wait := 5;
      while not Terminated do
      begin
        for I := 1 to Wait * 10 do
        begin
          if Terminated then
            Exit;
          Sleep(100);
        end;
        if GetTickCount64 > Until_ then
        begin
          EnterCriticalSection(Lock);
          Error := 'The code ran out: ask for another';
          LeaveCriticalSection(Lock);
          Exit;
        end;
        try
          if Site.Status(Others) then
          begin
            EnterCriticalSection(Lock);
            Claimed := True;
            LeaveCriticalSection(Lock);
            Exit;
          end;
        except
          on E: ELinkSite do
            if E.Status <> 0 then
              raise;   // not reached: asked again at the next turn
        end;
      end;
    except
      on E: ELinkSite do
      begin
        EnterCriticalSection(Lock);
        if E.Status = 409 then
          Error := 'The link site knows this reader but its key was lost here'
        else if E.Status = 0 then
          Error := 'link.epubunum.com was not reached: is this Pi on the internet?'
        else
          Error := E.Message;
        LeaveCriticalSection(Lock);
      end;
      on E: Exception do
      begin
        EnterCriticalSection(Lock);
        Error := E.Message;
        LeaveCriticalSection(Lock);
      end;
    end;
  finally
    Site.Free;
    SetStage('');
  end;
end;

function SiteSignOut(const AReaderId, AKey: string): string;
var
  Site: TLinkSite;
begin
  Result := '';
  Site := TLinkSite.Create(SITE_APP, AReaderId, AKey, LinkSiteUrl);
  try
    try
      Site.Release;
    except
      on E: Exception do
        Result := E.Message;
    end;
  finally
    Site.Free;
  end;
end;

function TLink.Snapshot: TLinkServerInfoArray;
var
  I: Integer;
  S: TLinkServer;
begin
  Result := nil;
  EnterCriticalSection(FLock);
  try
    SetLength(Result, FServers.Count);
    for I := 0 to FServers.Count - 1 do
    begin
      S := TLinkServer(FServers[I]);
      EnterCriticalSection(S.Lock);
      Result[I].Id := S.Id;
      Result[I].Shown := S.Shown;
      Result[I].Host := S.Host;
      Result[I].Port := S.Port;
      Result[I].Link := S.Link;
      Result[I].Note := S.Note;
      Result[I].Paired := Tokens.Values[S.Id] <> '';
      Result[I].Reachable := S.Reachable and (S.HeardAt > 0)
        and (GetTickCount64 - S.HeardAt < LINK_GONE_SECONDS * 1000 + 10000 * Ord(S.Local));
      Result[I].Local := S.Local;
      Result[I].ByTicket := S.ByTicket;
      Result[I].Books := Copy(S.Books);
      LeaveCriticalSection(S.Lock);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TLink.AskPair(const AId: string): string;
var
  S: TLinkServer;
  H: TStringList;
  Status: Integer;
  Body: TBytes;
begin
  // 6a: client= our id (what the server keeps the token under), id= too
  // (bookmanagerd's /pair reads it - its delivery 30), our name in
  // X-Link-Client; the server's admin program shows the code
  S := ServerOf(AId);
  if S = nil then
    Exit('not heard');
  if S.Link < 2 then
    Exit(S.Shown + ' needs updating');
  H := TStringList.Create;
  try
    H.Values['X-Link-Client'] := UrlEncode(ReaderName);
    if not HttpDo('POST', 'http://' + S.Address + '/pair?client=' + UrlEncode(ReaderId) + '&id=' + UrlEncode(ReaderId),
      H, Status, Body, ANSWER_MOST_STRANGER) or (Status = 0) then
      Exit(S.Shown + ' was not reached');
    if Status <> 200 then
      Exit(ErrorOf(Body));
    Say(Format('asked %s (%s) for a pairing code', [S.Shown, S.Id]));
    Result := '';
  finally
    H.Free;
  end;
end;

function TLink.ConfirmPair(const AId, ACode: string; out ATokenOut: string): string;
var
  S: TLinkServer;
  H: TStringList;
  Status: Integer;
  Body: TBytes;
  O: TJSONObject;
  Token: string;
begin
  ATokenOut := '';
  S := ServerOf(AId);
  if S = nil then
    Exit('not heard');
  H := TStringList.Create;
  try
    H.Values['X-Link-Client'] := UrlEncode(ReaderName);
    if not HttpDo('POST', 'http://' + S.Address + '/pair/confirm?client=' + UrlEncode(ReaderId) + '&id='
      + UrlEncode(ReaderId) + '&code=' + UrlEncode(ACode), H, Status, Body, ANSWER_MOST_STRANGER) or (Status = 0) then
      Exit(S.Shown + ' was not reached');
    if Status <> 200 then
      Exit(ErrorOf(Body));
    O := ParseJsonObject(BodyText(Body));
    if O = nil then
      Exit('no answer');
    try
      Token := LowerCase(JStr(O, 'token'));
    finally
      O.Free;
    end;
    if not LinkIsNonce(Token) then
      Exit('no token in the answer');
    // kept under the server's id (section 6, zip 697 - never its name)
    EnterCriticalSection(FLock);
    Tokens.Values[AId] := Token;
    LeaveCriticalSection(FLock);
    EnterCriticalSection(S.Lock);
    S.Token := Token;
    S.Proved := False;
    S.Session := '';
    S.ProveAt := 0;
    S.Note := '';
    LeaveCriticalSection(S.Lock);
    ATokenOut := Token;
    Say(Format('paired with %s (%s)', [S.Shown, S.Id]));
    InterlockedExchange(FChanged, 1);
    Result := '';
  finally
    H.Free;
  end;
end;

procedure TLink.Forget(const AId: string);
var
  S: TLinkServer;
begin
  EnterCriticalSection(FLock);
  try
    Tokens.Values[AId] := '';
    S := FindLocked(AId);
    if S <> nil then
    begin
      EnterCriticalSection(S.Lock);
      S.Token := '';
      S.Proved := False;
      S.Session := '';
      S.Reachable := False;
      S.Books := nil;
      LeaveCriticalSection(S.Lock);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
  InterlockedExchange(FChanged, 1);
end;

{ ---- the book streamed ---- }

function LinkBookSize(const AName: string): Int64;
var
  Id, Path: string;
  S: TLinkServer;
  I: Integer;
begin
  Result := -1;
  if (GLink = nil) or not SplitLinkBookName(AName, Id, Path) then
    Exit;
  S := GLink.ServerOf(Id);
  if S = nil then
    Exit;
  EnterCriticalSection(S.Lock);
  try
    for I := 0 to High(S.Books) do
      if S.Books[I].Path = Path then
        Exit(S.Books[I].Size);
  finally
    LeaveCriticalSection(S.Lock);
  end;
end;

function OpenLinkBook(const AFileName: string): TStream;
var
  Id, Path: string;
  S: TLinkServer;
  Size: Int64;
begin
  Result := nil;
  if (GLink = nil) or not SplitLinkBookName(AFileName, Id, Path) then
    Exit;
  S := GLink.ServerOf(Id);
  if (S = nil) or not S.Proved then
    raise Exception.Create('its BookManager is not reachable now');
  Size := LinkBookSize(AFileName);
  if Size <= 0 then
    raise Exception.Create('its BookManager no longer lists it');
  Result := TLinkBookStream.Create(S, Path, Size);
end;

constructor TLinkBookStream.Create(AServer: TLinkServer; const APath: string; ASize: Int64);
var
  I: Integer;
begin
  inherited Create;
  FServer := AServer;
  FPath := APath;
  FSize := ASize;
  for I := 0 to High(FBlocks) do
    FBlocks[I].Index := -1;
  InitCriticalSection(FLock);
end;

destructor TLinkBookStream.Destroy;
begin
  DoneCriticalSection(FLock);
  inherited;
end;

function TLinkBookStream.GetSize: Int64;
begin
  Result := FSize;
end;

function TLinkBookStream.Block(AIndex: Int64): TBytes;
var
  I, Old, Status: Integer;
  Body: TBytes;
  Off, Len: Int64;
begin
  // a block of the book: kept, else fetched (never more than asked - 5b)
  for I := 0 to High(FBlocks) do
    if FBlocks[I].Index = AIndex then
    begin
      Inc(FUse);
      FBlocks[I].Used := FUse;
      Exit(FBlocks[I].Data);
    end;
  Off := AIndex * STREAM_BLOCK;
  Len := FSize - Off;
  if Len > STREAM_BLOCK then
    Len := STREAM_BLOCK;
  if not LinkCall(FServer, 'GET', '/book?path=' + UrlEncode(FPath) + '&offset=' + IntToStr(Off) + '&length='
    + IntToStr(Len), Status, Body, Len) or (Status <> 200) then
    raise EReadError.CreateFmt('%s: /book %d %s', [FServer.Shown, Status, ErrorOf(Body)]);
  if Length(Body) <> Len then
    raise EReadError.CreateFmt('%s: /book gave %d bytes of %d', [FServer.Shown, Length(Body), Len]);
  Old := 0;
  for I := 1 to High(FBlocks) do
    if FBlocks[I].Used < FBlocks[Old].Used then
      Old := I;
  Inc(FUse);
  FBlocks[Old].Index := AIndex;
  FBlocks[Old].Data := Body;
  FBlocks[Old].Used := FUse;
  Result := Body;
end;

function TLinkBookStream.Read(var Buffer; Count: LongInt): LongInt;
var
  Dst: PByte;
  B: TBytes;
  InBlock, N: Int64;
begin
  Result := 0;
  EnterCriticalSection(FLock);
  try
    Dst := @Buffer;
    while (Count > 0) and (FPos < FSize) do
    begin
      B := Block(FPos div STREAM_BLOCK);
      InBlock := FPos mod STREAM_BLOCK;
      N := Length(B) - InBlock;
      if N > Count then
        N := Count;
      if N <= 0 then
        Break;
      Move(B[InBlock], Dst^, N);
      Inc(Dst, N);
      Inc(FPos, N);
      Inc(Result, N);
      Dec(Count, N);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TLinkBookStream.Write(const Buffer; Count: LongInt): LongInt;
begin
  Result := 0;
  if (Count > 0) and (@Buffer <> nil) then
    raise EWriteError.Create('a streamed book is read only');
end;

function TLinkBookStream.Seek(const Offset: Int64; Origin: TSeekOrigin): Int64;
begin
  EnterCriticalSection(FLock);
  try
    case Origin of
      soBeginning: FPos := Offset;
      soCurrent: FPos := FPos + Offset;
      soEnd: FPos := FSize + Offset;
    end;
    if FPos < 0 then
      FPos := 0;
    Result := FPos;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

end.
