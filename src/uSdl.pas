{ uSdl - the part of SDL2, SDL2_ttf and SDL2_image that fpcReader uses,
  loaded at run time (dynlibs): the Pi needs the libraries only, no -dev
  packages, and a missing one is said by name.

  Layouts are SDL 2.30's (include/SDL_events.h). SDL_Color goes by value
  in TTF_RenderUTF8_Blended: declared here as a UInt32 (r, g, b, a in
  memory order), what the C ABI passes for a 4-byte struct on x86-64 and
  AArch64. }
unit uSdl;

{$mode delphi}{$H+}
{$packrecords C}

interface

uses
  SysUtils, dynlibs;

const
  SDL_INIT_VIDEO = $00000020;
  SDL_INIT_EVENTS = $00004000;

  SDL_WINDOWPOS_CENTERED = $2FFF0000;
  SDL_WINDOW_FULLSCREEN = $00000001;
  SDL_WINDOW_RESIZABLE = $00000020;
  SDL_WINDOW_ALLOW_HIGHDPI = $00002000;
  SDL_WINDOW_FULLSCREEN_DESKTOP = SDL_WINDOW_FULLSCREEN or $00001000;

  SDL_RENDERER_SOFTWARE = $00000001;
  SDL_RENDERER_ACCELERATED = $00000002;
  SDL_RENDERER_PRESENTVSYNC = $00000004;

  SDL_BLENDMODE_NONE = 0;
  SDL_BLENDMODE_BLEND = 1;

  SDL_PIXELFORMAT_RGB24 = $17101803;
  SDL_PIXELFORMAT_ARGB8888 = $16362004;
  SDL_TEXTUREACCESS_TARGET = 2;
  SDL_FLIP_NONE = 0;

  SDL_QUITEV = $100;
  SDL_WINDOWEVENT = $200;
  SDL_KEYDOWN = $300;
  SDL_KEYUP = $301;
  SDL_MOUSEMOTION = $400;
  SDL_MOUSEBUTTONDOWN = $401;
  SDL_MOUSEBUTTONUP = $402;
  SDL_MOUSEWHEEL = $403;
  SDL_FINGERDOWN = $700;
  SDL_FINGERUP = $701;
  SDL_FINGERMOTION = $702;

  SDL_WINDOWEVENT_EXPOSED = 3;
  SDL_WINDOWEVENT_RESIZED = 5;
  SDL_WINDOWEVENT_SIZE_CHANGED = 6;

  SDL_BUTTON_LEFT = 1;
  SDL_BUTTON_RIGHT = 3;
  SDL_TOUCH_MOUSEID = $FFFFFFFF;

  KMOD_SHIFT = $0003;
  KMOD_CTRL = $00C0;
  KMOD_ALT = $0300;

  SDLK_RETURN = 13;
  SDLK_ESCAPE = 27;
  SDLK_BACKSPACE = 8;
  SDLK_TAB = 9;
  SDLK_SPACE = 32;
  SDLK_PLUS = 43;
  SDLK_COMMA = 44;
  SDLK_MINUS = 45;
  SDLK_PERIOD = 46;
  SDLK_0 = 48;
  SDLK_EQUALS = 61;
  SDLK_LEFTBRACKET = 91;
  SDLK_RIGHTBRACKET = 93;
  SDLK_c = 99;
  SDLK_m = 109;
  SDLK_f = 102;
  SDLK_h = 104;
  SDLK_q = 113;
  SDLK_t = 116;
  SDLK_F1 = $4000003A;
  SDLK_F11 = $40000044;
  SDLK_HOME = $4000004A;
  SDLK_PAGEUP = $4000004B;
  SDLK_END = $4000004D;
  SDLK_PAGEDOWN = $4000004E;
  SDLK_RIGHT = $4000004F;
  SDLK_LEFT = $40000050;
  SDLK_DOWN = $40000051;
  SDLK_UP = $40000052;
  SDLK_KP_MINUS = $40000056;
  SDLK_KP_PLUS = $40000057;
  SDLK_KP_ENTER = $40000058;
  SDLK_KP_1 = $40000059;      // the number pad's 1 - 9 follow it, then 0
  SDLK_KP_9 = $40000061;
  SDLK_KP_0 = $40000062;
  SDLK_AUDIOPLAY = $40000105;   // a keyboard's media keys
  SDLK_AUDIOSTOP = $40000104;
  SDLK_AUDIONEXT = $40000102;
  SDLK_AUDIOPREV = $40000103;

  TTF_STYLE_NORMAL = 0;
  TTF_STYLE_BOLD = 1;
  TTF_STYLE_ITALIC = 2;
  TTF_STYLE_UNDERLINE = 4;
  TTF_STYLE_STRIKETHROUGH = 8;

  IMG_INIT_JPG = 1;
  IMG_INIT_PNG = 2;
  IMG_INIT_WEBP = 8;

type
  PSDL_Window = Pointer;
  PSDL_Renderer = Pointer;
  PSDL_Texture = Pointer;
  PSDL_Surface = Pointer;
  PSDL_RWops = Pointer;
  PTTF_Font = Pointer;

  TSDL_Rect = record
    x, y, w, h: Integer;
  end;
  PSDL_Rect = ^TSDL_Rect;

  TSDL_Point = record
    x, y: Integer;
  end;
  PSDL_Point = ^TSDL_Point;

  { The start of SDL_Surface (SDL_surface.h): its size is all that is read. }
  TSDL_SurfaceHead = record
    flags: UInt32;
    format: Pointer;
    w, h, pitch: Integer;
    pixels: Pointer;
  end;
  PSDL_SurfaceHead = ^TSDL_SurfaceHead;

  TSDL_Keysym = record
    scancode: Integer;
    sym: Integer;
    mod_: UInt16;
    unused: UInt32;
  end;

  TSDL_WindowEvent = record
    type_, timestamp, windowID: UInt32;
    event, padding1, padding2, padding3: Byte;
    data1, data2: Integer;
  end;

  TSDL_KeyboardEvent = record
    type_, timestamp, windowID: UInt32;
    state, repeat_, padding2, padding3: Byte;
    keysym: TSDL_Keysym;
  end;

  TSDL_MouseMotionEvent = record
    type_, timestamp, windowID, which, state: UInt32;
    x, y, xrel, yrel: Integer;
  end;

  TSDL_MouseButtonEvent = record
    type_, timestamp, windowID, which: UInt32;
    button, state, clicks, padding1: Byte;
    x, y: Integer;
  end;

  TSDL_MouseWheelEvent = record
    type_, timestamp, windowID, which: UInt32;
    x, y: Integer;
    direction: UInt32;
    preciseX, preciseY: Single;
    mouseX, mouseY: Integer;
  end;

  TSDL_TouchFingerEvent = record
    type_, timestamp: UInt32;
    touchId, fingerId: Int64;
    x, y, dx, dy, pressure: Single;
    windowID: UInt32;
  end;

  TSDL_Event = record
    case Integer of
      0: (type_: UInt32);
      1: (window: TSDL_WindowEvent);
      2: (key: TSDL_KeyboardEvent);
      3: (motion: TSDL_MouseMotionEvent);
      4: (button: TSDL_MouseButtonEvent);
      5: (wheel: TSDL_MouseWheelEvent);
      6: (tfinger: TSDL_TouchFingerEvent);
      7: (padding: array[0..55] of Byte);
  end;

var
  SDL_Init: function(flags: UInt32): Integer; cdecl;
  SDL_Quit: procedure; cdecl;
  SDL_GetError: function: PAnsiChar; cdecl;
  SDL_SetHint: function(name, value: PAnsiChar): Integer; cdecl;
  SDL_GetTicks: function: UInt32; cdecl;
  SDL_GetCurrentVideoDriver: function: PAnsiChar; cdecl;
  SDL_CreateWindow: function(title: PAnsiChar; x, y, w, h: Integer; flags: UInt32): PSDL_Window; cdecl;
  SDL_DestroyWindow: procedure(window: PSDL_Window); cdecl;
  SDL_SetWindowFullscreen: function(window: PSDL_Window; flags: UInt32): Integer; cdecl;
  SDL_GetWindowFlags: function(window: PSDL_Window): UInt32; cdecl;
  SDL_GetWindowSize: procedure(window: PSDL_Window; w, h: PInteger); cdecl;
  SDL_SetWindowTitle: procedure(window: PSDL_Window; title: PAnsiChar); cdecl;
  SDL_ShowCursor: function(toggle: Integer): Integer; cdecl;
  SDL_CreateRenderer: function(window: PSDL_Window; index: Integer; flags: UInt32): PSDL_Renderer; cdecl;
  SDL_DestroyRenderer: procedure(renderer: PSDL_Renderer); cdecl;
  SDL_GetRendererOutputSize: function(renderer: PSDL_Renderer; w, h: PInteger): Integer; cdecl;
  SDL_SetRenderDrawColor: function(renderer: PSDL_Renderer; r, g, b, a: Byte): Integer; cdecl;
  SDL_SetRenderDrawBlendMode: function(renderer: PSDL_Renderer; mode: Integer): Integer; cdecl;
  SDL_RenderClear: function(renderer: PSDL_Renderer): Integer; cdecl;
  SDL_RenderFillRect: function(renderer: PSDL_Renderer; rect: PSDL_Rect): Integer; cdecl;
  SDL_RenderCopy: function(renderer: PSDL_Renderer; texture: PSDL_Texture; src, dst: PSDL_Rect): Integer; cdecl;
  SDL_RenderCopyEx: function(renderer: PSDL_Renderer; texture: PSDL_Texture; src, dst: PSDL_Rect; angle: Double;
    center: PSDL_Point; flip: Integer): Integer; cdecl;
  SDL_CreateTexture: function(renderer: PSDL_Renderer; format: UInt32; access, w, h: Integer): PSDL_Texture; cdecl;
  SDL_SetRenderTarget: function(renderer: PSDL_Renderer; texture: PSDL_Texture): Integer; cdecl;
  SDL_RenderTargetSupported: function(renderer: PSDL_Renderer): Integer; cdecl;
  SDL_GetNumTouchDevices: function: Integer; cdecl;
  SDL_RenderPresent: procedure(renderer: PSDL_Renderer); cdecl;
  SDL_RenderReadPixels: function(renderer: PSDL_Renderer; rect: PSDL_Rect; format: UInt32; pixels: Pointer;
    pitch: Integer): Integer; cdecl;
  SDL_CreateTextureFromSurface: function(renderer: PSDL_Renderer; surface: PSDL_Surface): PSDL_Texture; cdecl;
  SDL_DestroyTexture: procedure(texture: PSDL_Texture); cdecl;
  SDL_QueryTexture: function(texture: PSDL_Texture; format: PUInt32; access, w, h: PInteger): Integer; cdecl;
  SDL_SetTextureBlendMode: function(texture: PSDL_Texture; mode: Integer): Integer; cdecl;
  SDL_FreeSurface: procedure(surface: PSDL_Surface); cdecl;
  SDL_ConvertSurfaceFormat: function(src: PSDL_Surface; pixel_format, flags: UInt32): PSDL_Surface; cdecl;
  SDL_CreateRGBSurfaceWithFormat: function(flags: UInt32; width, height, depth: Integer;
    format: UInt32): PSDL_Surface; cdecl;
  SDL_UpperBlitScaled: function(src: PSDL_Surface; srcrect: PSDL_Rect; dst: PSDL_Surface;
    dstrect: PSDL_Rect): Integer; cdecl;
  SDL_UpperBlit: function(src: PSDL_Surface; srcrect: PSDL_Rect; dst: PSDL_Surface;
    dstrect: PSDL_Rect): Integer; cdecl;
  SDL_FillRect: function(dst: PSDL_Surface; rect: PSDL_Rect; color: UInt32): Integer; cdecl;
  SDL_RWFromFile: function(file_, mode: PAnsiChar): PSDL_RWops; cdecl;
  SDL_SaveBMP_RW: function(surface: PSDL_Surface; dst: PSDL_RWops; freedst: Integer): Integer; cdecl;
  SDL_LoadBMP_RW: function(src: PSDL_RWops; freesrc: Integer): PSDL_Surface; cdecl;
  { SDL 2.0.16 on (nil before): a bilinear scale between two 32-bit
    surfaces of one format. }
  SDL_SoftStretchLinear: function(src: PSDL_Surface; srcrect: PSDL_Rect; dst: PSDL_Surface;
    dstrect: PSDL_Rect): Integer; cdecl;
  SDL_PollEvent: function(var event: TSDL_Event): Integer; cdecl;
  SDL_WaitEventTimeout: function(var event: TSDL_Event; timeout: Integer): Integer; cdecl;
  SDL_RWFromConstMem: function(mem: Pointer; size: Integer): PSDL_RWops; cdecl;

  TTF_Init: function: Integer; cdecl;
  TTF_Quit: procedure; cdecl;
  TTF_OpenFont: function(file_: PAnsiChar; ptsize: Integer): PTTF_Font; cdecl;
  TTF_CloseFont: procedure(font: PTTF_Font); cdecl;
  TTF_SetFontStyle: procedure(font: PTTF_Font; style: Integer); cdecl;
  TTF_FontHeight: function(font: PTTF_Font): Integer; cdecl;
  TTF_FontAscent: function(font: PTTF_Font): Integer; cdecl;
  TTF_FontLineSkip: function(font: PTTF_Font): Integer; cdecl;
  TTF_SizeUTF8: function(font: PTTF_Font; text: PAnsiChar; w, h: PInteger): Integer; cdecl;
  TTF_RenderUTF8_Blended: function(font: PTTF_Font; text: PAnsiChar; fg: UInt32): PSDL_Surface; cdecl;

  { nil when SDL2_image is not installed: pictures are then shown as their
    alt text. }
  IMG_Init: function(flags: Integer): Integer; cdecl;
  IMG_Load_RW: function(src: PSDL_RWops; freesrc: Integer): PSDL_Surface; cdecl;
  { SDL2_image 2.0.6 on (nil before, or without SDL2_image): a JPEG
    written - a cover's thumbnail in the cache; else a BMP. }
  IMG_SaveJPG_RW: function(surface: PSDL_Surface; dst: PSDL_RWops; freedst, quality: Integer): Integer; cdecl;
  { SDL2_image's PNG writer (nil without SDL2_image): a screen grabbed. }
  IMG_SavePNG_RW: function(surface: PSDL_Surface; dst: PSDL_RWops; freedst: Integer): Integer; cdecl;

{ Loads SDL2 and SDL2_ttf (needed) and SDL2_image (if there). False with
  AError naming what is missing. }
function LoadSdl(out AError: string): Boolean;

{ An SDL_Color as TTF_RenderUTF8_Blended takes it. }
function SdlColor(R, G, B: Byte; A: Byte = 255): UInt32;

{ A rectangle. }
function SdlRect(X, Y, W, H: Integer): TSDL_Rect;

implementation

var
  LibSdl, LibTtf, LibImg: TLibHandle;

function OpenFirst(const ANames: array of string): TLibHandle;
var
  I: Integer;
begin
  for I := 0 to High(ANames) do
  begin
    Result := LoadLibrary(ANames[I]);
    if Result <> NilHandle then
      Exit;
  end;
  Result := NilHandle;
end;

procedure SetProc(out AProc; AAddr: Pointer);
begin
  Pointer(AProc) := AAddr;
end;

function LoadSdl(out AError: string): Boolean;
var
  Missing: string;
  PImgInit, PImgLoad: Pointer;

  procedure Get(ALib: TLibHandle; const AName: string; out AProc);
  begin
    Pointer(AProc) := GetProcedureAddress(ALib, AName);
    if Pointer(AProc) = nil then
      Missing := Missing + ' ' + AName;
  end;

begin
  Result := False;
  Missing := '';
  LibSdl := OpenFirst(['libSDL2-2.0.so.0', 'libSDL2-2.0.so', 'libSDL2.so']);
  if LibSdl = NilHandle then
  begin
    AError := 'SDL2 is not installed (libSDL2-2.0.so.0): sudo apt install libsdl2-2.0-0';
    Exit;
  end;
  LibTtf := OpenFirst(['libSDL2_ttf-2.0.so.0', 'libSDL2_ttf-2.0.so', 'libSDL2_ttf.so']);
  if LibTtf = NilHandle then
  begin
    AError := 'SDL2_ttf is not installed (libSDL2_ttf-2.0.so.0): sudo apt install libsdl2-ttf-2.0-0';
    Exit;
  end;
  Get(LibSdl, 'SDL_Init', SDL_Init);
  Get(LibSdl, 'SDL_Quit', SDL_Quit);
  Get(LibSdl, 'SDL_GetError', SDL_GetError);
  Get(LibSdl, 'SDL_SetHint', SDL_SetHint);
  Get(LibSdl, 'SDL_GetTicks', SDL_GetTicks);
  Get(LibSdl, 'SDL_GetCurrentVideoDriver', SDL_GetCurrentVideoDriver);
  Get(LibSdl, 'SDL_CreateWindow', SDL_CreateWindow);
  Get(LibSdl, 'SDL_DestroyWindow', SDL_DestroyWindow);
  Get(LibSdl, 'SDL_SetWindowFullscreen', SDL_SetWindowFullscreen);
  Get(LibSdl, 'SDL_GetWindowFlags', SDL_GetWindowFlags);
  Get(LibSdl, 'SDL_GetWindowSize', SDL_GetWindowSize);
  Get(LibSdl, 'SDL_SetWindowTitle', SDL_SetWindowTitle);
  Get(LibSdl, 'SDL_ShowCursor', SDL_ShowCursor);
  Get(LibSdl, 'SDL_CreateRenderer', SDL_CreateRenderer);
  Get(LibSdl, 'SDL_DestroyRenderer', SDL_DestroyRenderer);
  Get(LibSdl, 'SDL_GetRendererOutputSize', SDL_GetRendererOutputSize);
  Get(LibSdl, 'SDL_SetRenderDrawColor', SDL_SetRenderDrawColor);
  Get(LibSdl, 'SDL_SetRenderDrawBlendMode', SDL_SetRenderDrawBlendMode);
  Get(LibSdl, 'SDL_RenderClear', SDL_RenderClear);
  Get(LibSdl, 'SDL_RenderFillRect', SDL_RenderFillRect);
  Get(LibSdl, 'SDL_RenderCopy', SDL_RenderCopy);
  Get(LibSdl, 'SDL_RenderCopyEx', SDL_RenderCopyEx);
  Get(LibSdl, 'SDL_CreateTexture', SDL_CreateTexture);
  Get(LibSdl, 'SDL_SetRenderTarget', SDL_SetRenderTarget);
  Get(LibSdl, 'SDL_RenderTargetSupported', SDL_RenderTargetSupported);
  Get(LibSdl, 'SDL_GetNumTouchDevices', SDL_GetNumTouchDevices);
  Get(LibSdl, 'SDL_RenderPresent', SDL_RenderPresent);
  Get(LibSdl, 'SDL_RenderReadPixels', SDL_RenderReadPixels);
  Get(LibSdl, 'SDL_CreateTextureFromSurface', SDL_CreateTextureFromSurface);
  Get(LibSdl, 'SDL_DestroyTexture', SDL_DestroyTexture);
  Get(LibSdl, 'SDL_QueryTexture', SDL_QueryTexture);
  Get(LibSdl, 'SDL_SetTextureBlendMode', SDL_SetTextureBlendMode);
  Get(LibSdl, 'SDL_FreeSurface', SDL_FreeSurface);
  Get(LibSdl, 'SDL_ConvertSurfaceFormat', SDL_ConvertSurfaceFormat);
  Get(LibSdl, 'SDL_CreateRGBSurfaceWithFormat', SDL_CreateRGBSurfaceWithFormat);
  Get(LibSdl, 'SDL_UpperBlitScaled', SDL_UpperBlitScaled);
  Get(LibSdl, 'SDL_UpperBlit', SDL_UpperBlit);
  Get(LibSdl, 'SDL_FillRect', SDL_FillRect);
  Get(LibSdl, 'SDL_RWFromFile', SDL_RWFromFile);
  Get(LibSdl, 'SDL_SaveBMP_RW', SDL_SaveBMP_RW);
  Get(LibSdl, 'SDL_LoadBMP_RW', SDL_LoadBMP_RW);
  SetProc(SDL_SoftStretchLinear, GetProcedureAddress(LibSdl, 'SDL_SoftStretchLinear'));   // may be nil
  Get(LibSdl, 'SDL_PollEvent', SDL_PollEvent);
  Get(LibSdl, 'SDL_WaitEventTimeout', SDL_WaitEventTimeout);
  Get(LibSdl, 'SDL_RWFromConstMem', SDL_RWFromConstMem);
  Get(LibTtf, 'TTF_Init', TTF_Init);
  Get(LibTtf, 'TTF_Quit', TTF_Quit);
  Get(LibTtf, 'TTF_OpenFont', TTF_OpenFont);
  Get(LibTtf, 'TTF_CloseFont', TTF_CloseFont);
  Get(LibTtf, 'TTF_SetFontStyle', TTF_SetFontStyle);
  Get(LibTtf, 'TTF_FontHeight', TTF_FontHeight);
  Get(LibTtf, 'TTF_FontAscent', TTF_FontAscent);
  Get(LibTtf, 'TTF_FontLineSkip', TTF_FontLineSkip);
  Get(LibTtf, 'TTF_SizeUTF8', TTF_SizeUTF8);
  Get(LibTtf, 'TTF_RenderUTF8_Blended', TTF_RenderUTF8_Blended);
  if Missing <> '' then
  begin
    AError := 'SDL2 / SDL2_ttf lack:' + Missing;
    Exit;
  end;
  LibImg := OpenFirst(['libSDL2_image-2.0.so.0', 'libSDL2_image-2.0.so', 'libSDL2_image.so']);
  if LibImg <> NilHandle then
  begin
    PImgInit := GetProcedureAddress(LibImg, 'IMG_Init');
    PImgLoad := GetProcedureAddress(LibImg, 'IMG_Load_RW');
    if (PImgInit <> nil) and (PImgLoad <> nil) then
    begin
      SetProc(IMG_Init, PImgInit);
      SetProc(IMG_Load_RW, PImgLoad);
      SetProc(IMG_SaveJPG_RW, GetProcedureAddress(LibImg, 'IMG_SaveJPG_RW'));   // may be nil
      SetProc(IMG_SavePNG_RW, GetProcedureAddress(LibImg, 'IMG_SavePNG_RW'));
    end;
  end;
  AError := '';
  Result := True;
end;

function SdlColor(R, G, B: Byte; A: Byte): UInt32;
begin
  // memory order r, g, b, a = little-endian UInt32
  Result := UInt32(R) or (UInt32(G) shl 8) or (UInt32(B) shl 16) or (UInt32(A) shl 24);
end;

function SdlRect(X, Y, W, H: Integer): TSDL_Rect;
begin
  Result.x := X;
  Result.y := Y;
  Result.w := W;
  Result.h := H;
end;

end.
