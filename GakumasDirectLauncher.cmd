@echo off

rem  * **`GakumasDirectLauncher.cmd`（日志解析与启动）执行逻辑**：
rem
rem  1. 读取 `%APPDATA%\dmmgameplayer5\logs\dll.log` 中最后一条匹配的 `Execute of:: gakumas exe:` 记录。
rem
rem  2. 提取可执行文件路径、工作目录与启动参数（含 `/viewer_id`、`/onetime_token`、`/open_id`、`/pf_access_token`），并将 Go 日志转义的双反斜杠 `\\` 还原为单反斜杠 `\`。
rem
rem  3. 全程隐藏敏感 Token 输出，不使用单独文件转存凭据，直接通过 `pushd` 切入游戏工作目录并在当前 CMD 会话中拉起 `gakumas.exe`。

setlocal EnableExtensions EnableDelayedExpansion
rem Gakumas Direct Launcher (CMD edition)
rem Based on the documented log-based launch flow of fullpie/GakumasDirectLauncher.
rem This script never stores extracted credentials in a separate file.

set "LOG=%APPDATA%\dmmgameplayer5\logs\dll.log"
if /I "%~1"=="--help" goto help
if /I "%~1"=="--check" set "CHECK_ONLY=1"
if /I "%~1"=="--start" set "USE_START=1"

if not exist "%LOG%" (
  echo [ERROR] DMM launch log not found.
  echo         %LOG%
  echo Open DMM and refresh the gakumas launch record once, then retry.
  exit /b 2
)

set "ENTRY="
rem Keep the last matching game launch record (latest occurrence in the log).
for /f "usebackq delims=" %%L in (`findstr /L /C:"Execute of:: gakumas exe:" "%LOG%"`) do set "ENTRY=%%L"
if not defined ENTRY (
  echo [ERROR] No gakumas launch record was found in dll.log.
  echo Open DMM and refresh the gakumas launch record once, then retry.
  exit /b 3
)

rem Expected format:
rem Execute of:: gakumas exe: C:\path\gakumas.exe dir:C:\path arg:/viewer_id=... ... admin: true
set "RECORD=!ENTRY:*Execute of:: gakumas exe: =!"
if "!RECORD!"=="!ENTRY!" goto invalid
set "RECORD=!RECORD: dir:=|!"
set "RECORD=!RECORD: arg:=|!"
set "RECORD=!RECORD: admin:=|!"
set "GAME_EXE="
set "GAME_DIR="
set "GAME_ARGS="
for /f "tokens=1,2,3 delims=|" %%A in ("!RECORD!") do (
  set "GAME_EXE=%%~A"
  set "GAME_DIR=%%~B"
  set "GAME_ARGS=%%~C"
)
if not defined GAME_EXE goto invalid
if not defined GAME_DIR goto invalid
if not defined GAME_ARGS goto invalid
rem The Go logger escapes Windows backslashes as double backslashes.
set "GAME_EXE=!GAME_EXE:\\=\!"
set "GAME_DIR=!GAME_DIR:\\=\!"

rem Basic input validation; reject malformed log records.
for %%K in (viewer_id onetime_token open_id pf_access_token) do (
  if "!GAME_ARGS:/%%K=#!"=="!GAME_ARGS!" goto invalid
)
for %%F in ("!GAME_EXE!") do if /I not "%%~nxF"=="gakumas.exe" goto invalid
if not exist "!GAME_EXE!" (
  echo [ERROR] Game executable not found:
  echo         !GAME_EXE!
  exit /b 4
)
if not exist "!GAME_DIR!\" (
  echo [ERROR] Game working directory not found:
  echo         !GAME_DIR!
  exit /b 5
)

if defined CHECK_ONLY (
  echo [OK] Found DMM launch record and game executable.
  echo Executable: !GAME_EXE!
  echo Working directory: !GAME_DIR!
  echo Launch tokens: present ^(values hidden^)
  exit /b 0
)

echo [INFO] Launching gakumas using the latest DMM launch record...
echo [INFO] Executable: !GAME_EXE!
echo [INFO] Working directory: !GAME_DIR!
echo [INFO] Credentials are hidden. Cached DMM login tokens may expire.
echo [INFO] If authentication fails, refresh the launch record in DMM and retry.
if defined USE_START (
  echo [INFO] Starting via cmd START for comparison...
  start "" /D "!GAME_DIR!" "!GAME_EXE!" !GAME_ARGS!
  echo [INFO] START returned code !ERRORLEVEL!. This does not prove a process was created.
  exit /b 0
)
rem Execute directly in the existing Wine CMD session rather than using START.
rem Do not echo GAME_ARGS because it contains login tokens.
pushd "!GAME_DIR!"
if errorlevel 1 (
  echo [ERROR] Cannot enter the game directory.
  exit /b 8
)
echo [INFO] Executing game directly. CMD may stay open while the game runs.
"!GAME_EXE!" !GAME_ARGS!
set "GAME_RC=!ERRORLEVEL!"
popd
echo [INFO] Game process returned exit code: !GAME_RC!
if not "!GAME_RC!"=="0" (
  echo [ERROR] Non-zero game exit code. Check Wine/Proton logs for details.
)
exit /b !GAME_RC!

:invalid
echo [ERROR] The latest game launch entry has an unexpected format.
echo Review the DMM log format without publishing login tokens.
exit /b 7

:help
echo Usage: %~nx0 [--check ^| --start ^| --help]
echo   no arguments  Execute gakumas directly in this CMD session.
echo   --check       Validate the log and game location without launching.
echo   --start       Use the original START method for comparison.
echo   --help        Show this help.
echo.
echo Log path: %LOG%
exit /b 0
