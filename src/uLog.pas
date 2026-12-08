{ uLog - fpcReader's log: each line timed, to the terminal and to
  logs/fpcReader.log beside the program (build/logs/ - the owner's choice:
  easy to find, and build/ is not in git), else
  ~/.local/state/fpcreader/ when that folder cannot be written. The run
  before is kept as fpcReader.old.log. Written through as it happens, so
  a crash or a kill leaves it whole. Main thread only (mpv's messages are
  read on it). }
unit uLog;

{$mode delphi}{$H+}

interface

uses
  SysUtils;

{ Opens the log file (the previous one becomes .old). }
procedure LogOpen;
procedure LogClose;
{ One line, timed. }
procedure Log(const S: string); overload;
procedure Log(const AFmt: string; const AArgs: array of const); overload;
{ The log file's path ('' when it could not be made). }
function LogPath: string;

implementation

var
  LogFile: TextFile;
  LogIsOpen: Boolean;
  LogName: string;

function LogPath: string;
begin
  Result := LogName;
end;

function TryOpen(const ADir: string): Boolean;
begin
  Result := False;
  if not ForceDirectories(ADir) then
    Exit;
  LogName := IncludeTrailingPathDelimiter(ADir) + 'fpcReader.log';
  if FileExists(LogName) then
  begin
    DeleteFile(ChangeFileExt(LogName, '.old.log'));
    RenameFile(LogName, ChangeFileExt(LogName, '.old.log'));
  end;
  AssignFile(LogFile, LogName);
  {$I-}
  Rewrite(LogFile);
  {$I+}
  LogIsOpen := IOResult = 0;
  if not LogIsOpen then
    LogName := '';
  Result := LogIsOpen;
end;

procedure LogOpen;
var
  Dir: string;
begin
  // beside the program first: build/logs
  if TryOpen(ExtractFilePath(ExpandFileName(ParamStr(0))) + 'logs') then
    Exit;
  Dir := GetEnvironmentVariable('XDG_STATE_HOME');
  if Dir = '' then
    Dir := IncludeTrailingPathDelimiter(GetEnvironmentVariable('HOME')) + '.local/state';
  TryOpen(IncludeTrailingPathDelimiter(Dir) + 'fpcreader');
end;

procedure LogClose;
begin
  if LogIsOpen then
    CloseFile(LogFile);
  LogIsOpen := False;
end;

procedure Log(const S: string);
var
  Line: string;
begin
  Line := FormatDateTime('hh:nn:ss.zzz', Now) + ' ' + S;
  WriteLn(Line);
  Flush(Output);
  if LogIsOpen then
  begin
    WriteLn(LogFile, Line);
    Flush(LogFile);
  end;
end;

procedure Log(const AFmt: string; const AArgs: array of const);
begin
  Log(Format(AFmt, AArgs));
end;

end.
