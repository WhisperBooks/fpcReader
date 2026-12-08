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
  SysUtils, Classes, BaseUnix, dynlibs,
  Epub.Zip;

type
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
    procedure Command(const AArgs: array of string);
    procedure SetProp(const AName, AValue: string);
  public
    { AAudioOut: mpv's --ao ('' = mpv's choice; 'null' = no sound, for
      tests). }
    constructor Create(const AAudioOut, ACacheDir: string);
    destructor Destroy; override;
    { The book whose audio is played (its file opened for reading); AKey
      names its copies of deflated audio in the cache (the book as it is:
      name, size, time). Other books' copies are deleted. }
    procedure SetBook(const AFileName, AKey: string);
    { Loads AAudioPath of the book (its zip entry AEntry) and plays it from
      AStart seconds (paused when APaused). }
    procedure Load(AZip: TEpubZipReader; const AAudioPath: string; AStart: Double; APaused: Boolean);
    { Seconds into the loaded audio; -1 when nothing plays. }
    function Position: Double;
    procedure Seek(ASeconds: Double);
    procedure SetPaused(AValue: Boolean);
    procedure SetSpeed(AValue: Double);
    { Reads mpv's events; True when the loaded file played to its end
      since the last call. }
    function TakeEnded: Boolean;
    procedure Stop;
    property Loaded: string read FLoaded;
    { How the loaded file is read: 'in place' or 'a copy in the cache'. }
    property How: string read FHow;
    property Paused: Boolean read FPaused;
    property Speed: Double read FSpeed;
  end;

{ Loads libmpv; False with AError when it is not installed. }
function LoadMpv(out AError: string): Boolean;

implementation

const
  MPV_FORMAT_DOUBLE = 5;
  MPV_EVENT_NONE = 0;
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

constructor TMpvPlayer.Create(const AAudioOut, ACacheDir: string);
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
  if AAudioOut <> '' then
    mpv_set_option_string(FCtx, 'ao', PAnsiChar(AAudioOut));
  if mpv_initialize(FCtx) < 0 then
    raise Exception.Create('mpv_initialize failed');
  if mpv_stream_cb_add_ro(FCtx, 'epubzip', nil, StreamOpen) < 0 then
    raise Exception.Create('mpv_stream_cb_add_ro failed');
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
    WriteLn(StdErr, 'mpv: ', AArgs[0], ': ', mpv_error_string(R));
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

procedure TMpvPlayer.Load(AZip: TEpubZipReader; const AAudioPath: string; AStart: Double; APaused: Boolean);
var
  Idx, I: Integer;
  E: TEpubZipEntry;
  Hdr: array[0..29] of Byte;
  Url, Local: string;
  NameLen, ExtraLen: Integer;
begin
  Idx := AZip.IndexOf(AAudioPath);
  if Idx < 0 then
    raise Exception.CreateFmt('No audio "%s" in the book', [AAudioPath]);
  E := AZip.Entries[Idx];
  Url := '';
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
    Url := 'epubzip://' + IntToStr(I);
    FHow := 'read in place';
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
    Url := Local;
    FHow := 'deflated: a copy in the cache';
  end;
  FEnded := False;
  FPaused := APaused;
  SetProp('pause', BoolToStr(APaused, 'yes', 'no'));
  SetProp('start', FormatFloat('0.000', AStart, DotFormat));
  Command(['loadfile', Url, 'replace']);
  FLoaded := AAudioPath;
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

procedure TMpvPlayer.SetPaused(AValue: Boolean);
begin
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
begin
  repeat
    Ev := mpv_wait_event(FCtx, 0);
    if (Ev = nil) or (Ev^.event_id = MPV_EVENT_NONE) then
      Break;
    if (Ev^.event_id = MPV_EVENT_END_FILE) and (Ev^.data <> nil)
      and (PMpvEventEndFile(Ev^.data)^.reason = MPV_END_FILE_REASON_EOF) then
      FEnded := True;
  until False;
  Result := FEnded;
  FEnded := False;
end;

procedure TMpvPlayer.Stop;
begin
  if FLoaded <> '' then
    Command(['stop']);
  FLoaded := '';
  FPaused := True;
end;

initialization
  DotFormat := DefaultFormatSettings;
  DotFormat.DecimalSeparator := '.';
end.
