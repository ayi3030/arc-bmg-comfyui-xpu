@echo off
rem ============================================================================
rem comfy_aimdo XPU: aimdo_xpu.dll Windows build
rem
rem 编译/链接命令逐行照抄 upstream scripts/build-windows-xpu.cmd（一字不改）。
rem 只改环境准备段，因为本套的 oneAPI 来自 conda 前缀 C:\oneapi（Library\bin 布局），
rem 而上游脚本假设标准 %ProgramFiles(x86)%\Intel\oneAPI 布局 + setvars.bat。
rem 另补两个上游要求的依赖：Level Zero 头（ze_api.h）与 Microsoft Detours（detours.lib）。
rem ============================================================================
setlocal EnableExtensions

if "%BUILD_ROOT%"=="" set "BUILD_ROOT=D:\b"
set "AIMDO_SRC=%BUILD_ROOT%\comfy-aimdo-xpu"
set "BUILD_DIR=%BUILD_ROOT%\aimdo-build"
set "OUTPUT_PATH=%AIMDO_SRC%\comfy_aimdo\aimdo_xpu.dll"
set "ONEAPI_ROOT=C:\oneapi"
set "ONEAPI_BIN=%ONEAPI_ROOT%\Library\bin"

if not exist "%AIMDO_SRC%\src-xpu\dispatch.cpp" (
  echo [FAIL] aimdo source missing at %AIMDO_SRC%
  exit /b 5
)

rem ---- VS ----
for /f "usebackq tokens=*" %%I in (`"%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products * -property installationPath`) do set "VS_PATH=%%I"
if not defined VS_PATH (echo [FAIL] Visual Studio not found & exit /b 1)
call "%VS_PATH%\Common7\Tools\VsDevCmd.bat" -arch=amd64 -host_arch=amd64
if errorlevel 1 exit /b 1

rem ---- oneAPI（conda 前缀布局）+ 自证 ----
if not exist "%ONEAPI_BIN%\icx-cl.exe" (
  echo [FAIL] missing %ONEAPI_BIN%\icx-cl.exe
  echo [diag] C:\oneapi\Library\bin exe list:
  dir /b "%ONEAPI_BIN%\*.exe" 2>nul
  echo [diag] C:\oneapi\Library\bin\compiler:
  dir /b "%ONEAPI_BIN%\compiler" 2>nul
  exit /b 12
)
set "PATH=%ONEAPI_BIN%;%ONEAPI_BIN%\compiler;%PATH%"
set "INCLUDE=%ONEAPI_ROOT%\Library\include;%ONEAPI_ROOT%\Library\include\sycl;%INCLUDE%"
set "LIB=%ONEAPI_ROOT%\Library\lib;%LIB%"

echo === where ===
where cl
where icx-cl
where lib
where nmake

rem ---- Level Zero headers ----
if not defined LEVEL_ZERO_INCLUDE set "LEVEL_ZERO_INCLUDE=%BUILD_ROOT%\level-zero-src\include"
if not exist "%LEVEL_ZERO_INCLUDE%\ze_api.h" if not exist "%LEVEL_ZERO_INCLUDE%\level_zero\ze_api.h" (
  echo [FAIL] Level Zero headers missing below %LEVEL_ZERO_INCLUDE%
  exit /b 1
)

rem ---- Microsoft Detours ----
if not defined DETOURS_ROOT set "DETOURS_ROOT=%BUILD_ROOT%\detours-src"
if not defined DETOURS_INCLUDE set "DETOURS_INCLUDE=%DETOURS_ROOT%\include"
if not defined DETOURS_LIB_DIR set "DETOURS_LIB_DIR=%DETOURS_ROOT%\lib.X64"
rem 注意：不能在 ( ) 块里给变量赋值再用 %VAR% 判断——cmd 解析整个块时就把
rem %VAR% 一次性展开，块内的 set 与后续判断互相看不到，必须放到块外或用 goto。
if exist "%DETOURS_LIB_DIR%\detours.lib" goto detours_ready
if not exist "%DETOURS_ROOT%\src\detours.cpp" (
  git clone --depth 1 https://github.com/microsoft/Detours.git "%DETOURS_ROOT%"
  if errorlevel 1 exit /b 1
)
pushd "%DETOURS_ROOT%\src"
set "DETOURS_TARGET_PROCESSOR=X64"
nmake
set "NMAKE_STATUS=%ERRORLEVEL%"
popd
if not "%NMAKE_STATUS%"=="0" (echo [FAIL] detours nmake & exit /b 1)
:detours_ready
if not exist "%DETOURS_LIB_DIR%\detours.lib" (
  echo [FAIL] detours.lib missing at %DETOURS_LIB_DIR%
  exit /b 1
)

if not exist "%BUILD_DIR%" mkdir "%BUILD_DIR%"
del /q "%BUILD_DIR%\*.obj" "%BUILD_DIR%\ze_loader.*" 2>nul

echo === ze_loader.lib ===
lib.exe /nologo /def:"%AIMDO_SRC%\src-xpu\ze_loader.def" /machine:x64 /out:"%BUILD_DIR%\ze_loader.lib"
if errorlevel 1 exit /b 1

set "COMMON_FLAGS=/nologo /c /O2 /MD /DAIMDO_XPU /I"%AIMDO_SRC%\src" /I"%AIMDO_SRC%\src-win" /FIcompiler.h"

echo === src/*.c ===
for %%S in (
    control.c
    debug.c
    hostbuf-decommit.c
    hostbuf-file-reader.c
    hostbuf-prewarm.c
    hostbuf.c
    model-vbar.c
    pyt-cu-plug-alloc.c
    pyt-cu-plug-alloc-async.c
    vrambuf.c
    xfer-file.c
) do (
    cl.exe %COMMON_FLAGS% "%AIMDO_SRC%\src\%%S" /Fo"%BUILD_DIR%\%%~nS.obj"
    if errorlevel 1 exit /b 1
)

echo === src-win/*.c ===
for %%S in (hostbuf-plat.c model-mmap.c thread-plat.c xfer-file-plat.c shmem-detect.c disk-id.c) do (
    cl.exe %COMMON_FLAGS% "%AIMDO_SRC%\src-win\%%S" /Fo"%BUILD_DIR%\win-%%~nS.obj"
    if errorlevel 1 exit /b 1
)

echo === src-xpu ===
cl.exe %COMMON_FLAGS% "%AIMDO_SRC%\src-xpu\stubs.c" /Fo"%BUILD_DIR%\xpu-stubs.obj"
if errorlevel 1 exit /b 1
cl.exe %COMMON_FLAGS% /I"%LEVEL_ZERO_INCLUDE%" /I"%DETOURS_INCLUDE%" ^
    "%AIMDO_SRC%\src-xpu\ze-detour.c" /Fo"%BUILD_DIR%\xpu-ze-detour.obj"
if errorlevel 1 exit /b 1
cl.exe %COMMON_FLAGS% /I"%DETOURS_INCLUDE%" ^
    "%AIMDO_SRC%\src-xpu\ur-usm-detour.c" /Fo"%BUILD_DIR%\xpu-ur-usm-detour.obj"
if errorlevel 1 exit /b 1
cl.exe %COMMON_FLAGS% /EHsc /I"%LEVEL_ZERO_INCLUDE%" ^
    "%AIMDO_SRC%\src-xpu\ze-tracer.cpp" /Fo"%BUILD_DIR%\xpu-ze-tracer.obj"
if errorlevel 1 exit /b 1
echo === dispatch.cpp (fsycl) ===
icx-cl.exe /nologo /c /O2 /MD /EHsc /std:c++17 -fsycl /DAIMDO_XPU ^
    /I"%AIMDO_SRC%\src" /I"%LEVEL_ZERO_INCLUDE%" ^
    "%AIMDO_SRC%\src-xpu\dispatch.cpp" /Fo"%BUILD_DIR%\xpu-dispatch.obj"
if errorlevel 1 exit /b 1

echo === link aimdo_xpu.dll ===
icx-cl.exe /nologo -fsycl /LD /Fe:"%OUTPUT_PATH%" ^
    "%BUILD_DIR%\control.obj" ^
    "%BUILD_DIR%\debug.obj" ^
    "%BUILD_DIR%\hostbuf-decommit.obj" ^
    "%BUILD_DIR%\hostbuf-file-reader.obj" ^
    "%BUILD_DIR%\hostbuf-prewarm.obj" ^
    "%BUILD_DIR%\hostbuf.obj" ^
    "%BUILD_DIR%\model-vbar.obj" ^
    "%BUILD_DIR%\pyt-cu-plug-alloc.obj" ^
    "%BUILD_DIR%\pyt-cu-plug-alloc-async.obj" ^
    "%BUILD_DIR%\vrambuf.obj" ^
    "%BUILD_DIR%\xfer-file.obj" ^
    "%BUILD_DIR%\win-hostbuf-plat.obj" ^
    "%BUILD_DIR%\win-model-mmap.obj" ^
    "%BUILD_DIR%\win-thread-plat.obj" ^
    "%BUILD_DIR%\win-xfer-file-plat.obj" ^
    "%BUILD_DIR%\win-shmem-detect.obj" ^
    "%BUILD_DIR%\win-disk-id.obj" ^
    "%BUILD_DIR%\xpu-stubs.obj" ^
    "%BUILD_DIR%\xpu-ze-detour.obj" ^
    "%BUILD_DIR%\xpu-ur-usm-detour.obj" ^
    "%BUILD_DIR%\xpu-ze-tracer.obj" ^
    "%BUILD_DIR%\xpu-dispatch.obj" ^
    /link /LIBPATH:"%BUILD_DIR%" /LIBPATH:"%DETOURS_LIB_DIR%" ^
    ze_loader.lib detours.lib cfgmgr32.lib dxgi.lib dxguid.lib dxcore.lib setupapi.lib onecore.lib
if errorlevel 1 exit /b 1

if not exist "%OUTPUT_PATH%" (echo [FAIL] dll not produced & exit /b 1)
echo built %OUTPUT_PATH%
for %%F in ("%OUTPUT_PATH%") do echo size %%~zF bytes
endlocal
exit /b 0
