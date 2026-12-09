{ uBacklight - a screen's backlight switched off and on through sysfs
  (/sys/class/backlight/NAME/brightness): the HyperPixel 4's is a GPIO
  backlight, 0 off and 1 on. An HDMI monitor has none (nothing is done).

  The brightness file belongs to root unless a udev rule gives it to the
  video group (README: "The Pi Zero 2 W"); not writable = not used, and the
  log says how to make it so. }
unit uBacklight;

{$mode delphi}{$H+}

interface

uses
  SysUtils, BaseUnix;

type
  TBacklight = class
  private
    FDir: string;
    FMax: Integer;
    FOnLevel: Integer;    // the brightness before it was put out
    FOff: Boolean;
    function ReadInt(const AName: string; ADefault: Integer): Integer;
    function WriteInt(const AName: string; AValue: Integer): Boolean;
  public
    { The backlight in ADir, or the first under /sys/class/backlight when
      ADir is '' or 'auto'. nil with AWhy saying why not. }
    class function Find(const ADir: string; out AWhy: string): TBacklight;
    destructor Destroy; override;
    { Off: brightness 0 (the level kept); on: the level kept. False when
      the write failed. }
    function SetOff(AOff: Boolean): Boolean;
    function Describe: string;
    property Off: Boolean read FOff;
    property Dir: string read FDir;
  end;

const
  BACKLIGHT_UDEV_RULE = 'SUBSYSTEM=="backlight", RUN+="/bin/chgrp video /sys%p/brightness", '
    + 'RUN+="/bin/chmod g+w /sys%p/brightness"';

implementation

const
  SYS_BACKLIGHT = '/sys/class/backlight';

function TBacklight.ReadInt(const AName: string; ADefault: Integer): Integer;
var
  F: TextFile;
  S: string;
begin
  Result := ADefault;
  AssignFile(F, IncludeTrailingPathDelimiter(FDir) + AName);
  {$I-}
  Reset(F);
  {$I+}
  if IOResult <> 0 then
    Exit;
  try
    S := '';
    ReadLn(F, S);
    Result := StrToIntDef(Trim(S), ADefault);
  finally
    CloseFile(F);
  end;
end;

function TBacklight.WriteInt(const AName: string; AValue: Integer): Boolean;
var
  Fd: THandle;
  S: AnsiString;
begin
  // a sysfs attribute: one write of the number
  Fd := FileOpen(IncludeTrailingPathDelimiter(FDir) + AName, fmOpenWrite);
  if Fd = THandle(-1) then
    Exit(False);
  S := IntToStr(AValue) + #10;
  Result := FileWrite(Fd, S[1], Length(S)) = Length(S);
  FileClose(Fd);
end;

class function TBacklight.Find(const ADir: string; out AWhy: string): TBacklight;
var
  SR: TSearchRec;
  Dir: string;
begin
  Result := nil;
  Dir := ADir;
  if (Dir = '') or SameText(Dir, 'auto') then
  begin
    Dir := '';
    if FindFirst(SYS_BACKLIGHT + '/*', faAnyFile, SR) = 0 then
    begin
      repeat
        if (SR.Name <> '.') and (SR.Name <> '..') then
        begin
          Dir := SYS_BACKLIGHT + '/' + SR.Name;
          Break;
        end;
      until FindNext(SR) <> 0;
      FindClose(SR);
    end;
    if Dir = '' then
    begin
      AWhy := 'no backlight (' + SYS_BACKLIGHT + ' is empty: an HDMI monitor) - the screen is not put out';
      Exit;
    end;
  end;
  if not FileExists(IncludeTrailingPathDelimiter(Dir) + 'brightness') then
  begin
    AWhy := 'no backlight: ' + Dir + '/brightness not found';
    Exit;
  end;
  if fpAccess(IncludeTrailingPathDelimiter(Dir) + 'brightness', W_OK) <> 0 then
  begin
    AWhy := 'backlight ' + Dir + ' is not writable - the screen is not put out (a udev rule, then reboot: '
      + 'echo ''' + BACKLIGHT_UDEV_RULE + ''' | sudo tee /etc/udev/rules.d/90-backlight.rules)';
    Exit;
  end;
  Result := TBacklight.Create;
  Result.FDir := Dir;
  Result.FMax := Result.ReadInt('max_brightness', 1);
  Result.FOnLevel := Result.ReadInt('brightness', Result.FMax);
  if Result.FOnLevel <= 0 then
    Result.FOnLevel := Result.FMax;   // started dark: on is full
  AWhy := '';
end;

destructor TBacklight.Destroy;
begin
  if FOff then
    SetOff(False);   // never left dark
  inherited;
end;

function TBacklight.SetOff(AOff: Boolean): Boolean;
var
  Cur: Integer;
begin
  if AOff = FOff then
    Exit(True);
  if AOff then
  begin
    Cur := ReadInt('brightness', FOnLevel);
    if Cur > 0 then
      FOnLevel := Cur;   // the level it had, back when it comes on
    Result := WriteInt('brightness', 0);
  end
  else
    Result := WriteInt('brightness', FOnLevel);
  if Result then
    FOff := AOff;
end;

function TBacklight.Describe: string;
begin
  Result := Format('%s (brightness %d of %d)', [FDir, FOnLevel, FMax]);
end;

end.
