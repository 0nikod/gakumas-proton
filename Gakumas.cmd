@echo off

rem  * **`Gakumas.cmd`（主控入口）执行逻辑**：
rem
rem  1. 检查驱动文件与启动脚本是否存在。
rem
rem  2. 先调用 `GakumasDirectLauncher.cmd --check` 校验缓存启动记录与游戏目录（访问该目录会顺带触发宿主机的 NTFS `automount`）。
rem
rem  3. 调用 `sc.exe query usrdrv017764` 查询服务，仅当明确返回 `1060`（服务不存在）时执行 `sc.exe create` 注册内核驱动服务。
rem
rem  4. 通过 `reg.exe` 直接核对注册表 `HKLM\SYSTEM\CurrentControlSet\Services\usrdrv017764` 下的 `ImagePath`（规避 Wine `sc.exe qc` 输出为空的问题），若路径不符则拒绝继续且不擅自删除服务。
rem
rem  5. 若服务未运行则执行 `sc.exe start`，并轮询等待状态确认为 `STATE : 4 RUNNING` 后，正式调用 `GakumasDirectLauncher.cmd`（安装时已在 Linux 侧核对驱动哈希，因 Wine 的 `certutil -hashfile` 为占位实现，CMD 内不再重复算哈希）。

setlocal EnableExtensions DisableDelayedExpansion
rem Launch from the DMMGamePlayer Bottle; DMM itself need not be running.
rem Driver SHA-256 is checked on installation; Wine certutil cannot hash files.
set "DRIVER=C:\GakumasTools\usrdrv017764.sys"
set "LAUNCHER=C:\GakumasTools\GakumasDirectLauncher.cmd"
set "PREPARE_ONLY="
if /I "%~1"=="-PrepareOnly" set "PREPARE_ONLY=1"
if /I "%~1"=="--prepare-only" set "PREPARE_ONLY=1"
if not "%~1"=="" if not defined PREPARE_ONLY goto usage
if not "%~2"=="" goto usage
if not exist "%DRIVER%" (
  echo [ERROR] Original driver missing: %DRIVER%
  exit /b 2
)
if not exist "%LAUNCHER%" (
  echo [ERROR] Game launcher missing: %LAUNCHER%
  exit /b 2
)
rem Validate the cached launch record and game path before changing services.
rem Accessing the NTFS game path also triggers the host's automount.
if not defined PREPARE_ONLY (
  echo [INFO] Direct launch using cached DMM parameters; DMM need not be open.
  call "%LAUNCHER%" --check
  if errorlevel 1 exit /b 4
)
set "WORK=%TEMP%\Gakumas-prepare-%RANDOM%-%RANDOM%"
mkdir "%WORK%" 2>nul
if errorlevel 1 exit /b 3
sc.exe query usrdrv017764 > "%WORK%\service.txt" 2>&1
set "QUERY_RC=%ERRORLEVEL%"
if "%QUERY_RC%"=="0" goto validate
if not "%QUERY_RC%"=="1060" (
  echo [ERROR] Cannot query driver service. Exit code: %QUERY_RC%
  goto failed
)
sc.exe create usrdrv017764 type= kernel start= demand binPath= %DRIVER%
if errorlevel 1 (
  echo [ERROR] Cannot create driver service.
  goto failed
)
:validate
rem Check the registry path; Wine sc.exe qc can return empty output.
reg.exe query HKLM\SYSTEM\CurrentControlSet\Services\usrdrv017764 /v ImagePath > "%WORK%\path.txt" 2>&1
if errorlevel 1 goto failed
set "IMAGE_PATH="
for /f "tokens=2,*" %%A in ('type "%WORK%\path.txt"') do if /I "%%A"=="REG_EXPAND_SZ" set "IMAGE_PATH=%%B"
for /f "tokens=2,*" %%A in ('type "%WORK%\path.txt"') do if /I "%%A"=="REG_SZ" set "IMAGE_PATH=%%B"
if /I not "%IMAGE_PATH%"=="%DRIVER%" (
  echo [ERROR] Service ImagePath differs. Service was NOT changed or deleted.
  goto failed
)
sc.exe query usrdrv017764 > "%WORK%\service.txt" 2>&1
if errorlevel 1 goto failed
findstr /R /C:"STATE *: *4 " "%WORK%\service.txt" >nul
if not errorlevel 1 goto ready
sc.exe start usrdrv017764
rem Verify actual state, including an already-running race.
for /L %%N in (1,1,20) do (
  sc.exe query usrdrv017764 > "%WORK%\service.txt" 2>&1
  if not errorlevel 1 (
    findstr /R /C:"STATE *: *4 " "%WORK%\service.txt" >nul
    if not errorlevel 1 goto ready
  )
  ping.exe -n 2 127.0.0.1 >nul 2>&1
)
echo [ERROR] Driver did not reach RUNNING.
goto failed
:ready
echo [OK] Driver service path verified; service RUNNING.
rmdir /s /q "%WORK%"
if defined PREPARE_ONLY exit /b 0
call "%LAUNCHER%"
exit /b %ERRORLEVEL%
:failed
if exist "%WORK%\service.txt" type "%WORK%\service.txt"
rmdir /s /q "%WORK%"
exit /b 1
:usage
echo Usage: Gakumas.cmd [-PrepareOnly ^| --prepare-only]
exit /b 2
