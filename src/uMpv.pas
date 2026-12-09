{ uMpv - the narration played by libmpv (loaded at run time).

  The audio stays inside the book: a STORED entry (how EPUB audio is kept -
  TEpubWriter stores it) is played straight from the .epub through mpv's
  stream callbacks ("epubzip://N"), the bytes read with pread at the
  entry's place - nothing is copied. A deflated entry (rare) is extracted
  once to the cache folder and played from there.

  The stream callbacks run on mpv's threads: they touch no Pascal heap,
  string or exception - fixed tables filled on the main thread before the
  file is loaded, and pread. mpv keeps the speed's pitch (scaletempo2). }
unit uMpv;

{$mode delphi}{$H+}
{$packrecords C}

interface

uses
  SysUtils, Classes, BaseUnix, dynlibs, uLog,
  Epub.Zip;

type
  { A streamed book's audio (Link-protocol 7): the address that plays
    AEntrySize bytes stored from AEntryOffset (the entry's local header
    there) - the server's /slice; False when it cannot be given. }
  TRemoteAudio = function(AEntryOffset, AEntrySize: Int64; const AAudioPath: string; out AUrl: string): Boolean of object;

  { The narration's player. }
  TMpvPlayer = class
  private
    FCtx: Pointer;
    FBookFd: cint;
    FBookFile: string;
    FLoaded: string;          // the book's audio path now in the player
    FPaused: Boolean;
    FSpeed: Double;
    FEnded: Boolean;
    FCacheDir: string;
    FHow: string;
    FBookKey: string;
    FQueue: array of string;   // the book's audio path of each entry in mpv's playlist
    FChanged: Boolean;
    FPausedAt: QWord;          // GetTickCount64 when paused, 0 playing
    FIndexArg: Boolean;        // mpv 0.38 on: loadfile <url> <flags> <index> <options>
    FVersion: string;
    FRemote: TRemoteAudio;
    FNoSound: Boolean;         // mpv said: no sound output (TakeNoSound)
    procedure Command(const AArgs: array of string);
    function UrlFor(AZip: TEpubZipReader; const AAudioPath: string; out AHow: string): string;
    procedure LoadFile(const AUrl, AFlags: string; AStart: Double);
    procedure SetProp(const AName, AValue: string);
  public
    { AAudioOut: mpv's --ao ('' = mpv's choice; 'null' = no sound, for
      tests). AKeepAlive: silence goes on to the output while paused, so a
      Bluetooth link is not put to sleep and a resume starts at once
      (mpv's audio-stream-silence). }
    constructor Create(const AAudioOut, ACacheDir: string; AKeepAlive: Boolean);
    destructor Destroy; override;
    { The book whose audio is played (its file opened for reading); AKey
      names its copies of deflated audio in the cache (the book as it is:
      name, size, time). Other books' copies are deleted. }
    procedure SetBook(const AFileName, AKey: string);
    { Loads AAudioPath of the book (its zip entry AEntry) and plays it from
      AStart seconds (paused when APaused). }
    procedure Load(AZip: TEpubZipReader; const AAudioPath: string; AStart: Double; APaused: Boolean);
    { Queues AAudioPath after the loaded file, to play from AStart when it
      ends - mpv opens it ahead and goes on without a gap (gapless-audio,
      prefetch-playlist). Once per file: nothing when one is queued. }
    procedure Queue(AZip: TEpubZipReader; const AAudioPath: string; AStart: Double);
    { True once after mpv went on to the queued file (Loaded is now it). }
    function TakeChanged: Boolean;
    { The audio path queued after the loaded one, '' none. }
    function Queued: string;
    { Seconds into the loaded audio; -1 when nothing plays. }
    function Position: Double;
    procedure Seek(ASeconds: Double);
    procedure SetPaused(AValue: Boolean);
    procedure SetSpeed(AValue: Double);
    { Reads mpv's events and where its playlist is; True when the loaded
      file played to its end with nothing queued after it. }
    function TakeEnded: Boolean;
    { True once after mpv said it has no sound output (no device: the Zero
      2 W without a USB sound adapter or Bluetooth) - read with TakeEnded's
      messages. }
    function TakeNoSound: Boolean;
    { libmpv's version ('mpv 0.40.0'). }
    property Version: string read FVersion;
    procedure Stop;
    property Loaded: string read FLoaded;
    { How the loaded file is read: 'in place' or 'a copy in the cache'. }
    property How: string read FHow;
    property Paused: Boolean read FPaused;
    { Milliseconds since it was paused (0 when playing or nothing loaded). }
    function PausedFor: QWord;
    property Speed: Double read FSpeed;
    { Set for a streamed book (nil for a file): its stored audio is played
      from the address this gives. }
    property Remote: TRemoteAudio read FRemote write FRemote;
  end;

{ Loads libmpv; False with AError when it is not installed. }
function LoadMpv(out AError: string): Boolean;

implementation

const
  MPV_FORMAT_INT64 = 4;
  MPV_FORMAT_DOUBLE = 5;
  MPV_EVENT_NONE = 0;
  MPV_EVENT_LOG_MESSAGE = 2;
  MPV_EVENT_END_FILE = 7;
  MPV_END_FILE_REASON_EOF = 0;
  MPV_ERROR_LOADING_FAILED = -13;
  MPV_ERROR_GENERIC = -20;
  ZIP_LOCAL_HEADER = $04034B50;

type
  TMpvEvent = record
    event_id: cint;
    error: cint;
    reply_userdata: UInt64;
    data: Pointer;
  end;
  PMpvEvent = ^TMpvEvent;

  TMpvEventLogMessage = record
    prefix, level, text: PAnsiChar;
    log_level: cint;
  end;
  PMpvEventLogMessage = ^TMpvEventLogMessage;

  TMpvEventEndFile = record
    reason: cint;
    error: cint;
  end;
  PMpvEventEndFile = ^TMpvEventEndFile;

  TStreamReadFn = function(cookie: Pointer; buf: PAnsiChar; nbytes: UInt64): Int64; cdecl;
  TStreamSeekFn = function(cookie: Pointer; offset: Int64): Int64; cdecl;
  TStreamSizeFn = function(cookie: Pointer): Int64; cdecl;
  TStreamCloseFn = procedure(cookie: Pointer); cdecl;
  TStreamCancelFn = procedure(cookie: Pointer); cdecl;

  TMpvStreamCbInfo = record
    cookie: Pointer;
    read_fn: TStreamReadFn;
    seek_fn: TStreamSeekFn;
    size_fn: TStreamSizeFn;
    close_fn: TStreamCloseFn;
    cancel_fn: TStreamCancelFn;   // API 1.106 on; nil = none
  end;
  PMpvStreamCbInfo = ^TMpvStreamCbInfo;

  TStreamOpenFn = function(user_data: Pointer; uri: PAnsiChar; info: PMpvStreamCbInfo): cint; cdecl;

  { One stored entry that may be opened (filled on the main thread). }
  TSlice = record
    Fd: cint;
    Base: Int64;
    Size: Int64;
  end;

  { One open stream (mpv may open the same entry more than once). }
  TCookie = record
    InUse: LongInt;
    Slice: Integer;
    Pos: Int64;
  end;
  PCookie = ^TCookie;

var
  mpv_create: function: Pointer; cdecl;
  mpv_initialize: function(ctx: Pointer): cint; cdecl;
  mpv_terminate_destroy: procedure(ctx: Pointer); cdecl;
  mpv_set_option_string: function(ctx: Pointer; name, data: PAnsiChar): cint; cdecl;
  mpv_set_property_string: function(ctx: Pointer; name, data: PAnsiChar): cint; cdecl;
  mpv_get_property: function(ctx: Pointer; name: PAnsiChar; format: cint; data: Pointer): cint; cdecl;
  mpv_command: function(ctx: Pointer; args: PPAnsiChar): cint; cdecl;
  mpv_wait_event: function(ctx: Pointer; timeout: Double): PMpvEvent; cdecl;
  mpv_error_string: function(error: cint): PAnsiChar; cdecl;
  mpv_request_log_messages: function(ctx: Pointer; min_level: PAnsiChar): cint; cdecl;
  mpv_get_property_string: function(ctx: Pointer; name: PAnsiChar): PAnsiChar; cdecl;
  mpv_free: procedure(data: Pointer); cdecl;
  mpv_stream_cb_add_ro: function(ctx: Pointer; protocol: PAnsiChar; user_data: Pointer;
    open_fn: TStreamOpenFn): cint; cdecl;

  LibMpv: TLibHandle;
  DotFormat: TFormatSettings;
  Slices: array[0..63] of TSlice;
  SliceCount: Integer;
  Cookies: array[0..15] of TCookie;

function c_pread(fd: cint; buf: Pointer; count: size_t; offset: Int64): Int64; cdecl; external 'c' name 'pread';

function LoadMpv(out AError: string): Boolean;
var
  Missing: string;

  procedure Get(const AName: string; out AProc);
  begin
    Pointer(AProc) := GetProcedureAddress(LibMpv, AName);
    if Pointer(AProc) = nil then
      Missing := Missing + ' ' + AName;
  end;

begin
  Result := False;
  LibMpv := LoadLibrary('libmpv.so.2');
  if LibMpv = NilHandle then
    LibMpv := LoadLibrary('libmpv.so.1');
  if LibMpv = NilHandle then
    LibMpv := LoadLibrary('libmpv.so');
  if LibMpv = NilHandle then
  begin
    AError := 'libmpv is not installed (libmpv.so.2): sudo apt install libmpv2';
    Exit;
  end;
  Missing := '';
  Get('mpv_create', mpv_create);
  Get('mpv_initialize', mpv_initialize);
  Get('mpv_terminate_destroy', mpv_terminate_destroy);
  Get('mpv_set_option_string', mpv_set_option_string);
  Get('mpv_set_property_string', mpv_set_property_string);
  Get('mpv_get_property', mpv_get_property);
  Get('mpv_command', mpv_command);
  Get('mpv_wait_event', mpv_wait_event);
  Get('mpv_error_string', mpv_error_string);
  Get('mpv_request_log_messages', mpv_request_log_messages);
  Get('mpv_get_property_string', mpv_get_property_string);
  Get('mpv_free', mpv_free);
  Get('mpv_stream_cb_add_ro', mpv_stream_cb_add_ro);
  if Missing <> '' then
  begin
    AError := 'libmpv lacks:' + Missing;
    Exit;
  end;
  AError := '';
  Result := True;
end;

{ ---- the stream callbacks (mpv's threads: no heap, no strings) ---- }

function StreamRead(cookie: Pointer; buf: PAnsiChar; nbytes: UInt64): Int64; cdecl;
var
  C: PCookie;
  N: Int64;
begin
  C := cookie;
  N := Slices[C^.Slice].Size - C^.Pos;
  if N <= 0 then
    Exit(0);
  if UInt64(N) > nbytes then
    N := nbytes;
  Result := c_pread(Slices[C^.Slice].Fd, buf, N, Slices[C^.Slice].Base + C^.Pos);
  if Result > 0 then
    Inc(C^.Pos, Result)
  else if Result < 0 then
    Result := -1;
end;

function StreamSeek(cookie: Pointer; offset: Int64): Int64; cdecl;
var
  C: PCookie;
begin
  C := cookie;
  if (offset < 0) or (offset > Slices[C^.Slice].Size) then
    Exit(MPV_ERROR_GENERIC);
  C^.Pos := offset;
  Result := offset;
end;

function StreamSize(cookie: Pointer): Int64; cdecl;
begin
  Result := Slices[PCookie(cookie)^.Slice].Size;
end;

procedure StreamClose(cookie: Pointer); cdecl;
begin
  InterlockedExchange(PCookie(cookie)^.InUse, 0);
end;

{$push}{$warn 5024 off}   // user_data: mpv's signature, not used here
function StreamOpen(user_data: Pointer; uri: PAnsiChar; info: PMpvStreamCbInfo): cint; cdecl;
var
  P: PAnsiChar;
  N, I: Integer;
begin
  // "epubzip://N"
  P := uri;
  while (P^ <> #0) and (P^ <> '/') do
    Inc(P);
  while P^ = '/' do
    Inc(P);
  N := 0;
  if not (P^ in ['0'..'9']) then
    Exit(MPV_ERROR_LOADING_FAILED);
  while P^ in ['0'..'9'] do
  begin
    N := N * 10 + Ord(P^) - Ord('0');
    Inc(P);
  end;
  if (N < 0) or (N >= SliceCount) then
    Exit(MPV_ERROR_LOADING_FAILED);
  for I := 0 to High(Cookies) do
    if InterlockedCompareExchange(Cookies[I].InUse, 1, 0) = 0 then
    begin
      Cookies[I].Slice := N;
      Cookies[I].Pos := 0;
      info^.cookie := @Cookies[I];
      info^.read_fn := StreamRead;
      info^.seek_fn := StreamSeek;
      info^.size_fn := StreamSize;
      info^.close_fn := StreamClose;
      info^.cancel_fn := nil;
      Exit(0);
    end;
  Result := MPV_ERROR_LOADING_FAILED;
end;
{$pop}

{ ---- TMpvPlayer ---- }

constructor TMpvPlayer.Create(const AAudioOut, ACacheDir: string; AKeepAlive: Boolean);
var
  P: PAnsiChar;
  I, Major, Minor: Integer;
  V: string;
begin
  inherited Create;
  FBookFd := -1;
  FSpeed := 1;
  FPaused := True;
  FCacheDir := ACacheDir;
  FCtx := mpv_create();
  if FCtx = nil then
    raise Exception.Create('mpv_create failed');
  mpv_set_option_string(FCtx, 'vid', 'no');            // a cover in the audio is not a window
  mpv_set_option_string(FCtx, 'video', 'no');
  mpv_set_option_string(FCtx, 'audio-display', 'no');
  mpv_set_option_string(FCtx, 'terminal', 'no');
  mpv_set_option_string(FCtx, 'input-default-bindings', 'no');
  mpv_set_option_string(FCtx, 'idle', 'yes');
  mpv_set_option_string(FCtx, 'keep-open', 'no');
  mpv_set_option_string(FCtx, 'pause', 'yes');
  mpv_set_option_string(FCtx, 'hr-seek', 'yes');       // seeks to the clip's time, not a frame near it
  mpv_set_option_string(FCtx, 'gapless-audio', 'yes');  // the next file of a book straight on
  mpv_set_option_string(FCtx, 'prefetch-playlist', 'yes');
  if AKeepAlive then
    // the output kept open with silence while paused: PipeWire then does
    // not suspend a Bluetooth link, whose waking delayed a resume and
    // could swallow its first syllable (the owner's receiver, 2026-12-09)
    if mpv_set_option_string(FCtx, 'audio-stream-silence', 'yes') < 0 then
      Log('mpv: audio-stream-silence refused - the sound closes when paused');
  if AAudioOut <> '' then
    mpv_set_option_string(FCtx, 'ao', PAnsiChar(AAudioOut));
  if mpv_initialize(FCtx) < 0 then
    raise Exception.Create('mpv_initialize failed');
  if mpv_stream_cb_add_ro(FCtx, 'epubzip', nil, StreamOpen) < 0 then
    raise Exception.Create('mpv_stream_cb_add_ro failed');
  mpv_request_log_messages(FCtx, 'warn');   // mpv's warnings and errors into the log
  P := mpv_get_property_string(FCtx, 'mpv-version');
  if P <> nil then
  begin
    FVersion := P;
    mpv_free(P);
  end;
  // 'mpv 0.40.0', 'mpv v0.37.0-...': loadfile takes an index before the
  // options from 0.38 on (0.37 takes the options third)
  V := FVersion;
  I := Pos(' ', V);
  if I > 0 then
    V := Copy(V, I + 1, MaxInt);
  if (V <> '') and (V[1] = 'v') then
    Delete(V, 1, 1);
  I := Pos('.', V);
  Major := StrToIntDef(Copy(V, 1, I - 1), 0);
  V := Copy(V, I + 1, MaxInt);
  I := Pos('.', V + '.');
  Minor := StrToIntDef(Copy(V, 1, I - 1), 0);
  FIndexArg := (Major > 0) or (Minor >= 38);
end;

destructor TMpvPlayer.Destroy;
begin
  if FCtx <> nil then
    mpv_terminate_destroy(FCtx);   // every stream is closed before it returns
  if FBookFd >= 0 then
    FileClose(FBookFd);
  inherited;
end;

procedure TMpvPlayer.Command(const AArgs: array of string);
var
  P: array of PAnsiChar;
  I, R: Integer;
begin
  P := nil;
  SetLength(P, Length(AArgs) + 1);
  for I := 0 to High(AArgs) do
    P[I] := PAnsiChar(AArgs[I]);
  P[High(P)] := nil;
  R := mpv_command(FCtx, @P[0]);
  if R < 0 then
    Log('mpv: %s: %s', [AArgs[0], mpv_error_string(R)]);
end;

procedure TMpvPlayer.SetProp(const AName, AValue: string);
begin
  mpv_set_property_string(FCtx, PAnsiChar(AName), PAnsiChar(AValue));
end;

procedure TMpvPlayer.SetBook(const AFileName, AKey: string);
var
  SR: TSearchRec;
  Dir: string;
begin
  if AFileName = FBookFile then
    Exit;
  Stop;
  FBookKey := AKey;
  // one book's copies at a time: an audiobook's are large
  Dir := IncludeTrailingPathDelimiter(FCacheDir);
  if FindFirst(Dir + 'audio-*', faAnyFile, SR) = 0 then
  begin
    repeat
      if Copy(SR.Name, 1, Length('audio-' + AKey + '-')) <> 'audio-' + AKey + '-' then
        DeleteFile(Dir + SR.Name);
    until FindNext(SR) <> 0;
    FindClose(SR);
  end;
  if FBookFd >= 0 then
    FileClose(FBookFd);
  FBookFile := AFileName;
  FBookFd := FileOpen(AFileName, fmOpenRead or fmShareDenyNone);   // a Unix file descriptor
  SliceCount := 0;
end;

function TMpvPlayer.UrlFor(AZip: TEpubZipReader; const AAudioPath: string; out AHow: string): string;
var
  Idx, I: Integer;
  E: TEpubZipEntry;
  Hdr: array[0..29] of Byte;
  Local: string;
  NameLen, ExtraLen: Integer;
begin
  Idx := AZip.IndexOf(AAudioPath);
  if Idx < 0 then
    raise Exception.CreateFmt('No audio "%s" in the book', [AAudioPath]);
  E := AZip.Entries[Idx];
  // a streamed book's stored audio: the server's /slice (Link-protocol 7)
  if Assigned(FRemote) and (E.Method = 0) and (E.Flags and 1 = 0)
    and FRemote(E.LocalOffset, E.Size, AAudioPath, Result) then
  begin
    AHow := 'streamed from its BookManager';
    Exit;
  end;
  if (E.Method = 0) and (E.Flags and 1 = 0) and (FBookFd >= 0)
    and (c_pread(FBookFd, @Hdr[0], 30, E.LocalOffset) = 30)
    and (PLongWord(@Hdr[0])^ = ZIP_LOCAL_HEADER) then
  begin
    // stored: play the bytes where they lie
    NameLen := Hdr[26] or (Hdr[27] shl 8);
    ExtraLen := Hdr[28] or (Hdr[29] shl 8);
    I := -1;
    for Idx := 0 to SliceCount - 1 do
      if (Slices[Idx].Fd = FBookFd) and (Slices[Idx].Base = E.LocalOffset + 30 + NameLen + ExtraLen) then
        I := Idx;
    if I < 0 then
    begin
      if SliceCount > High(Slices) then
        SliceCount := 0;   // a book of more than 64 audio files: old numbers are not playing
      I := SliceCount;
      Slices[I].Fd := FBookFd;
      Slices[I].Base := E.LocalOffset + 30 + NameLen + ExtraLen;
      Slices[I].Size := E.Size;
      Inc(SliceCount);
    end;
    Result := 'epubzip://' + IntToStr(I);
    AHow := 'read in place';
  end
  else
  begin
    // deflated (or unreadable header): a copy in the cache, once
    Local := IncludeTrailingPathDelimiter(FCacheDir) + 'audio-' + FBookKey + '-' + IntToHex(EpubCrc32(0,
      PByte(AAudioPath), Length(AAudioPath)), 8) + ExtractFileExt(AAudioPath);
    if not FileExists(Local) then
    begin
      ForceDirectories(FCacheDir);
      AZip.Extract(AAudioPath, Local + '.part');   // whole, or not there
      RenameFile(Local + '.part', Local);
    end;
    Result := Local;
    AHow := 'deflated: a copy in the cache';
  end;
end;

procedure TMpvPlayer.LoadFile(const AUrl, AFlags: string; AStart: Double);
var
  Opt: string;
begin
  // the start as the file's own option: a global 'start' would be the
  // queued file's start too
  Opt := 'start=' + FormatFloat('0.000', AStart, DotFormat);
  if FIndexArg then
    Command(['loadfile', AUrl, AFlags, '-1', Opt])
  else
    Command(['loadfile', AUrl, AFlags, Opt]);
end;

procedure TMpvPlayer.Load(AZip: TEpubZipReader; const AAudioPath: string; AStart: Double; APaused: Boolean);
var
  Url, How: string;
begin
  Url := UrlFor(AZip, AAudioPath, How);
  FHow := How;
  FEnded := False;
  FChanged := False;
  FPaused := APaused;
  if APaused then
    FPausedAt := GetTickCount64
  else
    FPausedAt := 0;
  SetProp('pause', BoolToStr(APaused, 'yes', 'no'));
  LoadFile(Url, 'replace', AStart);   // the playlist: this file alone
  SetLength(FQueue, 1);
  FQueue[0] := AAudioPath;
  FLoaded := AAudioPath;
end;

procedure TMpvPlayer.Queue(AZip: TEpubZipReader; const AAudioPath: string; AStart: Double);
var
  Url, How: string;
begin
  if (FLoaded = '') or (Length(FQueue) <> 1) then
    Exit;
  Url := UrlFor(AZip, AAudioPath, How);
  LoadFile(Url, 'append', AStart);
  SetLength(FQueue, 2);
  FQueue[1] := AAudioPath;
  Log('audio: %s queued from %.2f s (%s)', [AAudioPath, AStart, How]);
end;

function TMpvPlayer.Queued: string;
begin
  if Length(FQueue) > 1 then
    Result := FQueue[1]
  else
    Result := '';
end;

function TMpvPlayer.TakeChanged: Boolean;
begin
  Result := FChanged;
  FChanged := False;
end;

function TMpvPlayer.Position: Double;
var
  D: Double;
begin
  if FLoaded = '' then
    Exit(-1);
  if mpv_get_property(FCtx, 'time-pos', MPV_FORMAT_DOUBLE, @D) < 0 then
    Exit(-1);
  Result := D;
end;

procedure TMpvPlayer.Seek(ASeconds: Double);
begin
  Command(['seek', FormatFloat('0.000', ASeconds, DotFormat), 'absolute+exact']);
end;

function TMpvPlayer.PausedFor: QWord;
begin
  if FPaused and (FLoaded <> '') and (FPausedAt > 0) then
    Result := GetTickCount64 - FPausedAt
  else
    Result := 0;
end;

procedure TMpvPlayer.SetPaused(AValue: Boolean);
begin
  if AValue and not FPaused then
    FPausedAt := GetTickCount64
  else if not AValue then
    FPausedAt := 0;
  FPaused := AValue;
  SetProp('pause', BoolToStr(AValue, 'yes', 'no'));
end;

procedure TMpvPlayer.SetSpeed(AValue: Double);
begin
  FSpeed := AValue;
  SetProp('speed', FormatFloat('0.00', AValue, DotFormat));
end;

function TMpvPlayer.TakeEnded: Boolean;
var
  Ev: PMpvEvent;
  Pos64: Int64;
begin
  repeat
    Ev := mpv_wait_event(FCtx, 0);
    if (Ev = nil) or (Ev^.event_id = MPV_EVENT_NONE) then
      Break;
    if (Ev^.event_id = MPV_EVENT_LOG_MESSAGE) and (Ev^.data <> nil) then
    begin
      Log('mpv %s %s: %s', [PMpvEventLogMessage(Ev^.data)^.level, PMpvEventLogMessage(Ev^.data)^.prefix,
        TrimRight(PMpvEventLogMessage(Ev^.data)^.text)]);
      // "Could not open/initialize audio device -> no sound." (cplayer):
      // the file goes on silent, or ends - the reader is told
      if (StrPas(PMpvEventLogMessage(Ev^.data)^.prefix) = 'cplayer')
        and (Pos('audio device', StrPas(PMpvEventLogMessage(Ev^.data)^.text)) > 0)
        and (Pos('no sound', StrPas(PMpvEventLogMessage(Ev^.data)^.text)) > 0) then
        FNoSound := True;
    end;
    if (Ev^.event_id = MPV_EVENT_END_FILE) and (Ev^.data <> nil)
      and (PMpvEventEndFile(Ev^.data)^.reason = MPV_END_FILE_REASON_EOF) and (Length(FQueue) < 2) then
      FEnded := True;   // nothing after it: the end (a queued file plays on)
  until False;
  // mpv went on to the queued file: it is the loaded one now, the one
  // before is taken off the playlist (it stays one or two long)
  if (Length(FQueue) > 1) and (mpv_get_property(FCtx, 'playlist-pos', MPV_FORMAT_INT64, @Pos64) >= 0)
    and (Pos64 >= 1) then
  begin
    Command(['playlist-remove', '0']);
    FQueue[0] := FQueue[1];
    SetLength(FQueue, 1);
    FLoaded := FQueue[0];
    FChanged := True;
  end;
  Result := FEnded;
  FEnded := False;
end;

function TMpvPlayer.TakeNoSound: Boolean;
begin
  Result := FNoSound;
  FNoSound := False;
end;

procedure TMpvPlayer.Stop;
begin
  if FLoaded <> '' then
    Command(['stop']);   // the playlist emptied too
  FLoaded := '';
  FQueue := nil;
  FPaused := True;
end;

initialization
  DotFormat := DefaultFormatSettings;
  DotFormat.DecimalSeparator := '.';
end.
